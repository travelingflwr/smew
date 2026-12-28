#if os(macOS)
import Foundation
import Network

/// A plain socket on one address, which passes on what arrives to the listener that
/// knows the keys, on this computer only. That listener can't have the address itself:
/// on Tailscale's, Network.framework fails ("Address already in use") when both ends
/// are on one Mac, so it could never be tested here.
final class Gate: @unchecked Sendable {
    private let door: Int32
    private let lock = NSLock()
    private var target: UInt16 = 0
    private var shut = false
    private var inside = 0

    /// Only callers that `welcome` says yes to get any further.
    init?(host: String, port: UInt16, welcome: @escaping @Sendable (IPv4Address) -> Bool) {
        door = socket(AF_INET, SOCK_STREAM, 0)
        if door < 0 { return nil }
        var yes: Int32 = 1
        setsockopt(door, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        guard Self.with(host, port, { bind(door, $0, $1) }) == 0, listen(door, 16) == 0 else { Darwin.close(door); return nil }
        let thread = Thread { [self] in take(welcome) }
        thread.name = "smew.gate"
        thread.start()
    }

    /// Where the listener is now. Those who are in already stay with the one they had.
    func lead(to port: UInt16) { lock.withLock { target = port } }
    func close() {
        lock.withLock { shut = true }
        // Closing alone doesn't wake whoever waits for the next caller.
        shutdown(door, SHUT_RDWR)
        Darwin.close(door)
    }

    private func take(_ welcome: (IPv4Address) -> Bool) {
        while true {
            var from = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let caller = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(door, $0, &size) } }
            let (over, port, full) = lock.withLock { (shut, target, inside >= 32) }
            if over { if caller >= 0 { Darwin.close(caller) }; return }
            if caller < 0 { usleep(100_000); continue } // it hung up already, or there are too many files open
            let address = withUnsafeBytes(of: from.sin_addr) { IPv4Address(Data($0)) }
            guard !full, port > 0, let address, welcome(address), let there = Self.connected(port) else { Darwin.close(caller); continue }
            lock.withLock { inside += 1 }
            let both = DispatchGroup()
            for (a, b) in [(caller, there), (there, caller)] {
                var yes: Int32 = 1
                setsockopt(a, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
                setsockopt(a, SOL_SOCKET, SO_KEEPALIVE, &yes, socklen_t(MemoryLayout<Int32>.size))
                setsockopt(a, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))
                var idle: Int32 = 30
                setsockopt(a, IPPROTO_TCP, TCP_KEEPALIVE, &idle, socklen_t(MemoryLayout<Int32>.size))
                both.enter()
                Thread.detachNewThread { Self.pour(a, b); both.leave() }
            }
            both.notify(queue: .global()) { [self] in
                Darwin.close(caller)
                Darwin.close(there)
                lock.withLock { inside -= 1 }
            }
        }
    }

    private static func pour(_ a: Int32, _ b: Int32) {
        var bytes = [UInt8](repeating: 0, count: 65536)
        reading: while true {
            let count = read(a, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            if count <= 0 { break }
            var sent = 0
            while sent < count {
                let more = bytes.withUnsafeBytes { write(b, $0.baseAddress! + sent, count - sent) }
                if more < 0 && errno == EINTR { continue }
                if more <= 0 { break reading }
                sent += more
            }
        }
        // When one end is gone, so is the other.
        shutdown(a, SHUT_RDWR)
        shutdown(b, SHUT_RDWR)
    }

    private static func connected(_ port: UInt16) -> Int32? {
        let one = socket(AF_INET, SOCK_STREAM, 0)
        if one < 0 { return nil }
        if with("127.0.0.1", port, { connect(one, $0, $1) }) == 0 { return one }
        Darwin.close(one)
        return nil
    }
    private static func with(_ host: String, _ port: UInt16, _ use: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return -1 }
        return withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { use($0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    }
}
#endif
