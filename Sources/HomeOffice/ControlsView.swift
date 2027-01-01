import SwiftUI

struct ControlsView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ModesSection(model: model)
            if let version = model.updates.available { UpdateRow(version: version, updates: model.updates) }
            ForEach(model.layout.visible, content: section)
        }
        .padding(16)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .task { await model.refreshBatteries() }
    }

    @ViewBuilder
    private func section(_ section: WidgetSection) -> some View {
        switch section {
        case .status:
            Button { model.onShowCheck() } label: {
                InUseRow(microphone: model.audio.microphoneUsers, camera: model.camera.active).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Checks your camera and microphone")
        case .vpn: VPNRow(vpn: model.vpn)
        case .meeting: MeetingSection(calendar: model.calendar)
        case .clocks:
            if !model.clocks.zones.isEmpty { ClockSection(zones: model.clocks.zones) }
        case .focus: FocusSection(focus: model.focus)
        case .media:
            if model.spotify.isRunning { SpotifySection(spotify: model.spotify) }
            if model.plex.isRunning { PlexSection(plex: model.plex) }
        case .shortcuts:
            if !model.shortcuts.buttons.isEmpty { ShortcutSection(shortcuts: model.shortcuts) }
        case .sound: OutputSection(audio: model.audio, headphones: model.headphones, paired: model.system.pairedAudio)
        case .apps: AppsSection(audio: model.audio)
        case .microphone: InputSection(audio: model.audio)
        case .brightness: DisplaySection(model: model)
        case .batteries:
            BatterySection(accessories: model.system.accessories, alerts: model.batteryAlerts, notifier: model.notifier)
        case .health: HealthSection(health: model.health, backup: model.backup)
        case .switches: SystemSection(model: model)
        case .desk: DeskSection(model: model)
        }
    }
}

private struct UpdateRow: View {
    let version: Version
    let updates: UpdateModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "arrow.down.circle.fill").frame(width: 20).foregroundStyle(.tint)
                Text(updates.isInstalling ? "Updating to \(version.description)…" : "Version \(version.description) is out")
                    .lineLimit(1)
                Spacer()
                if updates.isInstalling {
                    ProgressView().controlSize(.small).accessibilityLabel("Updating")
                } else {
                    Button("Update") { Task { await updates.install() } }.controlSize(.small)
                        .help("Download and install it. Home Office restarts by itself.")
                    Button { updates.skip() } label: {
                        Image(systemName: "xmark").font(.caption).frame(width: 16, height: 16).contentShape(.rect)
                            .accessibilityLabel("Skip this version")
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Skip this version")
                }
            }
            if let problem = updates.problem {
                Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                Button("Open Download Page") { openURL(UpdateModel.page) }.controlSize(.small)
            }
        }
    }
}

