#if os(macOS)
import Foundation

/// A conversation in Messages, with its newest messages, oldest first.
public struct Chat: Equatable, Sendable {
    public struct Message: Equatable, Sendable {
        /// The address or number it's from, or nil for the owner.
        public var from: String?
        public var at: Date
        public var text: String
        public var read: Bool
        public init(from: String?, at: Date, text: String, read: Bool = true) { (self.from, self.at, self.text, self.read) = (from, at, text, read) }
    }
    public var id: Int
    public var guid: String
    /// What a group is called, if it is.
    public var name: String
    public var people: [String]
    public var messages: [Message]
    /// Messages itself doesn't know who this is.
    public var stranger = false
    public init(id: Int, guid: String, name: String = "", people: [String], messages: [Message], stranger: Bool = false) {
        (self.id, self.guid, self.name, self.people, self.messages, self.stranger) = (id, guid, name, people, messages, stranger)
    }
}

/// Where conversations come from and how a message is sent.
public struct TextLine: Sendable {
    /// Those with something since then, or nil when Messages can't be read.
    public var chats: @Sendable (Date) -> [Chat]?
    public var send: @Sendable (_ text: String, _ chat: Chat) async -> Bool
    public init(chats: @escaping @Sendable (Date) -> [Chat]?, send: @escaping @Sendable (String, Chat) async -> Bool) { (self.chats, self.send) = (chats, send) }
}

