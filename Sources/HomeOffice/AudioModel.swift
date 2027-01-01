import CoreAudio
import Foundation
import Observation

@MainActor @Observable
final class AudioModel {
    enum Control { case hardware, software, none }

    struct Endpoint: Identifiable {
        let id: AudioObjectID
        let uid: String
        let name: String
        let symbol: String
        let control: Control
        let canMute: Bool
        let isBuiltIn: Bool
        /// Made by an app rather than a real device.
        let isVirtual: Bool
        /// Nil unless connected with Bluetooth.
        let bluetoothAddress: String?
        var volume: Float
        var muted: Bool
        /// Only outputs have one.
        var tone: Tone
    }

    struct AppVolume: Identifiable {
        let app: AudioApp
        var volume: Float
        var muted: Bool
        /// The device it always plays on. Nil to follow the selected output.
        var output: String?

        var id: String { app.id }
        var isAdjusted: Bool { muted || volume < 1 }
    }

    /// `app` is nil for the engine that handles everything else on the device.
    private struct EngineKey: Hashable {
        let device: String
        let app: String?
        /// The selected output, for an app that is moved away from it. The format of what the app plays
        /// depends on that one, so another needs a new engine.
        var movedFrom: String?
    }

    private(set) var outputs: [Endpoint] = []
    private(set) var inputs: [Endpoint] = []
    /// Running apps that have played something or whose volume was changed.
    private(set) var apps: [AppVolume] = []
    /// Names of what is listening to any microphone.
    private(set) var microphoneUsers: [String] = []
    /// An app for calls uses a microphone. Browsers count, as many calls happen in them.
    private(set) var isInCall = false
    private(set) var defaultOutput: AudioObjectID?
    private(set) var defaultInput: AudioObjectID?
    private(set) var permission = CapturePermission.current
    private(set) var error: String?

    private static let callApps: Set<String> = [
        "com.microsoft.teams2", "com.microsoft.teams", "us.zoom.xos", "com.apple.FaceTime", "com.apple.mobilephone",
        "com.apple.avconferenced",  // makes the calls for FaceTime
        "com.tinyspeck.slackmacgap", "com.hnc.Discord", "Cisco-Systems.Spark", "com.webex.meetingmanager",
        "net.whatsapp.WhatsApp", "org.whispersystems.signal-desktop",
        "com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "org.mozilla.firefox",
    ]

    /// The microphone to return to when a device that connects takes over.
    var keptMicrophone = UserDefaults.standard.string(forKey: "keptMicrophone") {
        didSet { UserDefaults.standard.set(keptMicrophone, forKey: "keptMicrophone") }
    }

    /// Switches to the best output of `ranking` as they come and go.
    var followsRanking = UserDefaults.standard.bool(forKey: "followsRanking") {
        didSet {
            UserDefaults.standard.set(followsRanking, forKey: "followsRanking")
            heldOutput = nil
            rankOutputs()
        }
    }

