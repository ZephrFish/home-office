import Foundation
import Observation

/// Lowers the brightness of the monitors in the evening and brings it back in the morning.
/// A monitor whose brightness was changed in the meantime is left alone.
@MainActor @Observable
final class EveningDimming {
    enum Schedule: String {
        case sun, times
    }

    /// What dimming did to a monitor.
    struct Dimmed: Codable, Equatable {
        let before: Double
        var applied: Double
    }

    /// How long the change takes.
    nonisolated static let ramp: TimeInterval = 1800

    var isOn = UserDefaults.standard.bool(forKey: "evening") {
        didSet { save(isOn, "evening") }
    }
    var schedule = UserDefaults.standard.string(forKey: "eveningSchedule").flatMap(Schedule.init) ?? .sun {
        didSet { save(schedule.rawValue, "eveningSchedule") }
    }
    /// Minutes after midnight.
    var start = UserDefaults.standard.object(forKey: "eveningStart") as? Int ?? 20 * 60 {
        didSet { save(start, "eveningStart") }
    }
    var end = UserDefaults.standard.object(forKey: "eveningEnd") as? Int ?? 7 * 60 {
        didSet { save(end, "eveningEnd") }
    }
    /// The share of the daytime brightness that remains.
    var level = UserDefaults.standard.object(forKey: "eveningLevel") as? Double ?? 0.6 {
        didSet { save(level, "eveningLevel") }
    }

    @ObservationIgnored private let displays: DisplayModel
    /// Saved, so that a restart during the night doesn't take the dimmed level for the normal one.
    @ObservationIgnored private var dimmed = UserDefaults.standard.data(forKey: "eveningDimmed")
        .flatMap { try? JSONDecoder().decode([String: Dimmed].self, from: $0) } ?? [:] {
        didSet {
            if dimmed != oldValue {
                UserDefaults.standard.set(try? JSONEncoder().encode(dimmed), forKey: "eveningDimmed")
            }
        }
    }

    init(displays: DisplayModel) {
        self.displays = displays
    }

    private func save(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        update()
    }

    /// Called every half minute, and when a setting changes.
    func update(at now: Date = Date()) {
        let progress = isOn ? progress(at: now) : 0
        for screen in displays.screens {
            // A monitor that stops answering is dimmed in software, which has a level of its own.
            let key = screen.id + (screen.isDimmed ? ".software" : "")
            let (state, brightness) = Self.step(
                dimmed[key], current: screen.brightness, progress: progress, level: level)
            dimmed[key] = state
            if let brightness { displays.setBrightness(brightness, for: screen.id) }
        }
    }

    /// The next state of a monitor and the brightness to set, if any.
    nonisolated static func step(
        _ state: Dimmed?, current: Double, progress: Double, level: Double
    ) -> (state: Dimmed?, brightness: Double?) {
        guard progress > 0 else {
            guard let state, abs(current - state.applied) < 0.02 else { return (nil, nil) }
            return (nil, state.before)
        }
        var state = state ?? Dimmed(before: current, applied: current)
        let target = state.before * (1 - progress * (1 - level))
        // Monitors have about a hundred steps, so smaller changes would be wasted.
        guard abs(current - state.applied) < 0.02,
              abs(target - state.applied) >= 0.01 || (progress == 1 && target != state.applied) else { return (state, nil) }
        state.applied = target
        return (state, target)
    }

    private func progress(at now: Date) -> Double {
        switch schedule {
        case .sun:
            guard let place = Sun.place else { return 0 }
            return Self.progress(
                at: now, start: { Sun.times(on: $0, at: place)?.set }, end: { Sun.times(on: $0, at: place)?.rise })
        case .times:
            func time(_ minutes: Int) -> (Date) -> Date? {
                { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: $0) }
            }
            return Self.progress(at: now, start: time(start), end: time(end))
        }
    }

    /// 0 during the day, rising to 1 after the start of the evening. `start` and `end` give the times on a day.
    nonisolated static func progress(at now: Date, start: (Date) -> Date?, end: (Date) -> Date?) -> Double {
        let calendar = Calendar.current
        for offset in [-1, 0] {
            // Noon exists on every day, also when the clocks change.
            guard let today = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now),
                  let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let next = calendar.date(byAdding: .day, value: 1, to: day),
                  let start = start(day), let sameDay = end(day),
                  let end = sameDay > start ? sameDay : end(next) else { continue }
            if start <= now, now < end { return min(now.timeIntervalSince(start) / ramp, 1) }
        }
        return 0
    }
}

enum Sun {
    struct Place: Equatable {
        let name: String
        let latitude: Double
        let longitude: Double
    }

    /// The main city of the time zone. Close enough here, and needs no location permission.
    static var place: Place? {
        (try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8))
            .flatMap { place(of: TimeZone.current.identifier, in: $0) }
    }

    /// Lines look like `GB	+513030-0000731	Europe/London`.
    static func place(of zone: String, in table: String) -> Place? {
        for line in table.split(separator: "\n") where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t")
            guard fields.count >= 3, fields[2] == zone,
                  let split = fields[1].dropFirst().firstIndex(where: { "+-".contains($0) }),
                  let latitude = degrees(fields[1][..<split], digits: 2),
                  let longitude = degrees(fields[1][split...], digits: 3) else { continue }
            let name = zone.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") }
            return Place(name: name ?? zone, latitude: latitude, longitude: longitude)
        }
        return nil
    }

    /// Degrees with the given number of digits, then minutes and perhaps seconds.
    private static func degrees(_ text: Substring, digits: Int) -> Double? {
        let numbers = text.dropFirst()
        let minutes = numbers.dropFirst(digits)
        guard let degrees = Double(numbers.prefix(digits)), let minute = Double(minutes.prefix(2)) else { return nil }
        let value = degrees + minute / 60 + (Double(minutes.dropFirst(2)) ?? 0) / 3600
        return text.hasPrefix("-") ? -value : value
    }

    /// Sunrise and sunset, accurate to a few minutes. Nil when the sun doesn't rise or set that day.
    static func times(on day: Date, at place: Place) -> (rise: Date, set: Date)? {
        func sine(_ degrees: Double) -> Double { sin(degrees * .pi / 180) }
        func cosine(_ degrees: Double) -> Double { cos(degrees * .pi / 180) }

        // Days since noon on 1 January 2000, UTC.
        let epoch = Date(timeIntervalSince1970: 946_728_000)
        guard let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) else { return nil }
        let solarNoon = (noon.timeIntervalSince(epoch) / 86400 + place.longitude / 360).rounded() - place.longitude / 360
        let anomaly = 357.5291 + 0.98560028 * solarNoon
        let center = 1.9148 * sine(anomaly) + 0.02 * sine(2 * anomaly) + 0.0003 * sine(3 * anomaly)
        let longitude = anomaly + center + 180 + 102.9372
        let transit = solarNoon + 0.0053 * sine(anomaly) - 0.0069 * sine(2 * longitude)
        let sineDeclination = sine(longitude) * sine(23.44)
        let cosineDeclination = (1 - sineDeclination * sineDeclination).squareRoot()
        // The sun's upper edge touches the horizon when its center is 0.833° below.
        let hourAngle = (sine(-0.833) - sine(place.latitude) * sineDeclination)
            / (cosine(place.latitude) * cosineDeclination)
        guard abs(hourAngle) <= 1 else { return nil }
        let half = acos(hourAngle) / (2 * .pi)
        return (epoch.addingTimeInterval((transit - half) * 86400), epoch.addingTimeInterval((transit + half) * 86400))
    }
}
