import Foundation
import Observation

/// Times in other cities, each identified by its time zone.
@MainActor @Observable
final class WorldClocks {
    private(set) var zones = (UserDefaults.standard.stringArray(forKey: "clocks") ?? [])
        .filter { TimeZone(identifier: $0) != nil } {
        didSet { UserDefaults.standard.set(zones, forKey: "clocks") }
    }

    func add(_ zone: String) {
        if !zones.contains(zone) { zones.append(zone) }
    }

    func remove(_ zone: String) {
        zones.removeAll { $0 == zone }
    }

    nonisolated static func city(_ zone: String) -> String {
        zone.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone
    }

    /// Such as "Pacific Time". Small cities have no time zone of their own, so this helps finding theirs.
    nonisolated static func region(_ zone: String) -> String {
        TimeZone(identifier: zone)?.localizedName(for: .generic, locale: .current) ?? ""
    }

    /// Zones whose city or region matches, cities that start with the text first.
    nonisolated static func search(_ text: String) -> [String] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        func rank(_ zone: String) -> Int? {
            if city(zone).range(of: text, options: options.union(.anchored)) != nil { return 0 }
            if city(zone).range(of: text, options: options) != nil { return 1 }
            return region(zone).range(of: text, options: options) != nil ? 2 : nil
        }
        return TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }
            .compactMap { zone in rank(zone).map { (zone, $0) } }
            .sorted { ($0.1, city($0.0)) < ($1.1, city($1.0)) }
            .map(\.0)
    }

    /// How far the zone is ahead of or behind another, and whether it has another date there.
    nonisolated static func difference(of zone: TimeZone, from here: TimeZone, at date: Date) -> String {
        let minutes = (zone.secondsFromGMT(for: date) - here.secondsFromGMT(for: date)) / 60
        guard minutes != 0 else { return "Same time" }
        let (hours, rest) = (abs(minutes) / 60, abs(minutes) % 60)
        let offset = "\(minutes > 0 ? "+" : "−")\(hours)\(rest == 0 ? "" : String(format: ":%02d", rest)) h"

        func day(in zone: TimeZone) -> Date? {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            calendar.timeZone = .gmt
            return calendar.date(from: parts)
        }
        guard let there = day(in: zone), let local = day(in: here), there != local else { return offset }
        return "\(there > local ? "Tomorrow" : "Yesterday"), \(offset)"
    }
}
