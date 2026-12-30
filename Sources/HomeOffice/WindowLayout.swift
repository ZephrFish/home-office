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

/// Reads and arranges the windows of other apps. Needs the Accessibility permission.
enum WindowLayout {
    struct Display: Sendable {
        let id: String
        /// Without menu bar and Dock, with the origin at the top left of the main display.
        let area: CGRect
    }

    @MainActor
    static func displays() -> [Display] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
                  let id = CFUUIDCreateString(nil, uuid) as String? else { return nil }
            let area = screen.visibleFrame
            return Display(id: id, area: CGRect(x: area.minX, y: top - area.maxY, width: area.width, height: area.height))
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
