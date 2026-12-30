import AppKit
import SmewCore
import SmewViews
import SwiftUI

@main struct SmewApp: App {
    @NSApplicationDelegateAdaptor private var shell: Shell

    var body: some Scene {
        Window("Smew", id: "smew") {
            SmewView(desk: shell.desk, madeUp: shell.madeUp)
                .frame(minWidth: 380, minHeight: 360)
                .onOpenURL { shell.opened($0) }
                .modifier(OpensSettings(desk: shell.desk))
        }
        .defaultSize(width: 760, height: 880)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) { Button("Settings…") { shell.desk.openSettings?() }.keyboardShortcut(",") }
            TextSizeCommands(desk: shell.desk)
        }

        Window(Self.settings, id: "settings") {
            SettingsView(desk: shell.desk).frame(minWidth: 440, minHeight: 300)
        }
        .defaultSize(width: 580, height: 440)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
    static let settings = "Smew Settings"
}

private struct OpensSettings: ViewModifier {
    let desk: Desk
    @Environment(\.openWindow) private var open
    func body(content: Content) -> some View {
        content.onAppear {
            desk.openSettings = { open(id: "settings") }
            desk.store.openSettings = { desk.settingsPage = "Sources"; open(id: "settings") }
        }
    }
}

/// What only a Mac has: its trackpad, its keyboard, and quitting.
@MainActor final class Shell: NSObject, NSApplicationDelegate {
    let desk: Desk
    private var watching: [Any] = []
    private enum Way { case none, undecided, across, down }
    private var way = Way.none

    /// None of it is real: see Server.
    let madeUp: Bool
    /// Its own, and only for made-up mail. The real one is in the menu bar.
    private let own: Server?
    private let line: MacHelper

    override init() {
        let given = ProcessInfo.processInfo.environment
        madeUp = given["SMEW_MADE_UP"] != nil || given["SMEW_LOOK"] != nil
        if !madeUp, given["SMEW_ONLY_TO"] != nil {
            // It's the server that sends, and it wouldn't know.
            FileHandle.standardError.write(Data("SMEW_ONLY_TO has to be set for the server: launchctl setenv SMEW_ONLY_TO ADDRESS, quit Smew in the menu bar, and open it again.\n".utf8))
            exit(1)
        }
        own = madeUp ? try? Server(resources: Bundle.main.resourceURL ?? URL(filePath: ".")) : nil
        let hear = Ears()
        line = MacHelper(socket: own?.socket ?? Server.socket) { heard in Task { @MainActor in hear.heard(heard) } }
        desk = Desk(Store(helper: line))
        desk.devices = Devices(line)
        desk.settings = Chosen(line)
        desk.interrupting = Interrupting(line)
        super.init()
        hear.desk = desk
        if !madeUp { desk.restartServer = { [line] in Task { await Launch.again(line) } } }
    }
    @MainActor private final class Ears {
        weak var desk: Desk?
        func heard(_ what: Heard) {
            desk?.store.heard(what)
            if what == .devices { desk?.devices?.look(); if desk?.interrupting?.now?.found.isEmpty == true { desk?.interrupting?.look() } }
            if what != .down, desk?.settings?.now != nil { desk?.settings?.look() }
        }
    }

    func applicationDidFinishLaunching(_: Notification) {
        desk.store.openPage = { NSWorkspace.shared.open($0) }
        desk.quit = { Shell.quit() }
        desk.tick = { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        // Events arrive on the main thread.
        watching = [
            NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in MainActor.assumeIsolated { self.swiped(event) } ? nil : event } as Any,
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in MainActor.assumeIsolated { self.pressed(event) } ? nil : event } as Any,
        ]
        Task {
            if !madeUp { await Launch.start() }
            await line.stay(true)
            desk.store.refresh()
            if !madeUp { await Launch.renew(line) }
        }
        Look.start(desk)
    }
    /// From the menu bar: a new letter, or the settings.
    func opened(_ url: URL) {
        guard url.scheme == "smew" else { return }
        switch url.host() {
        case "write": desk.store.compose()
        case "settings": desk.openSettings?()
        default: break
        }
    }

    /// From the run loop itself. Asked from inside a task, quitting would wait for the
    /// main queue while holding it, and what was decided last would never be sent.
    static func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }

    /// What was just deleted or seen is still to be sent when the window goes.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await desk.store.finish()
            await line.stay(false)
            await own?.finish()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Two fingers across a row take hold of it; up and down still scroll. Which of
    /// the two it is gets decided once, by how the fingers set off.
    private func swiped(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas, event.window?.title != SmewApp.settings else { return false }
        if !event.momentumPhase.isEmpty { return way == .across } // it has been let go of
        // The row goes where the fingers go, whichever way scrolling is set.
        let (x, y) = (event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX, event.scrollingDeltaY)
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) { way = .undecided }
        if way == .undecided, x != 0 || y != 0 { way = abs(x) > abs(y) && desk.swipeBegan() ? .across : .down }
        guard way == .across else { return false }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            desk.swipeEnded(cancelled: event.phase.contains(.cancelled))
        } else {
            desk.swipeMoved(by: Desk.calm(x))
        }
        return true
    }

    private func pressed(_ event: NSEvent) -> Bool {
        if event.window?.title == SmewApp.settings {
            if event.keyCode == 53 { event.window?.close() }
            return event.keyCode == 53
        }
        let held = event.modifierFlags.intersection([.command, .control, .option])
        guard held.isEmpty || held == .command else { return false }
        let names: [UInt16: String] = [125: "down", 126: "up", 36: "return", 76: "return", 53: "escape", 49: "space", 116: "pageup", 121: "pagedown"]
        guard let key = names[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased() else { return false }
        return desk.key(key, command: held == .command, typing: event.window?.firstResponder is NSTextView)
    }
}
