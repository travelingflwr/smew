#if os(macOS)
import Foundation
import Network
import Observation

/// Claude is paid for every read, so whoever asks while mail is being sorted waits,
/// and gets what the first one paid for.
public actor OneSorter: Helper {
    private let helper: any Helper
    private var sorting: Task<Reply, Never>?
    public init(_ helper: any Helper) { self.helper = helper }

    public func ask(_ words: [String], input: Data, timeout: TimeInterval) async -> Reply {
        if words != ["sort"] { return await helper.ask(words, input: input, timeout: timeout) }
        if let sorting { return await sorting.value }
        let task = Task { [helper] in await helper.ask(words, input: input, timeout: timeout) }
        sorting = task
        let reply = await task.value
        sorting = nil
        return reply
    }
}

/// The owner's phone and iPad, and the door they come in by. There's no door until
/// one of them is asked for, it's only on Tailscale, and it's shut when the last one goes.
@MainActor @Observable public final class Phones {
    public struct Phone: Codable, Identifiable, Sendable { public var id, name: String; var key: Data; public var added: Date; public var seen: Date? }
    public typealias Door = Devices.Door

    public private(set) var phones: [Phone] = [] { didSet { changed() } }
    public private(set) var here: Set<String> = [] { didSet { if here != oldValue { changed() } } }
    public private(set) var invite: Invite? { didSet { changed() } }
    public private(set) var door = Door.shut { didSet { if door != oldValue { changed() } } }
    /// Told after a phone decided something, so that this computer looks too.
    @ObservationIgnored public var acted: () -> Void = {}

    @ObservationIgnored private let helper: any Helper
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let name: String
    @ObservationIgnored private let port: UInt16
    @ObservationIgnored private let madeUp: Bool
    @ObservationIgnored private let address: () -> String?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var gate: Gate?
    @ObservationIgnored private var at: String?
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var wires: [ObjectIdentifier: (wire: Wire, phone: String?)] = [:]
    @ObservationIgnored private var windows: NWListener?
    /// The file that windows come in through, as this server made it.
    @ObservationIgnored private var way: (socket: URL, id: UInt64)?
    @ObservationIgnored private var minding: Task<Void, Never>?
    @ObservationIgnored private let build: String
    @ObservationIgnored private var busy = 0
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?

    public init(helper: any Helper, file: URL, name: String, port: UInt16, madeUp: Bool, build: String = "", address: @escaping () -> String? = Tailnet.address) {
        self.build = build
        (self.helper, self.file, self.name, self.port, self.madeUp, self.address) = (helper, file, name, port, madeUp, address)
        if let data = try? Data(contentsOf: file), let kept = try? JSONDecoder().decode([Phone].self, from: data) { phones = kept }
        open()
    }

    // ------------------------------------------------------------- letting in

