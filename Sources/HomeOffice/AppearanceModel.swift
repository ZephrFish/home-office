import AppKit
import Observation

/// The system's dark mode, which every app that follows the system uses.
@MainActor @Observable
final class AppearanceModel {
    private static let systemEvents = "com.apple.systemevents"

    private(set) var isDark = false
    private(set) var isDenied = false
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init() {
        observation = NSApplication.shared.observe(\.effectiveAppearance, options: .initial) { [weak self] app, _ in
            MainActor.assumeIsolated {
                self?.isDark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            }
        }
    }

    func setDark(_ dark: Bool) async {
        guard dark != isDark,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.systemEvents) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        let status = await Automation.permission(for: Self.systemEvents, ask: true)
        isDenied = status == OSStatus(errAEEventNotPermitted)
        guard status == noErr else { return }
        Automation.run("tell appearance preferences to set dark mode to \(dark)", in: Self.systemEvents)
    }
}
