import Foundation

/// Decides when modes switch by themselves. Fed with the current conditions every few seconds.
struct ModeTriggers {
    struct Conditions {
        let isInCall: Bool
        /// Connected outputs.
        let devices: Set<String>
        let now: Date
    }

    enum Cause: Hashable {
        case call
        case device(String)
        /// The focus timer, which reports for itself.
        case focus
    }

    enum Event: Equatable {
        /// Lasts until the matching `end`.
        case begin(mode: String, Cause)
        case end(Cause)
        case once(mode: String)
    }

    /// How late a set time still counts, for a Mac that slept through it.
    private static let grace: TimeInterval = 3600

    private var isInCall = false
    /// How many times in a row the call state differed from `isInCall`.
    private var changes = 0
    private var devices: Set<String> = []
    private var newDevices: Set<String> = []
    private var last: Date?

    mutating func update(_ conditions: Conditions, modes: [DeskMode]) -> [Event] {
        guard let last else {
            // What is already so at launch isn't news.
            isInCall = conditions.isInCall
            devices = conditions.devices
            self.last = conditions.now
            return []
        }
        var events: [Event] = []

        // Apps use the microphone for a moment without a call, and let go of it briefly during one.
        changes = conditions.isInCall == isInCall ? 0 : changes + 1
        if changes >= (isInCall ? 3 : 2) {
            changes = 0
            isInCall.toggle()
            if !isInCall {
                events.append(.end(.call))
            } else if let mode = modes.first(where: { $0.triggers?.onCall == true }) {
                events.append(.begin(mode: mode.name, .call))
            }
        }

        events += devices.subtracting(conditions.devices).sorted().map { .end(.device($0)) }
        devices.formIntersection(conditions.devices)
        // Wait once more, so that macOS has switched to the device before the mode applies.
        let settled = newDevices.intersection(conditions.devices)
        newDevices = conditions.devices.subtracting(devices).subtracting(settled)
        devices.formUnion(settled)
        for device in settled.sorted() {
            if let mode = modes.first(where: { $0.triggers?.device?.uid == device }) {
                events.append(.begin(mode: mode.name, .device(device)))
            }
        }

        events += modes.filter { Self.isDue($0.triggers, after: last, until: conditions.now) }.map { .once(mode: $0.name) }
        self.last = conditions.now
        return events
    }

    private static func isDue(_ triggers: DeskMode.Triggers?, after last: Date, until now: Date) -> Bool {
        let calendar = Calendar.current
        guard let triggers, let minutes = triggers.time,
              let due = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now) else { return false }
        return due > last && due <= now && now.timeIntervalSince(due) < grace
            && !(triggers.isWeekdaysOnly && calendar.isDateInWeekend(now))
    }
}
