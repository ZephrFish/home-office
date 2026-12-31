import AppKit
import UniformTypeIdentifiers

/// Saves all modes and settings to a file, and loads them from one.
@MainActor
enum SettingsFile {
    enum Problem: LocalizedError {
        case notSettings

        var errorDescription: String? { "This file has no Home Office settings." }
    }

    private nonisolated static let format = "Home Office settings"
    /// What the app remembers about the moment rather than what someone chose.
    private nonisolated static let passing: Set<String> = [
        "lowBatteries", "overdueBackups", "diskIsLow", "eveningDimmed", "mutedMicrophones", "latestVersion",
        "skippedVersion", "lastUpdateCheck",
    ]

    nonisolated static func isSetting(_ key: String) -> Bool {
        // The system keeps window positions and the like among them.
        !passing.contains(key) && !key.hasPrefix("NS") && !key.hasPrefix("Apple") && !key.hasPrefix("com.apple.")
    }

    nonisolated static func data(from stored: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["format": format, "settings": stored.filter { isSetting($0.key) }], format: .xml, options: 0)
    }

    /// `stored` with its settings replaced by those in the file.
    nonisolated static func merge(_ data: Data, into stored: [String: Any]) throws -> [String: Any] {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              root["format"] as? String == format, let settings = root["settings"] as? [String: Any]
        else { throw Problem.notSettings }
        return stored.filter { !isSetting($0.key) }.merging(settings.filter { isSetting($0.key) }) { _, new in new }
    }

    private static var domain: String { Bundle.main.bundleIdentifier ?? "local.zephr.homeoffice" }
    private static var stored: [String: Any] { UserDefaults.standard.persistentDomain(forName: domain) ?? [:] }

    static func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Home Office Settings.plist"
        panel.allowedContentTypes = [.propertyList]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data(from: stored).write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    static func `import`() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let merged = try merge(Data(contentsOf: url), into: stored)
            let question = NSAlert()
            question.messageText = "Replace all modes and settings?"
            question.informativeText = "Home Office restarts with the ones from “\(url.lastPathComponent)”."
            question.addButton(withTitle: "Replace")
            question.addButton(withTitle: "Cancel")
            guard question.runModal() == .alertFirstButtonReturn else { return }
            UserDefaults.standard.setPersistentDomain(merged, forName: domain)
            restart()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Everything reads its settings at launch.
    private static func restart() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                if let error { NSAlert(error: error).runModal() } else { NSApp.terminate(nil) }
            }
        }
    }
}
