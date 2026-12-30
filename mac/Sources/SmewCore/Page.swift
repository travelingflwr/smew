import Foundation

public enum State: String, Codable, Sendable, CaseIterable {
    // In the order they're shown.
    case needs, trouble, moving, unknown, new, done, quiet
    case all // a thread in All Mail: it has no state
}

/// A heading, a thing with its mail, a fold of small matters, or one email.
/// Everything here is data; the words around it belong to the views. It's Codable
/// because another device will want exactly this.
public struct Row: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case heading, thing, fold, mail }
    public struct Held: Equatable, Codable, Sendable {
        public var fold: String
        public var count: Int
        public var title: String
    }

    public var id: String
    public var kind: Kind
    public var state: State
    public var title = ""
    public var detail = ""
    public var when = ""
    public var at: Date?
    public var who = ""
    /// More people than `who` names.
    public var more = false
    public var count = 0
    public var unseen = false
    public var unsure = false
    public var open = false
    public var inside = false
    /// Whether it asks if it was the owner.
    public var mine = false
    /// What a fold that stands in for a heading has in it.
    public var holds: [Held] = []
    /// Only its title, until it's picked.
    public var brief = false
    public var fold = ""
    public var canClear = true
    public var canDelete = true
    public var why = ""
    /// What could be answered with a click.
    public var answers: [String] = []
    /// The thread that an answer goes to, as it was.
    public var answerTo = ""
    public var answerMark = ""
    /// Who has owed the owner an answer for too long.
    public var chase = ""
    /// Empty for mail.
    public var source = ""
    /// A conversation in Messages, not mail.
    public var isText = false
    /// Its words are the sender's own, not Claude's.
    public var said = false
    public var url = ""
    public var block = ""
    public var marks: [String] = []
    public var topics: [Int] = []

    init(_ id: String, _ kind: Kind, _ state: State, _ items: [Evidence] = []) {
        self.id = id
        self.kind = kind
        self.state = state
        var names: [String] = []
        for item in items where !names.contains(item.who) { names.append(item.who) }
        title = items.first?.title ?? ""
        at = items.first?.at
        who = names.prefix(3).joined(separator: ", ")
        more = names.count > 3
        count = items.count
        unseen = items.contains { $0.unseen }
        isText = !items.isEmpty && items.allSatisfy(\.isText)
        marks = items.map(\.mark)
        topics = items.map(\.topic).filter { $0 > 0 }
    }

    /// The marks of what's mail: nothing else can be deleted.
    public var mail: [String] { marks.filter { !$0.hasPrefix("x:") } }
}

/// The list as it's shown, made from what's known. Nothing here asks or waits, so
/// the same things always make the same page.
struct Page {
    static let fade: TimeInterval = 2 * 86400 // how long a finished thing keeps its own card
    static let patience: TimeInterval = 3 * 86400 // how long an answer somebody owes can take
    static let stale: TimeInterval = 86400 // after which an agent that says nothing isn't there

    var rows: [Row] = []
    var counts: [State: Int] = [:]
    /// What's under way, by title.
    var watching: [String] = []
    /// What can go without a thought: all that's done or quiet.
    var idle: [String] = []
    /// When the next finished thing folds away by itself.
    var next: TimeInterval?

    struct Known {
        var items: [Item] = []
        var others: [Other] = []
        var gone: Set<String> = []
        var open: Set<String> = []
        /// How much text fits. No lines is no limit.
        var lines = 0
        var columns = 80
        /// How many lines a row of answers takes: more where they're for fingers.
        var chips = 1.8
        /// On a narrow page titles go on to a second line, and answers to another row.
        var wraps = false
        var now = Date()
    }

    /// Mail about the same thing, newest first.
    private struct Thing {
        var name, state: String
        var lead: Lead
        var items: [Evidence]
        var from: Evidence // the mail that `lead` is about
        var unsure = false
        var chase = ""
    }
    private struct Lead {
        var what, detail, when, kind, why, waiting, source, url, block: String
        var answers: [String]
        init(_ v: Verdict) {
            (what, detail, when, kind, why, waiting) = (v.what, v.detail, v.when, v.kind, v.why, v.waiting)
            (source, url, block, answers) = ("", "", "", v.answers)
        }
        init(_ o: Other) {
            (what, detail, when, kind, why, waiting) = (o.title, o.detail, o.when, "", o.why, "")
            (source, url, block, answers) = (o.source, o.url, o.block, [])
        }
    }

