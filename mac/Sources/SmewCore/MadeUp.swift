import Foundation

/// Mail that nobody sent, for wherever a program can't be run. Everyone in it is
/// silly on purpose: a bill that looks real is a scare.
public actor MadeUpHelper: Helper {
    /// What it was told to do, for tests.
    public private(set) var log: [String] = []
    private var rules: [String] = []
    public init() {}

    public func ask(_ words: [String], input: Data, timeout _: TimeInterval) async -> Reply {
        let said = String(decoding: input, as: UTF8.self)
        switch words[0] {
        case "list", "sort": return json(["items": Self.items, "left": 0])
        case "all": return json(["items": Self.items])
        case "around": return json(["things": [Self.thing("x:agent-1", "agent", "moving", "Claude is teaching the duck to type", "Three keys so far", "Claude Code", 0)]])
        case "github": return json(["things": [Self.thing("x:github-1", "github", "trouble", "The robot's homework doesn't add up", "2 + 2 = duck", "robots/homework #5", 2)]])
        case "read": return json(["parts": [["who": "Somebody made up", "email": "nobody@example.com", "at": Self.ago(2), "text": Self.letter]]])
        case "draft":
            log.append("draft \(words[1]) \(said)")
            try? await Task.sleep(for: .seconds(0.6))
            return json(["text": said + ".\n\nSee you there!", "subject": "Re: Moon", "from": "me@example.com", "to": ["Captain Marzipan <captain@example.com>"], "cc": []])
        case "seen", "delete", "send":
            log.append(([words[0]] + words.dropFirst().map { String($0.prefix { $0 != "@" }) }).joined(separator: " "))
            return json(["done": [], "kept": []])
        case "rules": return json(["rules": rules])
        case "rule": rules.append(said); return json(["rules": rules])
        case "forget": if let i = Int(words[1]), rules.indices.contains(i) { rules.remove(at: i) }; return json(["rules": rules])
        case "costs": return json(["runs": [["usd": 0.19, "threads": 30]]])
        default: return json([:])
        }
    }

    private func json(_ what: [String: Any]) -> Reply { (try? JSONSerialization.data(withJSONObject: what)).map(Reply.said) ?? .failed }
    private static func ago(_ hours: Double) -> String { Date(timeIntervalSinceNow: -hours * 3600).formatted(.iso8601) }

    private static func thing(_ id: String, _ source: String, _ state: String, _ title: String, _ detail: String, _ who: String, _ hours: Double) -> [String: Any] {
        ["id": id, "source": source, "state": state, "title": title, "detail": detail, "who": who, "at": ago(hours), "why": "Somebody made this up", "url": "", "block": ""]
    }
    private static func item(_ id: Int, _ who: String, _ title: String, _ hours: Double, _ status: String, _ what: String, _ detail: String = "",
                             when: String = "", thing: String = "", kind: String = "", sure: Bool = true, waiting: String = "", why: String = "", answers: [String] = []) -> [String: Any] {
        ["id": id, "topic": 100 + id, "who": who, "title": title, "at": ago(hours), "unseen": id == 7,
         "verdict": ["status": status, "what": what, "detail": detail, "when": when, "thing": thing, "kind": kind, "sure": sure, "waiting": waiting, "why": why, "answers": answers] as [String: Any]]
    }
    private static var items: [[String: Any]] {
        [item(3, "Captain Marzipan", "Moon", 2, "needs", "Captain Marzipan wants a day for the moon", "The rocket has two seats. Saturday or Sunday?", when: "tonight", thing: "moon",
              why: "The captain asked a question and nobody answered yet", answers: ["Saturday works", "Sunday is better"]),
         item(14, "Sir Quacksalot", "Quote", 100, "moving", "Sir Quacksalot owes you a pond quote", thing: "pond", waiting: "Sir Quacksalot", why: "You asked last, and the duck hasn't answered"),
         item(4, "Moonbeam & Sons", "Your moonlight", 3, "trouble", "Your moonlight was returned to sender", "The moon wasn't home.", when: "by full moon", thing: "moonlight", why: "It says it couldn't be delivered"),
         item(2, "Sock Rescue", "Found!", 1, "moving", "Your left sock comes home Tuesday", "It has seen things.", when: "Tuesday", thing: "sock"),
         item(15, "Kim the Kraken", "Keys", 5, "moving", "Kim the Kraken is bringing the keys", thing: "keys", waiting: "Kim"),
         item(6, "Department of Hm", "Hm", 5, "quiet", "Something about a hat", kind: "notice", sure: false),
         item(7, "Wishing Well", "Refund", 6, "done", "The well gave back your penny", thing: "penny"),
         item(8, "Lamp & Genie", "Granted", 200, "done", "Wish granted", thing: "wish"),
         item(1, "Tent Emporium", "Last chance!", 1, "quiet", "Sale on tents for cats", kind: "offer"),
         item(10, "Tent Emporium", "Again!", 8, "quiet", "Sale on cats for tents", kind: "offer"),
         item(9, "The Daily Duck", "Issue 12", 7, "quiet", "Bread: a review", kind: "newsletter")]
    }
    private static let letter = "Ahoy!\n\nThe rocket is packed, and there's room for you and one sandwich. I need to tell the moon which day we're coming.\n\nIs it Saturday or Sunday?\n\nThe map is at https://example.com/moon\n\nYours from the launch pad,\nCaptain Marzipan"
}
