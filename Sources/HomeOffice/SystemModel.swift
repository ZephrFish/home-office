import Foundation
import IOKit
import IOKit.pwr_mgt
import Observation
import ServiceManagement

@MainActor @Observable
final class SystemModel {
    struct Accessory: Identifiable {
        let id: UInt64
        let name: String
        let symbol: String
        let battery: Int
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

    func refreshAccessories() {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS
        else { return }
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
            found.append(Accessory(id: id, name: name, symbol: symbol, battery: battery))
        }
        accessories = found.sorted { $0.name < $1.name }
    }
}
