import SmewCore
import SmewViews
import SwiftUI

@main struct SmewApp: App {
    @State private var home = Home()
    @Environment(\.scenePhase) private var phase
    private let phone = UIDevice.current.userInterfaceIdiom == .phone

    var body: some Scene {
        WindowGroup {
            Keyed(desk: home.desk, page: SmewView(desk: home.desk, madeUp: home.pairing.mac?.madeUp ?? true, roomy: phone))
                .id(ObjectIdentifier(home.desk))
                .ignoresSafeArea()
                .onOpenURL { home.opened($0) }
        }
        .commands { TextSizeCommands(desk: home.desk) }
        .onChange(of: phase, initial: true) {
            switch phase {
            case .active: home.awake()
            case .background: home.leave()
            default: break
            }
        }
    }
}

/// Where the mail comes from: the owner's Mac, once there is one, and until then
/// nobody at all.
@MainActor @Observable final class Home {
    private(set) var desk: Desk
    let pairing = Pairing()
    @ObservationIgnored private var line: MacHelper?
    @ObservationIgnored private var leaving = false

    init() {
        let mac = Kept.mac()
        pairing.mac = mac
        (desk, line) = Self.desk(mac)
        desk.pairing = pairing
        pairing.pair = { [weak self] in self?.pair($0) }
        pairing.forget = { [weak self] in self?.forget() }
        desk.store.refresh()
    }

    private static func desk(_ mac: Mac?) -> (Desk, MacHelper?) {
        let hear = Ears()
        let line = mac.map { MacHelper($0, last: Kept.last) { heard in Task { @MainActor in hear.store?.heard(heard) } } }
        let made = Store(helper: line ?? MadeUpHelper())
        hear.store = made
        // A phone is too narrow for letters that are all as wide as an m.
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let desk = Desk(made, size: phone ? 15 : 13, family: phone ? "Helvetica Neue" : nil)
        let bump = UISelectionFeedbackGenerator()
        desk.tick = { bump.selectionChanged() }
        made.openPage = { UIApplication.shared.open($0) }
        return (desk, line)
    }
    @MainActor private final class Ears { weak var store: Store? }

    private func use(_ mac: Mac?) {
        let (old, before) = (desk, line)
        Task {
            await old.store.finish()
            await before?.stay(false)
        }
        pairing.mac = mac
        (desk, line) = Self.desk(mac)
        desk.pairing = pairing
        desk.store.refresh()
        awake()
    }

    /// A code was scanned, here or with the Camera. It's only a question until the
    /// owner says yes.
    func opened(_ url: URL) {
        if pairing.step == .trying { return }
        #if targetEnvironment(simulator)
        let invite = Invite(url, local: true)
        #else
        let invite = Invite(url)
        #endif
        (pairing.invite, pairing.step) = (invite, invite == nil ? .badCode : .asking)
        desk.showLink()
    }
    private func pair(_ invite: Invite) {
        pairing.step = .trying
        Task {
            guard let mac = try? await Mac.pair(invite, as: UIDevice.current.name) else { pairing.step = .failed; return }
            Kept.forget()
            guard Kept.keep(mac) else { pairing.step = .failed; return }
            (pairing.invite, pairing.step) = (nil, .asking)
            use(mac)
        }
    }
    private func forget() {
        Kept.forget()
        use(nil)
    }

    func awake() {
        leaving = false
        Task { [line] in await line?.stay(true) }
    }
    /// What was just decided is still to be sent when the app goes away.
    func leave() {
        leaving = true
        var time = UIBackgroundTaskIdentifier.invalid
        let done = { UIApplication.shared.endBackgroundTask(time); time = .invalid }
        time = UIApplication.shared.beginBackgroundTask { done() }
        Task { [desk, line] in
            await desk.store.finish()
            if leaving { await line?.stay(false) }
            done()
        }
    }
}
