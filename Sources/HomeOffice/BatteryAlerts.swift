import Observation
import UserNotifications

/// Notifies once when the battery of an accessory runs low.
@MainActor @Observable
final class BatteryAlerts {
    /// Shows notifications even while this app is in front.
    private final class Presenter: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(
            _ center: UNUserNotificationCenter, willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
    }

    struct Alert: Equatable {
        let accessory: String
        let message: String
    }

    private nonisolated static let threshold = 20

    private(set) var status: UNAuthorizationStatus?

    var isOn = UserDefaults.standard.object(forKey: "batteryAlerts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isOn, forKey: "batteryAlerts") }
    }

    @ObservationIgnored private let presenter = Presenter()

    func start() async {
        UNUserNotificationCenter.current().delegate = presenter
        await readStatus()
    }

    func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await readStatus()
    }

    func check(_ accessories: [SystemModel.Accessory]) async {
        await readStatus()
        guard isOn, status == .authorized else { return }
        let key = "lowBatteries"
        let known = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let (alerts, low) = Self.alerts(for: accessories, known: known)
        UserDefaults.standard.set(low.sorted(), forKey: key)
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = "\(alert.accessory) battery is low"
            content.body = alert.message
            content.sound = .default
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: alert.accessory, content: content, trigger: nil))
        }
    }

    /// Batteries count as low until clearly charged again, so one that hovers around the threshold alerts once.
    nonisolated static func alerts(
        for accessories: [SystemModel.Accessory], known: Set<String>
    ) -> (alerts: [Alert], low: Set<String>) {
        var low = known
        var alerts: [Alert] = []
        for accessory in accessories {
            var parts: [String] = []
            for battery in accessory.batteries {
                let id = accessory.name + "|" + (battery.part ?? "")
                if battery.percent <= threshold {
                    let part = battery.part.map { (["L": "Left", "R": "Right"][$0] ?? $0) + " " } ?? ""
                    if low.insert(id).inserted { parts.append("\(part)\(battery.percent)%") }
                } else if battery.percent > threshold + 5 {
                    low.remove(id)
                }
            }
            if !parts.isEmpty { alerts.append(Alert(accessory: accessory.name, message: parts.joined(separator: ", "))) }
        }
        return (alerts, low)
    }

    private func readStatus() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
