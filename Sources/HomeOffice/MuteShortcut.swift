import Carbon.HIToolbox
import Foundation
import Observation

/// Mutes and unmutes the microphones from any app. Carbon hot keys need no permission.
@MainActor @Observable
final class MuteShortcut {
    static let keys = "⌃⌥⌘M"

    /// Another app already uses the keys.
    private(set) var isTaken = false

    var isOn = UserDefaults.standard.object(forKey: "muteShortcut") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "muteShortcut")
            update()
        }
    }

    @ObservationIgnored private let audio: AudioModel
    @ObservationIgnored private let hud: HUD
    @ObservationIgnored private var hotKey: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?

    init(audio: AudioModel, hud: HUD) {
        self.audio = audio
        self.hud = hud
    }

    func update() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        isTaken = false
        guard isOn else { return }
        if handler == nil { installHandler() }
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x484F_4D4D, id: 1),
            GetApplicationEventTarget(), 0, &hotKey)
        isTaken = status != noErr
    }

    private func installHandler() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            let shortcut = Unmanaged<MuteShortcut>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { shortcut.toggle() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    private func toggle() {
        let mute = !audio.isMicrophoneMuted
        audio.setMicrophonesMuted(mute)
        Task {
            // Report what the devices say afterwards, not what was asked for.
            try? await Task.sleep(for: .milliseconds(150))
            let live = audio.liveMicrophones()
            if !mute {
                hud.show("mic.fill", .message("Microphone on"))
            } else if live.isEmpty {
                hud.show("mic.slash.fill", .message("Microphone muted"))
            } else {
                hud.show("exclamationmark.triangle.fill", .message("Still on: \(live.joined(separator: ", "))"))
            }
        }
    }
}
