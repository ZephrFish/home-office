import Foundation

/// A saved set of desk settings, identified by its name. Settings that are nil stay as they are;
/// modes from earlier versions lack the ones added since.
struct DeskMode: Codable, Identifiable, Equatable {
    struct Audio: Codable, Equatable {
        let uid: String
        let volume: Float
        let muted: Bool
        /// For an app, the device it always plays on, or empty if it follows the selected output.
        var output: String?
        /// Only for outputs.
        var tone: Tone?

        /// Devices round the levels they are given.
        func isClose(to other: Audio) -> Bool {
            uid == other.uid && muted == other.muted && abs(volume - other.volume) < 0.04
                && (other.output == nil || output == other.output) && (other.tone == nil || tone == other.tone)
        }
    }

    /// When to switch to the mode without being asked.
    struct Triggers: Codable, Equatable {
        struct Device: Codable, Hashable {
            let uid: String
            let name: String
        }

        struct App: Codable, Hashable {
            /// Bundle identifier.
            let id: String
            let name: String
        }

        var onCall = false
        var device: Device?
        /// Until it quits.
        var app: App?
        /// Minutes after midnight.
        var time: Int?
        var isWeekdaysOnly = false

        var isEmpty: Bool { !onCall && device == nil && app == nil && time == nil }
    }

    let name: String
    var output: Audio?
    var input: Audio?
    var apps: [Audio]?
    var brightness: [String: Double]
    var keepsAwake: Bool
    var isDark: Bool?
    var windows: [WindowSlot]?
    var triggers: Triggers?
    /// The digit that switches to the mode, together with ⌃⌥⌘.
    var key: Int?
    /// Names of shortcuts in the Shortcuts app.
    var startShortcut: String?
    var endShortcut: String?

    var id: String { name }

    /// What to apply to get from `current` back to `self` after `applied` was active,
    /// leaving alone whatever was changed in the meantime.
    func undoing(_ applied: DeskMode, current: DeskMode) -> DeskMode {
        func previous(_ before: Audio?, _ applied: Audio?, _ current: Audio?) -> Audio? {
            guard let applied, let current, current.isClose(to: applied) else { return nil }
            return before
        }
        func app(_ mode: DeskMode, _ id: String) -> Audio? { mode.apps?.first { $0.uid == id } }

        return DeskMode(
            name: name,
            output: previous(output, applied.output, current.output),
            input: previous(input, applied.input, current.input),
            apps: applied.apps?.compactMap { previous(app(self, $0.uid), $0, app(current, $0.uid)) },
            brightness: brightness.filter { id, _ in
                guard let applied = applied.brightness[id], let current = current.brightness[id] else { return false }
                return abs(applied - current) < 0.02
            },
            keepsAwake: current.keepsAwake == applied.keepsAwake ? keepsAwake : current.keepsAwake,
            isDark: applied.isDark != nil && current.isDark == applied.isDark ? isDark : nil)
    }
}
