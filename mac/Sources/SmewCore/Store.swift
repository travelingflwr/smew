import Foundation
import Observation

public enum Place: Sendable { case list, all }
public enum Verb: String, Sendable { case seen, delete, send }

public enum Trouble: Sendable {
    case helper // it can't be started
    case hey // no mail from HEY
    case away // the Mac can't be reached
    case claude // it couldn't sort
    case undone // what was decided wasn't done
    case news // some of it got new mail, so it was left alone
    case unsent // HEY didn't say that an answer was sent
    case rules // a rule wasn't kept
}

/// An answer being written. Only `sendDraft` sends one, with the text it's given.
public struct Draft: Equatable, Sendable {
    public enum Step: Sendable { case ask, writing, ready, trouble }
    public var id: String
    public var step: Step
    public var words: String
    public var text = ""
    public var subject = ""
    public var from = ""
    public var to: [String] = []
    public var cc: [String] = []
    var mark: String
}

/// What was decided and can still be undone.
public struct Held: Equatable, Sendable {
    public var verb: Verb
    public var marks: [String]
    public var until: Date
    public var draft: Draft?
}

/// The mail behind a row.
public struct Letter: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        public var who, email: String
        public var at: Date?
        public var text: AttributedString
    }
    public struct Mail: Equatable, Sendable {
        public var title: String
        public var parts: [Part] = []
        public var here = false
        public var failed = false
    }
    public var row: Row
    public var mails: [Mail]
}

public struct Costs: Equatable, Sendable { public var usd: Double; public var threads: Int }

/// Things and the state they're in, with the mail behind them. The helper talks to
/// HEY and to Claude; this decides what is shown and when what was decided is sent.
/// Everything here is data, and it doesn't know who draws it.
@MainActor @Observable
public final class Store {
    public private(set) var rows: [Row] = []
    public private(set) var counts: [State: Int] = [:]
    public private(set) var watching: [String] = []
    public private(set) var idle: [String] = []
    public private(set) var loaded = false
    public private(set) var sorting = false
    public private(set) var checked: Date?
    /// Whether HEY tells of news at once.
    public internal(set) var following = false
    public private(set) var trouble: Trouble?
    public private(set) var held: Held?
    public private(set) var letter: Letter?
    public private(set) var draft: Draft?
    public private(set) var rules: [String] = []
    public private(set) var costs: Costs?
    public var place = Place.list { didSet { if place != oldValue { rebuild(); refresh() } } }

    /// How long there is to undo something.
    @ObservationIgnored public var holdTime: TimeInterval = 8
    /// Opens a page on the web, for a thing that is there. Only https gets here.
    @ObservationIgnored public var openPage: (URL) -> Void = { _ in }

    @ObservationIgnored private let helper: any Helper
    @ObservationIgnored private var known = Page.Known()
    @ObservationIgnored private var around: [Other] = []
    @ObservationIgnored private var github: [Other] = []
    @ObservationIgnored private var everything: [Item] = []
    @ObservationIgnored private var left = 0
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var githubAsked: Date?
    @ObservationIgnored private var letterNumber = 0
    @ObservationIgnored private var draftNumber = 0
    @ObservationIgnored private var holding: Task<Void, Never>?
    @ObservationIgnored private var fading: Task<Void, Never>?
    @ObservationIgnored private var refreshSoon: Task<Void, Never>?
    @ObservationIgnored private var aroundSoon: Task<Void, Never>?
    @ObservationIgnored private var retrySort: Task<Void, Never>?
    @ObservationIgnored private var sending: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var sendNumber = 0

    public init(helper: any Helper) { self.helper = helper }

    public func row(_ id: String) -> Row? { rows.first { $0.id == id } }

    // ------------------------------------------------------------- asking

    private struct Answer<T> {
        var value: T?
        var missing = false
        var away = false
        var from = Date()
        var trouble: Trouble { away ? .away : missing ? .helper : .hey }
    }

