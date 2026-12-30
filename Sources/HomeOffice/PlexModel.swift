import AppKit
import Observation

/// Controls the Plex app. It isn't scriptable but does take macOS media commands, which only the
/// private MediaRemote framework can address to one particular app.
@MainActor @Observable
final class PlexModel {
    /// Values are MediaRemote's own.
    enum Command: UInt32 {
        case playPause = 2
        case skipForward = 17
        case skipBack = 18
    }

    private typealias Send = @convention(c) (
        UInt32, CFDictionary?, AnyObject?, CFString, UInt32, DispatchQueue,
        @escaping @convention(block) (UInt32, CFArray?) -> Void) -> Bool

    private static let bundleID = "tv.plex.desktop"
    private static let sendToApp: Send? = {
        let framework = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
        return dlsym(framework, "MRMediaRemoteSendCommandToApp").map { unsafeBitCast($0, to: Send.self) }
    }()

    private(set) var isRunning = false
    private(set) var hasFailed = false

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(appsChanged), name: name, object: nil)
        }
        appsChanged()
    }

    func send(_ command: Command) {
        guard let sendToApp = Self.sendToApp else {
            hasFailed = true
            return
        }
        let isSent = sendToApp(command.rawValue, nil, nil, Self.bundleID as CFString, 0, .main) { [weak self] error, statuses in
            let isHandled = error == 0 && (statuses as? [Int])?.contains(0) == true
            MainActor.assumeIsolated { self?.hasFailed = !isHandled }
        }
        if !isSent { hasFailed = true }
    }

    @objc private func appsChanged() {
        isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
        if !isRunning { hasFailed = false }
    }
}
