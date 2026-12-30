import Foundation
import Observation

/// Notifies shortly before a meeting starts, with a button to join it.
@MainActor @Observable
final class MeetingReminder {
    var isOn = UserDefaults.standard.bool(forKey: "meetingReminder") {
        didSet { UserDefaults.standard.set(isOn, forKey: "meetingReminder") }
    }

    /// Minutes before the start.
    var lead = UserDefaults.standard.object(forKey: "meetingReminderLead") as? Int ?? 5 {
        didSet { UserDefaults.standard.set(lead, forKey: "meetingReminderLead") }
    }

    @ObservationIgnored private let notifier: Notifier
    @ObservationIgnored private var reminded: Set<String> = []

    init(notifier: Notifier) {
        self.notifier = notifier
    }

    func check(_ meetings: [Meeting], at now: Date) {
        guard isOn, notifier.status == .authorized else { return }
        for meeting in Self.due(meetings, at: now, lead: lead, reminded: reminded) {
            reminded.insert(meeting.id)
            Task {
                await notifier.send(
                    id: meeting.id, title: meeting.title, message: meeting.timing(at: now), joining: meeting.link)
            }
        }
    }

    nonisolated static func due(_ meetings: [Meeting], at now: Date, lead: Int, reminded: Set<String>) -> [Meeting] {
        meetings.filter { meeting in
            let wait = meeting.start.timeIntervalSince(now)
            return wait > 0 && wait <= Double(lead * 60) && !reminded.contains(meeting.id)
        }
    }
}
