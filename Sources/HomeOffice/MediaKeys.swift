import AppKit
import Observation

/// Makes the keyboard's volume and brightness keys work on monitors macOS can't control.
/// Everything else keeps the system behavior.
@MainActor @Observable
final class MediaKeys {
    enum Key: Int {
        case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7
    }

    struct Press: Equatable {
        let key: Key
        let isDown: Bool
        let isRepeat: Bool
    }

    private(set) var needsPermission = false

    var controlsVolume = UserDefaults.standard.bool(forKey: "volumeKeys") {
        didSet {
            UserDefaults.standard.set(controlsVolume, forKey: "volumeKeys")
            restart()
        }
    }

    /// Changes the monitor the pointer is on.
    var controlsBrightness = UserDefaults.standard.bool(forKey: "brightnessKeys") {
        didSet {
            UserDefaults.standard.set(controlsBrightness, forKey: "brightnessKeys")
            restart()
        }
    }

    @ObservationIgnored private let audio: AudioModel
    @ObservationIgnored private let displays: DisplayModel
    @ObservationIgnored private let hud: HUD
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var permissionCheck: Timer?

    init(audio: AudioModel, displays: DisplayModel, hud: HUD) {
        self.audio = audio
        self.displays = displays
        self.hud = hud
    }

    /// Without permission, keeps trying until it is given.
    func start() {
        guard controlsVolume || controlsBrightness, tap == nil else { return }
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

    private func restart() {
        permissionCheck?.invalidate()
        permissionCheck = nil
        needsPermission = false
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        start()
    }

    private func createTap() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, context in
            let keys = Unmanaged<MediaKeys>.fromOpaque(context!).takeUnretainedValue()
            let isHandled = MainActor.assumeIsolated { keys.handle(type, event) }
            return isHandled ? nil : Unmanaged.passUnretained(event)
        }
        var events: CGEventMask = 1 << NSEvent.EventType.systemDefined.rawValue
        // Some keyboards send the brightness keys as ordinary ones.
        if controlsBrightness { events |= 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue }
        guard AXIsProcessTrusted(), let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: events, callback: callback,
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
        guard let press = Self.press(type, event) else { return false }
        // Same steps as macOS, including the finer ones with Option-Shift.
        let step = event.flags.isSuperset(of: [.maskAlternate, .maskShift]) ? 1.0 / 64 : 1.0 / 16
        switch press.key {
        case .volumeUp: return controlsVolume && changeVolume(press, by: Float(step))
        case .volumeDown: return controlsVolume && changeVolume(press, by: -Float(step))
        case .mute: return controlsVolume && changeVolume(press, by: nil)
        case .brightnessUp: return controlsBrightness && changeBrightness(press, by: step)
        case .brightnessDown: return controlsBrightness && changeBrightness(press, by: -step)
        }
    }

    /// Without a step, mutes or unmutes. Returns whether the press is dealt with.
    private func changeVolume(_ press: Press, by step: Float?) -> Bool {
        guard let output = audio.softwareOutput else { return false }
        guard press.isDown else { return true }
        if let step {
            audio.setOutputVolume(min(max(output.volume + step, 0), 1), for: output.id)
            if output.muted { audio.setOutputMuted(false, for: output.id) }
        } else if !press.isRepeat {
            audio.setOutputMuted(!output.muted, for: output.id)
        }
        if let output = audio.softwareOutput {
            hud.show(
                output.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", .level(output.muted ? 0 : output.volume))
        }
        return true
    }

    private func changeBrightness(_ press: Press, by step: Double) -> Bool {
        guard let pointed = NSScreen.withPointer,
              let screen = displays.screens.first(where: { $0.display == pointed.displayID }) else { return false }
        guard press.isDown else { return true }
        let brightness = min(max(screen.brightness + step, 0), 1)
        displays.setBrightness(brightness, for: screen.id)
        hud.show("sun.max.fill", .level(Float(brightness)), on: pointed)
        return true
    }

    static func press(_ type: CGEventType, _ event: CGEvent) -> Press? {
        if type == .keyDown || type == .keyUp {
            let key: Key
            switch event.getIntegerValueField(.keyboardEventKeycode) {
            case 144: key = .brightnessUp
            case 145: key = .brightnessDown
            default: return nil
            }
            return Press(
                key: key, isDown: type == .keyDown,
                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        }
        guard let event = NSEvent(cgEvent: event), event.type == .systemDefined, event.subtype.rawValue == 8,
              let key = Key(rawValue: (event.data1 & 0xFFFF_0000) >> 16) else { return nil }
        return Press(key: key, isDown: (event.data1 & 0xFF00) >> 8 == 0x0A, isRepeat: event.data1 & 1 == 1)
    }
}

extension NSScreen {
    static var withPointer: NSScreen? {
        screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
    }
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
