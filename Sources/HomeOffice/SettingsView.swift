import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings(model: model) }
            Tab("Sound", systemImage: "speaker.wave.2") { SoundSettings(audio: model.audio) }
            Tab("Monitors", systemImage: "display") { MonitorSettings(model: model) }
            Tab("Widget", systemImage: "rectangle.stack") { WidgetSettings(model: model) }
            Tab("Modes", systemImage: "bolt") { ModeSettings(model: model) }
            Tab("Alerts", systemImage: "bell") { AlertSettings(model: model) }
            Tab("Evening", systemImage: "moon") { EveningSettings(evening: model.evening) }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 600)
    }
}

private struct GeneralSettings: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                Toggle("Show on desktop", isOn: Bindable(model).showsPanel)
                Toggle("Open at login", isOn: Binding(
                    get: { model.system.opensAtLogin }, set: model.system.setOpensAtLogin))
            }
            Section("Updates") {
                Toggle(isOn: Bindable(model.updates).isOn) {
                    Text("Check for updates")
                    Text("Asks GitHub once a day, and downloads an update when you press Update. Home Office makes no other network requests.")
                }
                LabeledContent {
                    if model.updates.available != nil {
                        Button("What’s New…") { openURL(UpdateModel.page) }
                        Button("Update") { Task { await model.updates.install() } }.disabled(model.updates.isInstalling)
                    } else {
                        Button("Check Now") { Task { await model.updates.check() } }
                            .disabled(model.updates.state == .checking)
                    }
                } label: {
                    Text("Version \(UpdateModel.current.description)")
                    if let status = updateStatus { Text(status) }
                }
            }
            Section("Keyboard") {
                Toggle("Volume keys control monitors", isOn: Bindable(model.mediaKeys).controlsVolume)
                Toggle(isOn: Bindable(model.mediaKeys).controlsBrightness) {
                    Text("Brightness keys control monitors")
                    Text("They change the monitor the pointer is on.")
                }
                if model.mediaKeys.needsPermission {
                    LabeledContent("Needs Accessibility permission to see the keys.") {
                        Button("Allow…") { model.mediaKeys.requestPermission() }
                    }
                }
                shortcut(model.muteShortcut, "M", "Mute the microphone")
                shortcut(model.widgetShortcut, "W", "Show the widget over your windows", "Click elsewhere or press Escape to close it.")
                shortcut(
                    model.windowShortcuts, "← → ↑ ↓", "Arrange windows",
                    "Left and right: half, then a third, then two thirds. Up: fill the screen. Down: next screen.")
            }
            Section("Screens button") {
                Picker(selection: Bindable(model).blacksOutScreens) {
                    Text("Turn the screens off").tag(false)
                    Text("Cover them in black").tag(true)
                } label: {
                    Text("When pressed")
                    if model.blacksOutScreens { Text("Doesn’t lock the Mac: anyone can return with a key press.") }
                }
            }
            Section("Backup") {
                LabeledContent {
                    Button("Export…") { SettingsFile.export() }
                    Button("Import…") { SettingsFile.import() }
                } label: {
                    Text("All modes and settings")
                    Text("Save them to a file, or replace them with those from one.")
                }
            }
        }
    }

    private var updateStatus: String? {
        if model.updates.isInstalling { return "Updating. Home Office restarts by itself." }
        if let problem = model.updates.problem { return problem }
        if let version = model.updates.available { return "Version \(version.description) is out." }
        return switch model.updates.state {
        case .idle: nil
        case .checking: "Checking…"
        case .checked: "This is the latest version."
        case .failed: "Couldn’t reach GitHub. Try again later."
        }
    }

    private func shortcut(_ shortcut: GlobalShortcut, _ keys: String, _ title: String, _ detail: String? = nil) -> some View {
        Toggle(isOn: Bindable(shortcut).isOn) {
            Text("\(title) with \(HotKeys.modifiers)\(keys)")
            if shortcut.isTaken { Text("Another app already uses these keys.") } else if let detail { Text(detail) }
        }
    }
}

private struct SoundSettings: View {
    let audio: AudioModel

