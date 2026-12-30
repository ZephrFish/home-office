import AppKit
import IOKit
import Observation

@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOAVServiceCopyEDID")
private func IOAVServiceCopyEDID(_ service: CFTypeRef, _ edid: UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn
@_silgen_name("IOAVServiceReadI2C")
private func IOAVServiceReadI2C(
    _ service: CFTypeRef, _ chip: UInt32, _ offset: UInt32, _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn
@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(
    _ service: CFTypeRef, _ chip: UInt32, _ address: UInt32, _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

/// Talks DDC/CI to external monitors. Calls sleep between bus operations, so all run on one queue.
private final class DDC: @unchecked Sendable {
    struct Monitor: Sendable {
        let id: String
        let name: String
        let brightness: Double?
    }

    private static let brightness: UInt8 = 0x10
    private let queue = DispatchQueue(label: "ddc")
    private var services: [String: (service: CFTypeRef, maximum: Int)] = [:]

    func scan() async -> [Monitor] {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.scanNow()) } }
    }

    func setBrightness(_ value: Double, id: String) async -> Bool {
        await withCheckedContinuation { done in
            queue.async {
                guard let (service, maximum) = self.services[id] else { return done.resume(returning: false) }
                done.resume(returning: self.write(service, Self.brightness, Int((value * Double(maximum)).rounded())))
            }
        }
    }

    private func scanNow() -> [Monitor] {
        services = [:]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var monitors: [Monitor] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, nil, 0)?.takeRetainedValue()
            var data: Unmanaged<CFData>?
            guard location as? String == "External",
                  let service = IOAVServiceCreateWithService(nil, entry)?.takeRetainedValue(),
                  IOAVServiceCopyEDID(service, &data) == KERN_SUCCESS,
                  let edid = (data?.takeRetainedValue() as Data?).map([UInt8].init), edid.count >= 128 else { continue }
            // Manufacturer, product and serial number.
            let id = edid[8..<16].map { String(format: "%02x", $0) }.joined()
            guard !monitors.contains(where: { $0.id == id }) else { continue }
            let reading = read(service, Self.brightness)
            if let reading { services[id] = (service, reading.maximum) }
            monitors.append(Monitor(
                id: id, name: Self.name(edid) ?? "Display",
                brightness: reading.map { Double($0.current) / Double($0.maximum) }))
        }
        return monitors.sorted { $0.name < $1.name }
    }

    private static func name(_ edid: [UInt8]) -> String? {
        for offset in [54, 72, 90, 108] where edid[offset] == 0 && edid[offset + 1] == 0 && edid[offset + 3] == 0xFC {
            return String(decoding: edid[(offset + 5)..<(offset + 18)], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private func read(_ service: CFTypeRef, _ code: UInt8) -> (current: Int, maximum: Int)? {
        for _ in 0..<4 {
            var request: [UInt8] = [0x82, 0x01, code]
            guard send(service, &request) else { continue }
            var reply = [UInt8](repeating: 0, count: 11)
            let status = IOAVServiceReadI2C(service, 0x37, 0, &reply, UInt32(reply.count))
            usleep(20_000)
            guard status == KERN_SUCCESS, reply[2] == 0x02, reply[3] == 0, reply[4] == code,
                  reply[0..<10].reduce(0x50, ^) == reply[10] else { continue }
            let maximum = Int(reply[6]) << 8 | Int(reply[7])
            guard maximum > 0 else { return nil }
            return (Int(reply[8]) << 8 | Int(reply[9]), maximum)
        }
        return nil
    }

    private func write(_ service: CFTypeRef, _ code: UInt8, _ value: Int) -> Bool {
        var request: [UInt8] = [0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)]
        return send(service, &request)
    }

    private func send(_ service: CFTypeRef, _ packet: inout [UInt8]) -> Bool {
        packet.append(packet.reduce(0x6E ^ 0x51, ^))
        let status = IOAVServiceWriteI2C(service, 0x37, 0x51, &packet, UInt32(packet.count))
        usleep(50_000)
        return status == KERN_SUCCESS
    }
}

/// Darkens displays by covering them with a translucent black window that ignores the mouse.
@MainActor
private final class Dimmer {
    private var covers: [CGDirectDisplayID: NSWindow] = [:]

    /// Finds the display whose EDID starts with this manufacturer, product and serial number.
    static func display(edidID: String) -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first {
            let vendor = UInt16(truncatingIfNeeded: CGDisplayVendorNumber($0)).bigEndian
            let product = UInt16(truncatingIfNeeded: CGDisplayModelNumber($0)).littleEndian
            let serial = CGDisplaySerialNumber($0).littleEndian
            let bytes = [vendor, product].flatMap { withUnsafeBytes(of: $0, Array.init) }
                + withUnsafeBytes(of: serial, Array.init)
            return bytes.map { String(format: "%02x", $0) }.joined() == edidID
        }
    }

    func dim(_ display: CGDirectDisplayID, to level: Double) {
        guard level < 1, let screen = NSScreen.screens.first(where: { $0.displayID == display }) else {
            covers.removeValue(forKey: display)?.orderOut(nil)
            return
        }
        let cover = covers[display] ?? Self.makeCover()
        covers[display] = cover
        cover.setFrame(screen.frame, display: true)
        // Never fully black, so the way back stays visible.
        cover.alphaValue = 0.85 * (1 - level)
        cover.orderFrontRegardless()
    }

    func removeAll(except displays: Set<CGDirectDisplayID>) {
        for display in covers.keys where !displays.contains(display) {
            covers.removeValue(forKey: display)?.orderOut(nil)
        }
    }

    private static func makeCover() -> NSWindow {
        let cover = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false
        cover.backgroundColor = .black
        cover.hasShadow = false
        cover.ignoresMouseEvents = true
        cover.level = .screenSaver
        cover.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        cover.sharingType = .none  // keep screenshots and screen sharing bright
        return cover
    }
}

