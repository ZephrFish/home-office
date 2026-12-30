import AppKit
import CoreAudio

@_silgen_name("responsibility_get_pid_responsible_for_pid")
private func responsiblePID(_ pid: pid_t) -> pid_t

struct AudioApp: Identifiable {
    /// Bundle identifier.
    let id: String
    let name: String
    let icon: NSImage?
}

struct AudioProcess {
    let id: AudioObjectID
    let bundleID: String?
    /// Nil for system services.
    let app: AudioApp?
    /// Output devices it is playing on right now.
    let devices: Set<AudioObjectID>
    let usesMicrophone: Bool
}

/// Reads which processes use audio and which apps they belong to.
@MainActor
final class AudioProcessReader {
    /// Holds nil for processes that didn't belong to an app when first seen.
    private var apps: [AudioObjectID: AudioApp?] = [:]

    func read() -> [AudioProcess] {
        let own = HAL.ownProcess()
        let ids = HAL.objects(HAL.system, HAL.address(kAudioHardwarePropertyProcessObjectList)).filter { $0 != own }
        let current = Set(ids)
        apps = apps.filter { current.contains($0.key) }
        return ids.map { id in
            let isPlaying = HAL.value(id, HAL.address(kAudioProcessPropertyIsRunningOutput), as: UInt32.self) == 1
            let devices = isPlaying
                ? HAL.objects(id, HAL.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)) : []
            let usesMicrophone = HAL.value(
                id, HAL.address(kAudioProcessPropertyIsRunningInput), as: UInt32.self) == 1
            return AudioProcess(
                id: id, bundleID: HAL.string(id, kAudioProcessPropertyBundleID),
                app: app(id, isActive: isPlaying || usesMicrophone), devices: Set(devices),
                usesMicrophone: usesMicrophone)
        }
    }

    private func app(_ id: AudioObjectID, isActive: Bool) -> AudioApp? {
        // An app that has only just launched may not be known yet, so look again once it does something.
        if let known = apps[id], known != nil || !isActive { return known }
        let app = HAL.value(id, HAL.address(kAudioProcessPropertyPID), as: pid_t.self).flatMap(Self.app)
        apps[id] = .some(app)
        return app
    }

    /// Browsers and others play through helper processes; those count as the app that started them.
    private static func app(_ pid: pid_t) -> AudioApp? {
        guard let running = NSRunningApplication(processIdentifier: responsiblePID(pid))
                ?? NSRunningApplication(processIdentifier: pid),
              let id = running.bundleIdentifier else { return nil }
        return AudioApp(id: id, name: running.localizedName ?? id, icon: running.icon)
    }
}