private struct ClockSection: View {
    let zones: [String]

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 6) {
                ForEach(zones, id: \.self) { id in
                    if let zone = TimeZone(identifier: id) { row(id, zone, at: context.date) }
                }
            }
        }
    }

    private func row(_ id: String, _ zone: TimeZone, at date: Date) -> some View {
        var time = Date.FormatStyle(date: .omitted, time: .shortened)
        time.timeZone = zone
        return HStack {
            Image(systemName: "clock").frame(width: 20)
            Text(WorldClocks.city(id)).lineLimit(1)
            Spacer()
            Text(WorldClocks.difference(of: zone, from: .current, at: date))
                .font(.caption).foregroundStyle(.secondary).fixedSize()
            Text(date.formatted(time)).monospacedDigit().fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct FocusSection: View {
    let focus: FocusTimer

    var body: some View {
        HStack {
            Image(systemName: "timer").frame(width: 20)
            if let session = focus.session {
                Text(session.phase == .work ? "Focus" : "Break")
                Text(timerInterval: session.start...session.end, countsDown: true)
                    .monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("Stop") { focus.stop() }.controlSize(.small)
            } else {
                Text("Focus")
                Spacer()
                ForEach([25, 50], id: \.self) { minutes in
                    Button("\(minutes) min") { focus.start(minutes: minutes) }
                        .controlSize(.small)
                        .help("Work for \(minutes) minutes, then take \(FocusTimer.rest(after: minutes)) off")
                }
            }
        }
    }
}

private struct ShortcutSection: View {
    let shortcuts: ShortcutsModel

    var body: some View {
        TwoColumns(items: shortcuts.buttons, id: \.self) { name in
            Button { shortcuts.run(name) } label: { Text(name).lineLimit(1).frame(maxWidth: .infinity) }
                .help("Run the shortcut \(name)")
        }
    }
}

/// Not a lazy grid: those sometimes leave out their items in the desktop panel.
private struct TwoColumns<Item, ID: Hashable, Cell: View>: View {
    let items: [Item]
    let id: KeyPath<Item, ID>
    @ViewBuilder let cell: (Item) -> Cell

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { index in
                HStack(spacing: 8) {
                    ForEach(items[index..<min(index + 2, items.count)], id: id) { item in
                        cell(item).frame(maxWidth: .infinity)
                    }
                    if index + 1 == items.count { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
            }
        }
    }
}

private struct HealthSection: View {
    let health: HealthModel
    let backup: BackupModel
    @AppStorage("expanded.health") private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Mac health", isExpanded: $isExpanded)
            if isExpanded {
                Grid(alignment: .leading, verticalSpacing: 8) {
                    GridRow {
                        item(
                            "Processor", symbol: "cpu", "CPU \(percent(health.rates?.processor))",
                            isHigh: (health.rates?.processor ?? 0) > 0.9)
                        item(
                            "Memory", symbol: "memorychip", "Memory \(percent(health.memory))",
                            isHigh: health.isMemoryShort)
                    }
                    GridRow {
                        item(
                            "Disk space", symbol: "internaldrive",
                            "\(health.freeDisk?.formatted(.byteCount(style: .file)) ?? "–") free",
                            isHigh: health.freeDisk.map { HealthModel.isLow($0, limit: health.diskLimit, wasLow: false) } ?? false)
                        item(
                            "Network", symbol: "network",
                            "↓\(speed(health.rates?.received)) ↑\(speed(health.rates?.sent)) MB/s", isHigh: false)
                    }
                }
                .font(.callout)
                // Runs only while the section is open.
                .task {
                    while !Task.isCancelled {
                        await health.sample()
                        try? await Task.sleep(for: .seconds(3))
                    }
                }
                if let busiest = health.busiest {
                    Label(busiest, systemImage: "gauge.with.dots.needle.67percent")
                        .font(.callout).foregroundStyle(.orange).lineLimit(1)
                }
                if backup.isOn { BackupRows(backup: backup) }
            }
        }
    }

    private func percent(_ value: Double?) -> String {
        value?.formatted(.percent.precision(.fractionLength(0))) ?? "–"
    }

    /// Megabytes, short enough for half a row.
    private func speed(_ bytes: Double?) -> String {
        guard let bytes else { return "–" }
        return (bytes / 1e6).formatted(.number.precision(.fractionLength(bytes < 10e6 ? 1 : 0)))
    }

    private func item(_ name: String, symbol: String, _ value: String, isHigh: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(.secondary)
            Text(value).monospacedDigit().lineLimit(1).foregroundStyle(isHigh ? .red : .primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(value)")
    }
}

private struct BackupRows: View {
    let backup: BackupModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        if backup.needsPermission {
            HStack {
                Text("Backup status needs Full Disk Access.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Settings…") { openURL(BackupModel.permissionSettings) }.controlSize(.small)
            }
        } else if backup.disks.isEmpty {
            Text("Time Machine has no backup disk.").font(.caption).foregroundStyle(.secondary)
        }
        ForEach(backup.disks) { disk in
            let isOverdue = disk.isOverdue(at: Date(), days: backup.days)
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath").frame(width: 20).foregroundStyle(.secondary)
                Text(disk.name).lineLimit(1)
                Spacer()
                Text(disk.last?.formatted(.relative(presentation: .named)) ?? "Never")
                    .foregroundStyle(isOverdue ? .red : .secondary).fixedSize()
            }
            .font(.callout)
            .help(disk.last.map { "Last backup: \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "No backup yet")
            .accessibilityElement(children: .combine)
        }
    }
}

private struct DeskSection: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            button("Lock", symbol: "lock.fill", help: "Lock the Mac") { model.lock() }
            button(
                "Screens", symbol: "display",
                help: model.blacksOutScreens ? "Cover the screens in black" : "Turn the screens off"
            ) { Task { await model.turnScreensOff() } }
            button("Eject", symbol: "eject.fill", help: "Eject all drives that aren’t in use") {
                Task { await model.ejectDrives() }
            }
        }
    }

    private func button(_ title: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }
            .help(help)
            .accessibilityLabel(help)
    }
}

