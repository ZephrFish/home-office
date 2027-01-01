import Observation
import SwiftUI

/// A large clock on the desktop that looks like an LED alarm clock.
@MainActor @Observable
final class DesktopClock {
    enum Size: String, CaseIterable {
        case small, medium, large, huge

        /// Height of the digits, in points.
        var points: CGFloat {
            switch self {
            case .small: 50
            case .medium: 85
            case .large: 140
            case .huge: 220
            }
        }
    }

    enum Light: String, CaseIterable {
        case red, amber, green, blue, white

        var color: Color {
            switch self {
            case .red: Color(red: 1, green: 0.17, blue: 0.12)
            case .amber: Color(red: 1, green: 0.62, blue: 0.1)
            case .green: Color(red: 0.2, green: 1, blue: 0.4)
            case .blue: Color(red: 0.25, green: 0.65, blue: 1)
            case .white: Color(red: 0.93, green: 0.96, blue: 1)
            }
        }
    }

    struct Face: Equatable {
        /// Digits and colons. A space is a digit with no segment lit.
        var digits: String
        /// Nil with 24 hours.
        var isAfternoon: Bool?
    }

    @ObservationIgnored var onChange: (Bool) -> Void = { _ in }

    var isOn = UserDefaults.standard.bool(forKey: "desktopClock") {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "desktopClock")
            onChange(isOn)
        }
    }

    var size = UserDefaults.standard.string(forKey: "desktopClockSize").flatMap(Size.init) ?? .medium {
        didSet { UserDefaults.standard.set(size.rawValue, forKey: "desktopClockSize") }
    }

    var light = UserDefaults.standard.string(forKey: "desktopClockColor").flatMap(Light.init) ?? .red {
        didSet { UserDefaults.standard.set(light.rawValue, forKey: "desktopClockColor") }
    }

    var showsSeconds = UserDefaults.standard.bool(forKey: "desktopClockSeconds") {
        didSet { UserDefaults.standard.set(showsSeconds, forKey: "desktopClockSeconds") }
    }

    var showsDate = UserDefaults.standard.object(forKey: "desktopClockDate") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsDate, forKey: "desktopClockDate") }
    }

    /// Nil until it's chosen here, to follow macOS.
    private var chosen24Hours = UserDefaults.standard.object(forKey: "desktopClock24Hours") as? Bool

    var uses24Hours: Bool {
        get { chosen24Hours ?? Self.uses24Hours(Locale.autoupdatingCurrent) }
        set {
            chosen24Hours = newValue
            UserDefaults.standard.set(newValue, forKey: "desktopClock24Hours")
        }
    }

    nonisolated static func uses24Hours(_ locale: Locale) -> Bool {
        locale.hourCycle == .zeroToTwentyThree || locale.hourCycle == .oneToTwentyFour
    }

    nonisolated static func face(
        _ date: Date, seconds: Bool, uses24Hours: Bool, zone: TimeZone = .autoupdatingCurrent
    ) -> Face {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let time = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hour = time.hour ?? 0
        var digits = uses24Hours
            ? String(format: "%02d:%02d", hour, time.minute ?? 0)
            : String(format: "%2d:%02d", (hour + 11) % 12 + 1, time.minute ?? 0)
        if seconds { digits += String(format: ":%02d", time.second ?? 0) }
        return Face(digits: digits, isAfternoon: uses24Hours ? nil : hour >= 12)
    }
}

struct DesktopClockView: View {
    let clock: DesktopClock
    let showSettings: () -> Void

