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

/// What a monitor says about one of its controls.
enum DDCReading: Equatable, Sendable {
    case value(current: Int, maximum: Int)
    /// It doesn't have this control.
    case unsupported
    /// It answers, but with nothing in it.
    case empty
    case silent
}

struct MonitorDetails: Identifiable, Sendable {
    let id: String
    let name: String
    /// Three letters.
    let maker: String
    let product: String
    let year: Int
    let brightness: DDCReading
    let volume: DDCReading
    let input: DDCReading
    let inputs: [MonitorInput]
}

/// Talks DDC/CI to external monitors. Calls sleep between bus operations, so all run on one queue.
private final class DDC: @unchecked Sendable {
    struct Monitor: Sendable {
        let id: String
        let name: String
        let brightness: Double?
    }

    private struct Connection {
        let service: CFTypeRef
        let edid: [UInt8]
        let name: String
        /// Nil if it doesn't answer about its brightness.
        let maximum: Int?
    }

    private static let brightness: UInt8 = 0x10
    private static let input: UInt8 = 0x60
    private static let volume: UInt8 = 0x62
    private let queue = DispatchQueue(label: "ddc")
    private var connections: [String: Connection] = [:]

    func scan() async -> [Monitor] {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.scanNow()) } }
    }

    func setBrightness(_ value: Double, id: String) async -> Bool {
        await withCheckedContinuation { done in
            queue.async {
                guard let connection = self.connections[id], let maximum = connection.maximum else {
                    return done.resume(returning: false)
                }
                done.resume(returning: self.write(
                    connection.service, Self.brightness, Int((value * Double(maximum)).rounded())))
            }
        }
    }

    func setInput(_ input: MonitorInput, id: String) async -> Bool {
        await withCheckedContinuation { done in
            queue.async {
                guard let connection = self.connections[id] else { return done.resume(returning: false) }
                done.resume(returning: self.write(connection.service, Self.input, Int(input.code)))
            }
        }
    }

    /// Asks the monitors of the last scan about more than their brightness, which takes a few seconds.
    func inspect() async -> [MonitorDetails] {
        await withCheckedContinuation { done in
            queue.async {
                done.resume(returning: self.connections.map(self.details).sorted { $0.name < $1.name })
            }
        }
    }

    private func details(_ id: String, _ connection: Connection) -> MonitorDetails {
        let (service, edid) = (connection.service, connection.edid)
        // Three letters of five bits each.
        let maker = Int(edid[8]) << 8 | Int(edid[9])
        let letters = [10, 5, 0].compactMap { UnicodeScalar(UInt32(maker >> $0 & 0x1F) + 0x40) }.map(Character.init)
        return MonitorDetails(
            id: id, name: connection.name, maker: String(letters),
            product: String(format: "%02X%02X", edid[11], edid[10]), year: 1990 + Int(edid[17]),
            brightness: reading(service, Self.brightness), volume: reading(service, Self.volume),
            input: reading(service, Self.input), inputs: MonitorInput.list(in: capabilities(service)))
    }

    private func scanNow() -> [Monitor] {
        connections = [:]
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
            let name = Self.name(edid) ?? "Display"
            var level: (current: Int, maximum: Int)?
            if case .value(let current, let maximum) = reading(service, Self.brightness), maximum > 0 {
                level = (current, maximum)
            }
            connections[id] = Connection(service: service, edid: edid, name: name, maximum: level?.maximum)
            monitors.append(Monitor(
                id: id, name: name, brightness: level.map { Double($0.current) / Double($0.maximum) }))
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

    private func reading(_ service: CFTypeRef, _ code: UInt8) -> DDCReading {
        var problem = DDCReading.silent
        for _ in 0..<4 {
            var request: [UInt8] = [0x82, 0x01, code]
            guard send(service, &request) else { continue }
            var reply = [UInt8](repeating: 0, count: 11)
            let status = IOAVServiceReadI2C(service, 0x37, 0, &reply, UInt32(reply.count))
            usleep(20_000)
            guard status == KERN_SUCCESS else { continue }
            if reply[0] == 0x6E, reply[1] == 0x80 { problem = .empty }
            guard reply[2] == 0x02, reply[4] == code, reply[0..<10].reduce(0x50, ^) == reply[10] else { continue }
            guard reply[3] == 0 else { return .unsupported }
            return .value(current: Int(reply[8]) << 8 | Int(reply[9]), maximum: Int(reply[6]) << 8 | Int(reply[7]))
        }
        return problem
    }

    /// The text in which a monitor lists its controls. It comes in pieces of up to 32 characters.
    private func capabilities(_ service: CFTypeRef) -> String {
        var text: [UInt8] = []
        while text.count < 4096, let piece = capabilities(service, from: text.count), !piece.isEmpty { text += piece }
        return String(decoding: text.prefix { $0 != 0 }, as: UTF8.self)
    }

    private func capabilities(_ service: CFTypeRef, from offset: Int) -> [UInt8]? {
        for _ in 0..<4 {
            var request: [UInt8] = [0x83, 0xF3, UInt8(offset >> 8), UInt8(offset & 0xFF)]
            guard send(service, &request) else { continue }
            var reply = [UInt8](repeating: 0, count: 38)
            let status = IOAVServiceReadI2C(service, 0x37, 0, &reply, UInt32(reply.count))
            usleep(20_000)
            let end = 2 + Int(reply[1] & 0x7F)
            guard status == KERN_SUCCESS, reply[2] == 0xE3, (5...37).contains(end),
                  Int(reply[3]) << 8 | Int(reply[4]) == offset, reply[0..<end].reduce(0x50, ^) == reply[end]
            else { continue }
            return Array(reply[5..<end])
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
    /// Filled by `inspect`.
    private(set) var details: [MonitorDetails] = []
    private(set) var isInspecting = false
    /// The inputs to offer in the widget, by monitor.
    private(set) var inputs = (UserDefaults.standard.dictionary(forKey: "monitorInputs") as? [String: [Int]] ?? [:])
        .mapValues { $0.compactMap(UInt8.init(exactly:)).map(MonitorInput.init) } {
        didSet { UserDefaults.standard.set(inputs.mapValues { $0.map { Int($0.code) } }, forKey: "monitorInputs") }
    }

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

    func inspect() async {
        guard !isInspecting else { return }
        isInspecting = true
        details = await ddc.inspect()
        isInspecting = false
    }

    func setOffersInputs(_ offers: Bool, for monitor: MonitorDetails) {
        inputs[monitor.id] = offers ? monitor.inputs : nil
    }

    func setInput(_ input: MonitorInput, for id: String) async -> Bool { await ddc.setInput(input, id: id) }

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
