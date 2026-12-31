import CoreBluetooth
import Foundation
import IOBluetooth
import Observation

/// Connects and disconnects headphones and speakers this Mac is paired with.
@MainActor @Observable
final class HeadphonesModel {
    /// The address of the ones being connected.
    private(set) var connecting: String?
    private(set) var problem: String?
    /// Called with the address once they are connected.
    @ObservationIgnored var onConnect: (String) -> Void = { _ in }

    @ObservationIgnored private var access: BluetoothAccess?

    func connect(_ address: String, name: String) async {
        guard connecting == nil else { return }
        connecting = address
        defer { connecting = nil }
        problem = nil
        guard await isAllowed(), let device = device(address) else { return }
        if await !BluetoothConnection.open(device) {
            problem = "Couldn’t connect \(name). Take them out of the case or turn them on, then try again."
            return
        }
        onConnect(address)
    }

    func disconnect(_ address: String, name: String) async {
        problem = nil
        guard await isAllowed(), let device = device(address) else { return }
        if device.closeConnection() != kIOReturnSuccess { problem = "Couldn’t disconnect \(name)." }
    }

    private func device(_ address: String) -> IOBluetoothDevice? {
        let device = IOBluetoothDevice(addressString: address)
        if device == nil { problem = "macOS no longer knows this device. Pair it again." }
        return device
    }

    /// Asks for the permission the first time. Using Bluetooth without it would fail without a word.
    private func isAllowed() async -> Bool {
        if CBManager.authorization == .notDetermined {
            let access = access ?? BluetoothAccess()
            self.access = access
            await access.request()
            self.access = nil
        }
        if CBManager.authorization == .allowedAlways { return true }
        problem = "Allow Home Office in System Settings › Privacy & Security › Bluetooth."
        return false
    }

    /// `90:9C:4A:…` and `90-9c-4a-…:output` are the same device.
    nonisolated static func address(_ text: String) -> String? {
        let digits = text.uppercased().prefix { $0.isHexDigit || $0 == ":" || $0 == "-" }.filter(\.isHexDigit)
        return digits.count == 12 ? String(digits) : nil
    }
}

/// Creating a Bluetooth manager makes macOS ask for the permission.
@MainActor
private final class BluetoothAccess: NSObject, @preconcurrency CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    private var done: CheckedContinuation<Void, Never>?

    func request() async {
        await withCheckedContinuation { done in
            self.done = done
            manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard CBManager.authorization != .notDetermined else { return }
        done?.resume()
        done = nil
    }
}

/// Opens a connection without blocking, which can take many seconds.
@MainActor
private final class BluetoothConnection: NSObject, @preconcurrency IOBluetoothDeviceAsyncCallbacks {
    private var done: CheckedContinuation<Bool, Never>?

    static func open(_ device: IOBluetoothDevice) async -> Bool {
        if device.isConnected() { return true }
        let connection = BluetoothConnection()
        return await withCheckedContinuation { done in
            connection.done = done
            // Keeps the target alive until then, as the device doesn't.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { connection.finish(device.isConnected()) }
            if device.openConnection(connection) != kIOReturnSuccess { connection.finish(false) }
        }
    }

    private func finish(_ isConnected: Bool) {
        done?.resume(returning: isConnected)
        done = nil
    }

    func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) { finish(status == kIOReturnSuccess) }
    func remoteNameRequestComplete(_ device: IOBluetoothDevice!, status: IOReturn) {}
    func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {}
}
