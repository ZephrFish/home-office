import SwiftUI

/// Covers all screens in black without locking the Mac. A key press or a click ends it.
@MainActor
final class Blackout {
    private final class Cover: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    @MainActor @Observable
    fileprivate final class Hint {
        var isVisible = true
    }

    private struct Content: View {
        let hint: Hint

        var body: some View {
            ZStack {
                Color.black
                Text("Press a key or click to return")
                    .font(.largeTitle)
                    .foregroundStyle(.gray)
                    .opacity(hint.isVisible ? 1 : 0)
                    .animation(.easeInOut(duration: 0.4), value: hint.isVisible)
            }
            .ignoresSafeArea()
        }
    }

    private var covers: [NSWindow] = []
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var previousApp: NSRunningApplication?
    private var hint = Hint()
    private var hideHint: Task<Void, Never>?

    func show() {
        guard covers.isEmpty else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        hint = Hint()
        covers = NSScreen.screens.map(makeCover)
        // Has to be active, so that no key press reaches an app that can't be seen.
        NSApp.activate(ignoringOtherApps: true)
        covers.first?.makeKeyAndOrderFront(nil)
        covers.forEach { $0.orderFrontRegardless() }
        NSCursor.hide()
        showHint()

        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .mouseMoved, .scrollWheel]
        ) { [weak self] event in
            if [.mouseMoved, .scrollWheel].contains(event.type) { self?.showHint() } else { self?.hide() }
            return nil
        }
        for name in [NSApplication.didResignActiveNotification, NSApplication.didChangeScreenParametersNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.hide() }
            })
        }
    }

    func hide() {
        guard !covers.isEmpty else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        hideHint?.cancel()
        covers.forEach { $0.orderOut(nil) }
        covers = []
        NSCursor.unhide()
        if NSApp.isActive { previousApp?.activate() }
        previousApp = nil
    }

    private func showHint() {
        hint.isVisible = true
        hideHint?.cancel()
        hideHint = Task { [hint] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { hint.isVisible = false }
        }
    }

    private func makeCover(_ screen: NSScreen) -> NSWindow {
        let cover = Cover(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false
        cover.contentView = NSHostingView(rootView: Content(hint: hint))
        cover.backgroundColor = .black
        cover.acceptsMouseMovedEvents = true
        // Above the menu bar, notifications and the covers that dim monitors.
        cover.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        cover.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        cover.setFrame(screen.frame, display: true)
        return cover
    }
}
