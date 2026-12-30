import Foundation
import SQLite3
import Testing
@testable import SmewCore

/// Keeps what Claude was given, and answers for it.
private actor Heard {
    var all: [(words: [String], input: String)] = []
    func add(_ words: [String], _ input: Data) { all.append((words, String(decoding: input, as: UTF8.self))) }
}
private struct Fake: Helper {
    let heard: Heard
    func ask(_ words: [String], input: Data, timeout: TimeInterval) async -> Reply {
        await heard.add(words, input)
        if words == ["draft-text"] { return .said(Data(#"{"text":"Peas!"}"#.utf8)) }
        if words == ["list"] || words == ["sort"] { return .said(Data(#"{"items":[],"left":0}"#.utf8)) }
        let asked = ((try? JSONSerialization.jsonObject(with: input)) as? [String: Any])?["threads"] as? [[String: Any]] ?? []
        let verdicts = asked.map { ["topic": $0["topic"]!, "status": "needs", "what": "Bread or peas?", "detail": "", "when": "", "thing": "duck", "kind": "", "why": "", "waiting": "", "interrupt": "", "sure": true, "answers": ["Peas"]] as [String: Any] }
        return .said(try! JSONSerialization.data(withJSONObject: ["verdicts": verdicts]))
    }
}
private final class Box: @unchecked Sendable {
    var chats: [Chat] = []
    var sent: [(String, Int)] = []
}

@Suite struct TextsTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "smew-texts-\(UUID().uuidString)/texts.json")
    private let heard = Heard(), box = Box()
    private var fake: Fake { Fake(heard: heard) }
    private static let duck = Interruptions.Card(.init(id: "d", name: "Sir Quacksalot"), emails: ["quack@example.com"], numbers: ["(505) 555-0100"])

    private func texts(_ cards: [Interruptions.Card] = [duck], on: Bool = true) async -> Texts {
        let texts = Texts(file: file, helper: fake, rest: -99)
        let box = box
        await texts.use(TextLine(chats: { _ in box.chats }, send: { text, chat in box.sent.append((text, chat.id)); return true }), .with(cards))
        if on { _ = await texts.set("texts", "on") }
        return texts
    }
    private func chat(_ id: Int = 1, _ from: String = "+15055550100", _ says: String..., before: String? = nil) -> Chat {
        let old = before.map { [Chat.Message(from: from, at: Date() - 9999, text: $0)] } ?? []
        return Chat(id: id, guid: "g\(id)", people: [from], messages: old + says.enumerated().map { .init(from: from, at: Date() + Double($0.offset), text: $0.element, read: false) })
    }
    private func given() async -> String { await heard.all.map(\.input).joined() }

    @Test func offUntilItsTurnedOn() async {
        box.chats = [chat(1, "+15055550100", "Hello")]
        let texts = await texts(on: false)
        #expect(await texts.items().isEmpty)
        #expect(await texts.sort(fake))
        #expect(await heard.all.isEmpty)
        #expect(await texts.now().on == false)
    }

    @Test func onlyWhatIsNewIsReadAndWithoutNumbers() async {
        let texts = await texts()
        box.chats = [chat(1, "+15055550100", "Bread or peas", before: "an old secret")]
        #expect(await texts.items().first?.verdict.what == "Sir Quacksalot wrote")
        #expect(await texts.sort(fake))
        let given = await given()
        #expect(given.contains("Bread or peas") && given.contains("Sir Quacksalot"))
        #expect(!given.contains("secret") && !given.contains("5550100"))
        let one = await texts.items().first
        #expect(one?.verdict.what == "Bread or peas?" && one?.verdict.thing == "" && one?.source == "text")
        #expect(await texts.left() == 0)
    }

    @Test func codesStrangersAndTheKeptNeverGoToClaude() async {
        let texts = await texts()
        #expect(await texts.set("private", "d"))
        box.chats = [chat(1, "+15055550100", "Only for you"), chat(2, "+15055550999", "You won"), chat(3, "72345", "Your code is 123456")]
        #expect(await texts.sort(fake))
        #expect(await heard.all.isEmpty)
        let all = await texts.items()
        #expect(all.map(\.verdict.status) == ["needs", "quiet", "quiet"])
        #expect(!all[2].title.contains("123456") && !all[2].verdict.detail.contains("123456"))
        // Nor when an answer is written.
        guard case .said(let data) = await texts.ask(["draft", "\(all[0].topic)"], input: Data("Peas".utf8), writer: fake) else { Issue.record("no draft"); return }
        #expect(String(decoding: data, as: UTF8.self).contains("Peas"))
        #expect(await heard.all.isEmpty)
    }

    @Test func theKeptStayKeptWithoutContactsAndAfterARestart() async {
        _ = await texts().set("private", "d")
        let again = await texts([])
        _ = await again.set("strangers", "on")
        box.chats = [chat(1, "+15055550100", "Only for you")]
        #expect(await again.sort(fake))
        #expect(await heard.all.isEmpty)
        #expect(await again.now().kept.map(\.name) == ["Sir Quacksalot"])
    }

    @Test func aCodeInAConversationIsLeftOut() async {
        let texts = await texts()
        box.chats = [chat(1, "+15055550100", "the code is 4821", "are you coming?")]
        #expect(await texts.sort(fake))
        let given = await given()
        #expect(given.contains("coming") && !given.contains("4821"))
    }

    @Test func codes() {
        for code in ["Your code is 123456", "G-482913 is your Google verification code", "123-456 is your one-time passcode", "PIN: 4821"] { #expect(Texts.isCode(code), "\(code)") }
        for not in ["See you at 1730", "The code review is done", "It was $4500, says the pin seller", "Call 5055550100"] { #expect(!Texts.isCode(not), "\(not)") }
    }

    @Test func sentOnlyAsShownToWhomWasShown() async throws {
        let texts = await texts()
        box.chats = [chat(1, "+15055550100", "Bread or peas")]
        let one = try #require(await texts.items().first), mark = "\(one.id)@\(one.at)"
        func send(_ mark: String, _ to: String) async -> Bool { if case .said = await texts.ask(["send", mark], input: Data(#"{"text":"Peas","to":["\#(to)"],"cc":[],"subject":"","from":""}"#.utf8), writer: fake) { true } else { false } }
        #expect(await !send(mark, "+15055550999"))
        #expect(box.sent.isEmpty)
        _ = await send("\(one.id)@earlier", "Sir Quacksalot <+15055550100>") // something came meanwhile
        #expect(box.sent.isEmpty)
        #expect(await send(mark, "Sir Quacksalot <+15055550100>"))
        #expect(box.sent.map(\.0) == ["Peas"])
    }

    @Test func seenUntilSomethingNewComes() async throws {
        let texts = await texts()
        box.chats = [chat(1, "+15055550100", "Hello")]
        let one = try #require(await texts.items().first)
        _ = await texts.ask(["seen", "\(one.id)@\(one.at)"], input: Data(), writer: fake)
        #expect(await texts.items().isEmpty)
        box.chats[0].messages.append(.init(from: "+15055550100", at: Date() + 60, text: "Again", read: false))
        #expect(await texts.items().count == 1)
    }

    @Test func oneListWithTheMail() async {
        let texts = await texts()
        box.chats = [chat(1, "+15055550100", "Hello")]
        let fake = fake
        let chooser = Chooser(file: file.deletingLastPathComponent().appending(path: "s.json"), texts: texts) { _ in fake }
        guard case .said(let data) = await chooser.ask(["list"], input: Data(), timeout: 5) else { Issue.record("no list"); return }
        let list = try? JSONDecoder().decode(Listing.self, from: data)
        #expect(list?.items.count == 1 && list?.left == 1 && list?.items.first?.source == "text")
        _ = await chooser.ask(["read", "\(Texts.base + 1)"], input: Data(), timeout: 5)
        #expect(await heard.all.allSatisfy { $0.words != ["read", "\(Texts.base + 1)"] }) // HEY isn't asked about it
    }

    @Test func readsMessagesOwnFile() throws {
        let db = FileManager.default.temporaryDirectory.appending(path: "smew-\(UUID().uuidString).db").path
        var made: OpaquePointer?
        #expect(sqlite3_open(db, &made) == SQLITE_OK)
        // "Héllo" as Messages stores it when `text` is empty.
        let blob = "040B73747265616D747970656481E803840140848484084E53537472696E67019484012B06" + Data("Héllo".utf8).map { String(format: "%02X", $0) }.joined() + "8684"
        let at = Int64(Date().timeIntervalSinceReferenceDate * 1e9)
        #expect(sqlite3_exec(made, """
            create table chat(guid, display_name, is_filtered int, is_blackholed int);
            create table handle(id); create table chat_handle_join(chat_id int, handle_id int); create table chat_message_join(chat_id int, message_id int);
            create table message(text, attributedBody blob, date int, is_from_me int, is_read int, cache_has_attachments int, handle_id int, item_type int, associated_message_type int, date_retracted int);
            insert into chat values('g1', null, 0, 0), ('g2', '', 2, 0), ('g3', '', 0, 0); insert into handle values('+15055550100'), ('72345');
            insert into chat_handle_join values(1, 1), (2, 2), (3, 1);
            insert into message values(null, x'\(blob)', \(at), 0, 0, 0, 1, 0, 0, 0), ('mine', null, \(at + 1), 1, 0, 0, 0, 0, 0, 0), ('liked', null, \(at + 2), 0, 0, 0, 1, 0, 2001, 0),
                ('aside', null, \(at), 0, 0, 1, 2, 0, 0, 0), ('old', null, 5, 0, 1, 0, 1, 0, 0, 0);
            insert into chat_message_join values(1, 1), (1, 2), (1, 3), (2, 4), (3, 5);
            """, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(made)
        let chats = try #require(Messages.chats(since: Date() - 60, file: db)).sorted { $0.id < $1.id }
        #expect(chats.map(\.id) == [1, 2])
        #expect(chats[0].messages.map(\.text) == ["Héllo", "mine"] && chats[0].messages.map(\.from) == ["+15055550100", nil])
        #expect(chats[1].stranger && chats[1].messages[0].text == "aside (with a picture or a file)")
        #expect(Messages.chats(since: Date(), file: db + "-none") == nil)
    }

    @Test func sameNumber() {
        #expect(Handle.same("+1 (505) 555-0100", "5055550100") && Handle.same("A@b.c", "a@B.c"))
        #expect(!Handle.same("72345", "+15055572345") && !Handle.same("", "") && !Handle.same("5550100", "5055550100"))
    }
}
