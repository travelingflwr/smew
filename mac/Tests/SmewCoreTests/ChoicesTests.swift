import Foundation
import Testing
@testable import SmewCore

/// A helper that says what it's told to, and remembers what it was asked.
private actor Said: Helper {
    var things: [[String: Any]] = []
    var spent: [(Date, Double)] = []
    private(set) var asked: [String] = []
    func put(_ who: [String]) { things = who.map { ["id": "x:file-\($0).json", "source": "file", "state": "done", "title": "Hi", "who": $0] } + [["id": "x:agent-1", "source": "agent", "state": "moving", "title": "A"]] }
    func spend(_ usd: Double, _ at: Date = Date()) { spent.append((at, usd)) }
    func note(_ model: Choices.Model?, _ words: [String]) { asked.append(([model?.rawValue ?? "-"] + words).joined(separator: " ")) }
    func ask(_ words: [String], input: Data, timeout: TimeInterval) async -> Reply {
        let what: [String: Any] = switch words[0] {
        case "around", "github": ["things": things]
        case "costs": ["runs": spent.map { ["at": $0.0.formatted(.iso8601), "usd": $0.1, "threads": 1] }]
        default: ["items": [["id": 1]], "left": 4]
        }
        return .said(try! JSONSerialization.data(withJSONObject: what))
    }
}
private struct With: Helper {
    let said: Said, model: Choices.Model?
    func ask(_ words: [String], input: Data, timeout: TimeInterval) async -> Reply {
        await said.note(model, words)
        return await said.ask(words, input: input, timeout: timeout)
    }
}

@Suite struct ChoicesTests {
    private let said = Said()
    private let file = FileManager.default.temporaryDirectory.appending(path: "smew-choices-\(UUID().uuidString)/settings.json")
    private func chooser() -> Chooser { Chooser(file: file) { [said] in With(said: said, model: $0) } }
    private func json(_ reply: Reply) -> [String: Any] {
        guard case .said(let data) = reply else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
    private func ids(_ reply: Reply) -> [String] { (json(reply)["things"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } }
    private func ask(_ chooser: Chooser, _ words: String...) async -> Reply { await chooser.ask(words, input: Data(), timeout: 5) }

    @Test func eachTaskHasItsModel() async {
        let one = chooser()
        _ = await one.now(["sorter", "haiku"])
        _ = await one.now(["writer", "opus"])
        for words in ["sort", "draft", "write", "read"] { _ = await ask(one, words) }
        let asked = await said.asked
        #expect(asked.contains("haiku sort") && asked.contains("opus draft") && asked.contains("opus write") && asked.contains("- read"))
        // They're still so after a restart.
        #expect(await chooser().choices.sorter == .haiku)
    }

    @Test func sortingStopsAtTheLimitUntilTheOwnerSays() async {
        let one = chooser()
        await said.spend(50, Date(timeIntervalSinceNow: -86400)) // yesterday doesn't count
        await said.spend(1.9)
        #expect(json(await ask(one, "sort"))["waits"] == nil)
        await said.spend(0.2)
        let list = json(await ask(one, "sort"))
        #expect(list["waits"] as? Bool == true && list["left"] as? Int == 4)
        #expect(await said.asked.filter { $0.hasSuffix(" sort") }.count == 1)
        #expect(await one.now([]).0.waits)
        #expect(await one.now(["anyway", "on"]).0.waits == false)
        #expect(json(await ask(one, "sort"))["waits"] == nil)
    }

    @Test func aNewProgramIsAQuestionFirst() async {
        await said.put(["backup"])
        let one = chooser()
        #expect(ids(await ask(one, "around")) == ["x:file-backup.json", "x:agent-1"]) // it was there before
        await said.put(["backup", "stranger"])
        #expect(ids(await ask(one, "around")) == ["x:file-backup.json", "x:agent-1", "x:ask-stranger"])
        #expect(await one.now([]).0.asking == ["stranger"])
        _ = await one.now(["program:stranger", "on"])
        #expect(ids(await ask(one, "around")) == ["x:file-backup.json", "x:file-stranger.json", "x:agent-1"])
    }

    @Test func clearingTheQuestionIsANo() async {
        let one = chooser()
        _ = await ask(one, "around")
        await said.put(["stranger"])
        _ = await ask(one, "around")
        _ = await ask(one, "seen", "x:ask-stranger@", "7@now")
        #expect(await said.asked.last == "- seen 7@now")
        #expect(ids(await ask(one, "around")) == ["x:agent-1"])
        #expect(await one.choices.programs["stranger"] == false)
    }

    @Test func offTakesRowsAway() async {
        await said.put(["backup"])
        let one = chooser()
        _ = await ask(one, "around")
        for what in ["agents", "others", "github", "mail"] { _ = await one.now([what, "off"]) }
        #expect(ids(await ask(one, "around")).isEmpty)
        #expect(ids(await ask(one, "github")).isEmpty)
        #expect((json(await ask(one, "list"))["items"] as? [Any])?.isEmpty == true)
        let after = await said.asked
        #expect(!after.contains("- list") && !after.contains("- github"))
    }

    @Test func nonsenseChangesNothing() async {
        let one = chooser()
        for words in [["sorter", "gpt"], ["limit", "-1"], ["limit", "nan"], ["what", "on"], ["sorter"]] { #expect(await one.now(words).changed == false) }
        #expect(await one.choices == Choices())
    }
}
