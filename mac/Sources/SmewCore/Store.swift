import Foundation
import Observation

public enum Place: Sendable { case list, all }
public enum Verb: String, Sendable { case seen, delete, send }

public enum Trouble: Sendable {
    case helper // it can't be started
    case hey // no mail from HEY
    case away // the Mac can't be reached
    case claude // it couldn't sort
    case limit // it has cost enough for today
    case undone // what was decided wasn't done
    case news // some of it got new mail, so it was left alone
    case unsent // HEY didn't say that an answer was sent
    case rules // a rule wasn't kept
}

/// Mail being written: an answer, a letter passed on, or a new one. Only `sendDraft`
/// sends one, as it was shown.
public struct Draft: Equatable, Sendable {
    /// An answer in a conversation, not mail.
    public var isText: Bool { row?.isText == true }
    public enum Step: Sendable { case ask, writing, ready, trouble }
    public enum Kind: Sendable { case answer, forward, new }
    public var kind = Kind.answer
    /// The row it's about. Empty for a new letter.
    public var id: String
    public var step: Step
    public var words: String
    /// The owner writes it, so Claude doesn't write over it.
    public var byHand = false
    /// Claude couldn't write it, and what was there still is.
    public var failed = false
    public var text = ""
    public var subject = ""
    public var from = ""
    public var to: [String] = []
    public var cc: [String] = []
    /// What leaves the list when it's sent, and what the helper is told to do.
    var mark = "draft"
    var command: [String] = []
    var row: Row?
    /// The thread it answers or passes on.
    var topic = 0

