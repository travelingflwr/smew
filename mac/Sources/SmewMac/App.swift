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
        }
        .defaultSize(width: 760, height: 880)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button("Bigger Text") { shell.desk.resize(1) }.keyboardShortcut("+")
                Button("Smaller Text") { shell.desk.resize(-1) }.keyboardShortcut("-")
                Button("Normal Text") { shell.desk.resize(0) }.keyboardShortcut("0")
            }
        }
    }
}

/// What only a Mac has: its trackpad, its keyboard, and quitting.
@MainActor final class Shell: NSObject, NSApplicationDelegate {
    let desk: Desk
    private var watching: [Any] = []
    private enum Way { case none, undecided, across, down }
    private var way = Way.none

    /// With SMEW_MADE_UP, and always when nobody is at the window: a picture made for a
    /// test must never have real mail in it, nor a test act on any.
    let madeUp: Bool
    private var news: News?
    /// An app that's opened from the Finder isn't told where `hey` and `claude` are.
    private static let path = ["PATH": [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")]

    override init() {
        let given = ProcessInfo.processInfo.environment
        let here = Bundle.main.resourcePath ?? "."
        madeUp = given["SMEW_MADE_UP"] != nil || given["SMEW_LOOK"] != nil
        if madeUp {
            let log = FileManager.default.temporaryDirectory.appending(path: "smew-made-up.log").path
            let environment = ["SMEW_FAKE": given["SMEW_FAKE"] ?? "answers", "SMEW_LOG": given["SMEW_LOG"] ?? log]
            desk = Desk(Store(helper: ProgramHelper(path: here + "/fake_helper", environment: environment)))
        } else {
            desk = Desk(Store(helper: ProgramHelper(path: here + "/helper/smewmail", environment: Self.path)))
        }
        super.init()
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
        desk.store.refresh()
        if !madeUp {
            news = News(desk.store, command: ["hey", "watch", "--box", "imbox", "--json"], state: NSHomeDirectory() + "/.local/state/smew", environment: Self.path)
        }
        Look.start(desk)
    }
    /// From the run loop itself. Asked from inside a task, quitting would wait for the
    /// main queue while holding it, and what was decided last would never be sent.
    static func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }

    /// What was just deleted or seen is still to be sent when the window goes.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        Task {
            news?.stop()
            await desk.store.finish()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Two fingers across a row take hold of it; up and down still scroll. Which of
    /// the two it is gets decided once, by how the fingers set off.
    private func swiped(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas else { return false }
        if !event.momentumPhase.isEmpty { return way == .across } // it has been let go of
        // The row goes where the fingers go, whichever way scrolling is set.
        let (x, y) = (event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX, event.scrollingDeltaY)
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) { way = .undecided }
        if way == .undecided, x != 0 || y != 0 { way = abs(x) > abs(y) && desk.swipeBegan() ? .across : .down }
        guard way == .across else { return false }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            desk.swipeEnded(cancelled: event.phase.contains(.cancelled))
        } else {
            desk.swipeMoved(by: Self.calm(x))
        }
        return true
    }

    /// macOS makes a fast swipe go much further than the fingers did, which runs past
    /// the words. Here a row moves less than half as far, and speed only counts so much.
    private static func calm(_ x: CGFloat) -> CGFloat {
        let (share, most) = (0.4, 9.0)
        return most * tanh(x * share / most)
    }

    private func pressed(_ event: NSEvent) -> Bool {
        let held = event.modifierFlags.intersection([.command, .control, .option])
        guard held.isEmpty || held == .command else { return false }
        let names: [UInt16: String] = [125: "down", 126: "up", 36: "return", 76: "return", 53: "escape", 49: "space", 116: "pageup", 121: "pagedown"]
        guard let key = names[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased() else { return false }
        return desk.key(key, command: held == .command, typing: event.window?.firstResponder is NSTextView)
    }
}