    private func ask<T: Decodable>(_ type: T.Type, _ words: [String], _ input: Data = Data(), timeout: TimeInterval) async -> Answer<T> {
        switch await helper.ask(words, input: input, timeout: timeout) {
        case .said(let data): Answer(value: try? JSONDecoder().decode(T.self, from: data))
        case .failed: Answer()
        case .missing: Answer(missing: true)
        case .away(let data, let at): Answer(value: data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }, away: true, from: at ?? Date())
        }
    }

    private func later(_ seconds: TimeInterval, _ then: @escaping @MainActor (Store) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, let self { then(self) }
        }
    }

    public func refresh() {
        if refreshing {
            again = true
            return
        }
        refreshing = true
        lookAround()
        if place == .all {
            Task {
                let answer = await ask(Listing.self, ["all"], timeout: 60)
                if let value = answer.value { everything = value.items } else { trouble = answer.trouble }
                rebuild()
            }
        }
        Task {
            let answer = await ask(Listing.self, ["list"], timeout: 30)
            refreshing = false
            if let value = answer.value {
                take(value, from: answer.from)
                // What was said about a decision stays until the next one.
                if answer.away { trouble = trouble ?? .away } else if [.hey, .helper, .away].contains(trouble) { trouble = nil }
            } else {
                trouble = answer.trouble
            }
            if again {
                again = false
                refresh()
            } else if answer.value != nil, !answer.away, retrySort == nil {
                sortNew()
            }
        }
    }

    /// What a phone hears from the Mac.
    public func heard(_ what: Heard) {
        following = what != .down
        switch what {
        case .up, .mail: soon()
        case .around: soonAround()
        case .down: break
        }
    }

    /// News comes in bursts: a thread that arrives is added, then updated.
    public func soon() {
        refreshSoon?.cancel()
        refreshSoon = later(1) { $0.refresh() }
    }
    /// Agents write down every step they take, so this doesn't wait for a pause.
    func soonAround() {
        if aroundSoon == nil { aroundSoon = later(2) { $0.aroundSoon = nil; $0.lookAround() } }
    }

    /// What isn't mail: agents and what other programs left, at once, and GitHub now
    /// and then. Without an answer, what was known stays.
    private func lookAround() {
        Task {
            guard let things = await ask(Things.self, ["around"], timeout: 10).value else { return }
            around = things.things
            rebuild()
        }
        if let githubAsked, Date().timeIntervalSince(githubAsked) < 300 { return }
        githubAsked = Date()
        Task {
            let answer = await ask(Things.self, ["github"], timeout: 30)
            if answer.value == nil || answer.away { githubAsked = nil } // so it's asked again next time
            guard let things = answer.value else { return }
            github = things.things
            rebuild()
        }
    }

    private func take(_ listing: Listing, from: Date = Date()) {
        known.items = listing.items
        left = listing.left ?? 0
        loaded = true
        checked = from
        rebuild()
    }

    /// Claude reads what's new, a few threads at a time, so the list fills in.
    private func sortNew() {
        if sorting || left == 0 { return }
        sorting = true
        let before = left
        Task {
            let answer = await ask(Listing.self, ["sort"], timeout: 180)
            sorting = false
            if let value = answer.value { take(value) }
            if answer.value == nil || left >= before {
                trouble = answer.away ? .away : .claude
                retrySort = later(600) { $0.retrySort = nil; $0.sortNew() }
                return
            }
            if trouble == .claude { trouble = nil }
            sortNew()
        }
    }

    private func rebuild() {
        known.others = around + github
        known.now = Date()
        let page = Page(known)
        let shown = place == .all ? Page.all(everything) : page.rows
        if rows != shown { rows = shown }
        if counts != page.counts { counts = page.counts }
        if watching != page.watching { watching = page.watching }
        if idle != page.idle { idle = page.idle }
        // A finished thing folds away by itself, once the first of them is due.
        fading?.cancel()
        fading = page.next.map { next in later(min(next + 1, Page.fade)) { $0.rebuild() } }
    }

    /// How much text fits in the window, for the list to keep to.
    public func setPage(lines: Int, columns: Int, chips: Double = 1.8, wraps: Bool = false) {
        if lines == known.lines && columns == known.columns && chips == known.chips && wraps == known.wraps { return }
        known.chips = chips
        known.wraps = wraps
        known.lines = lines
        known.columns = columns
        rebuild()
    }

    public func toggle(_ fold: String) {
        if known.open.remove(fold) == nil { known.open.insert(fold) }
        rebuild()
    }

    // ------------------------------------------------------------ deciding

    /// "seen" or "delete", for a row or everything under a heading. It leaves the
    /// list now, and is sent after a while unless it's undone.
    public func decide(_ verb: Verb, _ id: String) {
        guard verb != .send, let row = row(id), row.canClear else { return }
        hold(verb, verb == .delete ? row.canDelete ? row.mail : [] : row.marks)
        if held != nil, letter?.row.id == id { closeLetter() }
    }

    /// Everything that's done or quiet, at once: seen, never deleted.
    public func letGo() { hold(.seen, idle) }

    private func hold(_ verb: Verb, _ marks: [String], draft: Draft? = nil) {
        if marks.isEmpty { return }
        send() // one thing can be undone at a time
        known.gone.formUnion(marks)
        held = Held(verb: verb, marks: marks, until: Date() + holdTime, draft: draft)
        holding = later(holdTime) { $0.send() }
        trouble = nil
        rebuild()
    }

    public func undo() {
        guard let held else { return }
        holding?.cancel()
        self.held = nil
        known.gone.subtract(held.marks)
        rebuild()
        if let draft = held.draft { bringBack(draft) }
    }

    /// An answer that wasn't sent, back beside its mail as it was written.
    private func bringBack(_ draft: Draft) {
        open(draft.id)
        if letter?.row.id == draft.id { self.draft = draft }
    }

    private func send() {
        holding?.cancel()
        guard let held else { return }
        self.held = nil
        var input = Data()
        if let draft = held.draft {
            struct Sent: Encodable { var text: String; var to, cc: [String] }
            guard let data = try? JSONEncoder().encode(Sent(text: draft.text, to: draft.to, cc: draft.cc)) else { return }
            input = data
        }
        sendNumber += 1
        let number = sendNumber
        sending[number] = Task {
            let answer = await ask(Acted.self, [held.verb.rawValue] + held.marks, input, timeout: 60)
            sending[number] = nil
            let back = answer.value?.kept ?? held.marks
            known.gone.subtract(back)
            if !back.isEmpty { trouble = answer.value != nil ? .news : held.draft != nil ? .unsent : .undone }
            rebuild()
            if !back.isEmpty, let draft = held.draft, self.draft == nil { bringBack(draft) }
            soon()
        }
    }

    /// Sends what is still held, and waits for what is on its way. For quitting.
    public func finish() async {
        send()
        for task in sending.values { await task.value }
    }

    // ------------------------------------------------------------- reading

    public func open(_ id: String) {
        guard let row = row(id) else { return }
        if let url = URL(string: row.url), url.scheme == "https" {
            openPage(url)
        } else if !row.block.isEmpty {
            Task { _ = await helper.ask(["go", row.block], input: Data(), timeout: 10) }
        }
        if row.topics.isEmpty { return }
        dropDraft()
        letterNumber += 1
        let number = letterNumber
        let titles = Dictionary((known.items + everything).map { ($0.topic, $0.title) }) { first, _ in first }
        letter = Letter(row: row, mails: row.topics.map { Letter.Mail(title: titles[$0] ?? "") })
        for (i, topic) in row.topics.enumerated() {
            Task {
                let thread = await ask(ThreadText.self, ["read", String(topic)], timeout: 30).value
                if number != letterNumber { return } // another one was opened meanwhile
                letter?.mails[i].here = true
                letter?.mails[i].failed = thread == nil
                letter?.mails[i].parts = (thread?.parts ?? []).map {
                    Letter.Part(who: $0.who, email: $0.email, at: date($0.at), text: linked($0.text))
                }
            }
        }
    }

    public func closeLetter() {
        letterNumber += 1
        letter = nil
        dropDraft()
    }

    // ----------------------------------------------------------- answering

    /// Has Claude write an answer from a few words, beside the mail it answers.
    /// Without words it only asks for them. Nothing is sent before sendDraft().
    public func answer(_ id: String, _ said: String = "") {
        if letter?.row.id != id { open(id) }
        guard let row = letter?.row, row.id == id, !row.answerTo.isEmpty else { return }
        let words = said.trimmingCharacters(in: .whitespacesAndNewlines)
        draftNumber += 1
        let number = draftNumber
        draft = Draft(id: id, step: words.isEmpty ? .ask : .writing, words: words, mark: row.answerMark)
        if words.isEmpty { return }
        Task {
            let written = await ask(Written.self, ["draft", row.answerTo], Data(words.utf8), timeout: 150).value
            if number != draftNumber { return } // it was dropped, or asked for again
            guard var draft else { return }
            draft.step = written == nil ? .trouble : .ready
            if let written {
                (draft.text, draft.subject, draft.from) = (written.text, written.subject, written.from)
                (draft.to, draft.cc) = (written.to, written.cc)
            }
            self.draft = draft
        }
    }

    public func dropDraft() {
        draftNumber += 1
        if draft != nil { draft = nil }
    }

    /// Sends the draft with this text. It waits like any other decision, so there's
    /// time to take it back.
    public func sendDraft(_ text: String) {
        guard var draft, draft.step == .ready, !draft.to.isEmpty,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft.text = text
        hold(.send, [draft.mark], draft: draft)
        closeLetter()
    }

    // ------------------------------------------------------------ teaching

    public func fetchRules() { Task { takeRules(await ask(Rules.self, ["rules"], timeout: 10).value) } }

    /// A rule in the owner's words, after which all mail is sorted again.
    public func teach(_ rule: String, about: String = "") {
        func simple(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        var said = simple(rule)
        if said.isEmpty { return }
        // The sender's name is theirs to choose, so it's kept short and in quotes.
        let name = simple(about).prefix(40).replacingOccurrences(of: "\"", with: "")
        if !name.isEmpty { said += " (said about mail from \"\(name)\")" }
        change(["rule"], Data(said.utf8))
    }

    public func forget(_ rule: Int) { change(["forget", String(rule)]) }

    private func change(_ words: [String], _ input: Data = Data()) {
        Task {
            let answer = await ask(Rules.self, words, input, timeout: 150).value
            takeRules(answer)
            if answer != nil { refresh() }
        }
    }

    private func takeRules(_ answer: Rules?) {
        if let answer { rules = answer.rules } else { trouble = .rules }
    }

    public func fetchCosts() {
        Task {
            guard let runs = await ask(Runs.self, ["costs"], timeout: 10).value?.runs else { return }
            costs = Costs(usd: runs.reduce(0) { $0 + $1.usd }, threads: runs.reduce(0) { $0 + $1.threads })
        }
    }
}

/// Mail is somebody else's text, so none of it is markup: only web addresses
/// become links, and they say which site they go to.
func linked(_ text: String) -> AttributedString {
    var out = AttributedString()
    var rest = Substring(text)
    while let found = rest.firstMatch(of: /https?:\/\/[^\s<>"]+/) {
        var link = found.output
        while let last = link.last, ".,;:!?)]}'".contains(last) { link.removeLast() }
        out += AttributedString(rest[..<found.range.lowerBound])
        if let url = URL(string: String(link)), let host = url.host(), !host.isEmpty {
            var shown = host + (url.path() == "/" ? "" : url.path())
            if shown.count > 48 { shown = shown.prefix(47) + "…" }
            var piece = AttributedString(shown)
            piece.link = url
            out += piece
        } else {
            out += AttributedString(link)
        }
        rest = rest[link.endIndex...]
    }
    return out + AttributedString(rest)
}
