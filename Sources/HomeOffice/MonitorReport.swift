import Foundation

/// Describes the monitors and what they respond to, for reporting ones that don't work.
/// Leaves out serial numbers and anything else that identifies the Mac or its owner.
enum MonitorReport {
    static let issues = URL(string: "https://github.com/ZephrFish/home-office/issues/new?title=Monitor%20report")!

    struct Output {
        let name: String
        let setsVolumeItself: Bool
    }

    static func text(
        monitors: [MonitorDetails], outputs: [Output], version: String, system: String, mac: String
    ) -> String {
        var lines = ["Home Office \(version), macOS \(system), \(mac)"]
        if monitors.isEmpty { lines += ["", "No external monitor found."] }
        for monitor in monitors {
            lines += [
                "", "**\(monitor.name)** (\(monitor.maker) \(monitor.product), \(monitor.year))",
                "- Brightness: \(describe(monitor.brightness))",
                "- Volume: \(describe(monitor.volume))",
                "- Input: \(input(monitor.input))",
                "- Inputs it lists: \(monitor.inputs.isEmpty ? "none" : monitor.inputs.map(\.name).joined(separator: ", "))",
            ]
        }
        if !outputs.isEmpty {
            lines += ["", "Sound outputs:"]
            lines += outputs.map { "- \($0.name): \($0.setsVolumeItself ? "has its own volume" : "volume set by Home Office")" }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Only the lower byte counts; Dell fills the upper one too.
    private static func input(_ reading: DDCReading) -> String {
        guard case .value(let current, _) = reading else { return describe(reading) }
        return MonitorInput(code: UInt8(current & 0xFF)).name
    }

    private static func describe(_ reading: DDCReading) -> String {
        switch reading {
        case .value(let current, let maximum): "\(current) of \(maximum)"
        case .unsupported: "not supported"
        case .empty: "answers without a value"
        case .silent: "no answer"
        }
    }

    /// The model, such as Mac16,12.
    static var mac: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Mac" }
        var model = [UInt8](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(decoding: model.prefix { $0 != 0 }, as: UTF8.self)
    }

    static var system: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)"
    }
}
