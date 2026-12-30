import Foundation
import IOKit
import IOKit.pwr_mgt
import Observation
import ServiceManagement

@MainActor @Observable
final class SystemModel {
    struct Accessory: Identifiable {
        struct Battery: Equatable {
            /// Which part this is, if there are several.
            let part: String?
            let percent: Int
        }

        let id: String
        let name: String
        let symbol: String
        let batteries: [Battery]
    }

    private(set) var accessories: [Accessory] = []
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    @ObservationIgnored private var assertion: IOPMAssertionID?

    private(set) var isAwake = false

    func setAwake(_ awake: Bool) {
        if awake, assertion == nil {
            var id: IOPMAssertionID = 0
            let status = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Home Office: keep awake" as CFString, &id)
            if status == kIOReturnSuccess { assertion = id }
        } else if !awake, let id = assertion {
            IOPMAssertionRelease(id)
            assertion = nil
        }
        isAwake = assertion != nil
    }

    func setOpensAtLogin(_ open: Bool) {
        do {
            if open { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Changing login item failed: \(error)")
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    func refreshAccessories() async {
        let headphones = await Self.headphones()
        accessories = headphones + Self.inputDevices()
    }

    /// Only this report has the batteries of headphones, with each earbud and the case.
    private nonisolated static func headphones() async -> [Accessory] {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(filePath: "/usr/sbin/system_profiler")
                process.arguments = ["-json", "SPBluetoothDataType"]
                let output = Pipe()
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: []) }
                done.resume(returning: headphones(report: output.fileHandleForReading.readDataToEndOfFile()))
            }
        }
    }

    nonisolated static func headphones(report: Data) -> [Accessory] {
        let root = try? JSONSerialization.jsonObject(with: report) as? [String: [[String: Any]]]
        let connected = root?["SPBluetoothDataType"]?.first?["device_connected"] as? [[String: [String: Any]]] ?? []
        return connected.flatMap { $0 }.compactMap { name, details in
            guard ["Headphones", "Headset"].contains(details["device_minorType"] as? String) else { return nil }
            let parts = [("Left", "L"), ("Right", "R"), ("Case", "Case"), ("Main", nil)] as [(String, String?)]
            let batteries = parts.compactMap { key, part -> Accessory.Battery? in
                guard let level = details["device_batteryLevel" + key] as? String,
                      let percent = Int(level.prefix { $0.isNumber }) else { return nil }
                return Accessory.Battery(part: part, percent: percent)
            }
            return batteries.isEmpty ? nil : Accessory(id: name, name: name, symbol: "headphones", batteries: batteries)
        }
        .sorted { $0.name < $1.name }
    }

    private static func inputDevices() -> [Accessory] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var found: [Accessory] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            func property<T>(_ key: String) -> T? {
                IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue() as? T
            }
            guard let battery: Int = property("BatteryPercent"), property("Built-In") != true else { continue }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(entry, &id)
            let name: String = property("Product") ?? "Accessory"
            let symbol = name.contains("Keyboard") ? "keyboard"
                : name.contains("Trackpad") ? "rectangle.and.hand.point.up.left"
                : name.contains("Mouse") ? "magicmouse" : "dot.radiowaves.right"
            found.append(Accessory(
                id: String(id), name: name, symbol: symbol, batteries: [.init(part: nil, percent: battery)]))
        }
        return found.sorted { $0.name < $1.name }
    }
}
