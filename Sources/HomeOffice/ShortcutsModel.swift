import Foundation
import Observation

/// Runs shortcuts of the Shortcuts app. They can do what apps can't, such as turning on a Focus.
@MainActor @Observable
final class ShortcutsModel {
    private static let tool = "/usr/bin/shortcuts"

    private(set) var names: [String] = []

    /// Shown as buttons in the widget, in this order.
    private(set) var buttons = UserDefaults.standard.stringArray(forKey: "shortcutButtons") ?? [] {
        didSet { UserDefaults.standard.set(buttons, forKey: "shortcutButtons") }
    }

    func setButton(_ isShown: Bool, _ name: String) {
        buttons.removeAll { $0 == name }
        if isShown { buttons.append(name) }
    }

    @ObservationIgnored private let hud: HUD
    @ObservationIgnored private var running: Task<Void, Never>?

    init(hud: HUD) {
        self.hud = hud
    }

    func refresh() async {
        names = String(decoding: await Command.output(Self.tool, "list"), as: UTF8.self)
            .split(separator: "\n").map(String.init).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// One after the other, so turning a Focus off can't overtake turning it on.
    func run(_ name: String) {
        running = Task { [running, hud] in
            await running?.value
            let status = await Command.run(Self.tool, ["run", name], timeout: 60).status
            if status != 0 { hud.show("exclamationmark.triangle.fill", .message("Shortcut failed: \(name)")) }
        }
    }
}
