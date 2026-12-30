import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings(model: model) }
            Tab("Widget", systemImage: "rectangle.stack") { WidgetSettings(layout: model.layout) }
            Tab("Modes", systemImage: "bolt") { ModeSettings(model: model) }
            Tab("Alerts", systemImage: "bell") { AlertSettings(model: model) }
            Tab("Evening", systemImage: "moon") { EveningSettings(evening: model.evening) }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 600)
    }
}

private struct GeneralSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Show on desktop", isOn: Bindable(model).showsPanel)
                Toggle("Open at login", isOn: Binding(
                    get: { model.system.opensAtLogin }, set: model.system.setOpensAtLogin))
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
                Toggle(isOn: Bindable(model.muteShortcut).isOn) {
                    Text("Mute microphone with \(MuteShortcut.keys)")
                    if model.muteShortcut.isTaken { Text("Another app already uses these keys.") }
                }
            }
        }
    }
}

private struct WidgetSettings: View {
    let layout: WidgetLayout

    var body: some View {
        Form {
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
        }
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
            Section {
                Text("""
                    To use Do Not Disturb with a mode, create two shortcuts in the Shortcuts app with the action \
                    Set Focus: one that turns it on and one that turns it off. Then choose them here. \
                    A mode ends when you switch to another one, or when the call or device that started it is gone.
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
