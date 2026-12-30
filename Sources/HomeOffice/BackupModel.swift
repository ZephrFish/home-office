import Foundation
import Observation

/// When Time Machine last completed a backup on each of its disks, and an alert when that was too long ago.
/// macOS only tells apps with Full Disk Access.
@MainActor @Observable
final class BackupModel {
    struct Disk: Equatable, Identifiable {
        let id: String
        let name: String
        let last: Date?

        func isOverdue(at now: Date, days: Int) -> Bool {
            last.map { now.timeIntervalSince($0) > Double(days) * 86400 } ?? true
        }
    }

    private nonisolated static let settings = URL(filePath: "/Library/Preferences/com.apple.TimeMachine.plist")

    static let permissionSettings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    private(set) var disks: [Disk] = []
    private(set) var needsPermission = false

    var isOn = UserDefaults.standard.bool(forKey: "backupStatus") {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "backupStatus")
            Task { await refresh() }
        }
    }

    /// Days without a backup before the alert.
    var days = UserDefaults.standard.object(forKey: "backupDays") as? Int ?? 7 {
        didSet { UserDefaults.standard.set(days, forKey: "backupDays") }
    }

    @ObservationIgnored private let notifier: Notifier

    init(notifier: Notifier) {
        self.notifier = notifier
    }

    func refresh() async {
        guard isOn else { return }
        let result = await Task.detached(priority: .utility) { Result { try Data(contentsOf: Self.settings) } }.value
        switch result {
        case .success(let data):
            needsPermission = false
            disks = Self.disks(in: data)
        case .failure(let error):
            needsPermission = (error as? CocoaError)?.code == .fileReadNoPermission
            disks = []
        }
        await alert()
    }

    private func alert() async {
        guard notifier.status == .authorized, !disks.isEmpty else { return }
        let key = "overdueBackups"
        let known = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let now = Date()
        let overdue = disks.filter { $0.isOverdue(at: now, days: days) }
        for disk in overdue where !known.contains(disk.id) {
            let last = disk.last.map { "The last one was \($0.formatted(.relative(presentation: .named)))." }
            await notifier.send(
                id: "backup." + disk.id, title: "\(disk.name) needs a backup", message: last ?? "It has none yet.")
        }
        UserDefaults.standard.set(overdue.map(\.id).sorted(), forKey: key)
    }

    nonisolated static func disks(in data: Data) -> [Disk] {
        let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        return (root?["Destinations"] as? [[String: Any]] ?? []).compactMap { disk in
            guard let id = disk["DestinationID"] as? String else { return nil }
            return Disk(
                id: id, name: disk["LastKnownVolumeName"] as? String ?? "Backup disk",
                last: (disk["SnapshotDates"] as? [Date])?.max())
        }
    }
}
