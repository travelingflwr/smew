import AppKit
import SmewCore

/// Smew in the menu bar: the server, and a smew. It has a number only for what was let
/// through (`Interruptions`), never for how much there is: that would say how far behind
/// somebody is, all day. The rest is in the menu, for when they look.
@MainActor final class Bar: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let server: Server
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let notices = Notices()
    private var signals: [any DispatchSourceSignal] = []

    init(_ server: Server) { self.server = server }

    private static let smew: NSImage? = {
        let drawing = """
        <svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="1 0 24 24"><g fill-rule="evenodd"><path d="M3 23C3 18 7 17.500 7 14.500L1 11C1.500 7.500 4 5.500 6.500 5C9 1.500 15 0.500 18 3.500C20 5.500 20.500 9 19.500 12C18.700 14.500 17 15.500 17 18C17 20.500 19 21 19.500 23ZM20 6C17.500 4 12.500 4.200 11 7C10 9.500 11.500 11.800 14 12.200C16 12.500 18 12.300 20 11.500Z"/><path d="M19 6.300L25 9.200C25 11 22 11.600 18.500 11Z"/></g></svg>
        """
        let image = NSImage(data: Data(drawing.utf8))
        image?.isTemplate = true // so it's light or dark as the menu bar is
        return image
    }()

    func applicationDidFinishLaunching(_: Notification) {
        item.button?.image = Self.smew
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        // Stopped by launchd or by a newer one, it finishes what it was doing.
        for one in [SIGTERM, SIGINT] {
            signal(one, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: one, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.quit() } }
            source.resume()
            signals.append(source)
        }
        server.phones.leave = { [weak self] in self?.quit() }
        if !server.madeUp {
            server.interruptions.book = AddressBook.book
            server.sendText = { await Sender.send($0, $1) }
            notices.opened = { [weak self] in self?.openSmew() }
            server.interruptions.tell = { [notices] in notices.show($0) }
            server.interruptions.prepare = { [notices] in notices.ask() }
        }
        server.start()
        show()
    }

    /// Dimmed while there's no mail to be had, and otherwise always the same.
    private func show() {
        withObservationTracking {
            let through = server.interruptions.badge
            item.button?.title = through > 0 ? " \(through)" : ""
            item.button?.imagePosition = through > 0 ? .imageLeading : .imageOnly
            item.button?.appearsDisabled = !server.store.loaded || server.store.trouble == .hey || server.store.trouble == .helper
            item.button?.setAccessibilityLabel("Smew")
        } onChange: { [weak self] in Task { @MainActor in self?.show() } }
    }

    private var summary: String {
        let store = server.store
        if !store.loaded { return store.trouble == nil ? "Getting your mail…" : "No mail from HEY" }
        return (store.counts[.needs] ?? 0) + (store.counts[.trouble] ?? 0) == 0 ? "Nothing needs you" : "For when you have a moment"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(summary)
        let rows = server.store.rows.filter { $0.kind == .thing && ($0.state == .needs || $0.state == .trouble) }
        for row in rows.prefix(6) {
            let title = row.title.count > 48 ? row.title.prefix(47) + "…" : row.title
            add((row.state == .needs ? "◆ " : "✕ ") + title, #selector(openSmew))
        }
        menu.addItem(.separator())
        add("Open Smew", #selector(openSmew))
        add("Write Mail", #selector(write))
        add("Check for Mail", #selector(check))
        menu.addItem(.separator())
        if server.phones.phones.isEmpty { add("No other devices") }
        for phone in server.phones.phones { add(phone.name + (server.phones.here.contains(phone.id) ? "  ● here now" : "")) }
        menu.addItem(.separator())
        add("Settings…", #selector(settings))
        add("Quit Smew", #selector(quitAll))

        func add(_ title: String, _ action: Selector? = nil) {
            let one = NSMenuItem(title: title, action: action, keyEquivalent: "")
            one.target = self
            one.isEnabled = action != nil
            menu.addItem(one)
        }
    }

    /// The window is the app this one is inside of.
    private var app: URL { Bundle.main.bundleURL.appending(path: "../../../..").standardizedFileURL }
    @objc private func openSmew() { NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }
    @objc private func write() { tell("write") }
    @objc private func settings() { tell("settings") }
    private func tell(_ what: String) { NSWorkspace.shared.open([URL(string: "smew://\(what)")!], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
    @objc private func check() { server.store.refresh(); server.phones.tell() }
    /// The window goes first, as what was just decided there is sent through here.
    @objc private func quitAll() {
        let windows = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.standardizedFileURL == app }
        windows.forEach { $0.terminate() }
        Task {
            for _ in 0..<600 where windows.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .milliseconds(100)) }
            quit()
        }
    }
    private func quit() {
        Task {
            await server.finish()
            exit(0) // cleanly, so launchd leaves it off
        }
    }
}

let resources = Bundle.main.bundleURL.appending(path: "../../../Resources").standardizedFileURL
do {
    let bar = Bar(try Server(resources: resources, build: Server.build(of: Bundle.main.executableURL!)))
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = bar
    withExtendedLifetime(bar) { app.run() }
} catch {
    FileHandle.standardError.write(Data("Smew's server couldn't start: \(error)\n".utf8))
    exit(1)
}
