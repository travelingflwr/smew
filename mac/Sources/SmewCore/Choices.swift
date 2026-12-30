#if os(macOS)
import Foundation
import Observation

/// What the owner chose: whose rows come on the page, which Claude does what, and how
/// much it may cost in a day.
public struct Choices: Codable, Equatable, Sendable {
    public enum Model: String, Codable, CaseIterable, Sendable {
        case haiku, sonnet, opus
        var id: String {
            switch self {
            case .haiku: "claude-haiku-5-5"
            case .sonnet: "claude-sonnet-5-6"
            case .opus: "claude-opus-5-6"
            }
        }
    }
    public var mail = true
    public var sorter = Model.sonnet
    public var writer = Model.sonnet
    /// Dollars a day. New mail waits unsorted above it.
    public var limit = 2.0
    /// The day the owner said to go on anyway.
    var anyway = ""
    public var github = true
    public var agents = true
    public var others = true
    /// The programs that asked to be on the page, and the answer.
    public var programs: [String: Bool] = [:]

    public init() {}
    /// A file from an older or newer Smew still counts for what it says.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mail = c.get(.mail, or: mail)
        sorter = c.get(.sorter, or: sorter)
        writer = c.get(.writer, or: writer)
        limit = c.get(.limit, or: limit)
        anyway = c.get(.anyway, or: anyway)
        github = c.get(.github, or: github)
        agents = c.get(.agents, or: agents)
        others = c.get(.others, or: others)
        programs = c.get(.programs, or: programs)
    }

    /// One of them, by its name. Anything it doesn't know changes nothing.
    mutating func set(_ what: String, _ to: String) -> Bool {
        let on = to == "on"
        switch what {
        case "mail": mail = on
        case "github": github = on
        case "agents": agents = on
        case "others": others = on
        case "sorter": guard let model = Model(rawValue: to) else { return false }; sorter = model
        case "writer": guard let model = Model(rawValue: to) else { return false }; writer = model
        case "limit": guard let dollars = Double(to), dollars.isFinite, (0...100).contains(dollars) else { return false }; limit = dollars
        case "anyway": anyway = Self.day(Date())
        case _ where what.hasPrefix("program:"): programs[String(what.dropFirst(8))] = on
        default: return false
        }
        return true
    }
    static func day(_ at: Date) -> String { at.formatted(.iso8601.year().month().day().dateSeparator(.dash)) }
}

