import Foundation
import Network
import Testing
@testable import SmewCore

/// A phone and a Mac on one computer, over the same wire they'd use on Tailscale.
@MainActor @Suite struct LinkTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "smew-link-" + UUID().uuidString)
    let mail = MadeUpHelper()
    static var ports: UInt16 = 47400 + UInt16.random(in: 0..<900)

    func door(port: UInt16? = nil) -> (Phones, UInt16) {
        Self.ports += 1
        let port = port ?? Self.ports
        return (Phones(helper: OneSorter(mail), file: folder.appending(path: "phones.json"), name: "Test Mac", port: port, madeUp: true, address: { "127.0.0.1" }), port)
    }
    func paired(_ phones: Phones, _ name: String = "Test Phone") async throws -> Mac {
        phones.add()
        try await until { phones.door == .open }
        return try await Mac.pair(try #require(phones.invite), as: name)
    }
    func said(_ reply: Reply) -> Bool { if case .said = reply { true } else { false } }
    func away(_ reply: Reply) -> Data? { if case .away(let data, _) = reply { data ?? Data() } else { nil } }

    @Test func nothingListensUntilAPhoneIsAskedFor() async throws {
        let (phones, port) = door()
        #expect(phones.door == .shut)
        await #expect(throws: (any Error).self) { try await Wire(host: "127.0.0.1", port: port, key: Key(id: "x", key: Wire.newKey())).open(within: 2) }
    }

    @Test func aCodeWorksOnceAndIsSwappedForAnotherKey() async throws {
        let (phones, _) = door()
        phones.add()
        try await until { phones.door == .open }
        let invite = try #require(phones.invite)
        let mac = try await Mac.pair(invite, as: "Test Phone")
        #expect(mac.key != invite.key && mac.id != invite.id && mac.name == "Test Mac" && mac.madeUp)
        #expect(phones.phones.map(\.name) == ["Test Phone"] && phones.invite == nil)
        try await until { phones.door == .open }
        await #expect(throws: (any Error).self) { try await Mac.pair(invite, as: "Somebody else") }
        #expect(phones.phones.count == 1)
        #expect(said(await MacHelper(mac).ask(["list"], input: Data(), timeout: 5)))
        let mode = try FileManager.default.attributesOfItem(atPath: folder.path + "/phones.json")[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test(.enabled(if: Tailnet.address() != nil, "Tailscale is off")) func itWorksOnTailscaleAndNowhereElse() async throws {
        Self.ports += 1
        let phones = Phones(helper: mail, file: folder.appending(path: "phones.json"), name: "Test Mac", port: Self.ports, madeUp: true)
        phones.add()
        try await until { phones.door == .open }
        var invite = try #require(phones.invite)
        #expect(Tailnet.contains(invite.host))
        invite.host = "127.0.0.1"
        await #expect(throws: (any Error).self) { try await Mac.pair(invite, as: "Not by Tailscale") }
        let mac = try await Mac.pair(try #require(phones.invite), as: "Test Phone")
        try await until { phones.door == .open }
        #expect(said(await MacHelper(mac).ask(["list"], input: Data(), timeout: 5)))
    }

    @Test func aCodeRunsOut() async throws {
        let (phones, _) = door()
        phones.add(for: 0.3)
        let invite = try #require(phones.invite)
        try await until { phones.invite == nil }
        #expect(phones.door == .shut)
        await #expect(throws: (any Error).self) { try await Mac.pair(invite, as: "Late") }
    }

    @Test func aWrongKeyGetsNoAnswer() async throws {
        let (phones, _) = door()
        var mac = try await paired(phones)
        mac.key = Wire.newKey()
        #expect(away(await MacHelper(mac).ask(["list"], input: Data(), timeout: 3)) != nil)
        #expect(phones.here.isEmpty)
    }

    @Test func twoPhonesAndOneIsRemoved() async throws {
        let (phones, _) = door()
        let (one, two) = (MacHelper(try await paired(phones, "One")), MacHelper(try await paired(phones, "Two")))
        #expect(said(await one.ask(["list"], input: Data(), timeout: 5)))
        #expect(said(await two.ask(["list"], input: Data(), timeout: 5)))
        phones.remove(try #require(phones.phones.first { $0.name == "One" }).id)
        try await until { phones.door == .open && phones.here.count == 1 }
        #expect(away(await one.ask(["seen", "1@1"], input: Data(), timeout: 3)) != nil)
        #expect(said(await two.ask(["list"], input: Data(), timeout: 5)))
        #expect(await mail.log.isEmpty)
    }

    @Test func aPhoneDoesWhatAStoreAsks() async throws {
        let (phones, _) = door()
        var acted = 0
        phones.acted = { acted += 1 }
        let store = Store(helper: MacHelper(try await paired(phones)))
        store.holdTime = 0.1
        store.refresh()
        try await until { store.loaded && store.rows.count > 5 }
        try await until { store.ids.contains("thing:x:github-1") && store.ids.contains("thing:x:agent-1") }
        let row = try #require(store.rows.first { $0.canClear })
        store.decide(.seen, row.id)
        try await until { acted == 1 }
        #expect(await mail.log.count == 1)
        #expect(store.trouble == nil)
    }

    @Test func newsReachesAPhone() async throws {
        let (phones, _) = door()
        let mac = try await paired(phones)
        let (heard, tell) = AsyncStream.makeStream(of: Heard.self)
        let helper = MacHelper(mac) { tell.yield($0) }
        await helper.stay(true)
        var next = heard.makeAsyncIterator()
        #expect(await next.next() == .up)
        phones.tell()
        #expect(await next.next() == .mail)
        phones.tell(mail: false)
        #expect(await next.next() == .around)
        phones.stop()
        #expect(await next.next() == .down)
        await helper.stay(false)
    }

    @Test func withoutTheMacTheLastPageStaysAndNothingIsDone() async throws {
        let (phones, _) = door()
        let helper = MacHelper(try await paired(phones), last: folder.appending(path: "last"))
        let store = Store(helper: helper)
        store.holdTime = 0.1
        store.refresh()
        try await until { store.loaded && store.rows.count > 5 }
        phones.stop()
        try await until { phones.here.isEmpty }
        let again = Store(helper: helper)
        again.holdTime = 0.1
        again.refresh()
        try await until { again.loaded }
        #expect(again.trouble == .away)
        let row = try #require(again.rows.first { $0.canClear })
        again.decide(.delete, row.id)
        #expect(again.row(row.id) == nil)
        try await until { again.row(row.id) != nil } // it's back, since nobody did it
        #expect(again.trouble != nil)
        #expect(await mail.log.isEmpty)
    }

    @Test func aMacThatStartsAgainKnowsItsPhones() async throws {
        let (first, port) = door()
        let helper = MacHelper(try await paired(first))
        #expect(said(await helper.ask(["list"], input: Data(), timeout: 5)))
        first.stop()
        try await until { first.here.isEmpty }
        let (second, _) = door(port: port)
        try await until { second.door == .open }
        #expect(said(await helper.ask(["list"], input: Data(), timeout: 5)))
    }

    @Test func onlyMailCanBeAskedFor() {
        for good in [["list"], ["sort"], ["read", "12"], ["draft", "12"], ["send", "1@2"], ["seen", "1@2", "x:a"], ["rule"], ["forget", "0"],
                     ["envelope", "12"], ["reply", "1@2"], ["forward", "1@2"], ["compose"], ["write"], ["people"], ["files", "12"], ["file", "1:a-b"]] {
            #expect(Phones.limit(good) != nil, "\(good)")
        }
        for bad in [[], ["go", "block:1"], ["read", "../x"], ["read"], ["read", ""], ["draft", "-1"], ["list", "x"], ["send"], ["send", "1", "2"], ["seen"], ["--help"],
                    ["file", "--output"], ["file"], ["forward", "--to=a@b.c"], ["compose", "x"], ["files", "../x"]] {
            #expect(Phones.limit(bad) == nil, "\(bad)")
        }
    }

    @Test func onlyACodeFromTheOwnNetworkCounts() throws {
        func code(_ host: String) -> URL { Invite(name: "Mac & co", host: host, port: 47377, id: "a", key: Data(repeating: 7, count: 32)).url }
        let read = try #require(Invite(code("100.100.1.2")))
        #expect(read.name == "Mac & co" && read.key == Data(repeating: 7, count: 32) && read.port == 47377)
        for host in ["8.8.8.8", "100.128.0.1", "100.63.0.1", "192.168.1.2", "example.com", "127.0.0.1", ""] { #expect(Invite(code(host)) == nil, "\(host)") }
        #expect(Invite(try #require(URL(string: "smew://pair?host=100.100.1.2&port=1&id=a&key=zz"))) == nil)
    }

    @Test func mailIsSortedOnceForEverybody() async throws {
        actor Slow: Helper {
            var runs = 0
            func ask(_: [String], input _: Data, timeout _: TimeInterval) async -> Reply {
                runs += 1
                try? await Task.sleep(for: .seconds(0.3))
                return .said(Data())
            }
        }
        let slow = Slow()
        let one = OneSorter(slow)
        async let a = one.ask(["sort"], input: Data(), timeout: 5)
        async let b = one.ask(["sort"], input: Data(), timeout: 5)
        _ = await (a, b)
        #expect(await slow.runs == 1)
    }
}
