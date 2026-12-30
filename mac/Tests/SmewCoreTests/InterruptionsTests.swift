import Foundation
import Testing
@testable import SmewCore

@MainActor @Suite struct InterruptionsTests {
    let file = FileManager.default.temporaryDirectory.appending(path: "smew-gate-\(UUID().uuidString)/gate.json")
    final class Told { var all: [Interruptions.Notice] = [] }

    func gate() -> (Interruptions, Told) {
        let gate = Interruptions(file: file), told = Told()
        gate.book = .madeUp
        gate.tell = { told.all.append($0) }
        return (gate, told)
    }
    func mail(_ id: Int, _ email: String, unseen: Bool = true, at: String = "a", interrupt: String? = nil, who: String = "Somebody") -> [String: Any] {
        var one: [String: Any] = ["id": id, "topic": 100 + id, "who": who, "email": email, "title": "Hello \(id)", "at": at, "unseen": unseen]
        if let interrupt { one["verdict"] = ["what": "What \(id)", "interrupt": interrupt] }
        return one
    }
    func list(_ mails: [String: Any]...) -> Data { try! JSONSerialization.data(withJSONObject: ["items": mails]) }

    @Test func newMailIsNeverAReason() async {
        let (gate, told) = gate()
        _ = await gate.now(["add", "duck"])
        gate.look(list())
        gate.look(list(mail(1, "shop@example.com"), mail(2, "nobody@example.com", who: "Sir Quacksalot"))) // a name anybody can take
        #expect(told.all.isEmpty && gate.badge == 0)
    }

    @Test func whoWasChosenGetsThroughByAnyAddressOnce() async {
        let (gate, told) = gate()
        _ = await gate.now(["add", "kraken"])
        gate.look(list(mail(1, "kim@example.com"))) // was there before
        #expect(told.all.isEmpty)
        gate.look(list(mail(1, "kim@example.com"), mail(2, "Kraken@Example.com"), mail(3, "kim@example.com", unseen: false)))
        #expect(told.all.map(\.title) == ["Kim the Kraken wrote"] && gate.badge == 1)
        gate.look(list(mail(1, "kim@example.com"), mail(2, "Kraken@Example.com")))
        #expect(told.all.count == 1)
        // The same thread again, with something new in it.
        gate.look(list(mail(2, "Kraken@Example.com", at: "b")))
        #expect(told.all.count == 2 && gate.badge == 1)
    }

    @Test func theNumberGoesOnceItsLookedAt() async {
        let (gate, _) = gate()
        _ = await gate.now(["add", "duck"])
        gate.look(list())
        gate.look(list(mail(1, "quack@example.com"), mail(2, "quack@example.com")))
        #expect(gate.badge == 2)
        #expect(Interruptions(file: file).badge == 2) // also after a restart
        gate.opened(topic: 101)
        #expect(gate.badge == 1)
        gate.look(list(mail(1, "quack@example.com"), mail(2, "quack@example.com", unseen: false)))
        #expect(gate.badge == 0)
    }

    @Test func whatClaudeWouldSayIsOnlyWrittenDown() async {
        let (gate, told) = gate()
        gate.look(list())
        gate.look(list(mail(1, "a@example.com")))
        gate.look(list(mail(1, "a@example.com", interrupt: "The flight today is cancelled"), mail(2, "b@example.com", interrupt: "")))
        gate.look(list(mail(1, "a@example.com", interrupt: "The flight today is cancelled")))
        #expect(gate.trials.map(\.why) == ["The flight today is cancelled"])
        #expect(told.all.isEmpty && gate.badge == 0)
        #expect(await gate.now(["worth", "1@a", "no"]).0.trials.first?.worth == false)
    }

    @Test func aRemovedOneIsLikeTheRest() async {
        let (gate, told) = gate()
        #expect(await gate.now(["find", "quack"]).0.found.map(\.name) == ["Sir Quacksalot"])
        _ = await gate.now(["add", "duck"])
        gate.look(list())
        _ = await gate.now(["remove", "duck"])
        gate.look(list(mail(1, "quack@example.com")))
        #expect(told.all.isEmpty && gate.badge == 0)
        #expect(try! FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }
}