private struct VPNRow: View {
    let vpn: VPNModel

    var body: some View {
        HStack(spacing: 6) {
            let isOn = !vpn.connections.isEmpty
            let names = vpn.connections.map(\.name).joined(separator: ", ")
            Image(systemName: isOn ? "lock.shield.fill" : "lock.shield").frame(width: 20)
                .foregroundStyle(isOn ? .green : .secondary)
            Text(isOn ? names : "VPN off").lineLimit(1).foregroundStyle(isOn ? .primary : .secondary)
                .help(isOn ? "Connected: \(names)" : "No VPN is connected")
                .accessibilityLabel(isOn ? "VPN connected: \(names)" : "VPN off")
            Spacer()
            if vpn.needsViscosityPermission {
                Button("Allow Viscosity…") { Task { await vpn.allowViscosity() } }.controlSize(.small)
                    .help("Lets Home Office ask Viscosity which connections are on")
            }
        }
        .font(.callout)
    }
}

/// A section title that folds the section when clicked.
private struct SectionHeader: View {
    let title: String
    @Binding var isExpanded: Bool

    var body: some View {
        Button { isExpanded.toggle() } label: {
            HStack(spacing: 6) {
                Text(title).font(.headline)
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption2.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isExpanded ? "Collapse" : "Expand")
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}

/// Always visible, so nothing moves when a microphone or camera turns on.
private struct InUseRow: View {
    let microphone: [String]
    let camera: [String]

    var body: some View {
        HStack {
            item("Mic", symbol: "mic", users: microphone, tint: .orange)
            item("Camera", symbol: "video", users: camera, tint: .green)
        }
        .font(.callout)
    }

    private func item(_ name: String, symbol: String, users: [String], tint: Color) -> some View {
        let isOn = !users.isEmpty
        let detail = isOn ? users.joined(separator: ", ") : "\(name) off"
        return HStack(spacing: 6) {
            Image(systemName: isOn ? symbol + ".fill" : symbol).frame(width: 20)
                .foregroundStyle(isOn ? tint : .secondary)
            Text(detail).lineLimit(1).foregroundStyle(isOn ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("\(isOn ? "\(name) in use: \(detail)" : detail). Click to check your camera and microphone.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isOn ? "\(name) in use: \(detail)" : detail)
    }
}

private struct MeetingSection: View {
    let calendar: CalendarModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack {
            Image(systemName: "calendar").frame(width: 20)
            switch calendar.status {
            case .fullAccess:
                if let meeting = calendar.next {
                    VStack(alignment: .leading) {
                        Text(meeting.title).lineLimit(1)
                        Text(meeting.timing(at: calendar.now)).font(.caption).foregroundStyle(.secondary)
                    }
                    .help(meeting.title)
                    Spacer()
                    if let link = meeting.link { join(link, isSoon: meeting.isJoinable(at: calendar.now)) }
                } else {
                    Text("No meetings in the next 24 hours").foregroundStyle(.secondary)
                }
            case .notDetermined:
                Text("See your next meeting").foregroundStyle(.secondary)
                Spacer()
                Button("Allow…") { Task { await calendar.requestAccess() } }.controlSize(.small)
            default:
                Text("Calendar access is off").foregroundStyle(.secondary)
                Spacer()
                Button("Settings…") {
                    openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func join(_ link: URL, isSoon: Bool) -> some View {
        if isSoon {
            Button("Join") { openURL(link) }.buttonStyle(.borderedProminent)
        } else {
            Button("Join") { openURL(link) }
        }
    }
}

private struct BatterySection: View {
    let accessories: [SystemModel.Accessory]
    let alerts: BatteryAlerts
    let notifier: Notifier
    @Environment(\.openURL) private var openURL
    @AppStorage("expanded.batteries") private var isExpanded = true

    var body: some View {
        if !accessories.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Batteries", isExpanded: $isExpanded)
                if isExpanded {
                    ForEach(accessories) { accessory in
                        HStack {
                            Image(systemName: accessory.symbol).frame(width: 20)
                            Text(accessory.name).lineLimit(1)
                            Spacer()
                            ForEach(accessory.batteries, id: \.part) { battery in
                                let level = (Double(battery.percent) / 100).formatted(.percent)
                                Text(battery.part.map { "\($0) \(level)" } ?? level)
                                    .font(battery.part == nil ? .body : .caption)
                                    .monospacedDigit()
                                    .foregroundStyle(battery.percent <= 20 ? .red : .secondary)
                                    .fixedSize()
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if alerts.isOn, notifier.status == .notDetermined {
                        permission("Get an alert when one runs low.", "Allow…") {
                            Task { await notifier.requestPermission() }
                        }
                    } else if alerts.isOn, notifier.status == .denied {
                        permission("Low battery alerts need notifications.", "Settings…") {
                            openURL(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
            }
        }
    }

    private func permission(_ text: String, _ button: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(button, action: action).controlSize(.small)
        }
    }
}

/// When a mode switches on by itself, and whether it arranges windows.
private struct ModeEditor: View {
    let model: AppModel
    let mode: DeskMode
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Switch to \(mode.name) by itself").font(.subheadline.bold())
            Toggle("When a call starts", isOn: binding(\.onCall))
            HStack {
                Text("When this connects:").font(.callout).accessibilityHidden(true)
                Picker("When this connects", selection: binding(\.device)) {
                    Text("Off").tag(DeskMode.Triggers.Device?.none)
                    ForEach(devices, id: \.self) { Text($0.name).tag(DeskMode.Triggers.Device?.some($0)) }
                }
                .labelsHidden()
            }
            HStack {
                Text("While this app is open:").font(.callout).accessibilityHidden(true)
                Picker("While this app is open", selection: binding(\.app)) {
                    Text("Off").tag(DeskMode.Triggers.App?.none)
                    ForEach(apps, id: \.self) { Text($0.name).tag(DeskMode.Triggers.App?.some($0)) }
                }
                .labelsHidden()
                Button("Other…", action: chooseApp)
            }
            HStack {
                Toggle("Every day at", isOn: Binding(
                    get: { triggers.time != nil }, set: { set(\.time, $0 ? 9 * 60 : nil) }))
                if let time = triggers.time {
                    TimeField(title: "Time", minutes: Binding(get: { time }, set: { set(\.time, $0) }))
                }
            }
            if triggers.time != nil {
                Toggle("Weekdays only", isOn: binding(\.isWeekdaysOnly)).padding(.leading, 20)
            }
            Divider()
            Toggle("Open and arrange windows as they are now", isOn: Binding(
                get: { mode.windows != nil }, set: { on in Task { await model.setArrangesWindows(on, for: mode.name) } }))
            if let problem = model.windowsProblem {
                Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            } else if let windows = mode.windows {
                Text("Remembers \(windows.count) windows from \(Set(windows.map(\.app)).count) apps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Done", action: close)
            }
        }
        .controlSize(.small)
    }

    private var triggers: DeskMode.Triggers { mode.triggers ?? DeskMode.Triggers() }

    /// Connected outputs besides the built-in one, and the one already chosen.
    private var devices: [DeskMode.Triggers.Device] {
        var devices = model.audio.outputs.filter { !$0.isBuiltIn }.map { DeskMode.Triggers.Device(uid: $0.uid, name: $0.name) }
        if let chosen = triggers.device, !devices.contains(chosen) { devices.append(chosen) }
        return devices
    }

    /// Open apps, and the one already chosen.
    private var apps: [DeskMode.Triggers.App] {
        var apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { DeskMode.Triggers.App(id: $0, name: app.localizedName ?? $0) } }
        if let chosen = triggers.app, !apps.contains(chosen) { apps.append(chosen) }
        var seen: Set<String> = []
        return apps.filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        set(\.app, DeskMode.Triggers.App(id: id, name: url.deletingPathExtension().lastPathComponent))
    }

    private func binding<Value>(_ path: WritableKeyPath<DeskMode.Triggers, Value>) -> Binding<Value> {
        Binding(get: { triggers[keyPath: path] }, set: { set(path, $0) })
    }

    private func set<Value>(_ path: WritableKeyPath<DeskMode.Triggers, Value>, _ value: Value) {
        var triggers = triggers
        triggers[keyPath: path] = value
        model.setTriggers(triggers, for: mode.name)
    }
}

private struct ModesSection: View {
    let model: AppModel
    @State private var editing: String?
    @State private var isNaming = false
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("Modes").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    isNaming.toggle()
                    isFocused = isNaming
                } label: {
                    Image(systemName: "plus").accessibilityLabel("Save current settings as a mode")
                }
                .buttonStyle(.plain)
                .help("Save current settings as a mode")
                SettingsMenu(model: model)
            }
            if isNaming {
                HStack {
                    TextField("Name, such as Meeting", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .focused($isFocused)
                        .onSubmit(save)
                    Button("Save", action: save).disabled(trimmedName.isEmpty)
                }
                .controlSize(.small)
            }
            if model.modes.isEmpty {
                Text("Set everything how you like it, then press + to save it as a mode.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TwoColumns(items: model.modes, id: \.id) { mode in
                    Button { model.apply(mode) } label: {
                        HStack(spacing: 4) {
                            if mode.triggers != nil {
                                Image(systemName: "bolt.fill").font(.caption2).accessibilityLabel("Automatic")
                            }
                            Text(mode.name).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .help(mode.name)
                    .contextMenu {
                        Button("Automation and Windows…") { editing = mode.name }
                        Button("Update to Current Settings") { model.saveMode(named: mode.name) }
                        Button("Delete", role: .destructive) { model.delete(mode) }
                    }
                }
                if let mode = model.modes.first(where: { $0.name == editing }) {
                    ModeEditor(model: model, mode: mode) { editing = nil }
                }
            }
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        model.saveMode(named: trimmedName)
        name = ""
        isNaming = false
    }
}

private struct SettingsMenu: View {
    let model: AppModel

    var body: some View {
        Menu {
            Toggle("Show on Desktop", isOn: Bindable(model).showsPanel)
            Toggle("Clock on Desktop", isOn: Bindable(model.desktopClock).isOn)
            Button("Settings…") { model.onShowSettings() }
            Button("Check Camera and Microphone…") { model.onShowCheck() }
            Button("Permissions and Tips…") { model.onShowWelcome() }
            Divider()
            Button("Quit Home Office") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "gearshape").accessibilityLabel("Settings")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

private struct SpotifySection: View {
    let spotify: SpotifyModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                VStack(alignment: .leading) {
                    Text(spotify.track?.name ?? "Spotify").lineLimit(1)
                    if let artist = spotify.track?.artist, !artist.isEmpty {
                        Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                MediaButton("Previous", symbol: "backward.fill") { send(.previous) }
                MediaButton(spotify.isPlaying ? "Pause" : "Play", symbol: spotify.isPlaying ? "pause.fill" : "play.fill") {
                    send(.playPause)
                }
                MediaButton("Next", symbol: "forward.fill") { send(.next) }
            }
            if spotify.isDenied {
                Text("Allow Home Office to control Spotify in System Settings › Privacy & Security › Automation.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func send(_ command: SpotifyModel.Command) {
        Task { await spotify.send(command) }
    }
}

private struct PlexSection: View {
    let plex: PlexModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text("Plex")
                Spacer()
                MediaButton("Skip back", symbol: "gobackward") { plex.send(.skipBack) }
                MediaButton("Play or pause", symbol: "playpause.fill") { plex.send(.playPause) }
                MediaButton("Skip forward", symbol: "goforward") { plex.send(.skipForward) }
            }
            if plex.hasFailed {
                Text("Plex didn’t respond. Start something playing in Plex first.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct MediaButton: View {
    let label: String
    let symbol: String
    let action: () -> Void

    init(_ label: String, symbol: String, action: @escaping () -> Void) {
        self.label = label
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 20, height: 20).contentShape(.rect).accessibilityLabel(label)
        }
        .buttonStyle(.plain)
        .help(label)
    }
}

private struct OutputSection: View {
    let audio: AudioModel
    let headphones: HeadphonesModel
    let paired: [SystemModel.PairedAudio]
    @AppStorage("expanded.sound") private var isExpanded = true
    /// The output whose balance and equalizer are shown.
    @State private var tuning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Sound", isExpanded: $isExpanded)
            // Collapsed, the output in use stays within reach.
            ForEach(audio.outputs.filter { isExpanded || $0.id == audio.defaultOutput }) { output in
                VStack(alignment: .leading, spacing: 4) {
                    let isSelected = output.id == audio.defaultOutput
                    HStack {
                        Button { audio.select(output: output.id) } label: {
                            HStack {
                                Image(systemName: output.symbol).frame(width: 20)
                                Text(output.name).lineLimit(1)
                                Spacer()
                                if isSelected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .help("Play sound on \(output.name)")
                        if audio.permission == .granted {
                            Button { tuning = tuning == output.uid ? nil : output.uid } label: {
                                Image(systemName: "slider.vertical.3").frame(width: 20, height: 20).contentShape(.rect)
                                    .foregroundStyle(output.tone.isFlat ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                                    .accessibilityLabel("Balance and equalizer of \(output.name)")
                            }
                            .buttonStyle(.plain)
                            .help("Balance and equalizer")
                        }
                        if let address = output.bluetoothAddress {
                            Button("Disconnect") { Task { await headphones.disconnect(address, name: output.name) } }
                                .controlSize(.small)
                                .accessibilityLabel("Disconnect \(output.name)")
                        }
                    }

                    let isBlocked = output.control == .software && audio.permission != .granted
                    if !isBlocked {
                        LevelRow(
                            label: "\(output.name) volume", level: Double(output.volume),
                            symbol: output.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            muted: output.canMute ? output.muted : nil,
                            setLevel: { audio.setOutputVolume(Float($0), for: output.id) },
                            setMuted: { audio.setOutputMuted($0, for: output.id) })
                    }
                    if tuning == output.uid, !isBlocked {
                        ToneEditor(output: output.name, tone: Binding(
                            get: { output.tone }, set: { audio.setTone($0, for: output.id) }))
                    }
                }
            }
            ForEach(isExpanded ? disconnected : []) { device in
                HStack {
                    Image(systemName: "headphones").frame(width: 20)
                    Text(device.name).lineLimit(1)
                    Spacer()
                    if headphones.connecting == device.address {
                        ProgressView().controlSize(.small).accessibilityLabel("Connecting \(device.name)")
                    } else {
                        Button("Connect") { Task { await headphones.connect(device.address, name: device.name) } }
                            .controlSize(.small)
                            .disabled(headphones.connecting != nil)
                            .accessibilityLabel("Connect \(device.name)")
                    }
                }
                .foregroundStyle(.secondary)
            }
            if audio.permission != .granted { PermissionPrompt(audio: audio) }
            if let problem = audio.error ?? headphones.problem {
                Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The list of paired devices is a few seconds behind that of outputs.
    private var disconnected: [SystemModel.PairedAudio] {
        paired.filter { device in !audio.outputs.contains { $0.bluetoothAddress == device.address } }
    }
}

private struct ToneEditor: View {
    let output: String
    @Binding var tone: Tone

    var body: some View {
        VStack(spacing: 4) {
            row("Balance", \.balance, limit: 1, step: 0.05, value: balance)
            row("Bass", \.bass, limit: Tone.limit, step: 1, value: decibels(tone.bass))
            row("Middle", \.middle, limit: Tone.limit, step: 1, value: decibels(tone.middle))
            row("Treble", \.treble, limit: Tone.limit, step: 1, value: decibels(tone.treble))
            HStack {
                Text("Boosting one lowers the others, so nothing distorts.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reset") { tone = Tone() }.controlSize(.small).disabled(tone.isFlat)
            }
        }
        .padding(.leading, 28)
        .padding(.vertical, 4)
    }

    private var balance: String {
        let share = abs(tone.balance).formatted(.percent.precision(.fractionLength(0)))
        return tone.balance == 0 ? "Center" : "\(tone.balance < 0 ? "L" : "R") \(share)"
    }

    private func decibels(_ value: Float) -> String {
        "\(value.formatted(.number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false)))) dB"
    }

    /// Rounded here, as a slider with steps draws a mark for each.
    private func row(
        _ title: String, _ path: WritableKeyPath<Tone, Float>, limit: Float, step: Float, value: String
    ) -> some View {
        HStack {
            Text(title).font(.caption).frame(width: 48, alignment: .leading).accessibilityHidden(true)
            Slider(
                value: Binding(get: { tone[keyPath: path] }, set: { tone[keyPath: path] = ($0 / step).rounded() * step }),
                in: -limit...limit
            ) { Text("\(title) of \(output)") }
                .labelsHidden()
                .controlSize(.small)
                .accessibilityValue(value)
            Text(value).font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
        }
    }
}

/// Where an app plays: on the selected output, or always on one of its own.
private struct AppOutputMenu: View {
    let audio: AudioModel
    let app: AudioModel.AppVolume

    var body: some View {
        let name = audio.outputs.first { $0.uid == app.output }?.name
        Menu {
            Picker("Play \(app.app.name) on", selection: Binding(
                get: { app.output }, set: { audio.setAppOutput($0, for: app.id) })) {
                Text("Selected Output").tag(String?.none)
                ForEach(audio.outputs) { Text($0.name).tag(String?.some($0.uid)) }
                if let output = app.output, name == nil { Text("Not connected").tag(String?.some(output)) }
            }
            .pickerStyle(.inline)
        } label: {
            Text(app.output == nil ? "Selected output" : name ?? "Not connected").font(.caption)
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .help("Choose where \(app.app.name) plays")
        .accessibilityLabel("Output of \(app.app.name)")
    }
}

private struct PermissionPrompt: View {
    let audio: AudioModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("To set the volume of monitors and apps, allow system audio recording. Nothing is recorded or stored.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if audio.permission == .undecided {
                    Button("Allow…") { audio.requestPermission() }
                } else {
                    Button("Open System Settings") {
                        openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }
                    Button("Check Again") { audio.refresh() }
                }
            }
            .controlSize(.small)
        }
    }
}

private struct AppsSection: View {
    let audio: AudioModel
    @AppStorage("expanded.apps") private var isExpanded = true

    var body: some View {
        if audio.permission == .granted, !audio.apps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Apps", isExpanded: $isExpanded)
                ForEach(isExpanded ? audio.apps : []) { app in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(nsImage: app.app.icon ?? NSImage()).resizable().frame(width: 20, height: 20)
                                .accessibilityHidden(true)
                            Text(app.app.name).lineLimit(1)
                            Spacer()
                            AppOutputMenu(audio: audio, app: app)
                        }
                        LevelRow(
                            label: "\(app.app.name) volume", level: Double(app.volume),
                            symbol: app.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", muted: app.muted,
                            setLevel: { audio.setAppVolume(Float($0), for: app.id) },
                            setMuted: { audio.setAppMuted($0, for: app.id) })
                    }
                }
            }
        }
    }
}

private struct InputSection: View {
    let audio: AudioModel
    @AppStorage("expanded.microphone") private var isExpanded = true

    var body: some View {
        if let input = audio.inputs.first(where: { $0.id == audio.defaultInput }) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionHeader(title: "Microphone", isExpanded: $isExpanded)
                    Picker("Microphone", selection: Binding(get: { input.id }, set: { audio.select(input: $0) })) {
                        ForEach(audio.inputs) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
                if !isExpanded {
                    EmptyView()
                } else if input.control == .hardware {
                    LevelRow(
                        label: "Microphone level", level: Double(input.volume),
                        symbol: input.muted ? "mic.slash.fill" : "mic.fill",
                        muted: input.canMute ? input.muted : nil,
                        setLevel: { audio.setInputVolume(Float($0), for: input.id) },
                        setMuted: { audio.setMicrophonesMuted($0) })
                } else {
                    Text("This microphone has no level control.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct DisplaySection: View {
    let model: AppModel
    @AppStorage("expanded.brightness") private var isExpanded = true
    private var displays: DisplayModel { model.displays }

    var body: some View {
        if !displays.screens.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Brightness", isExpanded: $isExpanded)
                ForEach(isExpanded ? displays.screens : []) { screen in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(screen.name).lineLimit(1)
                            Spacer()
                            if let inputs = displays.inputs[screen.id] {
                                Menu {
                                    ForEach(inputs) { input in
                                        Button(input.name) { Task { await model.switchInput(of: screen, to: input) } }
                                    }
                                } label: {
                                    Text("Input").font(.caption)
                                }
                                .menuStyle(.borderlessButton).controlSize(.small).fixedSize()
                                .help("Switch \(screen.name) to another input")
                                .accessibilityLabel("Input of \(screen.name)")
                            }
                        }
                        LevelRow(
                            label: "\(screen.name) brightness", level: screen.brightness, symbol: "sun.max.fill", muted: nil,
                            setLevel: { displays.setBrightness($0, for: screen.id) }, setMuted: { _ in })
                        if screen.isDimmed {
                            HStack {
                                Text("Dims the picture because the monitor isn’t answering brightness commands.")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                Button("Retry") { Task { await displays.rescan() } }
                                    .controlSize(.small)
                                    .disabled(displays.isScanning)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// `muted` is nil when there is nothing to mute; the icon is then only decoration.
private struct LevelRow: View {
    let label: String
    let level: Double
    let symbol: String
    let muted: Bool?
    let setLevel: (Double) -> Void
    let setMuted: (Bool) -> Void

    var body: some View {
        HStack {
            if let muted {
                Button { setMuted(!muted) } label: { Image(systemName: symbol).frame(width: 20) }
                    .buttonStyle(.plain)
                    .foregroundStyle(muted ? .red : .secondary)
                    .help(muted ? "Unmute" : "Mute")
                    .accessibilityLabel(muted ? "Unmute" : "Mute")
            } else {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Slider(value: Binding(get: { level }, set: setLevel), in: 0...1) { Text(label) }
                .labelsHidden()
                .controlSize(.small)
            Text(level, format: .percent.precision(.fractionLength(0)))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
    }
}

private struct SystemSection: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Dark mode", isOn: Binding(
                get: { model.appearance.isDark }, set: { dark in Task { await model.appearance.setDark(dark) } }))
            if model.appearance.isDenied {
                Text("Allow Home Office to control System Events in System Settings › Privacy & Security › Automation.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            row("Keep awake", isOn: Binding(get: { model.system.isAwake }, set: model.system.setAwake))
            row("Volume keys control monitors", isOn: Binding(
                get: { model.mediaKeys.controlsVolume }, set: { model.mediaKeys.controlsVolume = $0 }))
            if model.mediaKeys.needsPermission {
                HStack {
                    Text("Needs Accessibility permission to see the keys.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Allow…") { model.mediaKeys.requestPermission() }.controlSize(.small)
                }
            }
        }
    }

    private func row(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).accessibilityHidden(true)
            Spacer()
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