    var body: some View {
        Form {
            Section("Microphone") {
                Picker(selection: Bindable(audio).keptMicrophone) {
                    Text("Off").tag(String?.none)
                    ForEach(microphones, id: \.uid) { Text($0.name).tag(String?.some($0.uid)) }
                } label: {
                    Text("Keep this microphone")
                    Text("When headphones connect, they play the sound but don’t become the microphone.")
                }
            }
            Section("Output") {
                Toggle(isOn: Bindable(audio).followsRanking) {
                    Text("Switch to the best output")
                    Text("When devices connect or disconnect. One you pick yourself stays until then.")
                }
                if audio.followsRanking {
                    ForEach(audio.ranking.devices) { device in
                        let isConnected = audio.outputs.contains { $0.uid == device.uid }
                        HStack(spacing: 12) {
                            Text(device.name).foregroundStyle(isConnected ? .primary : .secondary)
                            if !isConnected { Text("Not connected").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            if !isConnected {
                                button("minus.circle", "Forget \(device.name)") { audio.ranking.remove(device.uid) }
                            }
                            button("chevron.up", "Prefer \(device.name) more") { audio.ranking.move(device.uid, by: -1) }
                                .disabled(!audio.ranking.canMove(device.uid, by: -1))
                            button("chevron.down", "Prefer \(device.name) less") { audio.ranking.move(device.uid, by: 1) }
                                .disabled(!audio.ranking.canMove(device.uid, by: 1))
                        }
                    }
                }
            }
        }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 20, height: 20).contentShape(.rect).accessibilityLabel(label)
        }
        .buttonStyle(.plain)
        .help(label)
    }

    /// Connected ones, and the one already chosen.
    private var microphones: [(uid: String, name: String)] {
        let connected = audio.inputs.map { (uid: $0.uid, name: $0.name) }
        guard let kept = audio.keptMicrophone, !connected.contains(where: { $0.uid == kept }) else { return connected }
        return connected + [(uid: kept, name: "Not connected")]
    }
}

private struct MonitorSettings: View {
    let model: AppModel
    @State private var isCopying = false
    @Environment(\.openURL) private var openURL
    private var displays: DisplayModel { model.displays }

    var body: some View {
        Form {
            if displays.isInspecting, displays.details.isEmpty {
                LabeledContent("Asking the monitors what they support…") { ProgressView().controlSize(.small) }
            } else if displays.details.isEmpty {
                Text("No external monitor connected.").foregroundStyle(.secondary)
            }
            ForEach(displays.details) { monitor in
                Section(monitor.name) {
                    LabeledContent("Brightness") {
                        Text(answers(monitor.brightness) ? "Changes the monitor" : "Dims the picture")
                    }
                    Toggle(isOn: Binding(
                        get: { displays.inputs[monitor.id] != nil }, set: { displays.setOffersInputs($0, for: monitor) })) {
                        Text("Show an input menu in the widget")
                        Text(monitor.inputs.isEmpty
                            ? "This monitor doesn’t say which inputs it has."
                            : "Switches between \(monitor.inputs.map(\.name).formatted(.list(type: .and))), for example to use another computer.")
                    }
                    .disabled(monitor.inputs.isEmpty && displays.inputs[monitor.id] == nil)
                }
            }
            Section {
                LabeledContent {
                    Button("Copy Report") {
                        isCopying = true
                        Task {
                            await model.copyMonitorReport()
                            isCopying = false
                        }
                    }
                    .disabled(isCopying)
                    Button("Open an Issue…") { openURL(MonitorReport.issues) }
                } label: {
                    Text("A monitor doesn’t work?")
                    Text("Copy what your monitors respond to, then paste it in an issue on GitHub. It has no serial numbers.")
                }
            }
        }
        .task { await displays.inspect() }
    }

    private func answers(_ reading: DDCReading) -> Bool {
        if case .value(_, let maximum) = reading { maximum > 0 } else { false }
    }
}

private struct DesktopClockSettings: View {
    let clock: DesktopClock

