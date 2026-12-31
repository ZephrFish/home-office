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

private final class GainCell: Sendable {
    private let bits: Atomic<UInt32>
    init(_ value: Float) { bits = Atomic(value.bitPattern) }
    var value: Float {
        get { Float(bitPattern: bits.load(ordering: .relaxed)) }
        set { bits.store(newValue.bitPattern, ordering: .relaxed) }
    }
}

/// Volume for what some or all processes play on an output device.
///
/// While an engine exists, everything those processes send to the device is diverted into a tap.
/// While it runs, the diverted audio is scaled and played on the device; stopped means silent.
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
    private let cell: GainCell
    private let current: UnsafeMutablePointer<Float>
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var isRunning = false
    private var pendingStop: DispatchWorkItem?

    init(deviceUID: String, source: Source, gain: Float) throws {
        guard let own = HAL.ownProcess() else {
            throw AudioError(step: "Finding own audio process", status: kAudioHardwareBadObjectError)
        }
        ownProcess = own
        self.source = source
        cell = GainCell(gain)
        current = .allocate(capacity: 1)
        current.initialize(to: gain)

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
            try check(
                AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil, Self.render(cell: cell, current: current)),
                "Creating audio callback")
        } catch {
            tearDown()
            throw error
        }
    }

    deinit {
        tearDown()
        current.deallocate()
    }

    func setGain(_ gain: Float) { cell.value = gain }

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
    }

    /// Runs on the realtime audio thread: no allocation, locks, or actor isolation.
    private static func render(cell: GainCell, current: UnsafeMutablePointer<Float>) -> AudioDeviceIOBlock {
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
            scale(
                from, channels: Int(source.mNumberChannels), bytes: Int(source.mDataByteSize),
                into: to, channels: Int(destination.mNumberChannels), bytes: Int(destination.mDataByteSize),
                current: current, target: cell.value)
        }
    }

    /// Copies interleaved audio, gliding `current` towards `target` so that changes don't click.
    static func scale(
        _ from: UnsafePointer<Float>, channels inChannels: Int, bytes inBytes: Int,
        into to: UnsafeMutablePointer<Float>, channels outChannels: Int, bytes outBytes: Int,
        current: UnsafeMutablePointer<Float>, target: Float
    ) {
        guard inChannels > 0, outChannels > 0 else { return }
        let sample = MemoryLayout<Float>.size
        let frames = min(inBytes / (inChannels * sample), outBytes / (outChannels * sample))
        var gain = current.pointee
        for frame in 0..<frames {
            gain += (target - gain) * 0.002
            for channel in 0..<outChannels {
                to[frame * outChannels + channel] = from[frame * inChannels + min(channel, inChannels - 1)] * gain
            }
        }
        current.pointee = gain
    }
}