/// Text messages, told as if they were threads of mail, so that every Smew can show and
/// answer them. Off until the owner turns it on, and then only what is new is read by
/// Claude: never what was there before, codes, strangers, or whoever is kept from it.
public actor Texts {
    /// Far above any number that HEY gives, and small enough for every program.
    static let base = 9_000_000_000_000
    static func isText(_ word: String) -> Bool { (Int(word.prefix { $0 != "@" }) ?? 0) > base }

    private struct Kept: Codable {
        var on = false
        var since = Date.distantFuture
        var strangers = false
        var kept: [Interruptions.Person] = []
        /// Their addresses and numbers, for when Contacts can't be asked.
        var ways: [String: [String]] = [:]
        var cleared: [String] = []
        var verdicts: [String: Said] = [:]
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            on = c.get(.on, or: on)
            since = c.get(.since, or: since)
            strangers = c.get(.strangers, or: strangers)
            kept = c.get(.kept, or: kept)
            ways = c.get(.ways, or: ways)
            cleared = c.get(.cleared, or: cleared)
            verdicts = c.get(.verdicts, or: verdicts)
        }
    }
    /// A verdict, as the helper says it and as a list has it.
    struct Said: Codable, Equatable {
        var topic: Int
        var status, what: String
        var detail = "", when = "", thing = "", kind = "", why = "", waiting = "", interrupt = ""
        var sure = true
        var answers: [String] = []
    }
    struct Item: Codable {
        var id, topic: Int
        var who, email, title, at: String
        var unseen: Bool
        var verdict: Said
        var source = "text"
    }

    private var kept = Kept()
    private let file: URL
    private let helper: any Helper
    private var line: TextLine?
    private var book = Interruptions.Book.none
    private var names: [String: (person: Interruptions.Person?, at: Date)] = [:]
    /// How long a conversation has to rest before Claude reads it, so that chatting isn't
    /// paid for by the message.
    private let rest: TimeInterval
    /// From when on Claude may read, if it isn't when this is turned on: for made-up texts.
    private let from: Date?

    init(file: URL, helper: any Helper, rest: TimeInterval = 45, line: TextLine? = nil, book: Interruptions.Book = .none, from: Date? = nil) {
        (self.line, self.book, self.from) = (line, book, from)
        (self.file, self.helper, self.rest) = (file, helper, rest)
        if let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode(Kept.self, from: data) { kept = old }
    }
    public func use(_ line: TextLine, _ book: Interruptions.Book) { (self.line, self.book) = (line, book) }
    private func keep() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(kept) else { return }
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        try? data.write(to: file, options: .atomic)
        chmod(file.path, 0o600)
    }
    var on: Bool { kept.on }

    // ------------------------------------------------------------- the list

    private static let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static func mark(_ chat: Chat) -> String { "\(base + chat.id)@\(chat.messages.last.map { $0.at.formatted(style) } ?? "")" }

    private func person(_ handle: String) -> Interruptions.Person? {
        if let known = names[handle], Date().timeIntervalSince(known.at) < 600 { return known.person }
        let person = book.access() == .yes ? book.who(handle) : nil
        names[handle] = (person, Date())
        return person
    }
    private func name(_ handle: String) -> String { person(handle)?.name ?? handle }
    private func title(_ chat: Chat) -> String {
        chat.name.isEmpty ? chat.people.prefix(3).map(name).joined(separator: ", ") + (chat.people.count > 3 ? " and more" : "") : chat.name
    }
    private func chats() -> [Chat] {
        guard kept.on, let line else { return [] }
        return (line.chats(kept.since) ?? []).filter { !$0.messages.isEmpty && !kept.cleared.contains(Self.mark($0)) }
    }
    private func isStranger(_ chat: Chat) -> Bool { chat.people.count == 1 && person(chat.people[0]) == nil || chat.stranger && !chat.people.contains { person($0) != nil } }
    private func isPrivate(_ chat: Chat) -> Bool {
        if kept.kept.isEmpty { return false }
        // Their name may be on more than one card, so any of their addresses will do.
        let theirs = book.cards(kept.kept.map(\.id)).flatMap { $0.emails + $0.numbers } + kept.ways.values.joined()
        return chat.people.contains { one in theirs.contains { Handle.same($0, one) } }
    }
    /// A code to sign in with. It's nobody's business, and no use in a minute.
    static func isCode(_ text: String) -> Bool {
        let low = text.lowercased()
        guard ["code", "passcode", "verification", "otp", "one-time", "2fa", "pin"].contains(where: { word in
            low.range(of: "\\b\(NSRegularExpression.escapedPattern(for: word))\\b", options: .regularExpression) != nil
        }) else { return false }
        return low.range(of: "(?<![\\d$])(\\d{4,8}|\\d{3}[- ]\\d{3}|[a-z]-\\d{4,8})(?!\\d)", options: .regularExpression) != nil
    }
    /// Only what Claude may see of it: what came since this was turned on, without codes.
    private func forClaude(_ chat: Chat) -> [Chat.Message] { chat.messages.filter { $0.at > kept.since && !Self.isCode($0.text) } }
    private func wantsClaude(_ chat: Chat) -> Bool {
        guard let last = chat.messages.last, last.from != nil, !Self.isCode(last.text), !isPrivate(chat), kept.strangers || !isStranger(chat) else { return false }
        return !forClaude(chat).isEmpty
    }

    private static func short(_ text: String, _ most: Int) -> String {
        let one = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return one.count > most ? one.prefix(most - 1) + "…" : one
    }
    /// What can be said of it without Claude: who wrote, and the words themselves.
    private func plain(_ chat: Chat) -> Said {
        let id = Self.base + chat.id
        guard let last = chat.messages.last, let from = last.from else {
            return Said(topic: id, status: "quiet", what: title(chat), detail: "", kind: "chat", why: "You wrote last")
        }
        if Self.isCode(last.text) { return Said(topic: id, status: "quiet", what: "A code from \(name(from))", kind: "chat", why: "It's a code to sign in with") }
        let quiet = !kept.strangers && isStranger(chat)
        let own = isPrivate(chat)
        return Said(topic: id, status: quiet ? "quiet" : "needs", what: "\(name(from)) wrote", detail: "“\(Self.short(last.text, 140))”", kind: quiet ? "chat" : "said",
                    why: quiet ? "It's from somebody who isn't in your Contacts" : own ? "You keep these from Claude, so it's here as it came" : "Claude hasn't read it yet")
    }

    func items() -> [Item] {
        chats().map { chat in
            let mark = Self.mark(chat), last = chat.messages.last!
            var verdict = wantsClaude(chat) ? kept.verdicts[mark] ?? plain(chat) : plain(chat)
            // A conversation is one row, whatever else is about the same thing.
            verdict.thing = ""
            if verdict.status == "quiet", verdict.sure { verdict.kind = "chat" }
            return Item(id: Self.base + chat.id, topic: Self.base + chat.id, who: title(chat), email: chat.messages.last { $0.from != nil }?.from ?? "",
                        title: Self.isCode(last.text) ? "A code" : Self.short(last.text, 80), at: String(mark.drop { $0 != "@" }.dropFirst()),
                        unseen: last.from != nil && !last.read, verdict: verdict)
        }
    }

    /// Those that Claude should read now.
    private func ready() -> [Chat] {
        chats().filter { wantsClaude($0) && kept.verdicts[Self.mark($0)] == nil && Date().timeIntervalSince($0.messages.last!.at) >= rest }
    }
    func left() -> Int { ready().count }
    /// When a conversation that's going on now will have rested.
    func next() -> TimeInterval? {
        chats().filter { wantsClaude($0) && kept.verdicts[Self.mark($0)] == nil }
            .map { rest - Date().timeIntervalSince($0.messages.last!.at) }.filter { $0 > 0 }.min()
    }

    private struct Talks: Encodable {
        struct Ask: Encodable { var topic: Int; var title: String; var cut: Bool; var parts: [Part] }
        struct Part: Encodable { var who, email, at, text: String }
        var threads: [Ask]
        var words = ""
    }
    private func ask(_ chat: Chat) -> Talks.Ask {
        // Names are enough: Claude has no use for anybody's number.
        .init(topic: Self.base + chat.id, title: chat.name, cut: true, parts: forClaude(chat).map {
            .init(who: $0.from.map { person($0)?.name ?? "somebody" } ?? "the owner", email: "", at: $0.at.formatted(.iso8601), text: $0.text)
        })
    }

    /// Has Claude read a few. False when it couldn't.
    func sort(_ model: any Helper) async -> Bool {
        let some = Array(ready().prefix(5))
        if some.isEmpty { return true }
        struct Verdicts: Decodable { var verdicts: [Said] }
        guard let input = try? JSONEncoder().encode(Talks(threads: some.map(ask))),
              case .said(let data) = await model.ask(["sort-texts"], input: input, timeout: 150),
              let said = (try? JSONDecoder().decode(Verdicts.self, from: data))?.verdicts else { return false }
        for chat in some {
            // Under the message it was about: something newer is read again.
            // One it said nothing about stays as it came, and isn't asked about for ever.
            kept.verdicts[Self.mark(chat)] = said.first { $0.topic == Self.base + chat.id } ?? plain(chat)
        }
        let here = Set(chats().map(Self.mark) + some.map(Self.mark))
        kept.verdicts = kept.verdicts.filter { here.contains($0.key) }
        keep()
        return true
    }

    // ------------------------------------------------------------ one of them

    private func chat(_ word: String) -> Chat? {
        guard kept.on, let id = Int(word.prefix { $0 != "@" }), let line else { return nil }
        return line.chats(kept.since)?.first { $0.id == id - Self.base }
    }

    /// The same commands that mail has.
    func ask(_ words: [String], input: Data, writer: any Helper) async -> Reply {
        guard words.count >= 2 else { return .failed }
        func said(_ what: some Encodable) -> Reply { (try? JSONEncoder().encode(what)).map(Reply.said) ?? .failed }
        struct Parts: Encodable { var parts: [Talks.Part] }
        struct Done: Encodable { var done: [Int] = []; var kept: [String] = [] }
        struct Draft: Codable { var text = "", subject = "", from = ""; var to: [String] = [], cc: [String] = [] }
        struct New: Decodable { var text: String }
        switch words[0] {
        case "seen", "delete":
            // Only off this page: Messages keeps it, and nothing can mark it as read there.
            kept.cleared = (kept.cleared + words.dropFirst()).suffix(2000)
            keep()
            return said(Done())
        case "files": return .said(Data(#"{"files":[]}"#.utf8))
        case "read":
            guard let chat = chat(words[1]) else { return .failed }
            return said(Parts(parts: chat.messages.map { .init(who: $0.from.map(name) ?? "You", email: $0.from ?? "", at: $0.at.formatted(Self.style), text: $0.text) }))
        case "envelope":
            guard let chat = chat(words[1]) else { return .failed }
            return said(Draft(to: to(chat)))
        case "draft":
            guard let chat = chat(words[1]) else { return .failed }
            let own = String(decoding: input, as: UTF8.self)
            // Whoever is kept from Claude is so for answers too: then the words go as they are.
            if !wantsClaude(chat) { return said(Draft(text: own, to: to(chat))) }
            guard let input = try? JSONEncoder().encode(Talks(threads: [ask(chat)], words: own)),
                  case .said(let data) = await writer.ask(["draft-text"], input: input, timeout: 150),
                  let new = try? JSONDecoder().decode(New.self, from: data), !new.text.isEmpty else { return .failed }
            return said(Draft(text: new.text, to: to(chat)))
        case "send", "reply":
            guard let chat = chat(words[1]), let draft = try? JSONDecoder().decode(Draft.self, from: input), let line else { return .failed }
            let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // To those who were shown and nobody else, and not if something came meanwhile.
            guard Self.mark(chat) == words[1] else { return said(Done(kept: [words[1]])) }
            guard !text.isEmpty, draft.cc.isEmpty, draft.to == to(chat) else { return .failed }
            if let only = ProcessInfo.processInfo.environment["SMEW_ONLY_TO"], !chat.people.allSatisfy({ Handle.same($0, only) }) { return .failed }
            return await line.send(text, chat) ? said(Done(done: [Self.base + chat.id])) : .failed
        default: return .failed // a text isn't forwarded
        }
    }
    private func to(_ chat: Chat) -> [String] { chat.people.map { one in person(one).map { "\($0.name.filter { !",;<>\"".contains($0) }) <\(one)>" } ?? one } }

    // -------------------------------------------------------------- choosing

    public struct Now: Codable, Sendable {
        public var on: Bool
        /// Whether macOS lets Messages be read.
        public var access: Bool
        public var strangers: Bool
        public var kept: [Interruptions.Person]
    }
    func now() -> Now { Now(on: kept.on, access: line?.chats(Date()) != nil, strangers: kept.strangers, kept: kept.kept) }

    func set(_ what: String, _ to: String) -> Bool {
        switch what {
        case "texts":
            if to == "on", !kept.on { kept.since = from ?? Date() } // what was there before stays out of it
            kept.on = to == "on"
            if !kept.on { kept.verdicts = [:] }
        case "strangers": kept.strangers = to == "on"
        case "private":
            guard let card = book.cards([to]).first, !kept.kept.contains(where: { $0.id == card.person.id }) else { return false }
            kept.kept.append(card.person)
            kept.ways[card.person.id] = card.emails + card.numbers
            kept.verdicts = [:]
        case "public":
            kept.kept.removeAll { $0.id == to }
            kept.ways[to] = nil
        default: return false
        }
        keep()
        return true
    }
}

/// An email address or a phone number, however it's written.
public enum Handle {
    public static func same(_ a: String, _ b: String) -> Bool {
        if a.contains("@") || b.contains("@") { return a.lowercased() == b.lowercased() }
        let (x, y) = (a.filter(\.isNumber), b.filter(\.isNumber))
        if x.isEmpty || y.isEmpty { return false }
        // A country's code may be there or not. Short numbers have none.
        return x == y || min(x.count, y.count) >= 10 && x.suffix(10) == y.suffix(10)
    }
}
#endif