    var body: some View {
        Section("Desktop clock") {
            Toggle(isOn: Bindable(clock).isOn) {
                Text("Show a big clock on the desktop")
                Text("Drag it anywhere, also to another screen.")
            }
            if clock.isOn {
                Picker("Size", selection: Bindable(clock).size) {
                    ForEach(DesktopClock.Size.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Picker("Color", selection: Bindable(clock).light) {
                    ForEach(DesktopClock.Light.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Toggle("24-hour time", isOn: Bindable(clock).uses24Hours)
                Toggle("Seconds", isOn: Bindable(clock).showsSeconds)
                Toggle("Date", isOn: Bindable(clock).showsDate)
            }
        }
    }
}

private struct ClockSettings: View {
    let clocks: WorldClocks
    @State private var search = ""

    var body: some View {
        Section("World clocks") {
            ForEach(clocks.zones, id: \.self) { zone in
                HStack {
                    Text(WorldClocks.city(zone))
                    Text(WorldClocks.region(zone)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    button("minus.circle", "Remove \(WorldClocks.city(zone))") { clocks.remove(zone) }
                }
            }
            TextField("Add", text: $search, prompt: Text("City or time zone"))
            let found = WorldClocks.search(search).filter { !clocks.zones.contains($0) }
            ForEach(found.prefix(5), id: \.self) { zone in
                HStack {
                    Text(WorldClocks.city(zone))
                    Text(WorldClocks.region(zone)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    button("plus.circle", "Add \(WorldClocks.city(zone))") {
                        clocks.add(zone)
                        search = ""
                    }
                }
            }
            if found.isEmpty, !search.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("Nothing found. Try the largest city nearby.").foregroundStyle(.secondary)
            }
        }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 20, height: 20).contentShape(.rect).accessibilityLabel(label)
        }
        .buttonStyle(.plain)
        .help(label)
    }
}

private struct WidgetSettings: View {
    let model: AppModel
    private var layout: WidgetLayout { model.layout }

    var body: some View {
        Form {
            DesktopClockSettings(clock: model.desktopClock)
            Section("Sections") {
                ForEach(layout.order) { section in
                    HStack(spacing: 12) {
                        Toggle(section.title, isOn: Binding(
                            get: { !layout.hidden.contains(section) }, set: { layout.setHidden(!$0, section) }))
                            .toggleStyle(.checkbox)
                        Spacer()
                        move(section, by: -1, "chevron.up", "Move \(section.title) up")
                        move(section, by: 1, "chevron.down", "Move \(section.title) down")
                    }
                }
            }
            ClockSettings(clocks: model.clocks)
            Section("Mac health") {
                Toggle(isOn: Bindable(model.health).showsBusiest) {
                    Text("Show the busiest app")
                    Text("Only while the processor or memory is under pressure.")
                }
            }
            Section("Shortcut buttons") {
                ForEach(model.shortcuts.names, id: \.self) { name in
                    Toggle(name, isOn: Binding(
                        get: { model.shortcuts.buttons.contains(name) }, set: { model.shortcuts.setButton($0, name) }))
                        .toggleStyle(.checkbox)
                }
                if model.shortcuts.names.isEmpty {
                    Text("Create shortcuts in the Shortcuts app first.").foregroundStyle(.secondary)
                }
            }
        }
        .task { await model.shortcuts.refresh() }
    }

    private func move(_ section: WidgetSection, by offset: Int, _ symbol: String, _ label: String) -> some View {
        Button { layout.move(section, by: offset) } label: {
            Image(systemName: symbol).frame(width: 20, height: 20).contentShape(.rect).accessibilityLabel(label)
        }
        .buttonStyle(.plain)
        .disabled(!layout.canMove(section, by: offset))
        .help(label)
    }
}

private struct ModeSettings: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            if model.modes.isEmpty {
                Text("Press + in the widget to save a mode first.").foregroundStyle(.secondary)
            }
            ForEach(model.modes) { mode in
                Section(mode.name) {
                    Picker(selection: binding(mode, \.key)) {
                        Text("None").tag(Int?.none)
                        ForEach(1...9, id: \.self) { Text(HotKeys.modifiers + String($0)).tag(Int?.some($0)) }
                    } label: {
                        Text("Keyboard shortcut")
                        if let key = mode.key, model.takenKeys.contains(key) {
                            Text("Another app already uses these keys.")
                        }
                    }
                    shortcut("When it starts, run", binding(mode, \.startShortcut))
                    shortcut("When it ends, run", binding(mode, \.endShortcut))
                }
            }
            if !model.modes.isEmpty {
                Section("Focus timer") {
                    Picker("While focusing, switch to", selection: Bindable(model.focus).mode) {
                        Text("Nothing").tag(String?.none)
                        ForEach(model.modes) { Text($0.name).tag(String?.some($0.name)) }
                    }
                }
            }
            Section {
                Text("""
                    To use Do Not Disturb with a mode, create two shortcuts in the Shortcuts app with the action \
                    Set Focus: one that turns it on and one that turns it off. Then choose them here. \
                    A mode ends when you switch to another one, or when the call, device or app that started it is gone.
                    """)
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Open Shortcuts") { openURL(URL(string: "shortcuts://")!) }
                    Button("Refresh List") { Task { await model.shortcuts.refresh() } }
                }
            }
        }
        .task { await model.shortcuts.refresh() }
    }

    private func shortcut(_ title: String, _ selection: Binding<String?>) -> some View {
        Picker(title, selection: selection) {
            Text("Nothing").tag(String?.none)
            ForEach(model.shortcuts.names, id: \.self) { Text($0).tag(String?.some($0)) }
            // Also when it was deleted, or the list is still loading.
            if let name = selection.wrappedValue, !model.shortcuts.names.contains(name) {
                Text(name).tag(String?.some(name))
            }
        }
    }

    private func binding<Value>(_ mode: DeskMode, _ path: WritableKeyPath<DeskMode, Value>) -> Binding<Value> {
        Binding(get: { mode[keyPath: path] }, set: { model.set(path, to: $0, for: mode.name) })
    }
}

