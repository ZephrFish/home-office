import AppIntents

// Actions for the Shortcuts app, Siri and Spotlight. build.sh collects their descriptions from this
// file, so titles and the like have to be plain literals.

enum IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    case noMicrophone, microphoneOn(String), noVolume(String), needsPermission, noMonitor

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noMicrophone: "No microphone is connected."
        case .microphoneOn(let names): "Still on: \(names)"
        case .noVolume(let name): "\(name) isn’t connected."
        case .needsPermission: "To set the volume of this output, allow system audio recording in Home Office first."
        case .noMonitor: "No monitor found."
        }
    }
}

// MARK: Things to choose from

struct ModeEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mode"
    static let defaultQuery = ModeQuery()

    /// Its name.
    let id: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct ModeQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    @MainActor func entities(for ids: [String]) -> [ModeEntity] { suggestedEntities().filter { ids.contains($0.id) } }

    @MainActor func entities(matching text: String) -> [ModeEntity] {
        suggestedEntities().filter { $0.id.localizedStandardContains(text) }
    }

    @MainActor func suggestedEntities() -> [ModeEntity] { model.modes.map { ModeEntity(id: $0.name) } }
}

struct OutputEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sound Output"
    static let defaultQuery = OutputQuery()

    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct OutputQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    @MainActor func entities(for ids: [String]) -> [OutputEntity] { suggestedEntities().filter { ids.contains($0.id) } }

    @MainActor func entities(matching text: String) -> [OutputEntity] {
        suggestedEntities().filter { $0.name.localizedStandardContains(text) }
    }

    @MainActor func suggestedEntities() -> [OutputEntity] {
        model.audio.outputs.map { OutputEntity(id: $0.uid, name: $0.name) }
    }
}

struct MonitorEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Monitor"
    static let defaultQuery = MonitorQuery()

    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct MonitorQuery: EntityQuery {
    @Dependency private var model: AppModel

    @MainActor func entities(for ids: [String]) async -> [MonitorEntity] {
        await suggestedEntities().filter { ids.contains($0.id) }
    }

    @MainActor func suggestedEntities() async -> [MonitorEntity] {
        await model.findMonitors()
        return model.displays.screens.map { MonitorEntity(id: $0.id, name: $0.name) }
    }
}

enum MuteChange: String, AppEnum {
    case toggle, mute, unmute

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Microphone Change"
    static let caseDisplayRepresentations: [MuteChange: DisplayRepresentation] = [
        .toggle: "Toggle", .mute: "Mute", .unmute: "Unmute",
    ]
}

// MARK: Actions

struct SwitchModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch Mode"
    static let description = IntentDescription("Switches to a mode you saved in Home Office.")
    static var parameterSummary: some ParameterSummary { Summary("Switch to \(\.$mode)") }

    @Parameter(title: "Mode") var mode: ModeEntity
    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult {
        // Right after launch, the monitors of the mode aren't known yet.
        await model.findMonitors()
        model.switchToMode(named: mode.id)
        return .result()
    }
}

struct MuteMicrophoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Mute Microphone"
    static let description = IntentDescription("Mutes or unmutes all microphones, and tells whether they are muted.")
    static var parameterSummary: some ParameterSummary { Summary("\(\.$change) the microphone") }

    @Parameter(title: "Change", default: .toggle) var change: MuteChange
    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        guard !model.audio.inputs.isEmpty else { throw IntentProblem.noMicrophone }
        let result = await model.setMicrophoneMuted(change == .toggle ? nil : change == .mute)
        if result.isMuted, !result.stillOn.isEmpty {
            throw IntentProblem.microphoneOn(result.stillOn.joined(separator: ", "))
        }
        return .result(value: result.isMuted)
    }
}

struct ChangeOutputIntent: AppIntent {
    static let title: LocalizedStringResource = "Change Sound Output"
    static let description = IntentDescription("Plays sound on another monitor, headphone or speaker.")
    static var parameterSummary: some ParameterSummary { Summary("Play sound on \(\.$output)") }

    @Parameter(title: "Output") var output: OutputEntity
    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult {
        guard model.selectOutput(output.id) else { throw IntentProblem.noVolume(output.name) }
        return .result()
    }
}

struct SetVolumeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Output Volume"
    static let description = IntentDescription("Sets the volume of an output, including monitors. Without an output, it changes the selected one.")
    static var parameterSummary: some ParameterSummary { Summary("Set the volume of \(\.$output) to \(\.$percent)%") }

    @Parameter(title: "Volume", default: 50, inclusiveRange: (0, 100)) var percent: Int
    @Parameter(title: "Output") var output: OutputEntity?
    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult {
        let audio = model.audio
        guard let target = audio.outputs.first(where: { output == nil ? $0.id == audio.defaultOutput : $0.uid == output?.id })
        else { throw IntentProblem.noVolume(output?.name ?? "The output") }
        if target.control == .software, audio.permission != .granted { throw IntentProblem.needsPermission }
        audio.setOutputVolume(Float(percent) / 100, for: target.id)
        audio.setOutputMuted(false, for: target.id)
        return .result()
    }
}

struct SetBrightnessIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Monitor Brightness"
    static let description = IntentDescription("Sets the brightness of a monitor. Without one, it changes all of them.")
    static var parameterSummary: some ParameterSummary { Summary("Set the brightness of \(\.$monitor) to \(\.$percent)%") }

    @Parameter(title: "Brightness", default: 75, inclusiveRange: (0, 100)) var percent: Int
    @Parameter(title: "Monitor") var monitor: MonitorEntity?
    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult {
        await model.findMonitors()
        let screens = model.displays.screens.filter { monitor == nil || $0.id == monitor?.id }
        guard !screens.isEmpty else { throw IntentProblem.noMonitor }
        for screen in screens { model.displays.setBrightness(Double(percent) / 100, for: screen.id) }
        return .result()
    }
}

struct StartFocusIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Focus Timer"
    static let description = IntentDescription("Starts the focus timer, with a break afterwards.")
    static var parameterSummary: some ParameterSummary { Summary("Focus for \(\.$minutes) minutes") }

    @Parameter(title: "Minutes", default: 25, inclusiveRange: (5, 180)) var minutes: Int
    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult {
        model.focus.start(minutes: minutes)
        return .result()
    }
}

struct StopFocusIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Focus Timer"
    static let description = IntentDescription("Stops the focus timer or its break.")

    @Dependency private var model: AppModel

    @MainActor func perform() async throws -> some IntentResult {
        model.focus.stop()
        return .result()
    }
}

/// Ready to use in Siri and Spotlight, without making a shortcut first.
struct HomeOfficeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SwitchModeIntent(),
            phrases: ["Switch \(.applicationName) to \(\.$mode)", "Switch mode in \(.applicationName)"],
            shortTitle: "Switch Mode", systemImageName: "bolt")
        AppShortcut(
            intent: MuteMicrophoneIntent(),
            phrases: ["Mute my microphone with \(.applicationName)", "Unmute my microphone with \(.applicationName)"],
            shortTitle: "Mute Microphone", systemImageName: "mic.slash")
        AppShortcut(
            intent: ChangeOutputIntent(),
            phrases: ["Play sound on \(\.$output) with \(.applicationName)", "Change sound output with \(.applicationName)"],
            shortTitle: "Change Sound Output", systemImageName: "speaker.wave.2")
        AppShortcut(
            intent: StartFocusIntent(),
            phrases: ["Start focus timer in \(.applicationName)"],
            shortTitle: "Start Focus Timer", systemImageName: "timer")
    }
}
