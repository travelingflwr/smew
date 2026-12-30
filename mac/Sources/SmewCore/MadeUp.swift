import Foundation

#if os(macOS)
extension TextLine {
    /// Texts that nobody sent.
    static let madeUp = TextLine(chats: { _ in
        [Chat(id: 1, guid: "duck", people: ["+15055550100"], messages: [
            .init(from: "+15055550100", at: Date(timeIntervalSinceReferenceDate: 820_000_000), text: "At the pond!"),
            .init(from: nil, at: Date(timeIntervalSinceReferenceDate: 820_000_060), text: "Oh nice"),
            .init(from: "+15055550100", at: Date(timeIntervalSinceReferenceDate: 820_000_120), text: "Bread or peas? Quick, the goose at the till is staring", read: false)]),
         Chat(id: 2, guid: "stranger", people: ["+15055550199"], messages: [.init(from: "+15055550199", at: Date(timeIntervalSinceReferenceDate: 819_990_000), text: "You have won a pond")], stranger: true)]
    }, send: { _, _ in true })
}
#endif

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
        case "envelope": return json(["text": "", "subject": "Re: Moon", "from": "me@example.com", "to": ["Captain Marzipan <captain@example.com>"], "cc": []])
        case "write":
            let wish = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any]
            log.append("write \(wish?["words"] as? String ?? "")")
            try? await Task.sleep(for: .seconds(0.6))
            let subject = wish?["subject"] as? String ?? ""
            return json(["text": "Quack!\n\n\(wish?["words"] as? String ?? "").\n\nYours in feathers", "subject": subject.isEmpty ? "About the pond" : subject, "from": "", "to": [], "cc": []])
        case "people":
            return json(["people": [["name": "Captain Marzipan", "email": "captain@example.com"], ["name": "Sir Quacksalot", "email": "quack@example.com"], ["name": "Kim the Kraken", "email": "kim@example.com"]], "from": ["me@example.com"]])
        case "files": return json(["files": words[1] == "103" ? [["id": "1:duck", "name": "crew photo.png", "kind": "image/png", "size": 1200], ["id": "2:map", "name": "map of the moon.pdf", "kind": "application/pdf", "size": 48200]] : []])
        case "file": return json(["data": Self.duck])
        case "seen", "delete", "send", "reply", "forward", "compose":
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
    private static let duck = "iVBORw0KGgoAAAANSUhEUgAAAVAAAAD8CAIAAACuI2uvAAAEuUlEQVR42u3dsQ3CMBRFUQahoIiSieioaKiZhIIZoGAGamYhWzABkoWMbP9/pDsAMj6vs7LZ7mZJSdo4Agl4ScBLAl4S8JKAlwS8JOAlAS8JeEnASwJeAl4S8GrW6XgYIv8U8AJewAt4AS/gBTzwwAt44IEX8MADL+CBB17AAw888AIeeOAFPPDAC3jggRfwAl7AC3iMv7eu7yEyDcALeOCBF/ACHnjgBTzwwAt44IEX8MADL+CBB17AAw888AIeeOAFPPDAC3jggRfwwAMv4IEHHuNMmQbggQceeOCBB17AAw+8gAceeAEPPPACHnjggRfwwAMv4IEHXsADDzzwwAMPPPDAAw888MADDzzwwAMPfD7GyzxVzzQAL+CBB17AAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwAt44IEHXsADD7yABx74Fl1vzyFqyzjeNAAPPPDAAw888MALeOCBF/DAAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAA5/1eewo4D2PBR544IEHHnjggQceeOCBBx544IEX8MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw98r7X97CTGAh544AU88MADL+CBB17AAw+8gAceeOCBBx544IEHHnjggQceeOCBBx544IEX8MADL+CBB17AAw888AI+B+Py3xlvmIAHHnjgBTzwwAt44IEX8MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAC3jggcfYo9d64Ecp3tgBDzzwwAt44IEHHnjggQceeOCBBx544IEHHnjggQceeOCBBx544IEHHnjggQceeOCBBx544IEHHnjgBTzwwGMsAQ+8BDzwAh544AU88MALeOCBF/DAAy/ggQdewAMPvIAHHngBDzzwAh544AU88BLwwAt44IH/vWWeggU88MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADD7znsb1OA8b9BzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwOfOZycxjhHwwAMPvIAHHnjggQceeOCBBx544AU88MALeOCBF/DAAy/ggQdewAMPvIAHHngBDzzwwAMv4IGPC37/uKti5ZfJiNTFWV7m+wk88MADL+CBB17AAw+8gAceeOCBBx544IEHHnjggQceeOCBBx544IEHHnjggQceeOCBBx544IEHXsADD/x/Ol9ehRmRnI3yH41yk4EHHnjgHRPwwAMPPPDAAw888MADDzzwwAMPPPDAAw888MADDzzwwAMPPPDAAw888G4y8MAD7yYDDzzwwDsm4IEHPmLmRp7HAg+8gAdeAh54CXjgJeCBl4AHXgIeeAl44CXggZeAB14CHngBDzzwAh544AW8jJ2AF/ACXsALeAEv4AW8gBfwAl7AC3gBL+AFPPACHnjgBbyzAl7AC3gBL+AFvDrpA1lzF30bQelRAAAAAElFTkSuQmCC"
    private static let letter = "Ahoy!\n\nThe rocket is packed, and there's room for you and one sandwich. I need to tell the moon which day we're coming.\n\nIs it Saturday or Sunday?\n\nThe map is at https://example.com/moon\n\nYours from the launch pad,\nCaptain Marzipan"
}
