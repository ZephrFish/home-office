import AppKit
import Observation

@MainActor @Observable
final class AppModel {
    let audio: AudioModel
    let displays = DisplayModel()
    let system = SystemModel()
    let batteryAlerts = BatteryAlerts()
    let spotify = SpotifyModel()
    let plex = PlexModel()
    let camera = CameraModel()
    let calendar = CalendarModel()
    let vpn = VPNModel()
    let appearance = AppearanceModel()
    let layout = WidgetLayout()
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

    /// Why the windows couldn't be remembered.
    private(set) var windowsProblem: String?

    @ObservationIgnored private let hud = HUD()
    @ObservationIgnored private var triggers = ModeTriggers()
    /// Modes that switched on by themselves, with the settings from before.
    @ObservationIgnored private var automatic: [ModeTriggers.Cause: (before: DeskMode, applied: DeskMode)] = [:]

    init() {
        audio = AudioModel()
        volumeKeys = VolumeKeys(audio: audio, hud: hud)
        muteShortcut = MuteShortcut(audio: audio, hud: hud)
        audio.onDevicesChange = { [weak self] in
            Task {
                // Headphones report their battery shortly after connecting.
                try? await Task.sleep(for: .seconds(3))
                await self?.refreshBatteries()
            }
        }
    }

    func start() {
        volumeKeys.start()
        muteShortcut.update()
        Task {
            await batteryAlerts.start()
            await displays.rescan()
        }
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { await self?.refreshBatteries() }
        }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkTriggers() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    func refreshBatteries() async {
        await system.refreshAccessories()
        await batteryAlerts.check(system.accessories)
    }

    // MARK: Modes

    private func currentSettings(name: String) -> DeskMode {
        DeskMode(
            name: name,
            output: audio.outputs.first { $0.id == audio.defaultOutput }.map(Self.level),
            input: audio.inputs.first { $0.id == audio.defaultInput }.map(Self.level),
            apps: audio.apps.map { DeskMode.Audio(uid: $0.id, volume: $0.volume, muted: $0.muted) },
            brightness: Dictionary(uniqueKeysWithValues: displays.screens.map { ($0.id, $0.brightness) }),
            keepsAwake: system.isAwake,
            isDark: appearance.isDark)
    }

    private static func level(_ endpoint: AudioModel.Endpoint) -> DeskMode.Audio {
        DeskMode.Audio(uid: endpoint.uid, volume: endpoint.volume, muted: endpoint.muted)
    }

    /// Saves the current settings. A mode of the same name is replaced but keeps its triggers and,
    /// with their positions updated, its windows.
    func saveMode(named name: String) {
        var mode = currentSettings(name: name)
        if let index = modes.firstIndex(where: { $0.name == name }) {
            mode.triggers = modes[index].triggers
            mode.windows = modes[index].windows
            modes[index] = mode
            if mode.windows != nil { Task { await setArrangesWindows(true, for: name) } }
        } else {
            modes.append(mode)
        }
    }

    func delete(_ mode: DeskMode) {
        modes.removeAll { $0.id == mode.id }
    }

    func setTriggers(_ triggers: DeskMode.Triggers, for name: String) {
        guard let index = modes.firstIndex(where: { $0.name == name }) else { return }
        modes[index].triggers = triggers.isEmpty ? nil : triggers
    }

    /// Remembers where all windows are now, or forgets them.
    func setArrangesWindows(_ arranges: Bool, for name: String) async {
        windowsProblem = nil
        var windows: [WindowSlot]?
        if arranges {
            guard AXIsProcessTrusted() else {
                windowsProblem = "Allow Home Office under Accessibility, then try again."
                volumeKeys.requestPermission()
                return
            }
            let displays = WindowLayout.displays()
            let found = await Task.detached { await WindowLayout.capture(on: displays) }.value
            guard !found.isEmpty else {
                windowsProblem = "No windows found. Leave full screen on your displays, then try again."
                return
            }
            windows = found
        }
        guard let index = modes.firstIndex(where: { $0.name == name }) else { return }
        modes[index].windows = windows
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
        if let windows = mode.windows, AXIsProcessTrusted() {
            let displays = WindowLayout.displays()
            Task.detached { await WindowLayout.arrange(windows, on: displays) }
        }
    }

    private func checkTriggers() {
        let conditions = ModeTriggers.Conditions(
            isInCall: audio.isInCall, devices: Set(audio.outputs.map(\.uid)), now: Date())
        for event in triggers.update(conditions, modes: modes) {
            switch event {
            case .begin(let name, let cause):
                guard let mode = modes.first(where: { $0.name == name }) else { continue }
                automatic[cause] = (currentSettings(name: name), mode)
                apply(mode)
                hud.show("bolt.fill", .message("Switched to \(name)"))
            case .once(let name):
                guard let mode = modes.first(where: { $0.name == name }) else { continue }
                apply(mode)
                hud.show("clock.fill", .message("Switched to \(name)"))
            case .end(let cause):
                guard let (before, applied) = automatic.removeValue(forKey: cause) else { continue }
                apply(before.undoing(applied, current: currentSettings(name: before.name)))
                hud.show("bolt.slash.fill", .message("\(applied.name) ended"))
            }
        }
    }
}
