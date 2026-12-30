import Foundation

/// Decides when modes switch by themselves. Fed with the current conditions every few seconds.
struct ModeTriggers {
    struct Conditions {
        let isInCall: Bool
        /// Connected outputs.
        let devices: Set<String>
        /// Bundle identifiers of running apps.
        let apps: Set<String>
        let now: Date
    }

    enum Cause: Hashable {
        case call
        case device(String)
        case app(String)
        /// The focus timer, which reports for itself.
        case focus
    }

    enum Event: Equatable {
        /// Lasts until the matching `end`.
        case begin(mode: String, Cause)
        case end(Cause)
        case once(mode: String)
    }

    /// Follows what comes and goes.
    private struct Presence {
        private(set) var known: Set<String>
        private var new: Set<String> = []

        init(_ current: Set<String>) { known = current }

        /// Reports arrivals only the second time they are seen: macOS needs a moment to switch to a
        /// device, and some apps quit right after opening.
        mutating func update(_ current: Set<String>) -> (arrived: [String], left: [String]) {
            let left = known.subtracting(current)
            known.formIntersection(current)
            let arrived = new.intersection(current)
            known.formUnion(arrived)
            new = current.subtracting(known)
            return (arrived.sorted(), left.sorted())
        }
    }

    /// How late a set time still counts, for a Mac that slept through it.
    private static let grace: TimeInterval = 3600

    private var isInCall = false
    /// How many times in a row the call state differed from `isInCall`.
    private var changes = 0
    private var devices = Presence([])
    private var apps = Presence([])
    private var last: Date?

    mutating func update(_ conditions: Conditions, modes: [DeskMode]) -> [Event] {
        guard let last else {
            // What is already so at launch isn't news.
            isInCall = conditions.isInCall
            devices = Presence(conditions.devices)
            apps = Presence(conditions.apps)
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

        let device = devices.update(conditions.devices)
        events += device.left.map { .end(.device($0)) }
        for uid in device.arrived {
            guard let mode = modes.first(where: { $0.triggers?.device?.uid == uid }) else { continue }
            events.append(.begin(mode: mode.name, .device(uid)))
        }

        let app = apps.update(conditions.apps)
        events += app.left.map { .end(.app($0)) }
        for id in app.arrived {
            guard let mode = modes.first(where: { $0.triggers?.app?.id == id }) else { continue }
            events.append(.begin(mode: mode.name, .app(id)))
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
