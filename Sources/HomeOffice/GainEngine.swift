import CoreAudio
import Foundation
import Synchronization

struct AudioError: LocalizedError {
    let step: String
    let status: OSStatus
    var errorDescription: String? { "\(step) failed (\(status))" }
}

private func check(_ status: OSStatus, _ step: String) throws {
    guard status == noErr else { throw AudioError(step: step, status: status) }
}

/// What the audio thread should reach. Each value stands alone, so they don't have to change together.
private final class TargetCell: Sendable {
    private let gain, balance, bass, middle, treble: Atomic<UInt32>

    init(_ target: ToneRenderer.Target) {
        gain = Atomic(target.gain.bitPattern)
        balance = Atomic(target.tone.balance.bitPattern)
        bass = Atomic(target.tone.bass.bitPattern)
        middle = Atomic(target.tone.middle.bitPattern)
        treble = Atomic(target.tone.treble.bitPattern)
    }

    var value: ToneRenderer.Target {
        get {
            ToneRenderer.Target(
                gain: Float(bitPattern: gain.load(ordering: .relaxed)),
                tone: Tone(
                    balance: Float(bitPattern: balance.load(ordering: .relaxed)),
                    bass: Float(bitPattern: bass.load(ordering: .relaxed)),
                    middle: Float(bitPattern: middle.load(ordering: .relaxed)),
                    treble: Float(bitPattern: treble.load(ordering: .relaxed))))
        }
        set {
            gain.store(newValue.gain.bitPattern, ordering: .relaxed)
            balance.store(newValue.tone.balance.bitPattern, ordering: .relaxed)
            bass.store(newValue.tone.bass.bitPattern, ordering: .relaxed)
            middle.store(newValue.tone.middle.bitPattern, ordering: .relaxed)
            treble.store(newValue.tone.treble.bitPattern, ordering: .relaxed)
        }
    }
}

/// Volume and tone for what some or all processes play on an output device.
///
/// While an engine exists, everything those processes send to the device is diverted into a tap.
/// While it runs, the diverted audio is changed and played on the device; stopped means silent.
/// Requires audio capture permission: without it the tap delivers silence.
final class GainEngine {
    /// The processes an engine controls.
    enum Source: Equatable {
        case only(Set<AudioObjectID>)
        /// Whatever device they play on, to be heard on the engine's device instead.
        case moved(Set<AudioObjectID>)
        case allExcept(Set<AudioObjectID>)

        var processes: Set<AudioObjectID> {
            switch self {
            case .only(let processes), .moved(let processes), .allExcept(let processes): processes
            }
        }
    }

    static let aggregatePrefix = "local.zephr.homeoffice."
    /// Running audio keeps the Mac awake, so stop soon after playback does.
    private static let stopDelay: TimeInterval = 3

    private let ownProcess: AudioObjectID
    private let description: CATapDescription
    private var source: Source
    private let cell: TargetCell
    private var renderer: UnsafeMutablePointer<ToneRenderer>?
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var isRunning = false
    private var pendingStop: DispatchWorkItem?

    init(deviceUID: String, source: Source, target: ToneRenderer.Target) throws {
        guard let own = HAL.ownProcess() else {
            throw AudioError(step: "Finding own audio process", status: kAudioHardwareBadObjectError)
        }
        ownProcess = own
        self.source = source
        cell = TargetCell(target)

        let processes = Self.processes(source, own: own)
        description = switch source {
        case .only: CATapDescription(processes: processes, deviceUID: deviceUID, stream: 0)
        case .moved: CATapDescription(stereoMixdownOfProcesses: processes)
        case .allExcept: CATapDescription(excludingProcesses: processes, deviceUID: deviceUID, stream: 0)
        }
        description.name = "Home Office volume"
        description.isPrivate = true
        description.muteBehavior = .muted

        do {
            try check(AudioHardwareCreateProcessTap(description, &tap), "Creating audio tap")
            let composition: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Home Office volume",
                kAudioAggregateDeviceUIDKey: Self.aggregatePrefix + UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: deviceUID]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]],
            ]
            try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregate), "Creating audio device")
            let rate = HAL.value(aggregate, HAL.address(kAudioDevicePropertyNominalSampleRate), as: Float64.self) ?? 48_000
            let renderer = UnsafeMutablePointer<ToneRenderer>.allocate(capacity: 1)
            renderer.initialize(to: ToneRenderer(sampleRate: rate, target: target))
            self.renderer = renderer
            try check(
                AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil, Self.render(cell: cell, renderer: renderer)),
                "Creating audio callback")
        } catch {
            tearDown()
            throw error
        }
    }

    deinit { tearDown() }

    func setTarget(_ target: ToneRenderer.Target) { cell.value = target }

    /// Changes which processes are controlled; the kind of source has to stay the same.
    func setSource(_ source: Source) throws {
        guard source != self.source else { return }
        description.processes = Self.processes(source, own: ownProcess)
        try check(
            HAL.set(tap, HAL.address(kAudioTapPropertyDescription), Unmanaged.passUnretained(description)),
            "Updating audio tap")
        self.source = source
    }

    private static func processes(_ source: Source, own: AudioObjectID) -> [AudioObjectID] {
        switch source {
        case .only(let processes), .moved(let processes): processes.sorted()
        // Tapping our own output would mute it.
        case .allExcept(let processes): processes.union([own]).sorted()
        }
    }

    func setRunning(_ run: Bool) throws {
        if run {
            pendingStop?.cancel()
            pendingStop = nil
            guard !isRunning else { return }
            try check(AudioDeviceStart(aggregate, proc), "Starting audio")
            isRunning = true
        } else if isRunning, pendingStop == nil {
            let stop = DispatchWorkItem { [weak self] in self?.stop() }
            pendingStop = stop
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopDelay, execute: stop)
        }
    }

    private func stop() {
        pendingStop = nil
        guard isRunning else { return }
        AudioDeviceStop(aggregate, proc)
        isRunning = false
    }

    private func tearDown() {
        pendingStop?.cancel()
        stop()
        if let proc { AudioDeviceDestroyIOProcID(aggregate, proc) }
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        // Last, as the callback uses it.
        renderer?.pointee.deallocate()
        renderer?.deallocate()
        renderer = nil
    }

    /// Runs on the realtime audio thread: no allocation, locks, or actor isolation.
    private static func render(cell: TargetCell, renderer: UnsafeMutablePointer<ToneRenderer>) -> AudioDeviceIOBlock {
        { _, input, _, output, _ in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let outputs = UnsafeMutableAudioBufferListPointer(output)
            for buffer in outputs {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            // Taps follow any inputs the device itself has.
            guard let source = inputs.last, let destination = outputs.first,
                  let from = source.mData?.assumingMemoryBound(to: Float.self),
                  let to = destination.mData?.assumingMemoryBound(to: Float.self) else { return }
            renderer.pointee.render(
                from, channels: Int(source.mNumberChannels), bytes: Int(source.mDataByteSize),
                into: to, channels: Int(destination.mNumberChannels), bytes: Int(destination.mDataByteSize),
                target: cell.value)
        }
    }
}
