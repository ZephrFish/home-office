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

/// Volume for an output device that has none of its own.
///
/// While an engine exists, everything other processes send to the device is diverted into a tap.
/// While it runs, the diverted audio is scaled and played on the device; stopped means silent.
/// Requires audio capture permission: without it the tap delivers silence.
final class GainEngine {
    static let aggregatePrefix = "local.zephr.homeoffice."
    /// Running audio keeps the Mac awake, so stop soon after playback does.
    private static let stopDelay: TimeInterval = 3

    private let cell: GainCell
    private let current: UnsafeMutablePointer<Float>
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var isRunning = false
    private var pendingStop: DispatchWorkItem?

    init(deviceUID: String, gain: Float) throws {
        cell = GainCell(gain)
        current = .allocate(capacity: 1)
        current.initialize(to: gain)

        // Tapping our own output would mute it.
        guard let own = HAL.ownProcess() else {
            throw AudioError(step: "Finding own audio process", status: kAudioHardwareBadObjectError)
        }
        let description = CATapDescription(excludingProcesses: [own], deviceUID: deviceUID, stream: 0)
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
