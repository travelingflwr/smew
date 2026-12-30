import Foundation

/// The Mac that a phone gets its mail from, and the key it's let in with.
public struct Mac: Codable, Equatable, Sendable {
    public var name, host, id: String
    public var port: UInt16
    public var key: Data
    public var madeUp: Bool

    /// Swaps the key in an invite for one of its own.
    public static func pair(_ invite: Invite, as name: String) async throws -> Mac {
        let wire = Wire(host: invite.host, port: invite.port, key: Key(id: invite.id, key: invite.key))
        defer { wire.close() }
        try await wire.open(within: 10)
        let limit = Task { try await Task.sleep(for: .seconds(10)); wire.close() }
        defer { limit.cancel() }
        try await wire.say(Asked(n: 0, hello: invite.id, name: name))
        let told = try await wire.hear(Told.self)
        guard let id = told.id, let key = told.key, key.count == 32 else { throw Wire.Problem.closed }
        return Mac(name: told.name ?? invite.name, host: invite.host, id: id, port: invite.port, key: key, madeUp: told.madeUp ?? false)
    }
}

/// The helper of a phone, and of the window on the Mac: it has the server do everything. When the Mac can't be
/// reached, it knows the last page it saw and says how old that is.
public actor MacHelper: Helper {
    private let dial: @Sendable () -> Wire
    private let hello: String
    /// Where the last page is kept, if it is.
    private let last: URL?
    private let news: @Sendable (Heard) -> Void
    private var wire: Wire?
    private var opening: Task<Wire, any Error>?
    private var waiting: [Int: (wire: Wire, done: CheckedContinuation<Told?, Never>)] = [:]
    private var number = 0
    private var heardAt = Date.distantPast
    private var staying: Task<Void, Never>?

    public init(_ mac: Mac, last: URL? = nil, news: @escaping @Sendable (Heard) -> Void = { _ in }) {
        dial = { Wire(host: mac.host, port: mac.port, key: Key(id: mac.id, key: mac.key)) }
        (hello, self.last, self.news) = (mac.id, last, news)
    }
    /// The server on this same Mac.
    public init(socket: URL, news: @escaping @Sendable (Heard) -> Void = { _ in }) {
        dial = { Wire(socket: socket) }
        (hello, last, self.news) = ("window", nil, news)
    }
    /// Which server is at the other end, once there has been one.
    public private(set) var build: String?

    public func ask(_ words: [String], input: Data, timeout: TimeInterval) async -> Reply {
        // After a sleep a line can look fine and be dead. That's found out before
        // something is asked, since what may have been done is never asked twice.
        if wire != nil, Date().timeIntervalSince(heardAt) > 10, await say(Asked(n: 0), timeout: 3) == nil { hangUp() }
        guard (try? await line()) != nil else { return away(words) }
        // The Mac has its own limit, so its answer comes first.
        guard let told = await say(Asked(n: 0, words: words, input: input), timeout: timeout + 5) else { return away(words) }
        switch told.kind {
        case .said: remember(words, told.data); return .said(told.data)
        case .missing: return .missing
        default: return .failed
        }
    }

    /// While the app is looked at the line stays up, for news.
    public func stay(_ on: Bool) {
        staying?.cancel()
        staying = nil
        if !on { return hangUp() }
        staying = Task {
            while !Task.isCancelled {
                if wire == nil { _ = try? await line() }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // --------------------------------------------------------------- the line

    private func line() async throws -> Wire {
        if let wire { return wire }
        if let opening { return try await opening.value }
        // Several ask at once, so the line is there before any of them goes on.
        let task = Task {
            defer { opening = nil }
            let wire = dial()
            do {
                try await wire.open(within: 6)
                let limit = Task { try await Task.sleep(for: .seconds(6)); wire.close() }
                defer { limit.cancel() }
                try await wire.say(Asked(n: 0, hello: hello))
                let told = try await wire.hear(Told.self)
                guard told.kind == .hello else { throw Wire.Problem.closed }
                (self.wire, heardAt, build) = (wire, Date(), told.build)
                Task { await listen(wire) }
                news(.up)
                return wire
            } catch {
                wire.close()
                throw error
            }
        }
        opening = task
        return try await task.value
    }

    private func listen(_ wire: Wire) async {
        while let told = try? await wire.hear(Told.self) {
            heardAt = Date()
            switch told.kind {
            case .news: news(.mail)
            case .around: news(.around)
            case .devices: news(.devices)
            default: waiting.removeValue(forKey: told.n)?.done.resume(returning: told)
            }
        }
        wire.close()
        if self.wire === wire { hangUp() }
        for (n, one) in waiting where one.wire === wire { waiting[n] = nil; one.done.resume(returning: nil) }
    }

    private func say(_ asked: Asked, timeout: TimeInterval) async -> Told? {
        guard let wire else { return nil }
        number += 1
        var asked = asked
        asked.n = number
        let (n, what) = (number, asked)
        let limit = Task { try await Task.sleep(for: .seconds(timeout)); give(n) }
        defer { limit.cancel() }
        return await withCheckedContinuation { done in
            waiting[n] = (wire, done)
            Task { do { try await wire.say(what) } catch { give(n) } }
        }
    }
    private func give(_ n: Int) { waiting.removeValue(forKey: n)?.done.resume(returning: nil) }

    private func hangUp() {
        guard let old = wire else { return }
        wire = nil
        old.close()
        news(.down)
    }

    // ---------------------------------------------------------- the last page

    private static let kept: Set = [["list"], ["around"], ["github"]]

    private func away(_ words: [String]) -> Reply {
        guard Self.kept.contains(words), let file = last?.appending(path: words[0]), let data = try? Data(contentsOf: file) else { return .away(nil, nil) }
        return .away(data, (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate)
    }
    /// Locked with the phone, and left out of its backups.
    private func remember(_ words: [String], _ data: Data) {
        let words = words == ["sort"] ? ["list"] : words
        guard Self.kept.contains(words), var last else { return }
        try? FileManager.default.createDirectory(at: last, withIntermediateDirectories: true)
        var out = URLResourceValues()
        out.isExcludedFromBackup = true
        try? last.setResourceValues(out)
        #if os(macOS)
        let how: Data.WritingOptions = .atomic
        #else
        let how: Data.WritingOptions = [.atomic, .completeFileProtection]
        #endif
        try? data.write(to: last.appending(path: words[0]), options: how)
    }
    public static func forget(_ last: URL) { try? FileManager.default.removeItem(at: last) }
}
