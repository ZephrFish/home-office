import Foundation
import Observation

enum WidgetSection: String, CaseIterable, Identifiable {
    case status, vpn, meeting, clocks, focus, media, shortcuts, sound, apps, microphone, brightness, batteries, health, switches, desk

    var id: Self { self }

    var title: String {
        switch self {
        case .status: "Mic and camera"
        case .vpn: "VPN"
        case .meeting: "Next meeting"
        case .clocks: "World clocks"
        case .focus: "Focus timer"
        case .media: "Spotify and Plex"
        case .shortcuts: "Shortcut buttons"
        case .sound: "Sound"
        case .apps: "Apps"
        case .microphone: "Microphone"
        case .brightness: "Brightness"
        case .batteries: "Batteries"
        case .health: "Mac health"
        case .switches: "Switches"
        case .desk: "Lock, screens off and eject"
        }
    }
}

/// Which sections the widget shows, and in what order.
@MainActor @Observable
final class WidgetLayout {
    private(set) var order = WidgetLayout.order(
        saved: UserDefaults.standard.stringArray(forKey: "sectionOrder") ?? []) {
        didSet { UserDefaults.standard.set(order.map(\.rawValue), forKey: "sectionOrder") }
    }

    private(set) var hidden = Set(
        (UserDefaults.standard.stringArray(forKey: "hiddenSections") ?? []).compactMap(WidgetSection.init)) {
        didSet { UserDefaults.standard.set(hidden.map(\.rawValue).sorted(), forKey: "hiddenSections") }
    }

    var visible: [WidgetSection] { order.filter { !hidden.contains($0) } }

    func setHidden(_ isHidden: Bool, _ section: WidgetSection) {
        if isHidden { hidden.insert(section) } else { hidden.remove(section) }
    }

    func canMove(_ section: WidgetSection, by offset: Int) -> Bool {
        order.firstIndex(of: section).map { order.indices.contains($0 + offset) } ?? false
    }

    func move(_ section: WidgetSection, by offset: Int) {
        guard canMove(section, by: offset), let index = order.firstIndex(of: section) else { return }
        order.swapAt(index, index + offset)
    }

    /// The saved order, with sections it doesn't know yet placed after the one they normally follow.
    nonisolated static func order(saved: [String]) -> [WidgetSection] {
        var order: [WidgetSection] = []
        for section in saved.compactMap(WidgetSection.init) where !order.contains(section) { order.append(section) }
        for (index, section) in WidgetSection.allCases.enumerated() where !order.contains(section) {
            let previous = index > 0 ? order.firstIndex(of: WidgetSection.allCases[index - 1]) : nil
            order.insert(section, at: previous.map { $0 + 1 } ?? 0)
        }
        return order
    }
}
