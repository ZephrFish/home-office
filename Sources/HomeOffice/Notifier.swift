import AppKit
import Observation
import UserNotifications

/// Sends the notifications of all alerts.
@MainActor @Observable
final class Notifier {
    private nonisolated static let meeting = "meeting"
    private nonisolated static let link = "link"

    private final class Presenter: NSObject, UNUserNotificationCenterDelegate {
        /// Shows notifications even while this app is in front.
        func userNotificationCenter(
            _ center: UNUserNotificationCenter, willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions { [.banner, .sound] }

        /// Both the button and the notification itself open the link.
        func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
            guard response.actionIdentifier != UNNotificationDismissActionIdentifier,
                  let link = response.notification.request.content.userInfo[Notifier.link] as? String,
                  let url = URL(string: link) else { return }
            _ = await MainActor.run { NSWorkspace.shared.open(url) }
        }
    }

    private(set) var status: UNAuthorizationStatus?
    @ObservationIgnored private let presenter = Presenter()

    func start() async {
        let center = UNUserNotificationCenter.current()
        center.delegate = presenter
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.meeting,
                actions: [UNNotificationAction(identifier: "join", title: "Join", options: .foreground)],
                intentIdentifiers: []),
        ])
        await refresh()
    }

    /// macOS asks only once; later calls just read the answer.
    func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await refresh()
    }

    /// A notification with the same id is replaced. Returns whether it was sent.
    @discardableResult
    func send(id: String, title: String, message: String, joining link: URL? = nil) async -> Bool {
        await refresh()
        guard status == .authorized else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message
        content.sound = .default
        if let link {
            content.categoryIdentifier = Self.meeting
            content.userInfo = [Self.link: link.absoluteString]
        }
        do {
            try await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: id, content: content, trigger: nil))
            return true
        } catch {
            NSLog("Notification failed: \(error)")
            return false
        }
    }

    func refresh() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
