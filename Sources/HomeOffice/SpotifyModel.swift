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
        let status = await Automation.permission(for: Self.bundleID, ask: true)
        isDenied = status == OSStatus(errAEEventNotPermitted)
        guard status == noErr else { return }
        Automation.run(command.rawValue, in: Self.bundleID)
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
            Task { if await Automation.permission(for: Self.bundleID, ask: false) == noErr { readState() } }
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
        let query = "get {player state as text, name of current track, artist of current track}"
        guard let reply = Automation.run(query, in: Self.bundleID), reply.numberOfItems == 3 else { return }
        isPlaying = reply.atIndex(1)?.stringValue == "playing"
        track = Track(name: reply.atIndex(2)?.stringValue ?? "", artist: reply.atIndex(3)?.stringValue ?? "")
    }
}
