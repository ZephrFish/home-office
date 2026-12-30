import CoreMediaIO
import Foundation
import Observation

/// Knows which cameras are on. macOS doesn't say which app is using them.
@MainActor @Observable
final class CameraModel {
    private(set) var active: [String] = []

    @ObservationIgnored private var systemListener: CameraListener?
    @ObservationIgnored private var cameraListeners: [CameraListener] = []

    private static let system = CMIOObjectID(kCMIOObjectSystemObject)
    private static let devices = address(kCMIOHardwarePropertyDevices)
    private static let isRunning = address(kCMIODevicePropertyDeviceIsRunningSomewhere)

    init() {
        systemListener = CameraListener(Self.system, Self.devices) { [weak self] in self?.watchCameras() }
        watchCameras()
    }

    private func watchCameras() {
        cameraListeners = Self.cameras().map { CameraListener($0, Self.isRunning) { [weak self] in self?.refresh() } }
        refresh()
    }

    private func refresh() {
        let names = Self.cameras().filter(Self.isOn).compactMap(Self.name)
        if names != active { active = names }
    }

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func cameras() -> [CMIOObjectID] {
        var address = devices
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    private static func isOn(_ camera: CMIOObjectID) -> Bool {
        var address = isRunning
        var value: UInt32 = 0
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return CMIOObjectGetPropertyData(camera, &address, 0, nil, size, &used, &value) == noErr && value != 0
    }

    private static func name(_ camera: CMIOObjectID) -> String? {
        var address = address(kCMIOObjectPropertyName)
        var name: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(camera, &address, 0, nil, size, &used, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}

/// Calls `handler` on the main queue whenever the property changes, until released.
private final class CameraListener {
    private let id: CMIOObjectID
    private var address: CMIOObjectPropertyAddress
    private let block: CMIOObjectPropertyListenerBlock

    init(_ id: CMIOObjectID, _ address: CMIOObjectPropertyAddress, handler: @escaping @MainActor () -> Void) {
        self.id = id
        self.address = address
        block = { _, _ in MainActor.assumeIsolated(handler) }
        CMIOObjectAddPropertyListenerBlock(id, &self.address, .main, block)
    }

    deinit {
        CMIOObjectRemovePropertyListenerBlock(id, &address, .main, block)
    }
}