/// Keeps to what the owner chose, for whoever asks: the window, a phone, another computer.
public actor Chooser: Helper {
    private let helper: @Sendable (Choices.Model?) -> any Helper
    private let file: URL
    /// Hears of every list and of every mail that's opened, to decide what may interrupt.
    private let gate: Interruptions?
    /// Conversations in Messages, if there are any.
    private let texts: Texts?
    public private(set) var choices: Choices
    /// Nothing was chosen yet, so what is there already may stay.
    private var fresh: Bool
    private var checked: Date?
    private var mailFailed = false
    private var pulls = 0, running = 0
    private var left: [String: Int] = [:]

    /// `helper` is the one that uses that model, or the usual one.
    public init(file: URL, gate: Interruptions? = nil, texts: Texts? = nil, helper: @escaping @Sendable (Choices.Model?) -> any Helper) {
        (self.file, self.gate, self.texts, self.helper) = (file, gate, texts, helper)
        let kept = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) }
        choices = kept ?? Choices()
        fresh = kept == nil
    }

    public func ask(_ words: [String], input: Data, timeout: TimeInterval) async -> Reply {
        // A conversation is asked for like a thread, but it isn't in HEY.
        if let texts, words.count > 1, words.dropFirst().contains(where: Texts.isText) {
            if words[0] == "seen" || words[0] == "delete" {
                let (theirs, rest) = (words.dropFirst().filter(Texts.isText), words.dropFirst().filter { !Texts.isText($0) })
                let done = await texts.ask([words[0]] + theirs, input: input, writer: helper(choices.writer))
                return rest.isEmpty ? done : await ask([words[0]] + rest, input: input, timeout: timeout)
            }
            if words[0] == "read", let topic = Int(words[1]) { await gate?.opened(topic: topic) }
            return await texts.ask(words, input: input, writer: helper(choices.writer))
        }
        func pass(_ model: Choices.Model? = nil) async -> Reply { await helper(model).ask(words, input: input, timeout: timeout) }
        switch words.first {
        case "list", "all":
            let reply = choices.mail ? await pass() : Self.said(["items": []])
            if words != ["list"] { return reply }
            guard case .said(let data) = reply else { mailFailed = true; return reply }
            if choices.mail { (checked, mailFailed) = (Date(), false) }
            return await whole(data)
        case "sort":
            if await !stopped() {
                let sorter = helper(choices.sorter)
                async let read = texts?.sort(sorter) ?? true
                let reply = choices.mail ? await pass(choices.sorter) : Self.said(["items": []])
                let done = await read
                guard case .said(let data) = reply, done else { return .failed }
                return await whole(data)
            }
            // It says so, and what is there stays as it is.
            guard case .said(let data) = await ask(["list"], input: Data(), timeout: 30),
                  var list = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failed }
            list["waits"] = true
            return Self.said(list)
        case "read":
            if words.count == 2, let topic = Int(words[1]) { await gate?.opened(topic: topic) }
            return await pass()
        case "draft", "write": return await pass(choices.writer)
        case "github":
            if !choices.github { pulls = 0; return Self.said(["things": []]) }
            let reply = await pass()
            if case .said(let data) = reply { pulls = Self.things(data).count }
            return reply
        case "around":
            guard case .said(let data) = await pass() else { return .failed }
            return Self.said(["things": welcome(Self.things(data))])
        case "seen", "delete":
            // Clearing the question is a no. The helper knows nothing of it.
            let asked = words.dropFirst().filter { $0.hasPrefix(Self.asking) }
            if asked.isEmpty { return await pass() }
            for one in asked { choices.programs[String(one.dropFirst(Self.asking.count).prefix { $0 != "@" })] = false }
            keep()
            let rest = [words[0]] + words.dropFirst().filter { !$0.hasPrefix(Self.asking) }
            if rest.count == 1 { return Self.said(["done": asked, "kept": []]) }
            return await helper(nil).ask(rest, input: input, timeout: timeout)
        default: return await pass()
        }
    }

    /// Mail and conversations as one list, newest first.
    private func whole(_ data: Data) async -> Reply {
        var out = data
        if let texts, await texts.on, var list = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let more = try? JSONEncoder().encode(await texts.items()), let items = (try? JSONSerialization.jsonObject(with: more)) as? [[String: Any]] {
            let when = { (one: [String: Any]) in date(one["at"] as? String ?? "") ?? .distantPast }
            list["items"] = ((list["items"] as? [[String: Any]] ?? []) + items).map { (when($0), $0) }.sorted { $0.0 > $1.0 }.map(\.1)
            list["left"] = (list["left"] as? Int ?? 0) + (await texts.left())
            out = (try? JSONSerialization.data(withJSONObject: list)) ?? data
        }
        await gate?.look(out)
        return .said(out)
    }

    private static let asking = "x:ask-"

    /// Only those who may be there. A new one is a question first.
    private func welcome(_ things: [[String: Any]]) -> [[String: Any]] {
        let who = { (thing: [String: Any]) -> String in
            let name = (thing["who"] as? String ?? "").filter { $0 != "@" }
            return name.isEmpty ? (thing["id"] as? String ?? "").replacing("x:file-", with: "").filter { $0 != "@" } : name
        }
        let files = things.filter { $0["source"] as? String == "file" }
        if fresh {
            for one in files { choices.programs[who(one)] = true }
            fresh = false
            keep()
        }
        running = things.count { $0["source"] as? String == "agent" }
        left = Dictionary(grouping: files, by: who).mapValues(\.count)
        var out = things.filter { thing in
            switch thing["source"] as? String {
            case "agent": choices.agents
            case "file": choices.others && choices.programs[who(thing)] == true
            default: true
            }
        }
        if !choices.others { return out }
        for name in left.keys.sorted() where choices.programs[name] == nil {
            out.append(["id": Self.asking + name, "source": "ask", "state": "needs", "title": "Let “\(name)” add to this page?",
                        "detail": "Say yes or no in Smew's settings on the Mac, under Sources.", "who": "Smew", "why": "It's a program that wasn't here before", "at": ""])
        }
        return out
    }

    private struct Run: Decodable { var at: String; var usd: Double }
    private struct Spent: Decodable { var runs: [Run] }
    /// What each of the last seven days cost, today last.
    private func week() async -> [Double] {
        guard case .said(let data) = await helper(nil).ask(["costs"], input: Data(), timeout: 10) else { return [] }
        let runs = (try? JSONDecoder().decode(Spent.self, from: data))?.runs ?? []
        var days = [Double](repeating: 0, count: 7)
        let today = Calendar.current.startOfDay(for: Date())
        for run in runs {
            guard let at = date(run.at), let ago = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: at), to: today).day, (0..<7).contains(ago) else { continue }
            days[6 - ago] += run.usd
        }
        return days
    }
    private func stopped() async -> Bool {
        if choices.anyway == Choices.day(Date()) { return false }
        return (await week().last ?? 0) >= choices.limit
    }

    private func keep() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(choices).write(to: file, options: .atomic)
    }

    /// For the settings window. `words` are empty, or a name and what it becomes.
    func now(_ words: [String]) async -> (Chosen.Now, changed: Bool) {
        var changed = false
        if words.count == 2, choices.set(words[0], words[1]) {
            changed = true
            keep()
        } else if words.count == 2, let texts {
            changed = await texts.set(words[0], words[1])
        }
        let days = await week()
        return (Chosen.Now(choices: choices, checked: checked, mailFailed: mailFailed, week: days, waits: await stopped(),
                             pulls: pulls, agents: running, left: left, texts: await texts?.now()), changed)
    }

    private static func things(_ data: Data) -> [[String: Any]] {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["things"] as? [[String: Any]] ?? []
    }
    private static func said(_ what: [String: Any]) -> Reply { (try? JSONSerialization.data(withJSONObject: what)).map(Reply.said) ?? .failed }
}