    /// A key that lets one phone in, once, for a few minutes.
    public func add(for seconds: TimeInterval = 300) {
        guard let host = address() else { door = .noTailscale; return }
        invite = Invite(name: name, host: host, port: port, id: UUID().uuidString, key: Wire.newKey())
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.takeBack() }
        }
        open()
    }
    public func takeBack() {
        if invite == nil { return }
        expiry?.cancel()
        invite = nil
        open()
    }
    /// It can't come back, and if it's here now it's shown out.
    public func remove(_ id: String) {
        phones.removeAll { $0.id == id }
        try? keep()
        for one in wires.values where one.phone == id { one.wire.close() }
        open()
    }
    private func keep() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Readable by nobody else from the moment it's there.
        let new = file.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: new)
        guard FileManager.default.createFile(atPath: new.path, contents: try JSONEncoder().encode(phones), attributes: [.posixPermissions: 0o600]),
              rename(new.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    // --------------------------------------------------------------- the door

    /// Opens it with the keys there are now. Those who are in already stay.
    private func open() {
        turn += 1
        let mine = turn
        let keys = phones.map { Key(id: $0.id, key: $0.key) } + (invite.map { [Key(id: $0.id, key: $0.key)] } ?? [])
        if keys.isEmpty { return close(.shut) }
        look()
        guard let host = address() else { return close(.noTailscale) }
        if host != at { close(.opening) }
        door = .opening
        // This address and no other: not the home network, and not the internet.
        if gate == nil {
            gate = Gate(host: host, port: port) { Tailnet.contains($0) || !Tailnet.contains(host) }
            at = host
        }
        // The one with the keys is on this computer, wherever there's room.
        let how = Wire.parameters(keys)
        how.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard gate != nil, let new = try? NWListener(using: how) else { return stuck(mine) }
        listener?.cancel()
        listener = new
        new.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.turn == mine else { return }
                switch state {
                case .ready:
                    self.gate?.lead(to: new.port?.rawValue ?? 0)
                    self.door = .open
                case .failed, .waiting: self.stuck(mine)
                default: break
                }
            }
        }
        new.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { if let self { self.arrived(connection) } else { connection.cancel() } }
        }
        new.start(queue: .main)
        // A key that was removed or used up is refused from now on, not from when the new one is ready.
        gate?.lead(to: 0)
    }
    private func close(_ why: Door) {
        door = why
        gate?.close()
        listener?.cancel()
        (gate, listener, at) = (nil, nil, nil)
        if why == .shut { looking?.cancel(); looking = nil }
    }
    private func stuck(_ mine: Int) {
        if turn != mine { return }
        close(.stuck)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if let self, turn == mine { open() }
        }
    }
    /// Tailscale is turned off and on, and its address can change.
    private func look() {
        if looking != nil { return }
        looking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled else { return }
                if address() != at { open() }
            }
        }
    }

    private func arrived(_ connection: NWConnection, window: Bool = false) {
        let wire = Wire(connection)
        wires[ObjectIdentifier(wire)] = (wire, nil)
        Task {
            if window { try? await serveWindow(wire) } else { try? await serve(wire) }
            wire.close()
            if let id = wires.removeValue(forKey: ObjectIdentifier(wire))?.phone, let i = phones.firstIndex(where: { $0.id == id }) {
                phones[i].seen = Date()
                try? keep()
            }
            here = Set(wires.values.compactMap(\.phone)).subtracting([Self.window])
        }
    }

    private func serve(_ wire: Wire) async throws {
        try await wire.open(within: 10)
        let limit = Task { try await Task.sleep(for: .seconds(10)); wire.close() }
        defer { limit.cancel() }
        let hello = try await wire.hear(Asked.self)
        limit.cancel()
        guard let id = hello.hello else { return }
        if let invite, id == invite.id {
            // The code was on a screen, so it's swapped for a key that never was.
            let said = (hello.name ?? "").filter { !$0.isNewline }.prefix(40)
            let phone = Phone(id: UUID().uuidString, name: said.isEmpty ? "A phone" : String(said), key: Wire.newKey(), added: Date())
            self.invite = nil
            expiry?.cancel()
            phones.append(phone)
            do { try keep() } catch { phones.removeLast(); open(); throw error }
            open()
            // It comes back with the new key at once, so the door has to know that one first.
            for _ in 0..<60 where door != .open { try await Task.sleep(for: .milliseconds(50)) }
            try await wire.say(Told(n: hello.n, kind: .hello, id: phone.id, key: phone.key, name: name, madeUp: madeUp))
            _ = try? await wire.hear(Asked.self) // until it hangs up
            return
        }
        guard phones.contains(where: { $0.id == id }) else { return }
        wires[ObjectIdentifier(wire)]?.phone = id
        here.insert(id)
        try await wire.say(Told(n: hello.n, kind: .hello, name: name, madeUp: madeUp))
        while true {
            let asked = try await wire.hear(Asked.self)
            Task {
                // It may have been removed since.
                guard phones.contains(where: { $0.id == id }) else { return wire.close() }
                try? await wire.say(await answer(asked))
            }
        }
    }

    private func answer(_ asked: Asked) async -> Told {
        if asked.words.isEmpty { return Told(n: asked.n, kind: .said) } // are you there?
        guard let limit = Self.limit(asked.words), asked.input.count < 1 << 20 else { return Told(n: asked.n, kind: .failed) }
        return await ask(asked, limit)
    }
    private func ask(_ asked: Asked, _ limit: TimeInterval) async -> Told {
        busy += 1
        defer { busy -= 1 }
        let reply = await helper.ask(asked.words, input: asked.input, timeout: limit)
        if ["seen", "delete", "send", "reply", "forward", "compose", "rule", "forget"].contains(asked.words[0]) { acted(); tell() }
        return switch reply {
        case .said(let data): Told(n: asked.n, kind: .said, data: data)
        case .failed, .away: Told(n: asked.n, kind: .failed)
        case .missing: Told(n: asked.n, kind: .missing)
        }
    }

    /// All that a phone can ask for, and how long it may take. Anything else, like
    /// showing a terminal on this computer, isn't for a phone.
    nonisolated static func limit(_ words: [String]) -> TimeInterval? {
        guard let first = words.first else { return nil }
        let rest = words.dropFirst()
        let number = rest.count == 1 && rest.first!.count < 20 && !rest.first!.isEmpty && rest.first!.allSatisfy { $0.isASCII && $0.isNumber }
        switch first {
        case "list", "github": return rest.isEmpty ? 30 : nil
        case "all": return rest.isEmpty ? 60 : nil
        case "around", "rules", "costs": return rest.isEmpty ? 10 : nil
        case "sort": return rest.isEmpty ? 180 : nil
        case "rule": return rest.isEmpty ? 150 : nil
        case "read", "envelope", "files": return number ? 30 : nil
        case "people": return rest.isEmpty ? 60 : nil
        case "write": return rest.isEmpty ? 150 : nil
        case "compose": return rest.isEmpty ? 60 : nil
        // The helper only takes HEY's own names for a file, so none of these is a path.
        case "file": return rest.count == 1 && !rest.first!.hasPrefix("-") ? 60 : nil
        case "reply", "forward": return rest.count == 1 && !rest.first!.hasPrefix("-") ? 60 : nil
        case "draft", "forget": return number ? 150 : nil
        case "send": return rest.count == 1 ? 60 : nil
        case "seen", "delete": return rest.isEmpty || rest.count > 2000 ? nil : 60
        default: return nil
        }
    }

    // ------------------------------------------------- windows on this Mac

    static let window = "window"

    /// Lets this Mac's own windows in, through a file in a folder that's only the
    /// owner's. No key is needed: whoever can open it could read the mail anyway.
    public func letWindowsIn(at socket: URL) throws {
        let folder = socket.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard chmod(folder.path, 0o700) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        unlink(socket.path) // from a server that was stopped
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .unix(path: socket.path)
        let new = try NWListener(using: how)
        new.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { if let self { self.arrived(connection, window: true) } else { connection.cancel() } }
        }
        new.start(queue: .main)
        windows = new
        way = nil
        minding?.cancel()
        minding = Task { [weak self] in
            var looks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(looks < 10 ? 0.2 : 2))
                looks += 1
                guard let self, !Task.isCancelled else { return }
                let now = Self.id(of: socket)
                if way == nil { way = now.map { (socket, $0) } }
                // The server before this one may have taken it along when it left.
                if now == nil, way != nil || looks > 10 {
                    try? letWindowsIn(at: socket)
                    return
                }
            }
        }
    }
    private static func id(of file: URL) -> UInt64? {
        var about = stat()
        return lstat(file.path, &about) == 0 ? UInt64(about.st_ino) : nil
    }

    /// Takes the file away, unless a newer server has made its own there.
    private func noMoreWindows() {
        minding?.cancel()
        if let way, Self.id(of: way.socket) == way.id { unlink(way.socket.path) }
        way = nil
        windows?.cancel()
    }

    private func serveWindow(_ wire: Wire) async throws {
        try await wire.open(within: 10)
        let hello = try await wire.hear(Asked.self)
        guard hello.hello == Self.window else { return }
        wires[ObjectIdentifier(wire)]?.phone = Self.window
        try await wire.say(Told(n: hello.n, kind: .hello, name: name, madeUp: madeUp, build: build))
        while true {
            let asked = try await wire.hear(Asked.self)
            Task { try? await wire.say(await answerWindow(asked)) }
        }
    }

    /// A window can do what a phone can, and what only concerns this Mac.
    private func answerWindow(_ asked: Asked) async -> Told {
        switch asked.words.first {
        case "devices":
            switch asked.words.dropFirst().first {
            case "add": add()
            case "takeback": takeBack()
            case "remove": if asked.words.count == 3 { remove(asked.words[2]) }
            default: break
            }
            let now = Devices.Now(devices: phones.map { .init(id: $0.id, name: $0.name, here: here.contains($0.id), seen: $0.seen) }, invite: invite?.url, door: door)
            return Told(n: asked.n, kind: .said, data: (try? JSONEncoder().encode(now)) ?? Data())
        case "settings":
            guard let chooser else { return Told(n: asked.n, kind: .failed) }
            let (now, new) = await chooser.now(Array(asked.words.dropFirst()))
            if new { chosen(); changed(); tell() }
            return Told(n: asked.n, kind: .said, data: (try? JSONEncoder().encode(now)) ?? Data())
        case "interruptions":
            guard let interruptions else { return Told(n: asked.n, kind: .failed) }
            let (now, new) = await interruptions.now(Array(asked.words.dropFirst()))
            if new { changed() }
            return Told(n: asked.n, kind: .said, data: (try? JSONEncoder().encode(now)) ?? Data())
        case "go" where asked.words.count == 2 && !asked.words[1].hasPrefix("-"): return await ask(asked, 10)
        case "leave": // for a newer one: launchd starts it again
            Task { try? await Task.sleep(for: .milliseconds(200)); leave() }
            return Told(n: asked.n, kind: .said)
        default: return await answer(asked)
        }
    }
    /// Told when a window asks the server to make room for a newer one.
    @ObservationIgnored public var leave: () -> Void = {}

    /// What the owner chose, for a window to change. A phone can't.
    @ObservationIgnored public var chooser: Chooser?
    /// Who and what may interrupt the owner. That's for a window too.
    @ObservationIgnored public var interruptions: Interruptions?
    /// Told when something was chosen.
    @ObservationIgnored public var chosen: () -> Void = {}

    private func changed() {
        for one in wires.values where one.phone == Self.window { Task { try? await one.wire.say(Told(kind: .devices)) } }
    }

    /// Waits for what is on its way to HEY, so that stopping never cuts it off.
    public func finish(within seconds: TimeInterval = 60) async {
        let end = Date().addingTimeInterval(seconds)
        while busy > 0, Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// There may be news: whoever is here looks again.
    public func tell(mail: Bool = true) {
        for one in wires.values where one.phone != nil { Task { try? await one.wire.say(Told(kind: mail ? .news : .around)) } }
    }

    public func stop() {
        turn += 1
        looking?.cancel()
        expiry?.cancel()
        close(.shut)
        noMoreWindows()
        for one in wires.values { one.wire.close() }
    }
}
#endif
