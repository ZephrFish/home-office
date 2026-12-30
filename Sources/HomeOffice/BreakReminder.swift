import CoreGraphics
import Foundation
import Observation

/// Measures how long the keyboard and trackpad have been in use without a real pause.
struct BreakTimer {
    /// Time away that counts as a break.
    static let pause: TimeInterval = 300

    private var start: Date?
    private var last: Date?

    /// Returns whether a break is due. Waits for calls to end, then starts over.
    mutating func update(at now: Date, idle: TimeInterval, limit: TimeInterval, isInCall: Bool) -> Bool {
        // A long gap between updates means the Mac slept.
        let hasSlept = last.map { now.timeIntervalSince($0) >= Self.pause } ?? false
        last = now
        guard idle < Self.pause else {
            start = nil
            return false
        }
        guard let start, !hasSlept else {
            self.start = now
            return false
        }
        guard !isInCall, now.timeIntervalSince(start) >= limit else { return false }
        self.start = now
        return true
    }
}

/// Suggests a break after a long stretch at the desk.
@MainActor @Observable
final class BreakReminder {
    var isOn = UserDefaults.standard.bool(forKey: "breakReminder") {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "breakReminder")
            timer = BreakTimer()
        }
    }

    /// Minutes at the desk before the reminder.
    var minutes = UserDefaults.standard.object(forKey: "breakReminderMinutes") as? Int ?? 60 {
        didSet { UserDefaults.standard.set(minutes, forKey: "breakReminderMinutes") }
    }

    @ObservationIgnored private let notifier: Notifier
    @ObservationIgnored private var timer = BreakTimer()

    init(notifier: Notifier) {
        self.notifier = notifier
    }

    func check(isInCall: Bool) {
        guard isOn else { return }
        // All bits set stands for any kind of input.
        let idle = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard timer.update(at: Date(), idle: idle, limit: Double(minutes * 60), isInCall: isInCall) else { return }
        Task {
            await notifier.send(
                id: "break", title: "Time for a break", message: "You’ve been at your desk for \(minutes) minutes.")
        }
    }
}