/// The settings as the window sees them. The server keeps them.
@MainActor @Observable public final class Chosen {
    public struct Now: Codable, Sendable {
        public var choices: Choices
        public var checked: Date?
        public var mailFailed: Bool
        public var week: [Double]
        /// Today's limit is reached, so new mail waits.
        public var waits: Bool
        public var pulls, agents: Int
        /// Which programs have something, and how much.
        public var left: [String: Int]
        public var texts: Texts.Now?
        /// Those who still wait for an answer.
        public var asking: [String] { left.keys.filter { choices.programs[$0] == nil }.sorted() }
    }
    public private(set) var now: Now?
    @ObservationIgnored private let server: any Helper
    @ObservationIgnored private var number = 0
    public init(_ server: any Helper) { self.server = server }

    public func look() { ask([]) }
    public func set(_ what: String, _ to: String) { ask([what, to]) }
    public func set(_ what: String, _ on: Bool) { ask([what, on ? "on" : "off"]) }

    private func ask(_ what: [String]) {
        number += 1
        let mine = number
        Task {
            guard case .said(let data) = await server.ask(["settings"] + what, input: Data(), timeout: 15), mine == number,
                  let new = try? JSONDecoder().decode(Now.self, from: data) else { return }
            now = new
        }
    }
}
#endif
