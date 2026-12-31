import Foundation
import Observation

/// A version such as 1.10.2. Test versions with letters aren't recognized, and so never offered.
struct Version: Comparable, CustomStringConvertible {
    private let numbers: [Int]

    init?(_ text: String) {
        let parts = text.trimmingPrefix("v").split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        numbers = parts.compactMap { $0 }
    }

    var description: String { numbers.map(String.init).joined(separator: ".") }

    static func == (left: Version, right: Version) -> Bool { !(left < right) && !(right < left) }

    static func < (left: Version, right: Version) -> Bool {
        for index in 0..<max(left.numbers.count, right.numbers.count) {
            let (a, b) = (left.number(index), right.number(index))
            if a != b { return a < b }
        }
        return false
    }

    /// 1.1 is the same as 1.1.0.
    private func number(_ index: Int) -> Int { index < numbers.count ? numbers[index] : 0 }
}

/// Asks GitHub once a day whether there is a newer release. The app's only network request.
@MainActor @Observable
final class UpdateModel {
    enum State { case idle, checking, checked, failed }

    static let page = URL(string: "https://github.com/ZephrFish/home-office/releases/latest")!
    private static let source = URL(string: "https://api.github.com/repos/ZephrFish/home-office/releases/latest")!
    static let current = Version(
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") ?? Version("0")!

    private(set) var state = State.idle
    private(set) var latest = UserDefaults.standard.string(forKey: "latestVersion").flatMap(Version.init)
    private var skipped = UserDefaults.standard.string(forKey: "skippedVersion").flatMap(Version.init)

    var isOn = UserDefaults.standard.bool(forKey: "checksForUpdates") {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "checksForUpdates")
            if isOn { Task { await check() } }
        }
    }

    /// The version to offer in the widget.
    var available: Version? { Self.offer(latest, current: Self.current, skipped: skipped) }

    /// A skipped version stays hidden until there is one after it.
    nonisolated static func offer(_ latest: Version?, current: Version, skipped: Version?) -> Version? {
        guard let latest, latest > current else { return nil }
        if let skipped, latest <= skipped { return nil }
        return latest
    }

    func skip() {
        skipped = latest
        UserDefaults.standard.set(latest?.description, forKey: "skippedVersion")
    }

    func checkIfDue() async {
        guard isOn else { return }
        let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        if abs(last.timeIntervalSinceNow) > 24 * 3600 { await check() }
    }

    func check() async {
        guard state != .checking else { return }
        state = .checking
        var request = URLRequest(url: Self.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // Ephemeral, so nothing is kept between checks.
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, let version = Self.version(in: data) else {
            state = .failed
            return
        }
        latest = version
        UserDefaults.standard.set(version.description, forKey: "latestVersion")
        UserDefaults.standard.set(Date(), forKey: "lastUpdateCheck")
        state = .checked
    }

    nonisolated static func version(in response: Data) -> Version? {
        struct Release: Decodable { let tag_name: String }
        return (try? JSONDecoder().decode(Release.self, from: response)).flatMap { Version($0.tag_name) }
    }
}
