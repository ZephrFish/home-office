import CoreGraphics
import Foundation

enum DeskActions {
    /// macOS has no public call for this; it's the one behind Lock Screen in the Apple menu.
    static func lock() -> Bool {
        guard let framework = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY),
              let symbol = dlsym(framework, "SACLockScreenImmediate") else { return false }
        _ = unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)()
        return true
    }

    /// Seconds since the keyboard, mouse or trackpad was last touched, even if nothing moved.
    static var idleTime: TimeInterval {
        // All bits set stands for any kind of input.
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Any input turns the screens back on, so this first waits for the hand to leave the trackpad.
    /// Gives up if that takes too long.
    static func waitForPause(of pause: TimeInterval = 2, timeout: TimeInterval = 15) async -> Bool {
        let start = Date()
        while idleTime < pause {
            guard Date().timeIntervalSince(start) < timeout else { return false }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return true
    }

    static func turnScreensOff() async -> Bool {
        await Command.run("/usr/bin/pmset", ["displaysleepnow"]).status == 0
    }

    struct Volume: Equatable {
        let url: URL
        let name: String
    }

    /// External drives, cards and disk images that Finder shows. Not network drives.
    static func ejectableVolumes() -> [Volume] {
        let keys: [URLResourceKey] = [
            .volumeIsLocalKey, .volumeIsBrowsableKey, .volumeIsInternalKey, .volumeIsEjectableKey,
            .volumeIsRemovableKey, .volumeLocalizedNameKey,
        ]
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: .skipHiddenVolumes) ?? []
        return volumes.compactMap { url in
            guard url.path().hasPrefix("/Volumes/"), let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.volumeIsLocal == true, values.volumeIsBrowsable == true,
                  values.volumeIsEjectable == true || values.volumeIsRemovable == true || values.volumeIsInternal == false
            else { return nil }
            return Volume(url: url, name: values.volumeLocalizedName ?? url.lastPathComponent)
        }
    }

    /// Returns the volumes that are still there, because something is using them.
    static func eject(_ volumes: [Volume]) async -> [Volume] {
        for volume in volumes {
            // Ejecting a drive takes its other volumes with it, so what counts is what remains.
            try? await FileManager.default.unmountVolume(
                at: volume.url, options: [.allPartitionsAndEjectDisk, .withoutUI])
        }
        let remaining = Set(ejectableVolumes().map(\.url))
        return volumes.filter { remaining.contains($0.url) }
    }
}
