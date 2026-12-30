#if os(macOS)
import Foundation
import Observation

/// Decides what may reach the owner outside the page, as a notification or a number on
/// the icon. New mail by itself never does. People the owner chose always do. For the
/// rest Claude says when something can't wait, which is only written down for now, for
/// the owner to judge.
@MainActor @Observable public final class Interruptions {
    /// Somebody in the owner's Contacts. Only which card it is gets kept: what is on it is
    /// looked up each time, so a new address counts at once.
    public struct Person: Codable, Equatable, Identifiable, Sendable {
        public var id, name: String
        public init(id: String, name: String) { (self.id, self.name) = (id, name) }
    }
    /// The addresses and numbers on a card.
    public struct Card: Equatable, Sendable {
        public var person: Person
        public var emails, numbers: [String]
        public init(_ person: Person, emails: [String], numbers: [String]) { (self.person, self.emails, self.numbers) = (person, emails, numbers) }
    }
    public enum Access: String, Codable, Sendable { case ask, yes, no }
    /// When Claude would have interrupted, and what the owner thought of it.
    public struct Trial: Codable, Equatable, Identifiable, Sendable {
        public var id, what, who, why: String
        public var at: Date
        public var worth: Bool?
    }
    public struct Notice: Equatable, Sendable { public var id, title, text: String }

    /// The owner's Contacts. Empty until the program that has access sets it.
    public struct Book: Sendable {
        public var access: @Sendable () -> Access
        public var ask: @Sendable () async -> Bool
        public var find: @Sendable (String) -> [Card]
        public var cards: @Sendable ([String]) -> [Card]
        /// Whose address or number it is.
        public var who: @Sendable (String) -> Person?
        public init(access: @escaping @Sendable () -> Access, ask: @escaping @Sendable () async -> Bool,
                    find: @escaping @Sendable (String) -> [Card], cards: @escaping @Sendable ([String]) -> [Card], who: @escaping @Sendable (String) -> Person?) {
            (self.access, self.ask, self.find, self.cards, self.who) = (access, ask, find, cards, who)
        }
        public static let none = Book(access: { .no }, ask: { false }, find: { _ in [] }, cards: { _ in [] }, who: { _ in nil })
        /// For made-up mail.
        static let madeUp = with([Card(Person(id: "duck", name: "Sir Quacksalot"), emails: ["quack@example.com"], numbers: ["+1 505 555 0100"]),
                                  Card(Person(id: "kraken", name: "Kim the Kraken"), emails: ["kim@example.com", "kraken@example.com"], numbers: [])])
        static func with(_ cards: [Card]) -> Book {
            Book(access: { .yes }, ask: { true }, find: { text in cards.filter { $0.person.name.localizedCaseInsensitiveContains(text) } },
                 cards: { ids in cards.filter { ids.contains($0.person.id) } },
                 who: { one in cards.first { ($0.emails + $0.numbers).contains { Handle.same($0, one) } }?.person })
        }
    }

