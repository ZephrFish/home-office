import AppKit

/// Controls scriptable apps.
enum Automation {
    /// The app has to be running. Blocks while macOS shows its prompt, so it stays off the main thread.
    static func permission(for bundleID: String, ask: Bool) async -> OSStatus {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
                done.resume(returning: AEDeterminePermissionToAutomateTarget(
                    target.aeDesc, typeWildCard, typeWildCard, ask))
            }
        }
    }

    @MainActor @discardableResult
    static func run(_ command: String, in bundleID: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let reply = NSAppleScript(source: "tell application id \"\(bundleID)\" to \(command)")?.executeAndReturnError(&error)
        if let error { NSLog("\(bundleID): \(error)") }
        return error == nil ? reply : nil
    }
}
