import AppKit
import Network
import Observation

/// Knows which VPNs are connected.
@MainActor @Observable
final class VPNModel {
    struct Connection: Equatable {
        let app: String
        let detail: String?

        var name: String { detail.map { "\(app) (\($0))" } ?? app }
    }

    private static let viscosity = "com.viscosityvpn.Viscosity"
    private static let tailscale = "io.tailscale.ipn.macsys"
    private static let mullvad = "/Applications/Mullvad VPN.app/Contents/Resources/mullvad"

    private(set) var connections: [Connection] = []
    /// Viscosity is running but may not be asked about its connections yet.
    private(set) var needsViscosityPermission = false

    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var isRefreshing = false

    init() {
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in
                // The network changes slightly before the VPN apps report it.
                try? await Task.sleep(for: .seconds(1))
                await self?.refresh()
            }
        }
        monitor.start(queue: .main)
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    func allowViscosity() async {
        _ = await Automation.permission(for: Self.viscosity, ask: true)
        await refresh()
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        var found: [Connection] = []
        let list = String(decoding: await Command.output("/usr/sbin/scutil", "--nc", "list"), as: UTF8.self)
        for (type, name) in Self.connected(list: list) {
            switch type {
            case Self.tailscale:
                // The system calls Tailscale connected even when it is switched off.
                let status = await Command.output(
                    "/Applications/Tailscale.app/Contents/MacOS/Tailscale", "status", "--json")
                if let connection = Self.tailscale(status: status) { found.append(connection) }
            case "com.wireguard.macos": found.append(Connection(app: "WireGuard", detail: name))
            default: found.append(Connection(app: name, detail: nil))
            }
        }
        if FileManager.default.isExecutableFile(atPath: Self.mullvad) {
            let status = String(decoding: await Command.output(Self.mullvad, "status"), as: UTF8.self)
            if let connection = Self.mullvad(status: status) { found.append(connection) }
        }
        found += await viscosityConnections()
        if found != connections { connections = found }
    }

    private func viscosityConnections() async -> [Connection] {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.viscosity).isEmpty else {
            needsViscosityPermission = false
            return []
        }
        let status = await Automation.permission(for: Self.viscosity, ask: false)
        needsViscosityPermission = status == OSStatus(errAEEventWouldRequireUserConsent)
        guard status == noErr, let names = Automation.run(
            "get name of every connection whose state is \"Connected\"", in: Self.viscosity),
            names.numberOfItems > 0 else { return [] }
        return (1...names.numberOfItems).map { Connection(app: "Viscosity", detail: names.atIndex($0)?.stringValue) }
    }

    /// Type and name of the connected entries in the output of `scutil --nc list`.
    nonisolated static func connected(list: String) -> [(type: String, name: String)] {
        list.matches(of: #/\(Connected\)\s+\S+\s+.*?"(.*)"\s+\[(?:VPN:)?(.*)\]/#).map { (String($0.2), String($0.1)) }
    }

    nonisolated static func tailscale(status: Data) -> Connection? {
        struct Status: Decodable {
            struct ExitNode: Decodable { let Online: Bool }
            let BackendState: String
            let ExitNodeStatus: ExitNode?
        }
        guard let status = try? JSONDecoder().decode(Status.self, from: status), status.BackendState == "Running" else {
            return nil
        }
        return Connection(app: "Tailscale", detail: status.ExitNodeStatus?.Online == true ? "exit node" : nil)
    }

    nonisolated static func mullvad(status: String) -> Connection? {
        guard status.hasPrefix("Connected") else { return nil }
        return Connection(app: "Mullvad", detail: status.firstMatch(of: #/Relay:\s+(\S+)/#).map { String($0.1) })
    }
}
