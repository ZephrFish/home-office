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

    /// A hand still on the trackpad turns the screens back on, so this repeats until they stay off for
    /// a few seconds. After five attempts, someone clearly wants them on.
    static func turnScreensOff() async -> Bool {
        for _ in 0..<5 {
            guard await Command.run("/usr/bin/pmset", ["displaysleepnow"]).status == 0 else { return false }
            if await screensStayOff(for: 3) { break }
        }
        return true
    }

    private static func screensStayOff(for seconds: Int) async -> Bool {
        for _ in 0..<seconds {
            try? await Task.sleep(for: .seconds(1))
            if CGDisplayIsAsleep(CGMainDisplayID()) == 0 { return false }
        }
        return true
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
