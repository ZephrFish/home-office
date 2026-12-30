import Foundation
import Observation

/// A saved set of desk settings, identified by its name.
struct DeskMode: Codable, Identifiable, Equatable {
    struct Audio: Codable, Equatable {
        let uid: String
        let volume: Float
        let muted: Bool

        init(_ endpoint: AudioModel.Endpoint) {
            uid = endpoint.uid
            volume = endpoint.volume
            muted = endpoint.muted
        }

        init(_ app: AudioModel.AppVolume) {
            uid = app.id
            volume = app.volume
            muted = app.muted
        }
    }

    let name: String
    let output: Audio?
    let input: Audio?
    /// Nil in modes saved before apps were included.
    let apps: [Audio]?
    let brightness: [String: Double]
    let keepsAwake: Bool
    /// Nil in modes saved before dark mode was included.
    let isDark: Bool?

    var id: String { name }
}

@MainActor @Observable
final class AppModel {
    let audio: AudioModel
    let displays = DisplayModel()
    let system = SystemModel()
    let spotify = SpotifyModel()
    let plex = PlexModel()
    let camera = CameraModel()
    let calendar = CalendarModel()
    let appearance = AppearanceModel()
    let volumeKeys: VolumeKeys
    let muteShortcut: MuteShortcut
    @ObservationIgnored var onPanelChange: (Bool) -> Void = { _ in }

    var showsPanel = UserDefaults.standard.object(forKey: "showsPanel") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsPanel, forKey: "showsPanel")
            onPanelChange(showsPanel)
        }
    }

    private(set) var modes = UserDefaults.standard.data(forKey: "modes")
        .flatMap { try? JSONDecoder().decode([DeskMode].self, from: $0) } ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(modes), forKey: "modes") }
    }

    init() {
        audio = AudioModel()
        let hud = HUD()
        volumeKeys = VolumeKeys(audio: audio, hud: hud)
        muteShortcut = MuteShortcut(audio: audio, hud: hud)
        audio.onDevicesChange = { [system] in
            Task {
                // Headphones report their battery shortly after connecting.
                try? await Task.sleep(for: .seconds(3))
                await system.refreshAccessories()
            }
        }
    }

    /// Saves the current settings, replacing a mode of the same name.
    func saveMode(named name: String) {
        let mode = DeskMode(
            name: name,
            output: audio.outputs.first { $0.id == audio.defaultOutput }.map(DeskMode.Audio.init),
            input: audio.inputs.first { $0.id == audio.defaultInput }.map(DeskMode.Audio.init),
            apps: audio.apps.map(DeskMode.Audio.init),
            brightness: Dictionary(uniqueKeysWithValues: displays.screens.map { ($0.id, $0.brightness) }),
            keepsAwake: system.isAwake,
            isDark: appearance.isDark)
        if let index = modes.firstIndex(where: { $0.name == name }) {
            modes[index] = mode
        } else {
            modes.append(mode)
        }
    }

    func delete(_ mode: DeskMode) {
        modes.removeAll { $0.id == mode.id }
    }

    /// Devices that aren't connected are skipped.
    func apply(_ mode: DeskMode) {
        if let apps = mode.apps { audio.setApps(apps.map { ($0.uid, $0.volume, $0.muted) }) }
        if let saved = mode.output, let output = audio.outputs.first(where: { $0.uid == saved.uid }) {
            // Level first, so switching never plays at the old volume.
            audio.setOutputVolume(saved.volume, for: output.id)
            audio.setOutputMuted(saved.muted, for: output.id)
            audio.select(output: output.id)
        }
        if let saved = mode.input, let input = audio.inputs.first(where: { $0.uid == saved.uid }) {
            audio.setInputVolume(saved.volume, for: input.id)
            audio.setInputMuted(saved.muted, for: input.id)
            audio.select(input: input.id)
        }
        for (id, brightness) in mode.brightness { displays.setBrightness(brightness, for: id) }
        system.setAwake(mode.keepsAwake)
        if let isDark = mode.isDark { Task { await appearance.setDark(isDark) } }
    }
}
