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

    /// Headphones or a speaker that could be connected.
    struct PairedAudio: Identifiable, Equatable {
        let address: String
        let name: String

        var id: String { address }
    }

    private(set) var accessories: [Accessory] = []
    private(set) var pairedAudio: [PairedAudio] = []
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
        // Only this report has the batteries of headphones, with each earbud and the case.
        let report = await Command.output("/usr/sbin/system_profiler", "-json", "SPBluetoothDataType")
        accessories = Self.headphones(report: report) + Self.inputDevices()
        pairedAudio = Self.pairedAudio(report: report)
    }

    private nonisolated static func devices(_ key: String, in report: Data) -> [(name: String, details: [String: Any])] {
        let root = try? JSONSerialization.jsonObject(with: report) as? [String: [[String: Any]]]
        let devices = root?["SPBluetoothDataType"]?.first?[key] as? [[String: [String: Any]]] ?? []
        return devices.flatMap { $0 }.map { ($0.key, $0.value) }
    }

    /// The ones that aren't connected to this Mac.
    nonisolated static func pairedAudio(report: Data) -> [PairedAudio] {
        devices("device_not_connected", in: report).compactMap { name, details in
            guard ["Headphones", "Headset", "Speaker"].contains(details["device_minorType"] as? String),
                  let address = (details["device_address"] as? String).flatMap(HeadphonesModel.address) else { return nil }
            return PairedAudio(address: address, name: name)
        }
        .sorted { $0.name < $1.name }
    }

    nonisolated static func headphones(report: Data) -> [Accessory] {
        devices("device_connected", in: report).compactMap { name, details in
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
