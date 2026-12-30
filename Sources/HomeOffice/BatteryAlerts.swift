import Foundation
import Observation

/// Notifies once when the battery of an accessory runs low.
@MainActor @Observable
final class BatteryAlerts {
    struct Alert: Equatable {
        let accessory: String
        let message: String
    }

    private nonisolated static let threshold = 20

    var isOn = UserDefaults.standard.object(forKey: "batteryAlerts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isOn, forKey: "batteryAlerts") }
    }

    @ObservationIgnored private let notifier: Notifier

    init(notifier: Notifier) {
        self.notifier = notifier
    }

    func check(_ accessories: [SystemModel.Accessory]) async {
        guard isOn, notifier.status == .authorized else { return }
        let key = "lowBatteries"
        let known = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let (alerts, low) = Self.alerts(for: accessories, known: known)
        UserDefaults.standard.set(low.sorted(), forKey: key)
        for alert in alerts {
            await notifier.send(
                id: alert.accessory, title: "\(alert.accessory) battery is low", message: alert.message)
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
}
