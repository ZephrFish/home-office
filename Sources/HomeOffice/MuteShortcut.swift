import Carbon.HIToolbox
import Foundation
import Observation

/// Mutes and unmutes the microphones from any app.
@MainActor @Observable
final class MuteShortcut {
    static let keys = HotKeys.modifiers + "M"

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
    @ObservationIgnored private let hotKeys: HotKeys

    init(audio: AudioModel, hud: HUD, hotKeys: HotKeys) {
        self.audio = audio
        self.hud = hud
        self.hotKeys = hotKeys
    }

    func update() {
        if isOn {
            isTaken = !hotKeys.set(kVK_ANSI_M) { [weak self] in self?.toggle() }
        } else {
            hotKeys.remove(kVK_ANSI_M)
            isTaken = false
        }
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
