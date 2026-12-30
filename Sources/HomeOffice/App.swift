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
    private var rescan: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.onPanelChange = { [weak self] in self?.showPanel($0) }
        showPanel(model.showsPanel)
        model.volumeKeys.start()
        model.muteShortcut.update()
        Task { await model.displays.rescan() }

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screensChanged), name: NSWorkspace.didWakeNotification, object: nil)
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [model] _ in
            Task { await model.system.refreshAccessories() }
        }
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

    private func showPanel(_ show: Bool) {
        if show {
            let panel = panel ?? DesktopPanel(ControlsView(model: model))
            self.panel = panel
            panel.orderFront(nil)
            panel.keepOnScreen()
        } else {
            panel?.orderOut(nil)
        }
    }
}

/// Sits on the wallpaper, above desktop icons and below every normal window, on all Spaces.
private final class DesktopPanel: NSPanel {
    init(_ content: some View) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let controller = NSHostingController(
            rootView: content.glassEffect(.regular, in: .rect(cornerRadius: 24)))
        contentViewController = controller
        setContentSize(controller.view.fittingSize)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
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
