import SmewCore
import SmewViews
import SwiftUI

@main struct SmewApp: App {
    @State private var desk: Desk
    @Environment(\.scenePhase) private var phase
    private let phone = UIDevice.current.userInterfaceIdiom == .phone

    init() {
        // Only made-up mail, until the Mac can tell what it knows.
        // A phone is too narrow for letters that are all as wide as an m.
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let desk = Desk(Store(helper: MadeUpHelper()), size: phone ? 15 : 13, family: phone ? "Helvetica Neue" : nil)
        let bump = UISelectionFeedbackGenerator()
        desk.tick = { bump.selectionChanged() }
        desk.store.openPage = { UIApplication.shared.open($0) }
        desk.store.refresh()
        _desk = State(initialValue: desk)
    }

    var body: some Scene {
        WindowGroup {
            Keyed(desk: desk, page: SmewView(desk: desk, madeUp: true, roomy: phone)).ignoresSafeArea()
        }
        .commands { TextSizeCommands(desk: desk) }
        .onChange(of: phase) { if phase == .background { leave() } }
    }

    /// What was just decided is still to be sent when the app goes away.
    private func leave() {
        var time = UIBackgroundTaskIdentifier.invalid
        let done = { UIApplication.shared.endBackgroundTask(time); time = .invalid }
        time = UIApplication.shared.beginBackgroundTask { done() }
        Task {
            await desk.store.finish()
            done()
        }
    }
}
