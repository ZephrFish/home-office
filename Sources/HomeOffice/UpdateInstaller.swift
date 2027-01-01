import AppKit
import Security

/// Replaces the app with a downloaded version.
enum UpdateInstaller {
    enum Problem: LocalizedError, Equatable {
        case download, archive, signature, version, system(String), location, replace(Int32)

        var errorDescription: String? {
            switch self {
            case .download: "The download failed. Try again later."
            case .archive: "The download is damaged. Try again later."
            case .signature: "The update isn’t signed like this copy, so it wasn’t installed. If you built this copy yourself, run install.sh instead."
            case .version: "The download has another version than expected, so it wasn’t installed."
            case .system(let version): "The update needs macOS \(version) or later."
            case .location: "Move Home Office to your Applications folder and open it from there, then try again."
            case .replace(let code): "The app couldn’t be replaced: \(String(cString: strerror(code)))."
            }
        }
    }

    /// Installs `version` in place of `app` and opens it. The caller then has to quit.
    static func install(from source: URL, version: Version, over app: URL) async throws {
        let files = FileManager.default
        // macOS runs apps from elsewhere if they were opened right from the download.
        guard !app.path.contains("/AppTranslocation/"), files.isWritableFile(atPath: app.deletingLastPathComponent().path)
        else { throw Problem.location }

        // On the volume of the app, so that they can change places.
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: folder) }

        let archive = folder.appending(path: "update.zip")
        guard let (file, response) = try? await URLSession(configuration: .ephemeral).download(from: source),
              (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.download }
        try files.moveItem(at: file, to: archive)

        let unpacked = folder.appending(path: "unpacked")
        try await unpack(archive, to: unpacked)
        guard let new = try files.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else { throw Problem.archive }
        try check(new, version: version, requirement: ownRequirement())

        try swap(new, app)
        do {
            try await open(app)
        } catch {
            try? swap(new, app)
            throw error
        }
    }

    private static func unpack(_ archive: URL, to folder: URL) async throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, folder.path]
        process.standardError = FileHandle.nullDevice
        let status = await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(returning: -1) }
        }
        guard status == 0 else { throw Problem.archive }
    }

    /// The signature comes first: until then, nothing the download says about itself can be trusted.
    static func check(
        _ app: URL, version: Version, requirement: SecRequirement,
        system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) throws {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { throw Problem.signature }

        // Read from the file, as Bundle keeps what it has read before.
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard let text = info?["CFBundleShortVersionString"] as? String, Version(text) == version
        else { throw Problem.version }
        let current = Version("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")!
        if let needed = (info?["LSMinimumSystemVersion"] as? String).flatMap(Version.init), needed > current {
            throw Problem.system(needed.description)
        }
    }

    /// What macOS recognizes this app by: its identifier and its certificate. Without a certificate,
    /// no other build matches.
    private static func ownRequirement() throws -> SecRequirement {
        var own: SecCode?
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &own) == errSecSuccess, let own,
              SecCodeCopyStaticCode(own, [], &code) == errSecSuccess, let code,
              SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement
        else { throw Problem.signature }
        return requirement
    }

    /// Exchanges two items in one step, so there is a working app at any time.
    static func swap(_ first: URL, _ second: URL) throws {
        guard renamex_np(first.path, second.path, UInt32(RENAME_SWAP)) == 0 else { throw Problem.replace(errno) }
    }

    /// Opens a second instance, for the time until this one quits.
    @MainActor
    static func open(_ app: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}