    var body: some View {
        let points = clock.size.points
        Group {
            if clock.showsSeconds {
                TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: 1)) { face($0.date) }
            } else {
                TimelineView(.everyMinute) { face($0.date) }
            }
        }
        .padding(.horizontal, points * 0.35)
        .padding(.vertical, points * 0.28)
        .fixedSize()
        .background(Color(white: 0.03), in: .rect(cornerRadius: 24))
        .contentShape(.rect)
        .contextMenu {
            Button("Settings…", action: showSettings)
            Button("Hide Clock") { clock.isOn = false }
        }
    }

    private func face(_ date: Date) -> some View {
        let face = DesktopClock.face(date, seconds: clock.showsSeconds, uses24Hours: clock.uses24Hours)
        let points = clock.size.points
        let color = clock.light.color
        return VStack(spacing: points * 0.2) {
            HStack(spacing: points * 0.16) {
                ZStack {
                    SegmentDigits(digits: face.digits, isLit: false).fill(color.opacity(0.1))
                    SegmentDigits(digits: face.digits, isLit: true).fill(color)
                        .shadow(color: color.opacity(0.6), radius: points * 0.07)
                }
                .frame(width: SegmentDigits.width(of: face.digits) * points, height: points)
                if let isAfternoon = face.isAfternoon {
                    VStack {
                        Text("AM").foregroundStyle(color.opacity(isAfternoon ? 0.15 : 1))
                        Spacer(minLength: 0)
                        Text("PM").foregroundStyle(color.opacity(isAfternoon ? 1 : 0.15))
                    }
                    .font(.system(size: max(11, points * 0.18), weight: .bold, design: .monospaced))
                    .frame(height: points)
                }
            }
            if clock.showsDate {
                Text(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .textCase(.uppercase)
                    .font(.system(size: max(12, points * 0.19), weight: .bold, design: .monospaced))
                    .foregroundStyle(color.opacity(0.85))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute()))
    }
}

/// Seven-segment digits, leaning to the right. Widths are relative to the height.
private struct SegmentDigits: Shape {
    let digits: String
    /// The segments that are on, or else the ones that are off.
    let isLit: Bool

    private static let digit = 0.54, colon = 0.14, space = 0.13, lean = 0.09
    /// Half the thickness of a segment, and the gap at each of its ends.
    private static let half = 0.06, gap = 0.012
    /// From the lowest bit: top, top right, bottom right, bottom, bottom left, top left, middle.
    private static let patterns: [UInt8] = [0x3F, 0x06, 0x5B, 0x4F, 0x66, 0x6D, 0x7D, 0x07, 0x7F, 0x6F]

    static func width(of digits: String) -> CGFloat {
        digits.reduce(lean - space) { $0 + space + ($1 == ":" ? colon : digit) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = 0.0
        for character in digits {
            if character == ":" {
                if isLit {
                    for y in [0.3, 0.7] {
                        path.addRect(CGRect(x: x + Self.colon / 2 - Self.half, y: y - Self.half,
                                            width: Self.half * 2, height: Self.half * 2))
                    }
                }
                x += Self.colon + Self.space
            } else {
                let pattern = character.wholeNumberValue.map { Self.patterns[$0] } ?? 0
                for segment in 0..<7 where (pattern & 1 << segment != 0) == isLit {
                    add(segment, at: x, to: &path)
                }
                x += Self.digit + Self.space
            }
        }
        return path.applying(CGAffineTransform(
            a: rect.height, b: 0, c: -Self.lean * rect.height, d: rect.height,
            tx: rect.minX + Self.lean * rect.height, ty: rect.minY))
    }

    private func add(_ segment: Int, at x: Double, to path: inout Path) {
        let half = Self.half, gap = Self.gap
        let left = x + half, right = x + Self.digit - half
        let top = half, middle = 0.5, bottom = 1 - half
        func horizontal(_ y: Double) {
            path.addLines([
                CGPoint(x: left + gap, y: y), CGPoint(x: left + gap + half, y: y - half),
                CGPoint(x: right - gap - half, y: y - half), CGPoint(x: right - gap, y: y),
                CGPoint(x: right - gap - half, y: y + half), CGPoint(x: left + gap + half, y: y + half),
            ])
        }
        func vertical(_ x: Double, _ top: Double, _ bottom: Double) {
            path.addLines([
                CGPoint(x: x, y: top + gap), CGPoint(x: x + half, y: top + gap + half),
                CGPoint(x: x + half, y: bottom - gap - half), CGPoint(x: x, y: bottom - gap),
                CGPoint(x: x - half, y: bottom - gap - half), CGPoint(x: x - half, y: top + gap + half),
            ])
        }
        switch segment {
        case 0: horizontal(top)
        case 1: vertical(right, top, middle)
        case 2: vertical(right, middle, bottom)
        case 3: horizontal(bottom)
        case 4: vertical(left, middle, bottom)
        case 5: vertical(left, top, middle)
        default: horizontal(middle)
        }
        path.closeSubpath()
    }
}
