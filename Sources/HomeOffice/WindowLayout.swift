import AppKit

/// Where a window of an app belongs.
struct WindowSlot: Codable, Equatable {
    /// Bundle identifier.
    let app: String
    let display: String
    /// In fractions of the display's usable area, so that it survives a change of resolution.
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    init(app: String, display: WindowLayout.Display, frame: CGRect) {
        self.app = app
        self.display = display.id
        x = (frame.minX - display.area.minX) / display.area.width
        y = (frame.minY - display.area.minY) / display.area.height
        width = frame.width / display.area.width
        height = frame.height / display.area.height
    }

    func frame(in area: CGRect) -> CGRect {
        CGRect(
            x: area.minX + x * area.width, y: area.minY + y * area.height,
            width: width * area.width, height: height * area.height)
    }
}

enum WindowMove {
    /// Half the screen; pressed again a third, then two thirds.
    case left, right
    case fill
    case nextDisplay
}

/// Reads and arranges the windows of other apps. Needs the Accessibility permission.
enum WindowLayout {
    struct Display: Sendable {
        let id: String
        /// Both have their origin at the top left of the main display.
        let bounds: CGRect
        /// Without menu bar and Dock.
        let area: CGRect
    }

    @MainActor
    static func displays() -> [Display] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.displayID,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
                  let id = CFUUIDCreateString(nil, uuid) as String? else { return nil }
            let area = screen.visibleFrame
            return Display(
                id: id, bounds: CGDisplayBounds(number),
                area: CGRect(x: area.minX, y: top - area.maxY, width: area.width, height: area.height))
        }
    }

    /// The windows of all apps on the visible Spaces; macOS doesn't tell about others. That means
    /// none for a display that shows a full-screen app.
    static func capture(on displays: [Display]) async -> [WindowSlot] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isHidden }.flatMap { app in
            guard let id = app.bundleIdentifier else { return [WindowSlot]() }
            return windows(of: app).filter { !flag($0, kAXMinimizedAttribute) }.compactMap { window in
                guard let frame = frame(window), let display = display(for: frame, in: displays) else { return nil }
                return WindowSlot(app: id, display: display, frame: frame)
            }
        }
    }

    /// Opens the apps that aren't running. Windows for a disconnected display are left alone.
    static func arrange(_ slots: [WindowSlot], on displays: [Display]) async {
        let areas = Dictionary(displays.map { ($0.id, $0.area) }, uniquingKeysWith: { first, _ in first })
        await withTaskGroup(of: Void.self) { group in
            for (app, slots) in Dictionary(grouping: slots, by: \.app) {
                let frames = slots.compactMap { slot in areas[slot.display].map(slot.frame) }
                guard !frames.isEmpty else { continue }
                group.addTask { await arrange(app, frames: frames) }
            }
        }
    }

    private static func arrange(_ id: String, frames: [CGRect]) async {
        var open = openWindows(id)
        if open.isEmpty {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
            let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            // A running app may well have its windows on another Space.
            for _ in 0..<(isRunning ? 6 : 40) where open.isEmpty {
                try? await Task.sleep(for: .milliseconds(500))
                open = openWindows(id)
            }
            // Many apps restore their own window position just after opening.
            try? await Task.sleep(for: .seconds(1))
            open = openWindows(id)
        }
        for (window, frame) in match(open.map { frame($0) ?? .zero }, to: frames) {
            AXUIElementSetAttributeValue(open[window], kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            move(open[window], to: frames[frame])
        }
    }

    /// Pairs each frame with the closest window, so that windows already in place stay there.
    static func match(_ windows: [CGRect], to frames: [CGRect]) -> [(window: Int, frame: Int)] {
        func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
            abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height)
        }
        var pairs = windows.indices.flatMap { window in frames.indices.map { (window: window, frame: $0) } }
            .sorted { distance(windows[$0.window], frames[$0.frame]) < distance(windows[$1.window], frames[$1.frame]) }
        var result: [(window: Int, frame: Int)] = []
        while let best = pairs.first {
            result.append(best)
            pairs.removeAll { $0.window == best.window || $0.frame == best.frame }
        }
        return result
    }

    /// Moves the window in use. Returns why that isn't possible.
    static func moveFocused(_ move: WindowMove, on displays: [Display]) -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return "No window to move" }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1)
        guard let focused = value(element, kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return "No window to move" }
        let window = focused as! AXUIElement
        guard !flag(window, "AXFullScreen") else { return "Leave full screen first" }
        guard let frame = frame(window), let display = display(for: frame, in: displays) else { return "No window to move" }
        var displays = displays
        if move == .nextDisplay {
            guard displays.count > 1 else { return "Only one screen connected" }
            // The window would end up behind the full-screen app, out of sight.
            displays.removeAll { $0.id != display.id && isFullScreen($0) }
            guard displays.count > 1 else { return "The other screen is in full screen" }
        }
        guard let (target, area) = target(move, of: frame, on: display, in: displays) else { return nil }
        self.move(window, to: target)
        // Some windows don't get as small as asked for; keep those from hanging over the edge.
        if let result = self.frame(window), result.maxX > area.maxX + 1 || result.maxY > area.maxY + 1 {
            let x = max(min(result.minX, area.maxX - result.width), area.minX)
            let y = max(min(result.minY, area.maxY - result.height), area.minY)
            self.move(window, to: CGRect(origin: CGPoint(x: x, y: y), size: result.size))
        }
        return nil
    }

    /// Whether the display shows an app in full screen: only such windows cover the menu bar too.
    static func isFullScreen(_ display: Display) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return windows.contains { window in
            guard window[kCGWindowLayer as String] as? Int == 0, let bounds = window[kCGWindowBounds as String],
                  let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary) else { return false }
            return frame.contains(display.bounds.insetBy(dx: 1, dy: 1))
        }
    }

    /// The new frame, and the usable area of the display it's on.
    static func target(
        _ move: WindowMove, of frame: CGRect, on display: Display, in displays: [Display]
    ) -> (frame: CGRect, area: CGRect)? {
        let area = display.area
        switch move {
        case .fill:
            return (area, area)
        case .nextDisplay:
            guard let index = displays.firstIndex(where: { $0.id == display.id }) else { return nil }
            let next = displays[(index + 1) % displays.count]
            return (WindowSlot(app: "", display: display, frame: frame).frame(in: next.area), next.area)
        case .left, .right:
            let choices = [1.0 / 2, 1.0 / 3, 2.0 / 3].map { share in
                let width = (area.width * share).rounded()
                return CGRect(
                    x: move == .left ? area.minX : area.maxX - width, y: area.minY, width: width, height: area.height)
            }
            // Terminals round their size to whole characters.
            func isClose(_ a: CGRect) -> Bool {
                abs(a.minX - frame.minX) < 40 && abs(a.width - frame.width) < 40 && abs(a.height - frame.height) < 40
            }
            let current = choices.firstIndex(where: isClose) ?? choices.count - 1
            return (choices[(current + 1) % choices.count], area)
        }
    }

    private static func display(for frame: CGRect, in displays: [Display]) -> Display? {
        func overlap(_ display: Display) -> CGFloat {
            let shared = display.area.intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return displays.max { overlap($0) < overlap($1) }.flatMap { overlap($0) > 0 ? $0 : nil }
    }

    // MARK: Accessibility

    private static func openWindows(_ id: String) -> [AXUIElement] {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).flatMap(windows)
    }

    /// Normal windows, without those in full screen.
    private static func windows(of app: NSRunningApplication) -> [AXUIElement] {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        // Don't wait long for apps that hang.
        AXUIElementSetMessagingTimeout(element, 1)
        return (value(element, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter { window in
            let subrole = value(window, kAXSubroleAttribute) as? String
            // Some apps, such as Calculator, call their main window a dialog.
            let isNormal = subrole == kAXStandardWindowSubrole
                || subrole == kAXDialogSubrole && value(window, kAXMinimizeButtonAttribute) != nil
            return isNormal && !flag(window, "AXFullScreen")
        }
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func flag(_ element: AXUIElement, _ attribute: String) -> Bool {
        value(element, attribute) as? Bool ?? false
    }

    private static func frame(_ window: AXUIElement) -> CGRect? {
        guard let position = value(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(window, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }

    private static func move(_ window: AXUIElement, to frame: CGRect) {
        var frame = frame
        guard let position = AXValueCreate(.cgPoint, &frame.origin), let size = AXValueCreate(.cgSize, &frame.size) else { return }
        // macOS limits the size to the display the window is on, so size it again once it has moved.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, size)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, size)
    }
}
