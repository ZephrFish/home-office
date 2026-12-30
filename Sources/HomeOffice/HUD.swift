import SwiftUI

/// Briefly shows the effect of a key press near the top of the screen, as macOS does for its own keys.
@MainActor
final class HUD {
    enum Detail {
        case level(Float)
        case message(String)
    }

    private struct Content: View {
        let symbol: String
        let detail: Detail

        var body: some View {
            HStack {
                Image(systemName: symbol).frame(width: 24)
                switch detail {
                case .level(let level): ProgressView(value: level)
                case .message(let text): Text(text).lineLimit(1).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16)
            .frame(width: 280, height: 44)
            .glassEffect(.regular, in: .capsule)
        }
    }

    private let host = NSHostingView(rootView: Content(symbol: "", detail: .level(0)))
    private var hide: DispatchWorkItem?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 44), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }()

    func show(_ symbol: String, _ detail: Detail, on screen: NSScreen? = nil, for seconds: Double = 1.2) {
        host.rootView = Content(symbol: symbol, detail: detail)
        if let area = (screen ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.maxY - panel.frame.height - 16))
        }
        panel.orderFrontRegardless()
        hide?.cancel()
        let hide = DispatchWorkItem { [panel] in panel.orderOut(nil) }
        self.hide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: hide)
    }
}
