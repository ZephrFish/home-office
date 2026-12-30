import Observation
import SwiftUI

/// Makes the keyboard's volume keys work on outputs macOS can't control. Other outputs keep the system behavior.
@MainActor @Observable
final class VolumeKeys {
    enum Key: Int {
        case up = 0, down = 1, mute = 7
    }

    struct Press: Equatable {
        let key: Key
        let isDown: Bool
        let isRepeat: Bool
    }

    private(set) var needsPermission = false

    var isOn = UserDefaults.standard.bool(forKey: "volumeKeys") {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "volumeKeys")
            if isOn { start() } else { stop() }
        }
    }

    @ObservationIgnored private let audio: AudioModel
    @ObservationIgnored private let hud = VolumeHUD()
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var permissionCheck: Timer?

    init(audio: AudioModel) { self.audio = audio }

    /// Without permission, keeps trying until it is given.
    func start() {
        guard isOn, tap == nil else { return }
        needsPermission = !createTap()
        if !needsPermission {
            permissionCheck?.invalidate()
            permissionCheck = nil
        } else if permissionCheck == nil {
            permissionCheck = .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.start() }
            }
        }
    }

    func requestPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private func stop() {
        permissionCheck?.invalidate()
        permissionCheck = nil
        needsPermission = false
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
    }

    private func createTap() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, context in
            let keys = Unmanaged<VolumeKeys>.fromOpaque(context!).takeUnretainedValue()
            let isHandled = MainActor.assumeIsolated { keys.handle(type, event) }
            return isHandled ? nil : Unmanaged.passUnretained(event)
        }
        guard AXIsProcessTrusted(), let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << NSEvent.EventType.systemDefined.rawValue, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard let event = NSEvent(cgEvent: event), let press = Self.press(event),
              let output = audio.softwareOutput else { return false }
        guard press.isDown else { return true }

        switch press.key {
        case .mute:
            if !press.isRepeat { audio.setOutputMuted(!output.muted, for: output.id) }
        case .up, .down:
            // Same steps as macOS, including the finer ones with Option-Shift.
            let step: Float = event.modifierFlags.isSuperset(of: [.option, .shift]) ? 1 / 64 : 1 / 16
            audio.setOutputVolume(min(max(output.volume + (press.key == .up ? step : -step), 0), 1), for: output.id)
            if output.muted { audio.setOutputMuted(false, for: output.id) }
        }
        if let output = audio.softwareOutput { hud.show(level: output.volume, muted: output.muted) }
        return true
    }

    static func press(_ event: NSEvent) -> Press? {
        guard event.type == .systemDefined, event.subtype.rawValue == 8,
              let key = Key(rawValue: (event.data1 & 0xFFFF_0000) >> 16) else { return nil }
        return Press(key: key, isDown: (event.data1 & 0xFF00) >> 8 == 0x0A, isRepeat: event.data1 & 1 == 1)
    }
}

/// Briefly shows the new volume, as macOS does for its own.
@MainActor
private final class VolumeHUD {
    private struct Content: View {
        let level: Float
        let muted: Bool

        var body: some View {
            HStack {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 24)
                ProgressView(value: muted ? 0 : level)
            }
            .padding(.horizontal, 16)
            .frame(width: 240, height: 44)
            .glassEffect(.regular, in: .capsule)
        }
    }

    private let host = NSHostingView(rootView: Content(level: 0, muted: false))
    private var hide: DispatchWorkItem?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 44), styleMask: [.borderless, .nonactivatingPanel],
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

    func show(level: Float, muted: Bool) {
        host.rootView = Content(level: level, muted: muted)
        if let area = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.maxY - panel.frame.height - 16))
        }
        panel.orderFrontRegardless()
        hide?.cancel()
        let hide = DispatchWorkItem { [panel] in panel.orderOut(nil) }
        self.hide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: hide)
    }
}
