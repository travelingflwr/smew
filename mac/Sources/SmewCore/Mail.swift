import Foundation

// What the helper says, as it says it. A field that's missing is empty, so an
// older or newer helper still works.

extension KeyedDecodingContainer {
    func get<T: Decodable>(_ key: Key, or other: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? other
    }
}

/// A thread, and what Claude made of it.
struct Item: Decodable, Sendable {
    var id, topic: Int
    var who, title, at: String
    var unseen: Bool
    var verdict: Verdict?
    /// Empty for mail, "text" for a conversation.
    var source: String

    enum CodingKeys: CodingKey { case id, topic, who, title, at, unseen, verdict, source }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        topic = c.get(.topic, or: 0)
        who = c.get(.who, or: "")
        title = c.get(.title, or: "")
        at = c.get(.at, or: "")
        unseen = c.get(.unseen, or: false)
        verdict = c.get(.verdict, or: nil)
        source = c.get(.source, or: "")
    }
}

struct Verdict: Decodable, Sendable {
    var status, what, detail, when, thing, kind, why, waiting: String
    var sure: Bool
    var answers: [String]

    enum CodingKeys: CodingKey { case status, what, detail, when, thing, kind, why, waiting, sure, answers }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.get(.status, or: "unknown")
        what = c.get(.what, or: "")
        detail = c.get(.detail, or: "")
        when = c.get(.when, or: "")
        thing = c.get(.thing, or: "")
        kind = c.get(.kind, or: "")
        why = c.get(.why, or: "")
        waiting = c.get(.waiting, or: "")
        sure = c.get(.sure, or: false)
        answers = c.get(.answers, or: [])
    }
}

/// Something that isn't mail: an agent, a pull request, what a program left.
struct Other: Decodable, Sendable {
    var id, source, state, title, detail, when, at, who, why, url, block: String

    enum CodingKeys: CodingKey { case id, source, state, title, detail, when, at, who, why, url, block }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        source = c.get(.source, or: "")
        state = c.get(.state, or: "unknown")
        title = c.get(.title, or: "")
        detail = c.get(.detail, or: "")
        when = c.get(.when, or: "")
        at = c.get(.at, or: "")
        who = c.get(.who, or: "")
        why = c.get(.why, or: "")
        url = c.get(.url, or: "")
        block = c.get(.block, or: "")
    }
}

/// `waits`: the owner's limit for the day is reached, so nothing more is sorted.
struct Listing: Decodable { var items: [Item]; var left: Int?; var waits: Bool? }
struct Things: Decodable { var things: [Other] }
struct Acted: Decodable { var kept: [String] }
struct Rules: Decodable { var rules: [String] }
struct Runs: Decodable {
    struct Run: Decodable { var usd: Double; var threads: Int }
    var runs: [Run]
}
struct ThreadText: Decodable {
    struct Part: Decodable { var who, email, at, text: String }
    var parts: [Part]
}
struct Written: Decodable { var text, subject, from: String; var to, cc: [String] }
struct FileList: Decodable {
    struct File: Decodable { var id, name, kind: String; var size: Int }
    var files: [File]
}
struct FileData: Decodable { var data: Data }
struct Known: Decodable { var people: [Person]; var from: [String] }

/// Somebody the owner knows.
public struct Person: Codable, Equatable, Sendable {
    public var name, email: String
    /// As it's written in a To line. A comma would make two people of one.
    public var full: String {
        let name = name.filter { !",<>\"".contains($0) && !$0.isNewline }.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name == email ? email : "\(name) <\(email)>"
    }
}

/// The people in a To line, and whether each could get mail.
public enum Address {
    public static func split(_ text: String) -> [String] {
        text.split(whereSeparator: { ",;\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    /// A phone number, which only a conversation has: the server sends to nobody else.
    static func isNumber(_ text: Substring) -> Bool {
        let digits = text.hasPrefix("+") ? text.dropFirst() : text
        return (3...15).contains(digits.count) && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }
    /// The same as the helper's `address` and `plain_address`, which have the last word.
    public static func good(_ text: String) -> Bool {
        var plain = Substring(text)
        if let open = text.lastIndex(of: "<"), text.hasSuffix(">") { plain = text[text.index(after: open)...].dropLast() }
        if isNumber(plain) { return true }
        let halves = plain.split(separator: "@", omittingEmptySubsequences: false)
        return halves.count == 2 && !halves[0].isEmpty && halves[1].contains(".") && !halves[1].hasPrefix(".") && !halves[1].hasSuffix(".")
            && !plain.hasPrefix("-") && !plain.contains { $0.isWhitespace || ",;<>\"".contains($0) }
    }
}

func date(_ text: String) -> Date? {
    (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
}

/// What a row rests on: a thread, or a thing that isn't mail, as it is now. The
/// helper leaves it alone if it has news by the time something is decided.
struct Evidence: Sendable {
    var mark, who, title: String
    var topic: Int
    var at: Date?
    var unseen: Bool
    var isText = false

    init(_ item: Item) {
        isText = item.source == "text"
        mark = "\(item.id)@\(item.at)"
        who = item.who
        title = item.title
        topic = item.topic
        at = date(item.at)
        unseen = item.unseen
    }
    init(_ other: Other) {
        mark = "\(other.id)@\(other.at)"
        who = other.who
        title = other.title
        topic = 0
        at = date(other.at)
        unseen = false
    }
}