    public var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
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
        public var files: [File] = []
        var topic = 0
        /// Its newest message, as it was shown.
        var newest = ""
    }
    /// What came with it. A picture comes by itself; for the rest there's its name.
    public struct File: Equatable, Sendable, Identifiable {
        public var id, name: String
        public var size: Int
        public var isPicture: Bool
        public var data: Data?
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
    /// What was put away half written, for a while.
    public private(set) var dropped: Draft?
    /// Whom the owner knows, people first, and the owner's own addresses.
    public private(set) var people: [Person] = []
    public private(set) var senders: [String] = []
    public private(set) var rules: [String] = []
    public private(set) var costs: Costs?
    public var place = Place.list { didSet { if place != oldValue { rebuild(); refresh() } } }

    /// How long there is to undo something.
    @ObservationIgnored public var holdTime: TimeInterval = 8
    /// Opens a page on the web, for a thing that is there. Only https gets here.
    @ObservationIgnored public var openPage: (URL) -> Void = { _ in }

    /// Where a program that wants to be on the page gets its answer, on the Mac.
    @ObservationIgnored public var openSettings: () -> Void = {}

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
    @ObservationIgnored private var forgetting: Task<Void, Never>?
    @ObservationIgnored private var askedPeople = false
    /// Unsent letters that came back while another was being written.
    @ObservationIgnored private var unsent: [Draft] = []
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
        if what != .devices { following = what != .down }
        switch what {
        case .up, .mail: soon()
        case .around: soonAround()
        // Something was chosen: whose rows are here, or that sorting goes on.
        case .devices: chosen()
        case .down: break
        }
    }

    /// What was chosen shows at once, so nothing waits for its turn.
    func chosen() {
        githubAsked = nil
        retrySort?.cancel()
        retrySort = nil
        soon()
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
                trouble = answer.away ? .away : answer.value?.waits == true ? .limit : .claude
                retrySort = later(600) { $0.retrySort = nil; $0.sortNew() }
                return
            }
            if trouble == .claude || trouble == .limit { trouble = nil }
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
        guard let held else {
            if let dropped { bringBack(dropped) }
            return
        }
        holding?.cancel()
        self.held = nil
        known.gone.subtract(held.marks)
        rebuild()
        if let draft = held.draft { bringBack(draft) }
    }

    /// What wasn't sent, back as it was written, beside its mail if it has some.
    private func bringBack(_ draft: Draft) {
        if self.draft != nil { return unsent.append(draft) }
        dropped = nil
        if let row = draft.row { open(row) } else if letter != nil {
            letterNumber += 1
            letter = nil
        }
        draftNumber += 1
        self.draft = draft
    }
    private func bringNext() { if draft == nil, letter == nil, let next = unsent.popLast() { bringBack(next) } }

    private func send() {
        holding?.cancel()
        guard let held else { return }
        self.held = nil
        var input = Data()
        if let draft = held.draft {
            struct Sent: Encodable { var text, subject, from: String; var to, cc: [String] }
            guard let data = try? JSONEncoder().encode(Sent(text: draft.text, subject: draft.subject, from: draft.from, to: draft.to, cc: draft.cc)) else { return }
            input = data
        }
        sendNumber += 1
        let number = sendNumber
        sending[number] = Task {
            let answer = await ask(Acted.self, held.draft?.command ?? [held.verb.rawValue] + held.marks, input, timeout: 60)
            sending[number] = nil
            let back = answer.value?.kept ?? held.marks
            known.gone.subtract(back)
            if !back.isEmpty { trouble = answer.value != nil ? .news : held.draft != nil ? .unsent : .undone }
            rebuild()
            if !back.isEmpty, let draft = held.draft { bringBack(draft) }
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
        } else if row.source == "ask" {
            openSettings()
        } else if !row.block.isEmpty {
            Task { _ = await helper.ask(["go", row.block], input: Data(), timeout: 10) }
        }
        open(row)
    }

    private func open(_ row: Row) {
        if row.topics.isEmpty { return }
        clearDraft()
        letterNumber += 1
        let number = letterNumber
        let titles = Dictionary((known.items + everything).map { ($0.topic, $0.title) }) { first, _ in first }
        letter = Letter(row: row, mails: row.topics.map { Letter.Mail(title: titles[$0] ?? "", topic: $0) })
        for (i, topic) in row.topics.enumerated() {
            Task {
                let thread = await ask(ThreadText.self, ["read", String(topic)], timeout: 30).value
                if number != letterNumber { return } // another one was opened meanwhile
                letter?.mails[i].here = true
                letter?.mails[i].failed = thread == nil
                letter?.mails[i].parts = (thread?.parts ?? []).map {
                    Letter.Part(who: $0.who, email: $0.email, at: date($0.at), text: linked($0.text))
                }
                letter?.mails[i].newest = thread?.parts.last?.at ?? ""
            }
            Task { await fetchFiles(topic, i, number) }
        }
    }

    /// What's attached, from HEY. Pictures that a mail only points to on the web
    /// stay there: fetching one tells the sender that it was read.
    private func fetchFiles(_ topic: Int, _ i: Int, _ number: Int) async {
        let files = await ask(FileList.self, ["files", String(topic)], timeout: 30).value?.files ?? []
        if number != letterNumber || files.isEmpty { return }
        letter?.mails[i].files = files.map {
            Letter.File(id: $0.id, name: $0.name, size: $0.size, isPicture: $0.kind.hasPrefix("image/") && $0.kind != "image/svg+xml" && $0.size < 11_000_000)
        }
        // One after the other, so that a full album doesn't keep the rest waiting.
        for n in files.indices where letter?.mails[i].files[n].isPicture == true {
            let data = await ask(FileData.self, ["file", files[n].id], timeout: 60).value?.data
            if number != letterNumber { return }
            letter?.mails[i].files[n].data = data
            letter?.mails[i].files[n].failed = data == nil
        }
    }

    public func closeLetter() {
        letterNumber += 1
        letter = nil
        clearDraft()
        bringNext()
    }

    // ----------------------------------------------------------- answering

    /// Has Claude write an answer from a few words, beside the mail it answers.
    /// Without words it only asks for them. Nothing is sent before sendDraft().
    public func answer(_ id: String, _ said: String = "") {
        if letter?.row.id != id { open(id) }
        guard let row = letter?.row, row.id == id, let start = begin(.answer) else { return }
        let words = said.trimmingCharacters(in: .whitespacesAndNewlines)
        draftNumber += 1
        let number = draftNumber
        var new = start
        (new.step, new.words) = (words.isEmpty ? .ask : .writing, words)
        draft = new
        if words.isEmpty { return }
        Task {
            let written = await ask(Written.self, ["draft", String(start.topic)], Data(words.utf8), timeout: 150).value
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

    /// A letter about the open mail, or nil when it isn't here yet. An answer to a row
    /// takes that row off the list; anything else says which message was on the screen.
    private func begin(_ kind: Draft.Kind) -> Draft? {
        guard let letter, let first = letter.mails.first else { return nil }
        let row = letter.row
        let mail = letter.mails.first { String($0.topic) == row.answerTo } ?? first
        var draft = Draft(kind: kind, id: row.id, step: .ready, words: "", row: row, topic: mail.topic)
        if kind == .answer, !row.answerTo.isEmpty {
            draft.mark = row.answerMark
            draft.command = ["send", row.answerMark]
        } else {
            if mail.newest.isEmpty { return nil }
            draft.command = [kind == .answer ? "reply" : "forward", "\(mail.topic)@\(mail.newest)"]
        }
        draft.subject = mail.title
        return draft
    }
    public var canAnswer: Bool { begin(.answer) != nil }
    public var canForward: Bool { letter?.row.isText != true && begin(.forward) != nil }

    /// An answer that the owner writes: HEY only says who it goes to.
    public func answerByHand() {
        guard var new = begin(.answer) else { return }
        draftNumber += 1
        let number = draftNumber
        (new.step, new.byHand) = (.writing, true)
        draft = new
        Task {
            let envelope = await ask(Written.self, ["envelope", String(new.topic)], timeout: 30).value
            guard number == draftNumber, var draft else { return }
            draft.step = envelope == nil ? .trouble : .ready
            if let envelope { (draft.subject, draft.from, draft.to, draft.cc) = (envelope.subject, envelope.from, envelope.to, envelope.cc) }
            self.draft = draft
        }
    }

    /// Passes the open mail on, with a few words above it or none.
    public func forward() {
        guard let new = begin(.forward) else { return }
        draftNumber += 1
        draft = new
        draft?.byHand = true
        fetchPeople()
    }

    /// A new letter.
    public func compose() {
        if letter != nil { closeLetter() }
        if draft != nil { return }
        draftNumber += 1
        draft = Draft(kind: .new, id: "", step: .ready, words: "", from: senders.first ?? "", command: ["compose"])
        fetchPeople()
    }

    /// Has Claude write the new letter from a few words. What was filled in stays.
    public func write(_ words: String, _ now: Draft) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard draft?.kind == .new, draft?.step == .ready, !words.isEmpty else { return }
        draftNumber += 1
        let number = draftNumber
        var new = now
        (new.step, new.words, new.failed) = (.writing, words, false)
        draft = new
        struct Wish: Encodable { var to: [String]; var subject, words: String }
        Task {
            let data = (try? JSONEncoder().encode(Wish(to: new.to, subject: new.subject, words: words))) ?? Data()
            let written = await ask(Written.self, ["write"], data, timeout: 150).value
            guard number == draftNumber, var draft else { return }
            (draft.step, draft.failed) = (.ready, written == nil)
            if let written { (draft.text, draft.subject) = (written.text, written.subject) }
            self.draft = draft
        }
    }

    /// Asked for once, when they're first needed.
    public func knowPeople() { fetchPeople() }
    private func fetchPeople() {
        if askedPeople { return }
        askedPeople = true
        Task {
            guard let known = await ask(Known.self, ["people"], timeout: 60).value else { askedPeople = false; return }
            (people, senders) = (known.people, known.from)
            if draft?.kind == .new, draft?.from.isEmpty == true { draft?.from = known.from.first ?? "" }
        }
    }

    private func clearDraft() {
        draftNumber += 1
        if draft != nil { draft = nil }
    }

    /// Puts it away. What the owner had written can be taken back for a while.
    public func dropDraft(_ now: Draft? = nil) {
        if let now, draft != nil, !now.isEmpty || (now.kind != .answer && !now.to.isEmpty) {
            var kept = now
            kept.step = .ready
            dropped = kept
            forgetting?.cancel()
            forgetting = later(120) { $0.dropped = nil }
        }
        clearDraft()
        bringNext()
    }

    /// Why it can't be sent as it is, or nil.
    public enum Lacking: Equatable, Sendable { case people, address(String), subject, words }
    public static func lacking(_ draft: Draft) -> Lacking? {
        if let bad = (draft.to + draft.cc).first(where: { !Address.good($0) }) { return .address(bad) }
        if draft.to.isEmpty { return .people }
        if draft.kind == .new && draft.subject.trimmingCharacters(in: .whitespaces).isEmpty { return .subject }
        return draft.isEmpty && draft.kind != .forward ? .words : nil
    }

    /// Sends the letter as it's shown. It waits like any other decision, so there's
    /// time to take it back.
    public func sendDraft(_ now: Draft) {
        guard let draft, draft.step == .ready, now.command == draft.command, Self.lacking(now) == nil else { return }
        clearDraft()
        hold(.send, [now.mark], draft: now)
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
