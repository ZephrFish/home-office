import EventKit
import Foundation
import Observation

struct Meeting: Equatable {
    let title: String
    let start: Date
    let end: Date
    let link: URL?

    var id: String { "\(start.timeIntervalSince1970)|\(title)" }

    /// The meeting to show: one about to start, else one going on, else the next one.
    static func next(in meetings: [Meeting], at now: Date) -> Meeting? {
        let open = meetings.filter { $0.end > now }.sorted { $0.start < $1.start }
        let upcoming = open.first { $0.start > now }
        if let upcoming, upcoming.start.timeIntervalSince(now) <= 600 { return upcoming }
        return open.last { $0.start <= now } ?? upcoming
    }

    func isJoinable(at now: Date) -> Bool { start.timeIntervalSince(now) <= 600 }

    func timing(at now: Date) -> String {
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        if start <= now { return "Now, until \(end.formatted(time))" }
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "In \(minutes) min" }
        let isToday = Calendar.current.isDate(start, inSameDayAs: now)
        return (isToday ? "Today at " : "Tomorrow at ") + start.formatted(time)
    }
}

enum MeetingLink {
    /// The first Teams, Zoom, Meet or Webex link in the texts.
    static func find(in texts: [String]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let url = match.url.map(unwrapped), isMeeting(url) { return url }
            }
        }
        return nil
    }

    /// Outlook replaces links in mail and invitations with its own that carry the original.
    private static func unwrapped(_ url: URL) -> URL {
        guard url.host()?.hasSuffix(".safelinks.protection.outlook.com") == true,
              let original = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value else { return url }
        return URL(string: original) ?? url
    }

    private static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        let path = url.path()
        switch host {
        case "teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft":
            return path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/")
        case "meet.google.com":
            return path.count > 1
        default:
            if host == "zoom.us" || host.hasSuffix(".zoom.us") {
                return ["/j/", "/my/", "/w/", "/s/"].contains { path.hasPrefix($0) }
            }
            return host.hasSuffix(".webex.com") && path.count > 1
        }
    }
}

/// Finds the next meeting in the calendars of the Calendar app.
@MainActor @Observable
final class CalendarModel {
    private(set) var status = EKEventStore.authorizationStatus(for: .event)
    private(set) var next: Meeting?
    private(set) var now = Date()
    /// Called twice a minute with the meetings of the next 24 hours.
    @ObservationIgnored var onRefresh: ([Meeting], Date) -> Void = { _, _ in }

    @ObservationIgnored private let store = EKEventStore()

    init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh), name: .EKEventStoreChanged, object: store)
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func requestAccess() async {
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            NSLog("Calendar access: \(error)")
        }
        refresh()
    }

    @objc private func refresh() {
        now = Date()
        status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess else {
            next = nil
            return
        }
        let day = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(24 * 3600), calendars: nil)
        let meetings = store.events(matching: day).compactMap(Self.meeting)
        next = Meeting.next(in: meetings, at: now)
        onRefresh(meetings, now)
    }

    private static func meeting(_ event: EKEvent) -> Meeting? {
        let isDeclined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } == true
        guard !event.isAllDay, event.status != .canceled, !isDeclined else { return nil }
        let link = MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes].compactMap { $0 })
        // Without others or a link it's an appointment or a reminder.
        guard link != nil || event.hasAttendees else { return nil }
        return Meeting(title: event.title ?? "Meeting", start: event.startDate, end: event.endDate, link: link)
    }
}
