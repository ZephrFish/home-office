import AppIntents
import SwiftUI

@main
struct HomeOfficeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra(
            delegate.model.audio.isMicrophoneMuted ? "Home Office, microphone muted" : "Home Office",
            systemImage: delegate.model.audio.isMicrophoneMuted ? "mic.slash.fill" : "slider.horizontal.3"
        ) {
            ControlsView(model: delegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var panel: DesktopPanel?
    private var clock: DesktopPanel?
    private var settings: NSWindow?
    private var welcome: NSWindow?
    private var check: (window: NSWindow, model: CallCheck)?
    /// Watch for clicks elsewhere and Escape while the panel is above other windows.
    private var raisedMonitors: [Any] = []
    private var rescan: Task<Void, Never>?

    override init() {
        super.init()
        // Early, as an action can be what launches the app.
        AppDependencyManager.shared.add(dependency: self.model)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.onPanelChange = { [weak self] in self?.showPanel($0) }
        model.onShowSettings = { [weak self] in self?.showSettings() }
        model.onShowWelcome = { [weak self] in self?.showWelcome() }
        model.onShowCheck = { [weak self] in self?.showCheck() }
        model.widgetShortcut.onPress = { [weak self] _ in self?.toggleRaised() }
        model.desktopClock.onChange = { [weak self] in self?.showClock($0) }
        showPanel(model.showsPanel)
        showClock(model.desktopClock.isOn)
        model.start()
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            // Someone with modes has used the app before it had a welcome.
            if model.modes.isEmpty { showWelcome() }
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screensChanged), name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// Monitors need a moment after connecting or waking before they answer.
    @objc private func screensChanged() {
        panel?.keepOnScreen()
        clock?.keepOnScreen()
        rescan?.cancel()
        rescan = Task { [model] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { await model.displays.rescan() }
        }
    }

    private func showSettings() {
        let window = settings ?? Self.window("Home Office Settings", SettingsView(model: model))
        settings = window
        show(window)
    }

    private func showWelcome() {
        let window = welcome ?? Self.window("Welcome", WelcomeView(model: model) { [weak self] in self?.welcome?.close() })
        welcome = window
        show(window)
    }

    private func showCheck() {
        if let check { return show(check.window) }
        let check = CallCheck()
        let window = Self.window("Camera and Microphone", CallCheckView(check: check, audio: model.audio))
        window.delegate = self
        self.check = (window, check)
        show(window)
    }

    private func show(_ window: NSWindow) {
        lowerPanel()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Made here, since SwiftUI's own settings window can't be opened from the desktop panel.
    private static func window(_ title: String, _ content: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func showPanel(_ show: Bool) {
        if show {
            let panel = makePanel()
            panel.orderFront(nil)
            panel.keepOnScreen()
        } else {
            lowerPanel()
            panel?.orderOut(nil)
        }
    }

    private func makePanel() -> DesktopPanel {
        let panel = panel ?? DesktopPanel(ControlsView(model: model), name: "DesktopPanel", corner: .right)
        self.panel = panel
        return panel
    }

    private func showClock(_ show: Bool) {
        guard show else {
            clock?.close()
            clock = nil  // so that it doesn't keep ticking
            return
        }
        guard clock == nil else { return }
        let content = DesktopClockView(clock: model.desktopClock) { [weak self] in self?.showSettings() }
        let clock = DesktopPanel(content, name: "DesktopClock", corner: .left)
        clock.isMovedByAnyClick = true
        self.clock = clock
        clock.orderFront(nil)
        clock.keepOnScreen()
    }

    private func toggleRaised() {
        guard raisedMonitors.isEmpty else { return lowerPanel() }
        let panel = makePanel()
        panel.isRaised = true
        panel.keepOnScreen()
        panel.orderFrontRegardless()
        panel.makeKey()
        raisedMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.lowerPanel() }
            },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return event }  // Escape
                self?.lowerPanel()
                return nil
            },
        ].compactMap { $0 }
    }

    private func lowerPanel() {
        guard !raisedMonitors.isEmpty else { return }
        raisedMonitors.forEach(NSEvent.removeMonitor)
        raisedMonitors = []
        panel?.isRaised = false
        if model.showsPanel { panel?.orderFront(nil) } else { panel?.orderOut(nil) }
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let check, notification.object as? NSWindow === check.window else { return }
        check.model.stop()
        self.check = nil
    }
}

/// Sits on the wallpaper, above desktop icons and below every normal window, on all Spaces.
private final class DesktopPanel: NSPanel {
    enum Corner { case left, right }
    /// Above all windows instead, also in full screen.
    var isRaised = false {
        didSet {
            level = isRaised ? .statusBar : Self.desktopLevel
            collectionBehavior = isRaised
                ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle] : Self.desktopBehavior
        }
    }

    /// For content without controls. Its context menu would otherwise take the clicks that move the panel.
    var isMovedByAnyClick = false

    private static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    private static let desktopBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

    /// Goes to a corner at the top of the main screen at first, and later to where it was left.
    init(_ content: some View, name: String, corner: Corner) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let controller = NSHostingController(
            rootView: content.glassEffect(.regular, in: .rect(cornerRadius: 24)))
        contentViewController = controller
        setContentSize(controller.view.fittingSize)
        level = Self.desktopLevel
        collectionBehavior = Self.desktopBehavior
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        if !setFrameUsingName(name) { move(to: corner) }
        setFrameAutosaveName(name)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keepOnScreen), name: NSWindow.didResizeNotification, object: self)
    }

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        // A click with Control opens the menu.
        if isMovedByAnyClick, event.type == .leftMouseDown, !event.modifierFlags.contains(.control) {
            performDrag(with: event)
        } else {
            super.sendEvent(event)
        }
    }

    @objc func keepOnScreen() {
        guard let area = (screen ?? NSScreen.screens.first)?.visibleFrame, !area.contains(frame) else { return }
        // The top edge wins if the panel is taller than the screen.
        setFrameOrigin(NSPoint(
            x: max(area.minX, min(frame.minX, area.maxX - frame.width)),
            y: min(max(frame.minY, area.minY), area.maxY - frame.height)))
    }

    private func move(to corner: Corner) {
        guard let area = NSScreen.screens.first?.visibleFrame else { return }
        let x = corner == .left ? area.minX + 20 : area.maxX - frame.width - 20
        setFrameTopLeftPoint(NSPoint(x: x, y: area.maxY - 20))
    }
}