    private struct Kept: Codable {
        var people: [Person] = []
        var trials: [Trial] = []
        /// What was looked at, so that nothing is told twice.
        var met: [String] = []
        var judged: [String] = []
        /// What got through and wasn't looked at yet: the number on the icon.
        var waiting: [String: Int] = [:]
        var started = false
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            people = c.get(.people, or: people)
            trials = c.get(.trials, or: trials)
            met = c.get(.met, or: met)
            judged = c.get(.judged, or: judged)
            waiting = c.get(.waiting, or: waiting)
            started = c.get(.started, or: started)
        }
    }
    private var kept = Kept()
    @ObservationIgnored private let file: URL
    @ObservationIgnored public var book = Book.none
    /// Shows a notification.
    @ObservationIgnored public var tell: (Notice) -> Void = { _ in }
    /// Somebody was added, so notifications will be needed.
    @ObservationIgnored public var prepare: () -> Void = {}

    public init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode(Kept.self, from: data) { kept = old }
    }
    private func keep() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(kept) else { return }
        try? data.write(to: file, options: .atomic)
        chmod(file.path, 0o600)
    }

    public var people: [Person] { kept.people }
    public var trials: [Trial] { kept.trials }
    /// How many things from people who always get through weren't looked at yet.
    public var badge: Int { kept.waiting.count }

    /// For made-up mail: something to judge.
    func pretend() {
        if !kept.trials.isEmpty { return }
        kept.trials = [Trial(id: "1", what: "The sandwich sale ends tonight", who: "Tent Emporium", why: "It says it's urgent, in capital letters", at: Date(timeIntervalSinceNow: -90000)),
                       Trial(id: "2", what: "The rocket leaves in an hour", who: "Captain Marzipan", why: "The captain is waiting, and the door closes at noon", at: Date(timeIntervalSinceNow: -600))]
    }

    // ---------------------------------------------------------------- mail

    private struct Mail: Decodable {
        struct Verdict: Decodable {
            var what, interrupt: String?
        }
        var id, topic: Int
        var who, email, title, at: String?
        var unseen: Bool?
        var verdict: Verdict?
        var mark: String { "\(id)@\(at ?? "")" }
    }
    private struct List: Decodable { var items: [Mail] }

    /// The list as it is now. What was there when this began isn't news.
    func look(_ data: Data) {
        guard let list = (try? JSONDecoder().decode(List.self, from: data))?.items else { return }
        let before = kept.met, waited = kept.waiting, tried = kept.trials.count, judged = kept.judged.count
        let first = !kept.started
        kept.started = true
        let met = Set(kept.met)
        let new = list.filter { !met.contains($0.mark) }
        if !new.isEmpty {
            kept.met = (kept.met + new.map(\.mark)).suffix(2000)
            let arrived = first ? [] : new.filter { $0.unseen == true && !($0.email ?? "").isEmpty }
            if !arrived.isEmpty, !kept.people.isEmpty {
                let cards = book.cards(kept.people.map(\.id))
                for mail in arrived {
                    guard let card = cards.first(where: { ($0.emails + $0.numbers).contains { Handle.same($0, mail.email!) } }) else { continue }
                    kept.waiting[mail.mark] = mail.topic
                    let name = kept.people.first { $0.id == card.person.id }?.name ?? card.person.name
                    tell(Notice(id: mail.mark, title: "\(name) wrote", text: mail.title ?? ""))
                }
            }
        }
        // It was seen, answered or let go of, here or in HEY.
        let unseen = Set(list.filter { $0.unseen == true }.map(\.mark))
        kept.waiting = kept.waiting.filter { unseen.contains($0.key) }
        let done = Set(kept.judged)
        for mail in list where mail.verdict != nil && !done.contains(mail.mark) {
            kept.judged.append(mail.mark)
            guard !first, let why = mail.verdict?.interrupt, !why.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            kept.trials.append(Trial(id: mail.mark, what: mail.verdict?.what ?? mail.title ?? "", who: mail.who ?? "", why: why, at: Date()))
        }
        kept.judged = kept.judged.suffix(2000)
        kept.trials = kept.trials.suffix(100)
        if first || kept.met != before || kept.waiting != waited || kept.trials.count != tried || kept.judged.count != judged { keep() }
    }
    /// A mail was opened, on any device.
    func opened(topic: Int) {
        if !kept.waiting.values.contains(topic) { return }
        kept.waiting = kept.waiting.filter { $0.value != topic }
        keep()
    }

    // ------------------------------------------------------------ choosing

    public struct Now: Codable, Sendable {
        public struct Row: Codable, Identifiable, Sendable { public var id, name: String; public var emails, numbers: Int }
        public var access: Access
        public var people: [Row]
        public var found: [Row]
        public var trials: [Trial]
    }
    /// For the settings window: `find TEXT`, `add ID`, `remove ID`, `worth ID yes`.
    func now(_ words: [String]) async -> (Now, changed: Bool) {
        var found: [Card] = [], changed = false
        switch (words.first, words.count) {
        case ("find", 2) where !words[1].trimmingCharacters(in: .whitespaces).isEmpty:
            if book.access() == .ask { _ = await book.ask() }
            if book.access() == .yes { found = Array(book.find(words[1]).prefix(6)) }
        case ("add", 2):
            if let card = book.cards([words[1]]).first, !kept.people.contains(where: { $0.id == card.person.id }) {
                kept.people.append(card.person)
                changed = true
                prepare()
            }
        case ("remove", 2):
            kept.people.removeAll { $0.id == words[1] }
            changed = true
        case ("worth", 3):
            if let i = kept.trials.firstIndex(where: { $0.id == words[1] }) { kept.trials[i].worth = words[2] == "yes"; changed = true }
        default: break
        }
        if changed { keep() }
        func row(_ card: Card) -> Now.Row { .init(id: card.person.id, name: card.person.name, emails: card.emails.count, numbers: card.numbers.count) }
        let cards = kept.people.isEmpty || book.access() != .yes ? [] : book.cards(kept.people.map(\.id))
        let people = kept.people.map { one in cards.first { $0.person.id == one.id }.map(row) ?? .init(id: one.id, name: one.name, emails: 0, numbers: 0) }
        return (Now(access: book.access(), people: people, found: found.map(row), trials: kept.trials.reversed()), changed)
    }
}

/// The same, as a window sees it.
@MainActor @Observable public final class Interrupting {
    public private(set) var now: Interruptions.Now?
    @ObservationIgnored private let server: any Helper
    @ObservationIgnored private var number = 0
    public init(_ server: any Helper) { self.server = server }

    public func look() { ask([]) }
    public func find(_ text: String) { ask(["find", text]) }
    public func add(_ id: String) { ask(["add", id]) }
    public func remove(_ id: String) { ask(["remove", id]) }
    public func judge(_ id: String, worth: Bool) { ask(["worth", id, worth ? "yes" : "no"]) }

    private func ask(_ what: [String]) {
        number += 1
        let mine = number
        Task {
            // The first time macOS asks the owner, which takes as long as it takes.
            guard case .said(let data) = await server.ask(["interruptions"] + what, input: Data(), timeout: 120), mine == number,
                  let new = try? JSONDecoder().decode(Interruptions.Now.self, from: data) else { return }
            now = new
        }
    }
}
#endif