    init(_ known: Known) {
        var things: [Thing] = []
        var folds: [String: [(Evidence, Verdict?)]] = [:]
        for item in known.items {
            let mail = Evidence(item)
            if known.gone.contains(mail.mark) { continue }
            guard let verdict = item.verdict else {
                folds["new", default: []].append((mail, nil))
                continue
            }
            // Sure or not, only the owner knows whether it was them.
            if verdict.status == "quiet", verdict.kind == "access" || verdict.sure {
                let kind = ["access", "offer", "newsletter", "chat"].contains(verdict.kind) ? verdict.kind : "notice"
                folds[kind, default: []].append((mail, verdict))
                continue
            }
            let name = verdict.thing.isEmpty || verdict.status == "quiet" ? "mail-\(item.id)" : verdict.thing
            if let i = things.firstIndex(where: { $0.name == name }) {
                // Newer news doesn't answer an older question.
                if verdict.status == "needs", things[i].state != "done", things[i].state != "needs" {
                    things[i].state = "needs"
                    things[i].lead = Lead(verdict)
                    things[i].from = mail
                }
                things[i].items.append(mail)
                things[i].unsure = things[i].unsure || !verdict.sure
            } else {
                things.append(Thing(name: name, state: verdict.status, lead: Lead(verdict), items: [mail], from: mail, unsure: !verdict.sure))
            }
        }
        // One alone says more as a card of its own.
        if let alone = folds["access"], alone.count == 1, let verdict = alone[0].1 {
            folds["access"] = nil
            let mail = alone[0].0
            let id = mail.mark.prefix { $0 != "@" }
            things.append(Thing(name: "mail-\(id)", state: "unknown", lead: Lead(verdict), items: [mail], from: mail))
        }
        // An answer that somebody has owed for days needs the owner again.
        for i in things.indices where things[i].state == "moving" && !things[i].lead.waiting.isEmpty {
            if known.now.timeIntervalSince(things[i].items[0].at ?? .distantPast) > Self.patience {
                things[i].state = "needs"
                things[i].chase = things[i].lead.waiting
            }
        }
        for other in known.others {
            let it = Evidence(other)
            if known.gone.contains(it.mark) { continue }
            if other.source == "agent", known.now.timeIntervalSince(it.at ?? .distantPast) > Self.stale { continue }
            things.append(Thing(name: other.id, state: other.state, lead: Lead(other), items: [it], from: it))
        }
        watching = things.filter { $0.state == "moving" }.map(\.lead.what)

        // The list keeps itself to one page: when it doesn't fit, what matters least
        // folds up first, and last of all the details go. What needs a person or went
        // wrong is always told in full.
        for squeeze in 0...4 {
            rows = []
            counts = [:]
            idle = []
            next = nil
            if fill(things, folds, squeeze, known) <= Double(known.lines) + 0.01 || known.lines <= 0 { break }
        }
    }

