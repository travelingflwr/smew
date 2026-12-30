import SmewCore
import UserNotifications

/// Shows what was let through. A click opens Smew.
@MainActor final class Notices: NSObject, UNUserNotificationCenterDelegate {
    var opened: () -> Void = {}
    // Not before it's needed: it takes an app, which a test isn't.
    private lazy var center: UNUserNotificationCenter = {
        let one = UNUserNotificationCenter.current()
        one.delegate = self
        return one
    }()

    /// macOS asks the owner, the first time.
    func ask() { center.requestAuthorization(options: [.alert, .sound]) { _, _ in } }

    func show(_ notice: Interruptions.Notice) {
        let what = UNMutableNotificationContent()
        (what.title, what.body, what.sound) = (notice.title, notice.text, .default)
        center.add(UNNotificationRequest(identifier: notice.id, content: what, trigger: nil)) { _ in }
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive _: UNNotificationResponse) async { await MainActor.run { opened() } }
}
