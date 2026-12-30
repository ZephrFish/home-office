import SwiftUI

struct ControlsView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ModesSection(model: model)
            if model.spotify.isRunning { SpotifySection(spotify: model.spotify) }
            if model.plex.isRunning { PlexSection(plex: model.plex) }
            OutputSection(audio: model.audio)
            AppsSection(audio: model.audio)
            InputSection(audio: model.audio)
            DisplaySection(displays: model.displays)
            Divider()
            SystemSection(model: model)
        }
        .padding(16)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.system.refreshAccessories() }
    }
}

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.headline).accessibilityAddTraits(.isHeader)
    }
}

private struct ModesSection: View {
    let model: AppModel
    @State private var isNaming = false
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                SectionTitle("Modes")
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 8) {
                    ForEach(model.modes) { mode in
                        Button { model.apply(mode) } label: {
                            Text(mode.name).lineLimit(1).frame(maxWidth: .infinity)
                        }
                        .help(mode.name)
                        .contextMenu {
                            Button("Update to Current Settings") { model.saveMode(named: mode.name) }
                            Button("Delete", role: .destructive) { model.delete(mode) }
                        }
                    }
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
            Toggle("Show on Desktop", isOn: Binding(get: { model.showsPanel }, set: { model.showsPanel = $0 }))
            Toggle("Open at Login", isOn: Binding(
                get: { model.system.opensAtLogin }, set: model.system.setOpensAtLogin))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Sound")
            ForEach(audio.outputs) { output in
                VStack(alignment: .leading, spacing: 4) {
                    let isSelected = output.id == audio.defaultOutput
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

                    let isBlocked = output.control == .software && audio.permission != .granted
                    if !isBlocked {
                        LevelRow(
                            label: "\(output.name) volume", level: Double(output.volume),
                            symbol: output.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            muted: output.canMute ? output.muted : nil,
                            setLevel: { audio.setOutputVolume(Float($0), for: output.id) },
                            setMuted: { audio.setOutputMuted($0, for: output.id) })
                    }
                }
            }
            if audio.permission != .granted { PermissionPrompt(audio: audio) }
            if let error = audio.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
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

    var body: some View {
        if audio.permission == .granted, !audio.apps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Apps")
                ForEach(audio.apps) { app in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(nsImage: app.app.icon ?? NSImage()).resizable().frame(width: 20, height: 20)
                                .accessibilityHidden(true)
                            Text(app.app.name).lineLimit(1)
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

    var body: some View {
        if let input = audio.inputs.first(where: { $0.id == audio.defaultInput }) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionTitle("Microphone")
                    Spacer()
                    Picker("Microphone", selection: Binding(get: { input.id }, set: { audio.select(input: $0) })) {
                        ForEach(audio.inputs) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
                if input.control == .hardware {
                    LevelRow(
                        label: "Microphone level", level: Double(input.volume),
                        symbol: input.muted ? "mic.slash.fill" : "mic.fill",
                        muted: input.canMute ? input.muted : nil,
                        setLevel: { audio.setInputVolume(Float($0), for: input.id) },
                        setMuted: { audio.setInputMuted($0, for: input.id) })
                } else {
                    Text("This microphone has no level control.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct DisplaySection: View {
    let displays: DisplayModel

    var body: some View {
        if !displays.screens.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Brightness")
                ForEach(displays.screens) { screen in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(screen.name)
                        LevelRow(
                            label: "\(screen.name) brightness", level: screen.brightness, symbol: "sun.max.fill", muted: nil,
                            setLevel: { displays.setBrightness($0, for: screen.id) }, setMuted: { _ in })
                        if screen.dimmed != nil {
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
            ForEach(model.system.accessories) { accessory in
                HStack {
                    Image(systemName: accessory.symbol).frame(width: 20)
                    Text(accessory.name)
                    Spacer()
                    Text(Double(accessory.battery) / 100, format: .percent)
                        .monospacedDigit()
                        .foregroundStyle(accessory.battery <= 20 ? .red : .secondary)
                }
                .accessibilityElement(children: .combine)
            }
            row("Keep awake", isOn: Binding(get: { model.system.isAwake }, set: model.system.setAwake))
            row("Volume keys control monitors", isOn: Binding(
                get: { model.volumeKeys.isOn }, set: { model.volumeKeys.isOn = $0 }))
            if model.volumeKeys.needsPermission {
                HStack {
                    Text("Needs Accessibility permission to see the keys.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Allow…") { model.volumeKeys.requestPermission() }.controlSize(.small)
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
