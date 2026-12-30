import Foundation
import Testing
@testable import SmewCore

// tests/smew_tests.cpp, for the Mac: the same made-up mail and the same promises.

@MainActor final class Bench {
    let folder: URL
    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "smew-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    static let fake = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../rex/test/fake_helper").standardizedFileURL.path

    func store(_ fake: String = "", hold: TimeInterval = 8, path: String = Bench.fake) -> Store {
        let store = Store(helper: ProgramHelper(path: path, environment: ["SMEW_FAKE": fake, "SMEW_LOG": folder.path + "/log"]))
        store.holdTime = hold
        return store
    }
    func ready(_ fake: String = "", hold: TimeInterval = 8) async throws -> Store {
        let store = store(fake, hold: hold)
        store.refresh()
        try await until { store.loaded }
        return store
    }
    var log: [String] {
        ((try? String(contentsOf: folder.appending(path: "log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
}

@MainActor func until(_ what: () -> Bool, at place: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<1000 {
        if what() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("it never happened", sourceLocation: place)
}
func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

@MainActor extension Store {
    var ids: [String] { rows.map(\.id) }
    func sendDraft(_ text: String) {
        guard var draft else { return }
        draft.text = text
        sendDraft(draft)
    }
}

@MainActor @Suite struct StoreTests {
    let bench: Bench
    init() throws { bench = try Bench() }

    @Test func rowsAreThingsUnderTheirState() async throws {
        let store = try await bench.ready()
        #expect(store.ids == ["heading:needs", "thing:cabin", "heading:trouble", "thing:bill-power", "heading:moving", "thing:package-boots",
                              "heading:unknown", "thing:mail-6", "heading:done", "thing:refund", "fold:old", "heading:quiet", "fold:offer", "fold:newsletter"])
        #expect(store.row("thing:package-boots")?.count == 2)
        #expect(store.row("thing:package-boots")?.title == "Boots arrive Tuesday")
        #expect(store.row("heading:quiet")?.marks.count == 3)
        #expect(store.counts[.needs] == 1)
        store.toggle("offer")
        #expect(store.ids.contains("mail:10"))
        #expect(store.row("heading:quiet")?.marks.count == 3)
        store.toggle("offer")
        #expect(!store.ids.contains("mail:10"))
    }

    // A click writes an answer to look at. Only sendDraft() sends, after a while.
    @Test func anAnswerIsWrittenShownAndThenSent() async throws {
        let store = try await bench.ready("answers", hold: 0.5)
        #expect(store.row("thing:cabin")?.answers.count == 2)
        store.answer("thing:cabin", "Saturday works")
        #expect(store.draft?.step == .writing)
        #expect(store.letter?.row.id == "thing:cabin")
        try await until { store.draft?.step == .ready }
        try await pause(0.7)
        #expect(bench.log == ["draft 103 Saturday works"])

        // Taken back, it's as it was written.
        store.sendDraft("Saturday, 10 o'clock.")
        #expect(store.draft == nil)
        #expect(!store.ids.contains("thing:cabin"))
        #expect(store.held?.draft?.to == ["Maren Holt <maren@example.com>"])
        store.undo()
        #expect(store.draft?.text == "Saturday, 10 o'clock.")
        #expect(store.ids.contains("thing:cabin"))
        try await pause(0.7)
        #expect(bench.log.count == 1)

        store.sendDraft("Saturday it is.")
        try await until { bench.log.count == 2 }
        #expect(bench.log.last == "send 3 Maren Holt <maren@example.com> Saturday it is.")
        try await pause(0.7)
        #expect(bench.log.count == 2) // once
    }

    @Test func anAnswerThatWasNotSentComesBack() async throws {
        let store = try await bench.ready("unsent", hold: 0.05)
        store.answer("thing:cabin", "Saturday works")
        try await until { store.draft?.step == .ready }
        store.sendDraft("My own words.")
        try await until { store.trouble == .unsent }
        #expect(store.draft?.text == "My own words.")
        // An answer that was dropped can't be sent, nor one without text.
        store.sendDraft("  ")
        store.dropDraft()
        store.sendDraft("Again")
        try await pause(0.4)
        #expect(bench.log.filter { $0.hasPrefix("send") }.count == 1)
    }

    // Any mail can be answered or passed on, but only the message that was on the screen.
    @Test func anyMailCanBeAnsweredByHandAndPassedOn() async throws {
        let store = try await bench.ready("answers", hold: 0.05)
        store.place = .all
        try await until { store.ids.contains("all:150") }
        store.open("all:150")
        #expect(!store.canForward) // it isn't here yet
        try await until { store.canForward && store.canAnswer }
        store.answerByHand()
        try await until { store.draft?.step == .ready }
        #expect(store.draft?.text == "")
        #expect(store.draft?.to == ["Maren Holt <maren@example.com>"])
        store.sendDraft(" ") // nothing in it
        #expect(store.held == nil)
        store.sendDraft("By hand")
        try await until { bench.log.count == 1 }
        #expect(bench.log[0].hasPrefix("reply 150@2"))
        #expect(bench.log[0].hasSuffix("| By hand"))

        store.open("all:150")
        try await until { store.canForward }
        store.forward()
        store.sendDraft("") // to nobody
        #expect(store.held == nil)
        var draft = try #require(store.draft)
        draft.to = ["sam@example.com"]
        store.sendDraft(draft)
        #expect(store.held?.draft?.kind == .forward)
        #expect(store.ids.contains("all:150"))
        try await until { bench.log.count == 2 }
        #expect(bench.log[1].hasPrefix("forward 150@2"))
        #expect(bench.log[1].contains(" sam@example.com "))
    }

    @Test func aNewLetterIsWrittenPutAwayTakenBackAndSent() async throws {
        let store = try await bench.ready("answers", hold: 0.3)
        store.compose()
        try await until { !store.people.isEmpty }
        #expect(store.draft?.from == "me@example.com")
        var draft = try #require(store.draft)
        #expect(Store.lacking(draft) == .people)
        draft.to = ["Ann"]
        #expect(Store.lacking(draft) == .address("Ann"))
        draft.to = ["Ann <ann@example.com>"]
        #expect(Store.lacking(draft) == .subject)
        store.write("the boat is ready", draft)
        #expect(store.draft?.step == .writing)
        try await until { store.draft?.step == .ready }
        #expect(store.draft?.to == ["Ann <ann@example.com>"])
        #expect(store.draft?.subject == "About that")
        draft = try #require(store.draft)
        draft.text = "My words"
        store.dropDraft(draft)
        #expect(store.draft == nil && store.held == nil)
        store.undo()
        #expect(store.draft?.text == "My words")
        #expect(store.dropped == nil)
        store.sendDraft(draft)
        store.undo()
        #expect(store.draft == draft)
        try await pause(0.5)
        #expect(bench.log == ["write Ann <ann@example.com> the boat is ready"])
        store.sendDraft(draft)
        try await until { bench.log.count == 2 }
        #expect(bench.log[1] == "compose Ann <ann@example.com> About that | My words")
        store.compose()
        store.dropDraft(store.draft) // nothing was written, so there's nothing to keep
        #expect(store.dropped == nil)
    }

    // A letter that wasn't sent doesn't write over the one that's being written.
    @Test func whatWasNotSentWaitsForWhatIsBeingWritten() async throws {
        let store = try await bench.ready("unsent", hold: 0.05)
        store.compose()
        var draft = try #require(store.draft)
        (draft.to, draft.subject, draft.text) = (["ann@example.com"], "One", "First")
        store.sendDraft(draft)
        store.compose()
        try await until { store.trouble == .unsent }
        #expect(store.draft?.text == "")
        store.dropDraft()
        #expect(store.draft?.text == "First")
        store.write("something else", draft)
        try await until { store.draft?.step == .ready }
        #expect(store.draft?.failed == true)
        #expect(store.draft?.text == "First")
    }

    @Test func picturesComeWithTheMail() async throws {
        let store = try await bench.ready("answers")
        store.open("thing:cabin")
        try await until { store.letter?.mails[0].files.first?.data != nil }
        let files = try #require(store.letter?.mails[0].files)
        #expect(files.count == 2)
        #expect(files[0].data?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
        #expect(!files[1].isPicture && files[1].data == nil)
    }

    @Test func addresses() {
        for good in ["ann@example.com", "Ann <ann@example.com>"] { #expect(Address.good(good), "\(good)") }
        for bad in ["", "Ann", "ann@", "@example.com", "ann@example", "-a@example.com", "a b@example.com", "Ann <ann>", "a@b@example.com"] { #expect(!Address.good(bad), "\(bad)") }
        #expect(Address.split("Ann <a@example.com>, b@example.com,") == ["Ann <a@example.com>", "b@example.com"])
        #expect(Person(name: "Lee, Ann", email: "a@example.com").full == "Lee Ann <a@example.com>")
    }

    @Test func whoOwesAnAnswerForDaysNeedsYou() async throws {
        let store = try await bench.ready("answers")
        #expect(store.row("thing:roof-quote")?.state == .needs)
        #expect(store.row("thing:roof-quote")?.chase == "Sam")
        #expect(store.row("thing:keys")?.state == .moving)
        #expect(store.watching.contains("Kim is bringing the keys"))
    }

    // Agents and pull requests are things too, but they aren't mail.
    @Test func notOnlyMailIsOnTheList() async throws {
        let store = try await bench.ready("answers", hold: 0.05)
        var pages: [URL] = []
        store.openPage = { pages.append($0) }
        let (agent, pull) = ("thing:x:agent-1", "thing:x:github-ann/kit-5")
        try await until { store.ids.contains(agent) && store.ids.contains(pull) }
        #expect(!store.ids.contains("thing:x:agent-2")) // silent for days
        #expect(store.row(pull)?.state == .trouble)
        store.open(pull)
        #expect(pages.count == 1)
        #expect(store.letter == nil)
        store.open(agent)
        try await until { bench.log.contains("go block:1") }
        store.answer(agent, "hello")
        #expect(store.draft == nil)
        store.decide(.delete, pull) // can't be
        #expect(store.ids.contains(pull))
        store.decide(.seen, pull)
        #expect(!store.ids.contains(pull))
        try await until { bench.log.contains { $0.hasPrefix("seen x:github") } }
        #expect(!bench.log.contains { $0.hasPrefix("draft") })
    }

    @Test func rulesAreKeptAndForgotten() async throws {
        let store = bench.store()
        store.teach("  ")
        store.teach("Receipts are never news", about: "The \"Shop\"")
        try await until { store.rules == ["Receipts are never news (said about mail from \"The Shop\")"] }
        store.forget(0)
        try await until { store.rules == [] }
    }

    // On a short page the least important folds first, and what needs you never does.
    @Test func theListKeepsToOnePage() async throws {
        let store = try await bench.ready()
        let whole = store.ids
        store.setPage(lines: 200, columns: 100)
        #expect(store.ids == whole)
        store.setPage(lines: 28, columns: 100)
        #expect(store.ids.contains("fold:quiet"))
        #expect(!store.ids.contains("heading:quiet"))
        #expect(store.ids.contains("thing:refund"))
        #expect(store.row("fold:quiet")?.marks.count == 3)
        #expect(store.row("fold:quiet")?.holds.count == 2)
        store.setPage(lines: 3, columns: 100)
        #expect(store.ids.contains("fold:done"))
        for stays in ["thing:cabin", "thing:bill-power", "thing:package-boots", "thing:mail-6"] { #expect(store.ids.contains(stays)) }
        #expect(store.counts[.quiet] == 3)
        #expect(store.row("thing:package-boots")?.brief == true)
        #expect(store.row("thing:cabin")?.brief == false)
        #expect(store.row("thing:bill-power")?.brief == false)
        // Opening one shows what it holds, and squeezes nothing else.
        store.toggle("quiet")
        #expect(store.ids.contains("fold:offer"))
        store.toggle("offer")
        #expect(store.ids.contains("mail:10"))
        store.setPage(lines: 200, columns: 100)
        #expect(store.ids.contains("heading:quiet"))
    }

    @Test func signInsAreOneQuestion() async throws {
        let store = try await bench.ready("access")
        #expect(store.row("fold:access")?.state == .unknown)
        #expect(store.row("fold:access")?.marks.count == 2)
        // One that looks wrong is never in there.
        #expect(store.row("thing:bank-signin")?.state == .trouble)
        store.toggle("access")
        #expect(store.row("mail:12")?.title == "Sign-in from Phoenix")

        let other = try await bench.ready("access-one")
        #expect(!other.ids.contains("fold:access"))
        #expect(other.row("thing:mail-11")?.title == "An app got access to your calendar")
    }

    @Test func whatIsDecidedWaitsAndCanBeUndone() async throws {
        let store = try await bench.ready(hold: 0.5)
        store.decide(.delete, "thing:package-boots")
        #expect(store.held?.marks.count == 2)
        #expect(!store.ids.contains("thing:package-boots"))
        store.undo()
        #expect(store.ids.contains("thing:package-boots"))
        try await pause(0.7)
        #expect(bench.log == [])

        // Another decision sends the first; the last goes after the wait.
        store.decide(.seen, "thing:package-boots")
        store.decide(.delete, "heading:quiet")
        try await until { bench.log.count == 2 }
        #expect(bench.log == ["seen 2 5", "delete 1 10 9"])
        #expect(store.trouble == nil)
    }

    // What needs a person, went wrong or is under way stays, and nothing is deleted.
    @Test func lettingGoTakesOnlyWhatIsDoneOrQuiet() async throws {
        let store = try await bench.ready(hold: 0.3)
        store.letGo()
        #expect(store.ids == ["heading:needs", "thing:cabin", "heading:trouble", "thing:bill-power", "heading:moving", "thing:package-boots", "heading:unknown", "thing:mail-6"])
        #expect(store.idle.isEmpty)
        store.undo()
        #expect(store.idle.count == 5)
        #expect(store.ids.contains("fold:offer"))
        store.letGo()
        try await until { !bench.log.isEmpty }
        #expect(bench.log == ["seen 7 8 1 10 9"])
    }

    @Test func onlyWhatMayBeClearedIs() async throws {
        let store = try await bench.ready("slow", hold: 0)
        #expect(store.ids.contains("fold:new"))
        #expect(store.sorting)
        for id in ["fold:new", "heading:new", "heading:moving", "nothing"] { store.decide(.delete, id) }
        store.decide(.send, "thing:refund")
        #expect(store.held == nil)
        try await pause(0.2)
        #expect(bench.log == [])
    }

    @Test func whatHeyRefusesComesBack() async throws {
        let store = try await bench.ready("refuse", hold: 0)
        store.decide(.delete, "thing:refund")
        try await until { store.trouble == .undone }
        #expect(store.ids.contains("thing:refund"))
        // The helper leaves a thread alone that has news.
        let other = try await bench.ready(hold: 0)
        other.decide(.delete, "thing:bill-power")
        try await until { other.trouble == .news }
        #expect(other.ids.contains("thing:bill-power"))
    }

    @Test func quittingSendsWhatWasDecided() async throws {
        let store = try await bench.ready()
        store.decide(.delete, "thing:refund")
        await store.finish()
        #expect(bench.log == ["delete 7"])
    }

    @Test func aMissingHelperIsSaid() async throws {
        let store = bench.store(path: bench.folder.path + "/none")
        store.refresh()
        try await until { store.trouble == .helper }
        #expect(!store.loaded)
        await store.finish()
    }

    // It prints one line, then waits to be stopped, as `hey watch` does. It's gone
    // when Smew is, and what others write is noticed.
    @Test func newsIsFetchedAndTheWatcherStops() async throws {
        let store = bench.store("answers")
        let (pid, state) = (bench.folder.appending(path: "pid"), bench.folder.appending(path: "smew").path)
        let news = News(store, command: ["bash", "-c", "echo $$ > '\(pid.path)'; echo '{\"change\":\"ready\"}'; exec sleep 60"], state: state)
        try await until { store.loaded && store.following }
        let watcher = try #require(Int32(String(contentsOf: pid, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(kill(watcher, 0) == 0)
        try await pause(1.2)
        let before = try #require(store.checked)
        try Data("{}".utf8).write(to: URL(filePath: state + "/verdicts.json"), options: .atomic)
        try await until { store.checked != before }
        news.stop()
        try await until { kill(watcher, 0) != 0 }
    }

    @Test func openingReadsEveryThread() async throws {
        let store = try await bench.ready()
        store.open("thing:package-boots")
        try await until { store.letter?.mails.allSatisfy(\.here) == true }
        #expect(store.letter?.mails[0].title == "Out for delivery")
        #expect(store.letter.map { String($0.mails[1].parts[0].text.characters).contains("Hello from 105") } == true)
        store.open("thing:bill-power")
        try await until { store.letter?.mails[0].failed == true }
        #expect(bench.log.isEmpty) // reading marks nothing as seen
        store.place = .all
        try await until { store.ids.contains("all:150") }
        #expect(!store.ids.contains("heading:needs"))
        store.open("all:150")
        try await until { store.letter?.mails[0].here == true }
        #expect(store.letter?.mails[0].title == "An old letter")
    }

    @Test func mailIsNeverMarkup() {
        let text = linked("<img src=\"https://x.example/t\"> a & b\nhttps://shop.example/" + String(repeating: "a", count: 80)
            + "?t=1&u=\"2, (http://a.example). javascript:alert(1) **b**")
        let shown = String(text.characters)
        #expect(shown.contains("<img src=\"x.example/t\"> a & b\nshop.example/aaa"))
        #expect(shown.contains("(a.example). javascript:alert(1) **b**"))
        let links = text.runs.compactMap(\.link)
        #expect(links.count == 3)
        #expect(links.allSatisfy { $0.scheme == "http" || $0.scheme == "https" })
        #expect(links[1].absoluteString.hasSuffix("?t=1&u="))
    }
}
