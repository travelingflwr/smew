import CryptoKit
import Foundation
import Network

/// What a phone reads off the Mac's screen, once, to be let in. The key in it is
/// only good for asking for another one.
public struct Invite: Equatable, Sendable {
    public var name, host, id: String
    public var port: UInt16
    public var key: Data

    public init(name: String, host: String, port: UInt16, id: String, key: Data) {
        (self.name, self.host, self.port, self.id, self.key) = (name, host, port, id, key)
    }
    public var url: URL {
        var url = URLComponents()
        (url.scheme, url.host) = ("smew", "pair")
        url.queryItems = [("name", name), ("host", host), ("port", String(port)), ("id", id), ("key", key.map { String(format: "%02x", $0) }.joined())]
            .map { URLQueryItem(name: $0, value: $1) }
        return url.url!
    }
    /// Anybody can make a link, so it only counts if it leads into the owner's own
    /// network. `local` is for tests on one computer.
    public init?(_ url: URL, local: Bool = false) {
        guard url.scheme == "smew", url.host() == "pair", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        let hex = Array(value("key").utf8)
        guard hex.count == 64, let port = UInt16(value("port")), port > 0, !value("id").isEmpty,
              Tailnet.contains(value("host")) || local && value("host") == "127.0.0.1" else { return nil }
        let bytes = stride(from: 0, to: 64, by: 2).compactMap { UInt8(String(decoding: hex[$0..<$0 + 2], as: UTF8.self), radix: 16) }
        guard bytes.count == 32 else { return nil }
        self.init(name: String(value("name").prefix(40)), host: value("host"), port: port, id: value("id"), key: Data(bytes))
    }
}

/// Tailscale's own addresses, 100.64.0.0/10.
public enum Tailnet {
    public static func contains(_ address: String) -> Bool {
        IPv4Address(address).map(contains) ?? false
    }
    /// Not by its words: those can have the name of an interface after them.
    static func contains(_ address: IPv4Address) -> Bool {
        let bytes = address.rawValue
        return bytes[bytes.startIndex] == 100 && bytes[bytes.startIndex + 1] & 0xC0 == 64
    }

    /// This computer's address there, if Tailscale is on.
    public static func address() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        for one in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let one = one?.pointee, let address = one.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: one.ifa_name).hasPrefix("utun") else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let found = String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if contains(found) { return found }
        }
        return nil
    }
}

/// What a phone hears without asking: the line is up or down, there may be new mail,
/// or something else moved, like an agent.
/// On the Mac itself also: who may come in has changed.
public enum Heard: Sendable { case up, down, mail, around, devices }

struct Key: Sendable { var id: String; var key: Data }

/// What is said on the wire. A phone starts with `hello`; the Mac answers it, and
/// says `news` whenever there may be some.
struct Asked: Codable, Sendable {
    var n: Int
    var hello: String? // the key's id
    var name: String?
    var words: [String] = []
    var input = Data()
}
struct Told: Codable, Sendable {
    enum Kind: String, Codable, Sendable { case hello, said, failed, missing, news, around, devices }
    var n = 0
    var kind: Kind
    var data = Data()
    var id: String? // a new key to use from now on, for the one in an invite
    var key: Data?
    var name: String?
    var madeUp: Bool?
    var build: String? // which server this is, for a window on the same Mac
}

/// One connection. TLS with a key that both ends already have: whoever doesn't have
/// one can't say a word, and there's no certificate to trust by mistake.
final class Wire: Sendable {
    enum Problem: Error { case closed, tooLong }
    private let connection: NWConnection
    private static let most = 16 << 20

    init(_ connection: NWConnection) { self.connection = connection }
    convenience init(host: String, port: UInt16, key: Key) {
        self.init(NWConnection(host: .init(host), port: .init(rawValue: port)!, using: Self.parameters([key])))
    }

    /// To the server on this Mac, through a file that only the owner can open.
    convenience init(socket: URL) { self.init(NWConnection(to: .unix(path: socket.path), using: .tcp)) }

    static func parameters(_ keys: [Key]) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        func data(_ bytes: Data) -> dispatch_data_t { bytes.withUnsafeBytes { DispatchData(bytes: $0) } as dispatch_data_t }
        for key in keys { sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, data(key.key), data(Data(key.id.utf8))) }
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.noDelay = true
        return NWParameters(tls: tls, tcp: tcp)
    }
    static func newKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    func open(within seconds: TimeInterval) async throws {
        let limit = DispatchWorkItem { [connection] in connection.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: limit)
        defer { limit.cancel() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            // Its states come one at a time, on one queue.
            nonisolated(unsafe) var waiting: CheckedContinuation<Void, any Error>? = done
            connection.stateUpdateHandler = { [connection] state in
                switch state {
                case .ready: waiting?.resume(); waiting = nil
                // It would try again by itself, but whoever asked wants to know now.
                case .waiting(let error), .failed(let error): waiting?.resume(throwing: error); waiting = nil; connection.cancel()
                case .cancelled: waiting?.resume(throwing: Problem.closed); waiting = nil
                default: break
                }
            }
            connection.start(queue: DispatchQueue(label: "smew.wire"))
        }
    }

    func say(_ what: some Encodable) async throws {
        let body = try JSONEncoder().encode(what)
        if body.count > Self.most { throw Problem.tooLong }
        let length = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            connection.send(content: length + body, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    func hear<T: Decodable>(_ type: T.Type) async throws -> T {
        let length = try await take(4).reduce(0) { $0 << 8 | Int($1) }
        if length > Self.most || length == 0 { throw Problem.tooLong }
        return try JSONDecoder().decode(type, from: await take(length))
    }
    private func take(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let data, data.count == count { done.resume(returning: data) } else { done.resume(throwing: error ?? Problem.closed) }
            }
        }
    }

    func close() { connection.cancel() }
}
