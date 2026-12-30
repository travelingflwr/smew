import Foundation
import SmewCore

extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }

/// What the app says. The core only has data; every sentence is here.
enum Words {
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }

    static func heading(_ state: SmewCore.State) -> String {
        switch state {
        case .needs: "Needs you"
        case .trouble: "Trouble"
        case .moving: "Moving"
        case .unknown: "Not sure"
        case .new: "New"
        case .done: "Done"
        case .quiet: "Quiet"
        case .all: "All Mail"
        }
    }

    static func fold(_ fold: String, _ n: Int) -> String? {
        switch fold {
        case "new": count(n, "email not sorted yet", "emails not sorted yet")
        case "old": count(n, "email about something that finished earlier", "emails about things that finished earlier")
        case "quiet": count(n, "quiet email", "quiet emails")
        case "done": count(n, "thing done", "things done")
        case "moving": count(n, "thing under way", "things under way")
        case "access": count(n, "sign-in or account change", "sign-ins and account changes")
        case "offer": count(n, "offer", "offers")
        case "newsletter": count(n, "newsletter", "newsletters")
        case "chat": count(n, "chat that needs nothing", "chats that need nothing")
        case "notice": count(n, "notice", "notices")
        default: nil
        }
    }

    static func title(_ row: Row) -> String {
        if row.kind == .heading { return heading(row.state) }
        if row.fold == "quiet", row.holds.contains(where: { $0.fold == "chat" }) { return count(row.count, "quiet thing", "quiet things") }
        if let words = fold(row.fold, row.count) { return words }
        if !row.chase.isEmpty { return "\(row.chase) still hasn't answered" }
        return row.title.isEmpty ? "(no subject)" : row.title
    }
    static func detail(_ row: Row, sorting: Bool) -> String {
        if row.kind != .fold { return row.chase.isEmpty ? row.detail : row.title }
        if row.open { return "" }
        if row.fold == "new" { return sorting ? "Claude is reading them…" : "Not read by Claude yet. Open them here, or check again." }
        if !row.holds.isEmpty { return row.holds.map { fold($0.fold, $0.count) ?? $0.title }.joined(separator: " · ") }
        return row.fold == "access" ? "Was this you? \(senders(row))" : senders(row)
    }
    static func senders(_ row: Row) -> String { row.more ? "\(row.who) and more" : row.who }
    static func from(_ row: Row) -> String { senders(row) + (row.isText ? " · text" : "") + (row.unsure && row.state != .unknown ? " · not sure" : "") }

    static func seen(_ row: Row) -> String {
        row.kind == .heading || !row.holds.isEmpty ? "all seen" : row.mine ? "it was me" : "seen"
    }
    /// More than one email goes at once: say how many before it's clicked.
    static func delete(_ row: Row) -> String {
        let many = row.mail.count
        return many < 2 ? "delete" : row.kind == .heading ? "delete all \(many)" : "delete \(many)"
    }

    static func ago(_ at: Date?, _ now: Date) -> String {
        guard let at else { return "" }
        let minutes = max(0, Int(now.timeIntervalSince(at) / 60))
        return minutes < 1 ? "now" : minutes < 60 ? "\(minutes)m" : minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d"
    }

    static func trouble(_ trouble: Trouble, from: Date? = nil) -> String {
        switch trouble {
        case .helper: "Smew's mail helper, smewmail, can't be started."
        case .hey: "Couldn't get mail from HEY."
        #if os(macOS)
        case .away: "Smew's server isn't running. Open Smew again to start it."
        #else
        case .away: from.map { "Can't reach your Mac. This is from \(clock($0))." } ?? "Can't reach your Mac. Is Tailscale on?"
        #endif
        case .claude: "Claude couldn't sort the new mail. Trying again in 10 minutes."
        case .limit: "Today's limit for Claude is reached, so new mail waits unsorted."
        case .undone: "HEY didn't do that, so it's back on the list."
        case .unsent: "It isn't certain that it was sent. Look in All Mail or Messages before you send it again."
        case .rules: "Smew couldn't keep that rule."
        case .news: "Some of it just got new mail, so it stays."
        }
    }
    private static func clock(_ at: Date) -> String {
        Calendar.current.isDateInToday(at) ? at.formatted(date: .omitted, time: .shortened) : at.formatted(.dateTime.weekday().hour().minute())
    }
    static func lacking(_ lacking: Store.Lacking) -> String {
        switch lacking {
        case .people: "Who is it to?"
        case .address(let one): "“\(one)” isn't an address."
        case .subject: "It needs a subject."
        case .words: "There's nothing in it yet."
        }
    }
    static func held(_ held: Held) -> String {
        switch held.verb {
        case .send: "\(held.draft?.kind == .forward ? "Forwarding" : "Sending") to \(((held.draft?.to ?? []) + (held.draft?.cc ?? [])).joined(separator: ", "))."
        case .delete: "Deleted \(count(held.marks.count, "email", "emails"))."
        case .seen: held.marks.allSatisfy { $0.hasPrefix("x:") } ? "Seen."
            : "\(count(held.marks.count, "email", "emails")) seen, now in All Mail."
        }
    }
}
