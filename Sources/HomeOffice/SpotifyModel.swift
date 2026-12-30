import AppKit
import Observation

@MainActor @Observable
final class SpotifyModel {
    enum Command: String {
        case previous = "previous track"
        case playPause = "playpause"
        case next = "next track"
    }

    struct Track {
        let name: String
        let artist: String
    }

    private static let bundleID = "com.spotify.client"

    private(set) var isRunning = false
    private(set) var isPlaying = false
    private(set) var track: Track?
    private(set) var isDenied = false

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(appsChanged), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(playbackChanged), name: .init("com.spotify.client.PlaybackStateChanged"), object: nil)
        appsChanged()
    }

    func send(_ command: Command) async {
        let status = await Self.permission(ask: true)
        isDenied = status == OSStatus(errAEEventNotPermitted)
        guard status == noErr else { return }
        Self.run(command.rawValue)
        // Fills in the track the first time; afterwards Spotify announces changes itself.
        if track == nil { readState() }
    }

    @objc private func appsChanged() {
        let wasRunning = isRunning
        isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
        if !isRunning {
            track = nil
            isPlaying = false
        } else if !wasRunning {
            // Don't bring up a permission prompt before the buttons are used.
            Task { if await Self.permission(ask: false) == noErr { readState() } }
        }
    }

    @objc private func playbackChanged(_ notification: Notification) {
        guard let info = notification.userInfo else { return }
        isPlaying = info["Player State"] as? String == "Playing"
        if let name = info["Name"] as? String {
            track = Track(name: name, artist: info["Artist"] as? String ?? "")
        }
    }

    private func readState() {
        guard let reply = Self.run("get {player state as text, name of current track, artist of current track}"),
              reply.numberOfItems == 3 else { return }
        isPlaying = reply.atIndex(1)?.stringValue == "playing"
        track = Track(name: reply.atIndex(2)?.stringValue ?? "", artist: reply.atIndex(3)?.stringValue ?? "")
    }

    @discardableResult
    private static func run(_ command: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let reply = NSAppleScript(source: "tell application id \"\(bundleID)\" to \(command)")?.executeAndReturnError(&error)
        if let error { NSLog("Spotify: \(error)") }
        return error == nil ? reply : nil
    }

    /// Blocks while macOS shows its prompt, so it stays off the main thread.
    private nonisolated static func permission(ask: Bool) async -> OSStatus {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let target = NSAppleEventDescriptor(bundleIdentifier: "com.spotify.client")
                done.resume(returning: AEDeterminePermissionToAutomateTarget(
                    target.aeDesc, typeWildCard, typeWildCard, ask))
            }
        }
    }
}