private struct AlertSettings: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            if model.notifier.status == .notDetermined {
                LabeledContent("Alerts need your permission.") {
                    Button("Allow…") { Task { await model.notifier.requestPermission() } }
                }
            } else if model.notifier.status == .denied {
                LabeledContent("Notifications are off for Home Office.") {
                    Button("Settings…") {
                        openURL(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                }
            }
            Section {
                alert("Meeting reminder", "With a button to join. Uses your Calendar.", Bindable(model.meetingReminder).isOn)
                if model.meetingReminder.isOn {
                    Picker("Remind me", selection: Bindable(model.meetingReminder).lead) {
                        ForEach([1, 2, 5, 10, 15], id: \.self) { Text("\($0) min before").tag($0) }
                    }
                }
            }
            Section {
                alert(
                    "Break reminder", "Five minutes away counts as a break. Waits until calls end.",
                    Bindable(model.breakReminder).isOn)
                if model.breakReminder.isOn {
                    Picker("Remind me after", selection: Bindable(model.breakReminder).minutes) {
                        ForEach([30, 45, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) }
                    }
                }
            }
            Section {
                alert("Disk nearly full", nil, Bindable(model.health).alertsOnLowDisk)
                if model.health.alertsOnLowDisk {
                    Picker("When less than this is free", selection: Bindable(model.health).diskLimit) {
                        ForEach([10, 20, 50, 100], id: \.self) { Text("\($0) GB").tag($0) }
                    }
                }
            }
            Section {
                alert(
                    "Backup status and alert", "Shows each Time Machine disk under Mac health.",
                    Bindable(model.backup).isOn)
                if model.backup.isOn {
                    Picker("Overdue after", selection: Bindable(model.backup).days) {
                        ForEach([2, 7, 14, 30], id: \.self) { Text("\($0) days").tag($0) }
                    }
                    if model.backup.needsPermission {
                        LabeledContent {
                            Button("Settings…") { openURL(BackupModel.permissionSettings) }
                        } label: {
                            Text("Needs Full Disk Access")
                            Text("A broad permission: it lets Home Office read all your files. It reads only Time Machine’s settings.")
                        }
                    }
                }
            }
            Section {
                alert("Low batteries", "At 20%: keyboard, trackpad, mouse and headphones.", Bindable(model.batteryAlerts).isOn)
            }
        }
    }

    /// Turning on the first alert asks for the permission.
    private func alert(_ title: String, _ detail: String?, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: Binding(get: { isOn.wrappedValue }, set: { on in
            isOn.wrappedValue = on
            if on, model.notifier.status == .notDetermined { Task { await model.notifier.requestPermission() } }
        })) {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

private struct EveningSettings: View {
    @Bindable var evening: EveningDimming

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $evening.isOn) {
                    Text("Dim monitors in the evening")
                    Text("Takes half an hour. A monitor you adjust yourself is left alone for the night.")
                }
            }
            if evening.isOn {
                Section {
                    Picker("Dim", selection: $evening.schedule) {
                        Text("From sunset to sunrise").tag(EveningDimming.Schedule.sun)
                        Text("At set times").tag(EveningDimming.Schedule.times)
                    }
                    switch evening.schedule {
                    case .sun:
                        if let place = Sun.place, let times = Sun.times(on: Date(), at: place) {
                            let time = Date.FormatStyle(date: .omitted, time: .shortened)
                            LabeledContent("Today in \(place.name)") {
                                Text("\(times.set.formatted(time)) to \(times.rise.formatted(time))")
                            }
                        } else {
                            Text("Sunset isn’t known for your time zone. Use set times instead.").foregroundStyle(.red)
                        }
                    case .times:
                        LabeledContent("From") { TimeField(title: "From", minutes: $evening.start) }
                        LabeledContent("Until") { TimeField(title: "Until", minutes: $evening.end) }
                    }
                }
                Section {
                    LabeledContent("Dim to") {
                        Slider(value: $evening.level, in: 0.2...0.9)
                        Text(evening.level, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                } footer: {
                    Text("Of each monitor’s daytime brightness.").foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Edits a time given in minutes after midnight.
struct TimeField: View {
    let title: String
    @Binding var minutes: Int

    var body: some View {
        DatePicker(title, selection: Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }), displayedComponents: .hourAndMinute)
            .labelsHidden()
    }
}
