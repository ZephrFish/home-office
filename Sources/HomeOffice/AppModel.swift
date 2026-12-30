import AppKit
import Observation

@MainActor @Observable
final class AppModel {
    let audio: AudioModel
    let displays = DisplayModel()
    let system = SystemModel()
    let notifier: Notifier
    let batteryAlerts: BatteryAlerts
    let meetingReminder: MeetingReminder
    let breakReminder: BreakReminder
    let health: HealthModel
    let evening: EveningDimming
    let shortcuts: ShortcutsModel
    let spotify = SpotifyModel()
    let plex = PlexModel()
    let camera = CameraModel()
    let calendar = CalendarModel()
    let vpn = VPNModel()
    let appearance = AppearanceModel()
    let layout = WidgetLayout()
    let mediaKeys: MediaKeys
    let muteShortcut: MuteShortcut
    @ObservationIgnored var onPanelChange: (Bool) -> Void = { _ in }
    @ObservationIgnored var onShowSettings: () -> Void = {}

    var showsPanel = UserDefaults.standard.object(forKey: "showsPanel") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsPanel, forKey: "showsPanel")
            onPanelChange(showsPanel)
        }
    }

    private(set) var modes = UserDefaults.standard.data(forKey: "modes")
        .flatMap { try? JSONDecoder().decode([DeskMode].self, from: $0) } ?? [] {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(modes), forKey: "modes")
            if modes.map(\.key) != oldValue.map(\.key) || modes.map(\.name) != oldValue.map(\.name) { updateKeys() }
        }
    }

    /// Digits of modes that another app already uses.
    private(set) var takenKeys: Set<Int> = []

    /// Why the windows couldn't be remembered.
    private(set) var windowsProblem: String?

    @ObservationIgnored private let hud = HUD()
    @ObservationIgnored private let hotKeys = HotKeys()
    /// What to run once the current mode ends.
    @ObservationIgnored private var ending: (mode: String, shortcut: String)?
    @ObservationIgnored private var isTurningScreensOff = false
    @ObservationIgnored private var triggers = ModeTriggers()
    /// Modes that switched on by themselves, with the settings from before.
    @ObservationIgnored private var automatic: [ModeTriggers.Cause: (before: DeskMode, applied: DeskMode)] = [:]

    init() {
        audio = AudioModel()
        notifier = Notifier()
        batteryAlerts = BatteryAlerts(notifier: notifier)
        meetingReminder = MeetingReminder(notifier: notifier)
        breakReminder = BreakReminder(notifier: notifier)
        health = HealthModel(notifier: notifier)
        evening = EveningDimming(displays: displays)
        shortcuts = ShortcutsModel(hud: hud)
        mediaKeys = MediaKeys(audio: audio, displays: displays, hud: hud)
        muteShortcut = MuteShortcut(audio: audio, hud: hud, hotKeys: hotKeys)
        calendar.onRefresh = { [meetingReminder] in meetingReminder.check($0, at: $1) }
        audio.onDevicesChange = { [weak self] in
            Task {
                // Headphones report their battery shortly after connecting.
                try? await Task.sleep(for: .seconds(3))
                await self?.refreshBatteries()
            }
        }
    }

    func start() {
        mediaKeys.start()
        muteShortcut.update()
        updateKeys()
        Task {
            await notifier.start()
            await displays.rescan()
            evening.update()
        }
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task {
                await self?.notifier.refresh()
                await self?.refreshBatteries()
                await self?.health.checkDisk()
            }
        }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evening.update() }
        }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.checkTriggers()
                self.breakReminder.check(isInCall: self.audio.isInCall)
            }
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

    /// Saves the current settings. A mode of the same name is replaced but keeps its triggers,
    /// shortcuts and, with their positions updated, its windows.
    func saveMode(named name: String) {
        var mode = currentSettings(name: name)
        if let index = modes.firstIndex(where: { $0.name == name }) {
            mode.triggers = modes[index].triggers
            mode.key = modes[index].key
            mode.startShortcut = modes[index].startShortcut
            mode.endShortcut = modes[index].endShortcut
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

    func set<Value>(_ path: WritableKeyPath<DeskMode, Value>, to value: Value, for name: String) {
        guard let index = modes.firstIndex(where: { $0.name == name }) else { return }
        var changed = modes
        changed[index][keyPath: path] = value
        // A digit belongs to one mode only.
        if let key = changed[index].key {
            for other in changed.indices where other != index && changed[other].key == key { changed[other].key = nil }
        }
        modes = changed
    }

    private func updateKeys() {
        takenKeys = []
        for (index, keyCode) in HotKeys.digits.enumerated() {
            guard let mode = modes.first(where: { $0.key == index + 1 }) else {
                hotKeys.remove(keyCode)
                continue
            }
            let isSet = hotKeys.set(keyCode) { [weak self, name = mode.name] in
                guard let self, let mode = self.modes.first(where: { $0.name == name }) else { return }
                self.apply(mode)
                self.hud.show("bolt.fill", .message("Switched to \(name)"))
            }
            if !isSet { takenKeys.insert(index + 1) }
        }
    }

    /// Remembers where all windows are now, or forgets them.
    func setArrangesWindows(_ arranges: Bool, for name: String) async {
        windowsProblem = nil
        var windows: [WindowSlot]?
        if arranges {
            guard AXIsProcessTrusted() else {
                windowsProblem = "Allow Home Office under Accessibility, then try again."
                mediaKeys.requestPermission()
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

    func apply(_ mode: DeskMode) {
        if ending?.mode != mode.name { runEndShortcut() }
        if let shortcut = mode.startShortcut { shortcuts.run(shortcut) }
        ending = mode.endShortcut.map { (mode.name, $0) }
        applySettings(mode)
    }

    private func runEndShortcut() {
        if let ending { shortcuts.run(ending.shortcut) }
        ending = nil
    }

    // MARK: Desk

    func lock() {
        if !DeskActions.lock() { hud.show("exclamationmark.triangle.fill", .message("Couldn’t lock the Mac")) }
    }

    func turnScreensOff() async {
        guard !isTurningScreensOff else { return }
        isTurningScreensOff = true
        defer { isTurningScreensOff = false }
        // Time to take the hand off the trackpad.
        for seconds in [3, 2, 1] {
            hud.show("display", .message("Screens off in \(seconds)…"), on: .withPointer)
            try? await Task.sleep(for: .seconds(1))
        }
        if await !DeskActions.turnScreensOff() {
            hud.show("exclamationmark.triangle.fill", .message("Couldn’t turn the screens off"))
        }
    }

    func ejectDrives() async {
        let volumes = DeskActions.ejectableVolumes()
        guard !volumes.isEmpty else { return hud.show("eject.fill", .message("No drives to eject")) }
        let busy = await DeskActions.eject(volumes)
        if busy.isEmpty {
            hud.show("eject.fill", .message(volumes.count == 1 ? "Ejected \(volumes[0].name)" : "Ejected \(volumes.count) drives"))
        } else {
            hud.show("exclamationmark.triangle.fill", .message("In use: \(busy.map(\.name).joined(separator: ", "))"))
        }
    }

    // MARK: Applying

    /// Devices that aren't connected are skipped.
    private func applySettings(_ mode: DeskMode) {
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
                if ending?.mode == applied.name { runEndShortcut() }
                applySettings(before.undoing(applied, current: currentSettings(name: before.name)))
                hud.show("bolt.slash.fill", .message("\(applied.name) ended"))
            }
        }
    }
}
