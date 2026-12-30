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
        var volume: Float
        var muted: Bool
    }

    private(set) var outputs: [Endpoint] = []
    private(set) var inputs: [Endpoint] = []
    private(set) var defaultOutput: AudioObjectID?
    private(set) var defaultInput: AudioObjectID?
    private(set) var permission = CapturePermission.current
    private(set) var error: String?

    @ObservationIgnored private var engines: [String: GainEngine] = [:] {
        didSet { updatePlaybackCheck() }
    }
    @ObservationIgnored private var playbackCheck: Timer?
    @ObservationIgnored private var systemListeners: [HALListener] = []
    @ObservationIgnored private var deviceListeners: [HALListener] = []
    @ObservationIgnored private var processListeners: [AudioObjectID: [HALListener]] = [:]

    init() {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            systemListeners.append(HALListener(HAL.system, HAL.address(selector)) { [weak self] in self?.refresh() })
        }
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
        HAL.set(HAL.system, HAL.address(kAudioHardwarePropertyDefaultOutputDevice), id)
    }

    func select(input id: AudioObjectID) {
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
        watchDevices()
        syncEngines()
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
            canMute: control == .software || HAL.isSettable(id, mute), volume: volume, muted: muted)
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
                if endpoint.control == .software {
                    let rate = HAL.address(kAudioDevicePropertyNominalSampleRate)
                    deviceListeners.append(HALListener(endpoint.id, rate) { [weak self] in self?.rebuildEngines() })
                    continue
                }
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

    /// An engine exists only for a device that needs attenuating, and runs only while something plays on it.
    private func syncEngines() {
        let needed = permission == .granted
            ? outputs.filter { $0.control == .software && ($0.muted || $0.volume < 1) } : []
        let uids = Set(needed.map(\.uid))
        engines = engines.filter { uids.contains($0.key) }
        error = nil
        guard !needed.isEmpty else { return }

        let busy = busyDevices()
        for endpoint in needed {
            let gain = endpoint.volume * endpoint.volume  // closer to perceived loudness than linear
            do {
                let engine = try engines[endpoint.uid] ?? GainEngine(deviceUID: endpoint.uid, gain: gain)
                engines[endpoint.uid] = engine
                engine.setGain(endpoint.muted ? 0 : gain)
                try engine.setRunning(!endpoint.muted && busy.contains(endpoint.id))
            } catch {
                // Dropping the engine returns the device to full volume instead of leaving it silent.
                engines[endpoint.uid] = nil
                self.error = "\(endpoint.name): \(error.localizedDescription)"
            }
        }
    }

    private func busyDevices() -> Set<AudioObjectID> {
        let own = HAL.ownProcess()
        var busy: Set<AudioObjectID> = []
        for process in HAL.objects(HAL.system, HAL.address(kAudioHardwarePropertyProcessObjectList)) where process != own {
            guard HAL.value(process, HAL.address(kAudioProcessPropertyIsRunningOutput), as: UInt32.self) == 1 else { continue }
            busy.formUnion(HAL.objects(process, HAL.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)))
        }
        return busy
    }

    private func watchProcesses() {
        let own = HAL.ownProcess()
        let processes = HAL.objects(HAL.system, HAL.address(kAudioHardwarePropertyProcessObjectList)).filter { $0 != own }
        let current = Set(processes)
        processListeners = processListeners.filter { current.contains($0.key) }
        for process in processes where processListeners[process] == nil {
            processListeners[process] = [
                // IsRunningOutput can be read but never notifies.
                HAL.address(kAudioProcessPropertyIsRunning),
                HAL.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput),
            ].map { HALListener(process, $0) { [weak self] in self?.syncEngines() } }
        }
        syncEngines()
    }

    /// An idle engine silences its device, so a missed notification must not go unnoticed.
    private func updatePlaybackCheck() {
        if engines.isEmpty {
            playbackCheck?.invalidate()
            playbackCheck = nil
        } else if playbackCheck == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncEngines() }
            }
            RunLoop.main.add(timer, forMode: .common)
            playbackCheck = timer
        }
    }
}