@MainActor @Observable
final class DisplayModel {
    struct Screen: Identifiable {
        let id: String
        let name: String
        let display: CGDirectDisplayID?
        /// The monitor doesn't answer, so its picture is dimmed instead.
        let isDimmed: Bool
        var brightness: Double
    }

    private(set) var screens: [Screen] = []
    private(set) var isScanning = false

    @ObservationIgnored private let ddc = DDC()
    @ObservationIgnored private let dimmer = Dimmer()
    @ObservationIgnored private var pending: [String: Double] = [:]
    @ObservationIgnored private var isWriting = false

    func rescan() async {
        guard !isScanning else { return }
        isScanning = true
        let monitors = await ddc.scan()
        screens = monitors.compactMap { monitor in
            let display = Dimmer.display(edidID: monitor.id)
            if let brightness = monitor.brightness {
                return Screen(
                    id: monitor.id, name: monitor.name, display: display, isDimmed: false, brightness: brightness)
            }
            guard let display else { return nil }
            let level = UserDefaults.standard.object(forKey: "dim." + monitor.id) as? Double ?? 1
            dimmer.dim(display, to: level)
            return Screen(id: monitor.id, name: monitor.name, display: display, isDimmed: true, brightness: level)
        }
        dimmer.removeAll(except: Set(screens.filter(\.isDimmed).compactMap(\.display)))
        isScanning = false
    }

    /// Dragging produces values faster than monitors accept them, so only the latest is sent.
    func setBrightness(_ value: Double, for id: String) {
        guard let index = screens.firstIndex(where: { $0.id == id }) else { return }
        screens[index].brightness = value
        if screens[index].isDimmed, let display = screens[index].display {
            UserDefaults.standard.set(value, forKey: "dim." + id)
            dimmer.dim(display, to: value)
            return
        }
        pending[id] = value
        guard !isWriting else { return }
        isWriting = true
        Task {
            var failed = false
            while let (id, value) = pending.popFirst() {
                if await !ddc.setBrightness(value, id: id) { failed = true }
            }
            isWriting = false
            if failed { await rescan() }
        }
    }
}
