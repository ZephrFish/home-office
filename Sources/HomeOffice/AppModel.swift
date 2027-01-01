import AppKit
import Carbon.HIToolbox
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
    let backup: BackupModel
    let focus = FocusTimer()
    let evening: EveningDimming
    let shortcuts: ShortcutsModel
    let spotify = SpotifyModel()
    let plex = PlexModel()
    let camera = CameraModel()
    let calendar = CalendarModel()
    let vpn = VPNModel()
    let appearance = AppearanceModel()
    let layout = WidgetLayout()
    let updates = UpdateModel()
    let clocks = WorldClocks()
    let desktopClock = DesktopClock()
    let headphones = HeadphonesModel()
    let mediaKeys: MediaKeys
    let muteShortcut: GlobalShortcut
    let widgetShortcut: GlobalShortcut
    let windowShortcuts: GlobalShortcut
    @ObservationIgnored var onPanelChange: (Bool) -> Void = { _ in }
    @ObservationIgnored var onShowSettings: () -> Void = {}
    @ObservationIgnored var onShowWelcome: () -> Void = {}
    @ObservationIgnored var onShowCheck: () -> Void = {}

    var showsPanel = UserDefaults.standard.object(forKey: "showsPanel") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsPanel, forKey: "showsPanel")
            onPanelChange(showsPanel)
        }
    }

    /// The Screens button covers them in black instead of turning them off.
    var blacksOutScreens = UserDefaults.standard.bool(forKey: "blacksOutScreens") {
        didSet { UserDefaults.standard.set(blacksOutScreens, forKey: "blacksOutScreens") }
    }

    private(set) var modes = UserDefaults.standard.data(forKey: "modes")
        .flatMap { try? JSONDecoder().decode([DeskMode].self, from: $0) } ?? [] {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(modes), forKey: "modes")
            if modes.map(\.key) != oldValue.map(\.key) || modes.map(\.name) != oldValue.map(\.name) { updateKeys() }
            if modes.map(\.name) != oldValue.map(\.name) { HomeOfficeShortcuts.updateAppShortcutParameters() }
        }
    }

    /// Digits of modes that another app already uses.
    private(set) var takenKeys: Set<Int> = []

    /// Why the windows couldn't be remembered.
    private(set) var windowsProblem: String?

    @ObservationIgnored private let hud = HUD()
    @ObservationIgnored private let hotKeys = HotKeys()
    @ObservationIgnored private let blackout = Blackout()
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
        backup = BackupModel(notifier: notifier)
        evening = EveningDimming(displays: displays)
        shortcuts = ShortcutsModel(hud: hud)
        mediaKeys = MediaKeys(audio: audio, displays: displays, hud: hud)
        muteShortcut = GlobalShortcut(setting: "muteShortcut", keyCodes: [kVK_ANSI_M], hotKeys: hotKeys)
        widgetShortcut = GlobalShortcut(setting: "widgetShortcut", keyCodes: [kVK_ANSI_W], hotKeys: hotKeys)
        windowShortcuts = GlobalShortcut(
            setting: "windowShortcuts", keyCodes: [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow],
            hotKeys: hotKeys)
        muteShortcut.onPress = { [weak self] _ in Task { await self?.setMicrophoneMuted(nil) } }
        windowShortcuts.onPress = { [weak self] in self?.moveWindow($0) }
        calendar.onRefresh = { [meetingReminder] in meetingReminder.check($0, at: $1) }
        focus.onEvent = { [weak self] in self?.focusChanged($0) }
        audio.onMicrophoneKept = { [hud] in hud.show("mic.fill", .message("Kept \($0)")) }
        audio.onOutputFollowed = { [hud] in hud.show("speaker.wave.2.fill", .message("Sound on \($0)")) }
        headphones.onConnect = { [audio] in audio.select(bluetoothAddress: $0) }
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
        widgetShortcut.update()
        windowShortcuts.update()
        updateKeys()
        HomeOfficeShortcuts.updateAppShortcutParameters()
        Task {
            await notifier.start()
            await backup.refresh()
            await displays.rescan()
            evening.update()
            await updates.checkIfDue()
        }
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task {
                await self?.notifier.refresh()
                await self?.refreshBatteries()
                await self?.health.checkDisk()
                await self?.backup.refresh()
                await self?.updates.checkIfDue()
            }
        }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evening.update() }
        }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.checkTriggers()
                // The focus timer has breaks of its own.
                self.breakReminder.check(isInCall: self.audio.isInCall || self.focus.session != nil)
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
            apps: audio.apps.map {
                DeskMode.Audio(uid: $0.id, volume: $0.volume, muted: $0.muted, output: $0.output ?? "")
            },
            brightness: Dictionary(uniqueKeysWithValues: displays.screens.map { ($0.id, $0.brightness) }),
            keepsAwake: system.isAwake,
            isDark: appearance.isDark)
    }

    private static func level(_ endpoint: AudioModel.Endpoint) -> DeskMode.Audio {
        DeskMode.Audio(uid: endpoint.uid, volume: endpoint.volume, muted: endpoint.muted, tone: endpoint.tone)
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
            let isSet = hotKeys.set(keyCode) { [weak self, name = mode.name] in self?.switchToMode(named: name) }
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

    func switchToMode(named name: String) {
        guard let mode = modes.first(where: { $0.name == name }) else { return }
        apply(mode)
        hud.show("bolt.fill", .message("Switched to \(name)"))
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

    /// Asks first, as the way back may only be the buttons of the monitor.
    func switchInput(of screen: DisplayModel.Screen, to input: MonitorInput) async {
        let question = NSAlert()
        question.messageText = "Switch \(screen.name) to \(input.name)?"
        question.informativeText = "It then shows whatever is connected there. If it stays dark, switch back with the monitor’s own buttons."
        question.addButton(withTitle: "Switch")
        question.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard question.runModal() == .alertFirstButtonReturn else { return }
        if await !displays.setInput(input, for: screen.id) {
            hud.show("exclamationmark.triangle.fill", .message("\(screen.name) didn’t respond"))
        }
    }

    func copyMonitorReport() async {
        await displays.rescan()
        await displays.inspect()
        let outputs = audio.outputs.filter { !$0.isBuiltIn && !$0.isVirtual && $0.bluetoothAddress == nil }
        let report = MonitorReport.text(
            monitors: displays.details,
            outputs: outputs.map { .init(name: $0.name, setsVolumeItself: $0.control == .hardware) },
            version: UpdateModel.current.description, system: MonitorReport.system, mac: MonitorReport.mac)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        hud.show("doc.on.doc", .message("Report copied"))
    }

    func lock() {
        if !DeskActions.lock() { hud.show("exclamationmark.triangle.fill", .message("Couldn’t lock the Mac")) }
    }

    func turnScreensOff() async {
        if blacksOutScreens { return blackout.show() }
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

    /// Nil to toggle. Also returns the names of microphones that didn't mute.
    @discardableResult
    func setMicrophoneMuted(_ muted: Bool?) async -> (isMuted: Bool, stillOn: [String]) {
        guard !audio.inputs.isEmpty else {
            hud.show("mic.slash", .message("No microphone connected"))
            return (false, [])
        }
        let mute = muted ?? !audio.isMicrophoneMuted
        audio.setMicrophonesMuted(mute)
        // Report what the devices say afterwards, not what was asked for.
        try? await Task.sleep(for: .milliseconds(150))
        let live = mute ? audio.liveMicrophones() : []
        if !mute {
            hud.show("mic.fill", .message("Microphone on"))
        } else if live.isEmpty {
            hud.show("mic.slash.fill", .message("Microphone muted"))
        } else {
            hud.show("exclamationmark.triangle.fill", .message("Still on: \(live.joined(separator: ", "))"))
        }
        return (mute, live)
    }

    /// Returns false if it isn't connected.
    func selectOutput(_ uid: String) -> Bool {
        guard let output = audio.outputs.first(where: { $0.uid == uid }) else { return false }
        audio.select(output: output.id)
        hud.show("speaker.wave.2.fill", .message("Sound on \(output.name)"))
        return true
    }

    /// They are found shortly after launch, or right away with this.
    func findMonitors() async {
        while displays.isScanning { try? await Task.sleep(for: .milliseconds(50)) }
        if displays.screens.isEmpty { await displays.rescan() }
    }

    private func moveWindow(_ keyCode: Int) {
        guard AXIsProcessTrusted() else {
            hud.show("exclamationmark.triangle.fill", .message("Needs Accessibility permission"))
            return mediaKeys.requestPermission()
        }
        let move: WindowMove = switch keyCode {
        case kVK_LeftArrow: .left
        case kVK_RightArrow: .right
        case kVK_UpArrow: .fill
        default: .nextDisplay
        }
        let displays = WindowLayout.displays()
        Task {
            // Other apps can take their time to answer, but this app's own windows need the main thread.
            let problem = NSApp.isActive
                ? WindowLayout.moveFocused(move, on: displays)
                : await Task.detached { WindowLayout.moveFocused(move, on: displays) }.value
            if let problem { hud.show("macwindow", .message(problem)) }
        }
    }

    private func focusChanged(_ event: FocusTimer.Event) {
        switch event {
        case .began:
            if let name = focus.mode { begin(name, .focus) }
        case .ended:
            end(.focus)
        case .restBegan(let minutes):
            announce("Time for a break", "Take \(minutes) minutes away from the screen.")
        case .restEnded:
            announce("The break is over", "Ready for the next round?")
        }
    }

    private func announce(_ title: String, _ message: String) {
        Task {
            if await notifier.send(id: "focus", title: title, message: message) { return }
            NSSound(named: "Glass")?.play()
            hud.show("timer", .message(title), for: 5)
        }
    }

    // MARK: Applying

    /// Switches to a mode until the matching `end`.
    private func begin(_ name: String, _ cause: ModeTriggers.Cause) {
        guard let mode = modes.first(where: { $0.name == name }) else { return }
        automatic[cause] = (currentSettings(name: name), mode)
        apply(mode)
        hud.show("bolt.fill", .message("Switched to \(name)"))
    }

    private func end(_ cause: ModeTriggers.Cause) {
        guard let (before, applied) = automatic.removeValue(forKey: cause) else { return }
        if ending?.mode == applied.name { runEndShortcut() }
        applySettings(before.undoing(applied, current: currentSettings(name: before.name)))
        hud.show("bolt.slash.fill", .message("\(applied.name) ended"))
    }

    /// Devices that aren't connected are skipped.
    private func applySettings(_ mode: DeskMode) {
        if let apps = mode.apps { audio.setApps(apps) }
        if let saved = mode.output, let output = audio.outputs.first(where: { $0.uid == saved.uid }) {
            // Level first, so switching never plays at the old volume.
            audio.setOutputVolume(saved.volume, for: output.id)
            audio.setOutputMuted(saved.muted, for: output.id)
            if let tone = saved.tone { audio.setTone(tone, for: output.id) }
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
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let conditions = ModeTriggers.Conditions(
            isInCall: audio.isInCall, devices: Set(audio.outputs.map(\.uid)),
            apps: Set(apps.compactMap(\.bundleIdentifier)), now: Date())
        for event in triggers.update(conditions, modes: modes) {
            switch event {
            case .begin(let name, let cause):
                begin(name, cause)
            case .once(let name):
                guard let mode = modes.first(where: { $0.name == name }) else { continue }
                apply(mode)
                hud.show("clock.fill", .message("Switched to \(name)"))
            case .end(let cause):
                end(cause)
            }
        }
    }
}
