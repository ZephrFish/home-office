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
    private var settings: NSWindow?
    /// Watch for clicks elsewhere and Escape while the panel is above other windows.
    private var raisedMonitors: [Any] = []
    private var rescan: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.onPanelChange = { [weak self] in self?.showPanel($0) }
        model.onShowSettings = { [weak self] in self?.showSettings() }
        model.widgetShortcut.onPress = { [weak self] _ in self?.toggleRaised() }
        showPanel(model.showsPanel)
        model.start()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screensChanged), name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// Monitors need a moment after connecting or waking before they answer.
    @objc private func screensChanged() {
        panel?.keepOnScreen()
        rescan?.cancel()
        rescan = Task { [model] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { await model.displays.rescan() }
        }
    }

    /// A window of its own, since SwiftUI's settings can't be opened from the desktop panel.
    private func showSettings() {
        lowerPanel()
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = "Home Office Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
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
        let panel = panel ?? DesktopPanel(ControlsView(model: model))
        self.panel = panel
        return panel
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

/// Sits on the wallpaper, above desktop icons and below every normal window, on all Spaces.
private final class DesktopPanel: NSPanel {
    /// Above all windows instead, also in full screen.
    var isRaised = false {
        didSet {
            level = isRaised ? .statusBar : Self.desktopLevel
            collectionBehavior = isRaised
                ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle] : Self.desktopBehavior
        }
    }

    private static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    private static let desktopBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

    init(_ content: some View) {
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
        if !setFrameUsingName("DesktopPanel") { moveToCorner() }
        setFrameAutosaveName("DesktopPanel")
        NotificationCenter.default.addObserver(
            self, selector: #selector(keepOnScreen), name: NSWindow.didResizeNotification, object: self)
    }

    override var canBecomeKey: Bool { true }

    @objc func keepOnScreen() {
        guard let area = (screen ?? NSScreen.screens.first)?.visibleFrame, !area.contains(frame) else { return }
        // The top edge wins if the panel is taller than the screen.
        setFrameOrigin(NSPoint(
            x: max(area.minX, min(frame.minX, area.maxX - frame.width)),
            y: min(max(frame.minY, area.minY), area.maxY - frame.height)))
    }

    private func moveToCorner() {
        guard let area = NSScreen.screens.first?.visibleFrame else { return }
        setFrameTopLeftPoint(NSPoint(x: area.maxX - frame.width - 20, y: area.maxY - 20))
    }
}
