#if os(macOS)
import Foundation

/// The part of Smew that's always there: it reads and sorts the mail, sends what was
/// decided, and lets the owner's windows and devices in. It draws nothing.
@MainActor public final class Server {
    /// The page as the server sees it, so that mail is sorted before anybody looks.
    public let store: Store
    public let phones: Phones
    public let interruptions: Interruptions
    public let socket: URL
    public let madeUp: Bool
    private var news: News?
    private let texts: Texts
    private var watch: TextWatch?
    private var later: Task<Void, Never>?
    /// How a message is sent, by the program that may.
    public var sendText: @MainActor @Sendable (String, Chat) async -> Bool = { _, _ in false }

    /// An app that's opened from the Finder isn't told where `hey` and `claude` are.
    private static let path = ["PATH": [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")]
    private static let folder = URL.applicationSupportDirectory.appending(path: "Smew")
    public static let socket = folder.appending(path: "server.sock")

    /// `resources` is where the helper is. With SMEW_MADE_UP none of it is real. SMEW_LOOK
    /// is for a picture or a test, which must never have real mail in it nor act on any,
    /// and which leaves nothing behind.
    public init(resources: URL, build: String = "") throws {
        let given = ProcessInfo.processInfo.environment
        let look = given["SMEW_LOOK"] != nil
        madeUp = look || given["SMEW_MADE_UP"] != nil
        // Made-up mail has its own devices, so that it never ends up on a real one's list.
        let folder = look ? FileManager.default.temporaryDirectory.appending(path: "smew-" + UUID().uuidString.prefix(8)) : Self.folder
        let helper: @Sendable (Choices.Model?) -> any Helper
        if madeUp {
            // Silly mail, unless it's for a test that needs the other kind.
            let log = FileManager.default.temporaryDirectory.appending(path: "smew-made-up.log").path
            let environment = ["SMEW_FAKE": given["SMEW_FAKE"] ?? "answers", "SMEW_LOG": given["SMEW_LOG"] ?? log]
            let one: any Helper = look || given["SMEW_FAKE"] != nil ? ProgramHelper(path: resources.path + "/fake_helper", environment: environment) : MadeUpHelper()
            helper = { _ in one }
        } else {
            let one = ProgramHelper(path: resources.path + "/helper/smewmail", environment: Self.path)
            helper = { $0.map { one.with(["SMEW_MODEL": $0.id]) } ?? one }
        }
        interruptions = Interruptions(file: folder.appending(path: madeUp ? "made-up-interruptions.json" : "interruptions.json"))
        if madeUp { interruptions.book = .madeUp; interruptions.pretend() }
        texts = Texts(file: folder.appending(path: madeUp ? "made-up-texts.json" : "texts.json"), helper: helper(nil), line: madeUp ? .madeUp : nil, book: madeUp ? .madeUp : .none, from: madeUp ? .distantPast : nil)
        let chooser = Chooser(file: folder.appending(path: madeUp ? "made-up-settings.json" : "settings.json"), gate: interruptions, texts: texts, helper: helper)
        let one = OneSorter(chooser)
        store = Store(helper: one)
        socket = madeUp ? folder.appending(path: "made-up-\(getpid()).sock") : Self.socket
        phones = Phones(helper: one, file: folder.appending(path: madeUp ? "made-up-phones.json" : "phones.json"),
                        name: Host.current().localizedName ?? "Your Mac", port: madeUp ? 47378 : 47377, madeUp: madeUp, build: build)
        phones.chooser = chooser
        phones.interruptions = interruptions
        phones.chosen = { [store] in store.chosen() }
        phones.acted = { [store] in store.soon() }
        try phones.letWindowsIn(at: socket)
    }

    public func start() {
        store.refresh()
        if madeUp { return }
        let line = TextLine(chats: { Messages.chats(since: $0) }, send: { [weak self] text, chat in await self?.sendText(text, chat) ?? false })
        Task {
            await texts.use(line, interruptions.book)
            store.refresh()
        }
        watch = TextWatch { [weak self] in self?.texted() }
        news = News(store, command: ["hey", "watch", "--box", "imbox", "--json"], state: NSHomeDirectory() + "/.local/state/smew", environment: Self.path)
        news?.tell = { [phones] mail in phones.tell(mail: mail) }
    }

    /// Something was written, read or sent in Messages.
    private func texted() {
        later?.cancel()
        later = Task {
            guard await texts.on, !Task.isCancelled else { return }
            store.soon()
            phones.tell()
            // Again once a conversation has rested, for Claude to read it.
            guard let rest = await texts.next() else { return }
            try? await Task.sleep(for: .seconds(rest + 1))
            if !Task.isCancelled { store.soon() }
        }
    }

    /// What is on its way to HEY gets there first.
    public func finish() async {
        news?.stop()
        watch?.stop()
        await phones.finish()
        phones.stop()
        unlink(socket.path)
    }

    /// Which build a program is, so a window knows when the server is an older one.
    public nonisolated static func build(of program: URL) -> String {
        guard let about = try? FileManager.default.attributesOfItem(atPath: program.path), let at = about[.modificationDate] as? Date else { return "" }
        return "\(Int(at.timeIntervalSince1970))-\(about[.size] ?? 0)"
    }
}
#endif