    /// The things and folds as rows under their headings. Returns how many lines
    /// of text that takes, give or take.
    private mutating func fill(_ things: [Thing], _ given: [String: [(Evidence, Verdict?)]], _ squeeze: Int, _ known: Known) -> Double {
        var folds = given
        var lines = 0.0
        for state in State.allCases where state != .all {
            var section: [Row] = []
            var number = 0
            for thing in things {
                // What Claude wasn't sure is quiet comes with what it couldn't place.
                let its = State(rawValue: thing.state) ?? .unknown
                guard (its == .quiet || its == .all || its == .new ? .unknown : its) == state else { continue }
                if state == .done {
                    let left = (thing.items[0].at ?? .distantPast).timeIntervalSince(known.now) + Self.fade
                    if left <= 0 {
                        folds["old", default: []] += thing.items.map { ($0, nil) }
                        continue
                    }
                    next = min(next ?? left, left)
                }
                let lead = thing.lead
                var row = Row("thing:" + thing.name, .thing, state, thing.items)
                row.title = lead.what
                row.detail = lead.detail
                row.when = lead.when
                row.unsure = thing.unsure
                row.brief = state == .done || (squeeze >= 4 && (state == .moving || state == .unknown))
                row.mine = lead.kind == "access"
                row.why = lead.why
                row.source = lead.source
                row.url = lead.url
                row.block = lead.block
                row.canDelete = lead.source.isEmpty && !thing.items.contains(where: \.isText)
                row.said = lead.kind == "said"
                if lead.source == "agent" && state == .moving { row.canClear = false } // it would be back at its next step
                row.chase = thing.chase
                if !row.topics.isEmpty {
                    row.answerTo = String(thing.from.topic)
                    row.answerMark = thing.from.mark
                }
                if state == .needs && thing.chase.isEmpty { row.answers = lead.answers }
                section.append(row)
                number += 1
            }
            let mine: [String] = switch state {
            case .new: ["new"]
            case .unknown: ["access"]
            case .done: ["old"]
            case .quiet: ["chat", "offer", "newsletter", "notice"]
            default: []
            }
            for fold in mine {
                guard let items = folds[fold], !items.isEmpty else { continue }
                var row = Row("fold:" + fold, .fold, state, items.map(\.0))
                row.fold = fold
                row.open = known.open.contains(fold)
                row.canDelete = !items.contains { $0.0.isText }
                row.canClear = fold != "new" // nobody has read these yet
                row.mine = fold == "access"
                section.append(row)
                number += fold == "access" ? 1 : items.count // one question
                guard row.open else { continue }
                for (item, verdict) in items {
                    var mail = Row("mail:" + item.mark.prefix { $0 != "@" }, .mail, state, [item])
                    mail.inside = true
                    mail.canDelete = !item.isText
                    if item.isText, let verdict { mail.title = verdict.what }
                    if fold == "access", let verdict { mail.title = verdict.what } // "Security alert" says nothing, twice
                    mail.canClear = fold != "new"
                    mail.mine = fold == "access"
                    section.append(mail)
                }
            }
            counts[state] = number
            if section.isEmpty { continue }
            let outer = section.filter { !$0.inside }
            var heading = Row("heading:" + state.rawValue, .heading, state)
            heading.count = number
            heading.marks = outer.flatMap(\.marks)
            heading.canClear = state == .done || state == .quiet
            if heading.canClear { idle += heading.marks }

            let limit = state == .quiet ? 1 : state == .done ? 2 : state == .moving ? 3 : 99
            let folded = section.count > 1 && squeeze >= limit
            if folded {
                // The fold stands in for the heading, and says what it holds.
                heading.id = "fold:" + state.rawValue
                heading.kind = .fold
                heading.fold = state.rawValue
                heading.open = known.open.contains(state.rawValue)
                heading.holds = outer.map { Row.Held(fold: $0.fold, count: $0.count, title: $0.title) }
                for i in section.indices { section[i].inside = true }
            }
            rows.append(heading)
            lines += folded ? 2.8 : 2
            // What was opened by hand may run off the page.
            if !folded { lines += outer.reduce(0) { $0 + Self.lines(of: $1, known) } }
            if !folded || heading.open { rows += section }
        }
        return lines
    }

    /// How much room a card takes on the page, as RowCard draws it.
    private static func lines(of row: Row, _ known: Known) -> Double {
        if row.kind == .fold { return 2.2 }
        let who = !row.brief || (row.unsure && row.state == .done)
        let detail = row.brief ? 0 : row.chase.isEmpty ? row.detail.count : row.title.count
        let chips = !row.answers.isEmpty || !row.chase.isEmpty || row.said
        var title = 1.2, rows = chips ? 1.0 : 0
        if known.wraps {
            // The date is beside the title, and an answer has a border around it.
            let beside = row.when.isEmpty ? 6 : row.when.count + 4
            if (row.chase.isEmpty ? row.title.count : row.chase.count + 22) > known.columns - beside { title += 1 }
            let wide = row.answers.reduce(row.chase.isEmpty ? 0 : row.chase.count + 11) { $0 + $1.count + 5 } + 6
            if chips { rows = Double((wide + known.columns - 1) / known.columns) }
        }
        return title + (who ? 1 : 0) + rows * known.chips + Double(min(3, (detail + known.columns - 1) / known.columns))
    }

    /// Everything in HEY, newest first.
    static func all(_ items: [Item]) -> [Row] {
        items.map {
            var row = Row("all:\($0.topic)", .mail, .all, [Evidence($0)])
            row.canClear = false // these have no place in a box to act on
            return row
        }
    }
}