    var ranking = UserDefaults.standard.data(forKey: "outputRanking")
        .flatMap { try? JSONDecoder().decode(OutputRanking.self, from: $0) } ?? OutputRanking() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(ranking), forKey: "outputRanking") }
    }

    @ObservationIgnored var onDevicesChange: () -> Void = {}
    /// Called with the name of the device this switched to.
    @ObservationIgnored var onMicrophoneKept: (String) -> Void = { _ in }
    @ObservationIgnored var onOutputFollowed: (String) -> Void = { _ in }

    /// A device to stay on for a moment. macOS switches to others within seconds of their connecting;
    /// later changes are someone's choice.
    private struct Hold {
        let uid: String
        let until = Date().addingTimeInterval(10)
    }

    @ObservationIgnored private var heldInput: Hold?
    @ObservationIgnored private var heldOutput: Hold?
    /// Headphones someone is connecting in order to hear something.
    @ObservationIgnored private var expected: (address: String, until: Date)?
    @ObservationIgnored private var knownInputs: Set<String>?
    @ObservationIgnored private var knownOutputs: Set<String>?
    @ObservationIgnored private var lastOutput: String?
    @ObservationIgnored private let processReader = AudioProcessReader()
    @ObservationIgnored private var processes: [AudioProcess] = []
    @ObservationIgnored private var heardApps: Set<String> = []
    @ObservationIgnored private var engines: [EngineKey: GainEngine] = [:] {
        didSet { updatePlaybackCheck() }
    }
    @ObservationIgnored private var playbackCheck: Timer?
    @ObservationIgnored private var systemListeners: [HALListener] = []
    @ObservationIgnored private var deviceListeners: [HALListener] = []
    @ObservationIgnored private var processListeners: [AudioObjectID: [HALListener]] = [:]

    init() {
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
            systemListeners.append(HALListener(HAL.system, HAL.address(selector)) { [weak self] in self?.refresh() })
        }
        systemListeners.append(HALListener(HAL.system, HAL.address(kAudioHardwarePropertyDevices)) { [weak self] in
            self?.refresh()
            self?.onDevicesChange()
        })
        systemListeners.append(HALListener(HAL.system, HAL.address(kAudioHardwarePropertyProcessObjectList)) {
            [weak self] in self?.watchProcesses()
        })
        systemListeners.append(HALListener(HAL.system, HAL.address(kAudioHardwarePropertyServiceRestarted)) {
            [weak self] in self?.rebuildEngines()
        })
        refresh()
        watchProcesses()
    }

    // MARK: Actions

    func select(output id: AudioObjectID) {
        // Choosing one on purpose wins over the ranking.
        heldOutput = nil
        expected = nil
        HAL.set(HAL.system, HAL.address(kAudioHardwarePropertyDefaultOutputDevice), id)
    }

    /// Switches to headphones as soon as they appear, which can take a few seconds after connecting.
    func select(bluetoothAddress address: String) {
        expected = (address, Date().addingTimeInterval(20))
        followRanking()
    }

    func select(input id: AudioObjectID) {
        // Choosing one on purpose wins over the kept one.
        heldInput = nil
        HAL.set(HAL.system, HAL.address(kAudioHardwarePropertyDefaultInputDevice), id)
    }

    func setOutputVolume(_ volume: Float, for id: AudioObjectID) {
        guard let index = outputs.firstIndex(where: { $0.id == id }) else { return }
        outputs[index].volume = volume
        apply(outputs[index], scope: kAudioObjectPropertyScopeOutput)
    }

    func setOutputMuted(_ muted: Bool, for id: AudioObjectID) {
        guard let index = outputs.firstIndex(where: { $0.id == id }) else { return }
        outputs[index].muted = muted
        apply(outputs[index], scope: kAudioObjectPropertyScopeOutput)
    }

    func setTone(_ tone: Tone, for id: AudioObjectID) {
        guard let index = outputs.firstIndex(where: { $0.id == id }) else { return }
        outputs[index].tone = tone
        UserDefaults.standard.set(tone.isFlat ? nil : try? JSONEncoder().encode(tone), forKey: "tone." + outputs[index].uid)
        syncEngines()
    }

    func setInputVolume(_ volume: Float, for id: AudioObjectID) {
        guard let index = inputs.firstIndex(where: { $0.id == id }) else { return }
        inputs[index].volume = volume
        apply(inputs[index], scope: kAudioObjectPropertyScopeInput)
    }

    func setInputMuted(_ muted: Bool, for id: AudioObjectID) {
        guard let index = inputs.firstIndex(where: { $0.id == id }) else { return }
        inputs[index].muted = muted
        apply(inputs[index], scope: kAudioObjectPropertyScopeInput)
    }

    var isMicrophoneMuted: Bool { inputs.first { $0.id == defaultInput }?.muted ?? false }

    /// Mutes every microphone, as apps may use another than the selected one. Unmuting leaves
    /// alone those that were muted some other way, except the selected one.
    func setMicrophonesMuted(_ muted: Bool) {
        let key = "mutedMicrophones"
        var ours = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        for input in inputs where input.canMute && input.muted != muted {
            if muted {
                ours.insert(input.uid)
            } else {
                guard ours.remove(input.uid) != nil || input.id == defaultInput else { continue }
            }
            setInputMuted(muted, for: input.id)
        }
        UserDefaults.standard.set(ours.sorted(), forKey: key)
    }

    /// Microphones selected or in use that aren't muted, according to the devices themselves.
    func liveMicrophones() -> [String] {
        inputs.filter {
            let mute = HAL.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)
            let isRunning = HAL.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
            return ($0.id == defaultInput || HAL.value($0.id, isRunning, as: UInt32.self) == 1)
                && HAL.value($0.id, mute, as: UInt32.self) != 1
        }
        .map(\.name)
    }

    func setAppVolume(_ volume: Float, for id: String) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].volume = volume
        UserDefaults.standard.set(volume, forKey: "app.volume." + id)
        syncEngines()
    }

    func setAppMuted(_ muted: Bool, for id: String) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].muted = muted
        UserDefaults.standard.set(muted, forKey: "app.muted." + id)
        syncEngines()
    }

    /// Nil to follow the selected output. While the device isn't connected, the app does so too.
    func setAppOutput(_ output: String?, for id: String) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[index].output = output
        UserDefaults.standard.set(output, forKey: "app.output." + id)
        syncEngines()
    }

    /// Also takes effect for apps that aren't running, once they are.
    func setApps(_ saved: [DeskMode.Audio]) {
        for app in saved {
            let index = apps.firstIndex { $0.id == app.uid }
            UserDefaults.standard.set(app.volume, forKey: "app.volume." + app.uid)
            UserDefaults.standard.set(app.muted, forKey: "app.muted." + app.uid)
            if let index {
                apps[index].volume = app.volume
                apps[index].muted = app.muted
            }
            if let saved = app.output {
                let output = saved.isEmpty ? nil : saved
                UserDefaults.standard.set(output, forKey: "app.output." + app.uid)
                if let index { apps[index].output = output }
            }
        }
        processesChanged()
    }

    /// The output in use, if macOS itself can't change its volume but this app can.
    var softwareOutput: Endpoint? {
        permission == .granted ? outputs.first { $0.id == defaultOutput && $0.control == .software } : nil
    }

    func requestPermission() {
        CapturePermission.request { [weak self] in self?.refresh() }
    }

    // MARK: Devices

    func refresh() {
        permission = .current
        defaultOutput = HAL.value(HAL.system, HAL.address(kAudioHardwarePropertyDefaultOutputDevice), as: AudioObjectID.self)
        defaultInput = HAL.value(HAL.system, HAL.address(kAudioHardwarePropertyDefaultInputDevice), as: AudioObjectID.self)
        let devices = HAL.objects(HAL.system, HAL.address(kAudioHardwarePropertyDevices))
        outputs = devices.compactMap { endpoint($0, kAudioObjectPropertyScopeOutput, isDefault: $0 == defaultOutput) }
        inputs = devices.compactMap { endpoint($0, kAudioObjectPropertyScopeInput, isDefault: $0 == defaultInput) }
        keepMicrophone(devices)
        followRanking()
        watchDevices()
        syncEngines()
    }

    private func keepMicrophone(_ devices: [AudioObjectID]) {
        let connected = Set(devices.compactMap { id -> String? in
            guard !HAL.objects(id, HAL.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)).isEmpty,
                  let uid = HAL.string(id, kAudioDevicePropertyDeviceUID),
                  !uid.hasPrefix(GainEngine.aggregatePrefix) else { return nil }
            return uid
        })
        if let knownInputs, !connected.isSubset(of: knownInputs) { heldInput = keptMicrophone.map(Hold.init) }
        knownInputs = connected
        guard let held = Self.missing(heldInput, in: inputs, current: defaultInput) else { return }
        HAL.set(HAL.system, HAL.address(kAudioHardwarePropertyDefaultInputDevice), held.id)
        onMicrophoneKept(held.name)
    }

    private func followRanking() {
        rankOutputs()
        let connected = Set(outputs.filter { !$0.isVirtual }.map(\.uid))
        if let expected, Date() < expected.until,
           let output = outputs.first(where: { $0.bluetoothAddress == expected.address }) {
            self.expected = nil
            heldOutput = Hold(uid: output.uid)
        } else if followsRanking, let knownOutputs, connected != knownOutputs,
                  let target = ranking.target(before: knownOutputs, now: connected, current: lastOutput) {
            heldOutput = Hold(uid: target)
        }
        knownOutputs = connected
        lastOutput = outputs.first { $0.id == defaultOutput }?.uid
        guard let held = Self.missing(heldOutput, in: outputs, current: defaultOutput) else { return }
        HAL.set(HAL.system, HAL.address(kAudioHardwarePropertyDefaultOutputDevice), held.id)
        lastOutput = held.uid
        onOutputFollowed(held.name)
    }

    private func rankOutputs() {
        guard followsRanking else { return }
        var ranking = ranking
        ranking.add(outputs.filter { !$0.isVirtual }.map { OutputRanking.Device(uid: $0.uid, name: $0.name) })
        if ranking != self.ranking { self.ranking = ranking }
    }

    /// The held device, if it's connected but not the current one.
    private static func missing(_ hold: Hold?, in endpoints: [Endpoint], current: AudioObjectID?) -> Endpoint? {
        guard let hold, Date() < hold.until else { return nil }
        return endpoints.first { $0.uid == hold.uid && $0.id != current }
    }

    private func endpoint(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope, isDefault: Bool) -> Endpoint? {
        guard !HAL.objects(id, HAL.address(kAudioDevicePropertyStreams, scope)).isEmpty,
              let uid = HAL.string(id, kAudioDevicePropertyDeviceUID),
              !uid.hasPrefix(GainEngine.aggregatePrefix) else { return nil }
        let transport = HAL.value(id, HAL.address(kAudioDevicePropertyTransportType), as: UInt32.self)
        // Virtual devices are app plumbing; only show one that is actually in use.
        guard transport != kAudioDeviceTransportTypeVirtual || isDefault else { return nil }

        let isOutput = scope == kAudioObjectPropertyScopeOutput
        let elements = Self.volumeElements(id, scope)
        let control: Control = !elements.isEmpty ? .hardware : isOutput ? .software : .none
        let mute = HAL.address(kAudioDevicePropertyMute, scope)
        let defaults = UserDefaults.standard
        let volume: Float
        let muted: Bool
        if control == .software {
            volume = defaults.object(forKey: "volume." + uid) as? Float ?? 1
            muted = defaults.bool(forKey: "muted." + uid)
        } else {
            volume = elements.first.flatMap {
                HAL.value(id, HAL.address(kAudioDevicePropertyVolumeScalar, scope, $0), as: Float.self)
            } ?? 1
            muted = HAL.value(id, mute, as: UInt32.self) == 1
        }
        return Endpoint(
            id: id, uid: uid, name: HAL.string(id, kAudioObjectPropertyName) ?? uid,
            symbol: Self.symbol(transport, isOutput: isOutput), control: control,
            canMute: control == .software || HAL.isSettable(id, mute),
            isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn,
            isVirtual: transport == kAudioDeviceTransportTypeVirtual,
            bluetoothAddress: transport == kAudioDeviceTransportTypeBluetooth ? HeadphonesModel.address(uid) : nil,
            volume: volume, muted: muted, tone: isOutput ? Self.tone(uid) : Tone())
    }

    private static func tone(_ uid: String) -> Tone {
        UserDefaults.standard.data(forKey: "tone." + uid).flatMap { try? JSONDecoder().decode(Tone.self, from: $0) } ?? Tone()
    }

    private static func volumeElements(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> [UInt32] {
        func settable(_ element: UInt32) -> Bool {
            HAL.isSettable(id, HAL.address(kAudioDevicePropertyVolumeScalar, scope, element))
        }
        return settable(0) ? [0] : [1, 2].filter(settable)
    }

    private static func symbol(_ transport: UInt32?, isOutput: Bool) -> String {
        guard isOutput else { return "mic" }
        return switch transport {
        case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI: "display"
        case kAudioDeviceTransportTypeBuiltIn: "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "headphones"
        default: "hifispeaker"
        }
    }

    private func apply(_ endpoint: Endpoint, scope: AudioObjectPropertyScope) {
        if endpoint.control == .software {
            UserDefaults.standard.set(endpoint.volume, forKey: "volume." + endpoint.uid)
            UserDefaults.standard.set(endpoint.muted, forKey: "muted." + endpoint.uid)
            syncEngines()
            return
        }
        for element in Self.volumeElements(endpoint.id, scope) {
            HAL.set(endpoint.id, HAL.address(kAudioDevicePropertyVolumeScalar, scope, element), endpoint.volume)
        }
        if endpoint.canMute {
            HAL.set(endpoint.id, HAL.address(kAudioDevicePropertyMute, scope), UInt32(endpoint.muted ? 1 : 0))
        }
    }

    private func watchDevices() {
        deviceListeners = []
        for (endpoints, scope) in [(outputs, kAudioObjectPropertyScopeOutput), (inputs, kAudioObjectPropertyScopeInput)] {
            for endpoint in endpoints {
                if scope == kAudioObjectPropertyScopeOutput {
                    let rate = HAL.address(kAudioDevicePropertyNominalSampleRate)
                    deviceListeners.append(HALListener(endpoint.id, rate) { [weak self] in self?.rebuildEngines() })
                }
                if scope == kAudioObjectPropertyScopeInput {
                    let isRunning = HAL.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
                    deviceListeners.append(HALListener(endpoint.id, isRunning) { [weak self] in self?.processesChanged() })
                }
                if endpoint.control == .software { continue }
                var addresses = Self.volumeElements(endpoint.id, scope).map {
                    HAL.address(kAudioDevicePropertyVolumeScalar, scope, $0)
                }
                if endpoint.canMute { addresses.append(HAL.address(kAudioDevicePropertyMute, scope)) }
                for address in addresses {
                    deviceListeners.append(HALListener(endpoint.id, address) { [weak self] in self?.readLevels() })
                }
            }
        }
    }

    /// Picks up changes made elsewhere: volume keys, Control Center, other apps.
    private func readLevels() {
        func update(_ endpoints: inout [Endpoint], _ scope: AudioObjectPropertyScope, _ isDefault: AudioObjectID?) {
            for index in endpoints.indices where endpoints[index].control != .software {
                guard let fresh = endpoint(endpoints[index].id, scope, isDefault: endpoints[index].id == isDefault) else { continue }
                endpoints[index].volume = fresh.volume
                endpoints[index].muted = fresh.muted
            }
        }
        update(&outputs, kAudioObjectPropertyScopeOutput, defaultOutput)
        update(&inputs, kAudioObjectPropertyScopeInput, defaultInput)
    }

    // MARK: Software volume

    private func rebuildEngines() {
        engines = [:]
        refresh()
        watchProcesses()
    }

    private struct Need {
        let source: GainEngine.Source
        let target: ToneRenderer.Target
        let isPlaying: Bool
    }

    /// Engines exist only for what needs changing, and run only while it plays.
    private func syncEngines() {
        var failure: String?
        var needs: [EngineKey: Need] = [:]
        if permission == .granted {
            needs = movedNeeds()
            let moved = needs.values.reduce(into: Set<AudioObjectID>()) { $0.formUnion($1.source.processes) }
            for output in outputs { needs.merge(self.needs(output, without: moved)) { first, _ in first } }
        }
        // Apps first, then the rest, then removals: when an app moves between engines it is
        // briefly handled twice rather than heard at full volume.
        for (key, need) in needs.sorted(by: { $0.key.app != nil && $1.key.app == nil }) {
            do {
                let engine = try engines[key] ?? GainEngine(deviceUID: key.device, source: need.source, target: need.target)
                engines[key] = engine
                try engine.setSource(need.source)
                engine.setTarget(need.target)
                try engine.setRunning(need.isPlaying && need.target.gain > 0)
            } catch {
                // Dropping the engine returns to full volume instead of leaving silence.
                engines[key] = nil
                failure = error.localizedDescription
            }
        }
        if engines.keys.contains(where: { needs[$0] == nil }) {
            engines = engines.filter { needs[$0.key] != nil }
        }
        if error != failure { error = failure }
    }

    // Squared levels are closer to perceived loudness than linear ones.
    private static func gain(_ output: Endpoint) -> Float {
        output.control != .software ? 1 : output.muted ? 0 : output.volume * output.volume
    }

    private static func gain(_ app: AppVolume) -> Float { app.muted ? 0 : app.volume * app.volume }

    private static func target(_ app: AppVolume?, on output: Endpoint) -> ToneRenderer.Target {
        ToneRenderer.Target(gain: (app.map(gain) ?? 1) * gain(output) * output.tone.headroom, tone: output.tone)
    }

    /// For the apps that play on a device of their own, if it's connected.
    private func movedNeeds() -> [EngineKey: Need] {
        let selected = outputs.first { $0.id == defaultOutput }?.uid ?? ""
        var needs: [EngineKey: Need] = [:]
        for app in apps {
            let own = processes.filter { $0.app?.id == app.id }
            guard let target = outputs.first(where: { $0.uid == app.output }), !own.isEmpty else { continue }
            needs[EngineKey(device: target.uid, app: app.id, movedFrom: selected)] = Need(
                source: .moved(Set(own.map(\.id))), target: Self.target(app, on: target),
                isPlaying: own.contains { !$0.devices.isEmpty })
        }
        return needs
    }

    private func needs(_ output: Endpoint, without moved: Set<AudioObjectID>) -> [EngineKey: Need] {
        var needs: [EngineKey: Need] = [:]
        var separate = moved
        for app in apps where app.isAdjusted {
            let own = processes.filter { $0.app?.id == app.id && !moved.contains($0.id) }
            let isPlaying = own.contains { $0.devices.contains(output.id) }
            guard !own.isEmpty, isPlaying || output.id == defaultOutput else { continue }
            let ids = Set(own.map(\.id))
            separate.formUnion(ids)
            needs[EngineKey(device: output.uid, app: app.id)] = Need(
                source: .only(ids), target: Self.target(app, on: output), isPlaying: isPlaying)
        }
        if Self.gain(output) < 1 || !output.tone.isFlat {
            needs[EngineKey(device: output.uid, app: nil)] = Need(
                source: .allExcept(separate), target: Self.target(nil, on: output),
                isPlaying: processes.contains { $0.devices.contains(output.id) && !separate.contains($0.id) })
        }
        return needs
    }

    private func readProcesses() {
        processes = processReader.read()
        var running: [String: AudioApp] = [:]
        for process in processes {
            guard let app = process.app else { continue }
            running[app.id] = app
            if !process.devices.isEmpty { heardApps.insert(app.id) }
        }
        let defaults = UserDefaults.standard
        let listed = running.values.map { app in
            AppVolume(
                app: app, volume: defaults.object(forKey: "app.volume." + app.id) as? Float ?? 1,
                muted: defaults.bool(forKey: "app.muted." + app.id),
                output: defaults.string(forKey: "app.output." + app.id))
        }
        .filter { $0.isAdjusted || $0.output != nil || heardApps.contains($0.id) }
        .sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
        if listed.map(\.id) != apps.map(\.id) { apps = listed }

        let listening = processes.filter(\.usesMicrophone)
        let users = Set(listening.map { $0.app?.name ?? "macOS" }).sorted()
        if users != microphoneUsers { microphoneUsers = users }
        let inCall = listening.contains { Self.callApps.contains($0.app?.id ?? $0.bundleID ?? "") }
        if inCall != isInCall { isInCall = inCall }
    }

    private func processesChanged() {
        readProcesses()
        syncEngines()
    }

    private func watchProcesses() {
        processesChanged()
        let current = Set(processes.map(\.id))
        processListeners = processListeners.filter { current.contains($0.key) }
        for process in current where processListeners[process] == nil {
            processListeners[process] = [
                // IsRunningOutput can be read but never notifies.
                HAL.address(kAudioProcessPropertyIsRunning),
                HAL.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput),
                HAL.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput),
            ].map { HALListener(process, $0) { [weak self] in self?.processesChanged() } }
        }
    }

    /// An idle engine silences what it controls, so a missed notification must not go unnoticed.
    private func updatePlaybackCheck() {
        if engines.isEmpty {
            playbackCheck?.invalidate()
            playbackCheck = nil
        } else if playbackCheck == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.processesChanged() }
            }
            RunLoop.main.add(timer, forMode: .common)
            playbackCheck = timer
        }
    }
}
