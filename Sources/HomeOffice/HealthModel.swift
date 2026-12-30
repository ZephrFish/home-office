import AppKit
import Observation

/// Processor, memory, disk and network readings, and an alert when the disk is nearly full.
@MainActor @Observable
final class HealthModel {
    /// Running totals since the Mac started.
    struct Counters {
        let date: Date
        let busyTicks: UInt32
        let allTicks: UInt32
        let received: UInt32
        let sent: UInt32
    }

    struct Rates: Equatable {
        /// 0...1
        let processor: Double
        /// Bytes per second.
        let received: Double
        let sent: Double
    }

    struct Load: Equatable {
        let name: String
        /// Percent of one core.
        let processor: Double
        /// Bytes.
        let memory: Double
    }

    private(set) var rates: Rates?
    /// 0...1
    private(set) var memory: Double?
    /// macOS says memory is running out. A high share alone is normal.
    private(set) var isMemoryShort = false
    /// The app to blame, with what it uses, while the Mac is busy.
    private(set) var busiest: String?
    /// Bytes, counting space macOS frees up when needed, as Finder does.
    private(set) var freeDisk: Int64?

    var showsBusiest = UserDefaults.standard.object(forKey: "showsBusiest") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsBusiest, forKey: "showsBusiest")
            busiest = nil
        }
    }

    var alertsOnLowDisk = UserDefaults.standard.bool(forKey: "diskAlert") {
        didSet { UserDefaults.standard.set(alertsOnLowDisk, forKey: "diskAlert") }
    }

    /// Gigabytes.
    var diskLimit = UserDefaults.standard.object(forKey: "diskAlertLimit") as? Int ?? 20 {
        didSet { UserDefaults.standard.set(diskLimit, forKey: "diskAlertLimit") }
    }

    @ObservationIgnored private let notifier: Notifier
    @ObservationIgnored private var last: Counters?
    @ObservationIgnored private var diskDate = Date.distantPast
    @ObservationIgnored private var busiestDate = Date.distantPast

    init(notifier: Notifier) {
        self.notifier = notifier
    }

    /// Called every few seconds by each visible copy of the widget.
    func sample() async {
        let now = Date()
        if let last, now.timeIntervalSince(last.date) < 2 { return }
        let counters = Self.counters(at: now)
        if let last { rates = Self.rates(from: last, to: counters) }
        last = counters
        memory = Self.usedMemory()
        isMemoryShort = Self.isMemoryShort()
        if now.timeIntervalSince(diskDate) > 60 { await readDisk() }
        await findBusiest(at: now)
    }

    private func findBusiest(at now: Date) async {
        let isBusy = (rates?.processor ?? 0) > 0.7
        guard showsBusiest, isBusy || isMemoryShort else {
            busiest = nil
            return
        }
        guard now.timeIntervalSince(busiestDate) > 10 else { return }
        busiestDate = now
        let list = String(decoding: await Command.output("/bin/ps", "-Aceo", "pid=,pcpu=,rss=,comm="), as: UTF8.self)
        let loads = Self.loads(in: list, owner: responsiblePID) { NSRunningApplication(processIdentifier: $0)?.localizedName }
        if isMemoryShort, let load = loads.max(by: { $0.memory < $1.memory }) {
            busiest = "\(load.name) uses \(Int64(load.memory).formatted(.byteCount(style: .memory)))"
        } else if let load = loads.max(by: { $0.processor < $1.processor }) {
            let share = load.processor / 100 / Double(ProcessInfo.processInfo.activeProcessorCount)
            busiest = "\(load.name) uses \(share.formatted(.percent.precision(.fractionLength(0)))) of the CPU"
        }
    }

    /// Adds up processes by the app they belong to: browsers alone run dozens.
    nonisolated static func loads(
        in list: String, owner: (pid_t) -> pid_t, appName: (pid_t) -> String?
    ) -> [Load] {
        var totals: [pid_t: (processor: Double, memory: Double)] = [:]
        var names: [pid_t: String] = [:]
        for line in list.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4, let pid = pid_t(fields[0]), let processor = Double(fields[1]),
                  let kilobytes = Double(fields[2]) else { continue }
            names[pid] = fields[3].trimmingCharacters(in: .whitespaces)
            let owner = owner(pid)
            let total = totals[owner > 0 ? owner : pid] ?? (0, 0)
            totals[owner > 0 ? owner : pid] = (total.processor + processor, total.memory + kilobytes * 1024)
        }
        return totals.map { pid, total in
            Load(name: appName(pid) ?? names[pid] ?? "Another app", processor: total.processor, memory: total.memory)
        }
    }

    func checkDisk() async {
        guard alertsOnLowDisk, notifier.status == .authorized else { return }
        await readDisk()
        guard let freeDisk else { return }
        let key = "diskIsLow"
        let wasLow = UserDefaults.standard.bool(forKey: key)
        let isLow = Self.isLow(freeDisk, limit: diskLimit, wasLow: wasLow)
        guard isLow != wasLow else { return }
        if isLow {
            let free = freeDisk.formatted(.byteCount(style: .file))
            guard await notifier.send(
                id: "disk", title: "Your disk is nearly full", message: "\(free) left.") else { return }
        }
        UserDefaults.standard.set(isLow, forKey: key)
    }

    /// Stays low until clearly above the limit, so hovering around it alerts once.
    nonisolated static func isLow(_ free: Int64, limit: Int, wasLow: Bool) -> Bool {
        Double(free) < Double(limit) * 1e9 * (wasLow ? 1.1 : 1)
    }

    nonisolated static func rates(from old: Counters, to new: Counters) -> Rates {
        // The counters are 32 bits wide and wrap around.
        let all = new.allTicks &- old.allTicks
        let seconds = new.date.timeIntervalSince(old.date)
        return Rates(
            processor: all == 0 ? 0 : Double(new.busyTicks &- old.busyTicks) / Double(all),
            received: Double(new.received &- old.received) / seconds,
            sent: Double(new.sent &- old.sent) / seconds)
    }

    private func readDisk() async {
        diskDate = Date()
        freeDisk = await Task.detached(priority: .utility) {
            try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage
        }.value
    }

    private static func counters(at date: Date) -> Counters {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        // User, system, idle, nice.
        let ticks = load.cpu_ticks
        let busy = ticks.0 &+ ticks.1 &+ ticks.3
        let (received, sent) = traffic()
        return Counters(date: date, busyTicks: busy, allTicks: busy &+ ticks.2, received: received, sent: sent)
    }

    /// Counts only Ethernet and Wi-Fi: a VPN's traffic passes through them too.
    private static func traffic() -> (received: UInt32, sent: UInt32) {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return (0, 0) }
        defer { freeifaddrs(list) }
        var received: UInt32 = 0
        var sent: UInt32 = 0
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let interface = entry?.pointee, interface.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: interface.ifa_name).hasPrefix("en"),
                  let data = interface.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            received &+= data.ifi_ibytes
            sent &+= data.ifi_obytes
        }
        return (received, sent)
    }

    /// The share of memory Activity Monitor calls used: apps, wired and compressed.
    private static func usedMemory() -> Double? {
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &statistics) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let pages = Int(statistics.internal_page_count) - Int(statistics.purgeable_count)
            + Int(statistics.wire_count) + Int(statistics.compressor_page_count)
        return Double(pages) * Double(getpagesize()) / Double(ProcessInfo.processInfo.physicalMemory)
    }

    private static func isMemoryShort() -> Bool {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        // 1 is normal, 2 a warning, 4 critical.
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 && level > 1
    }

    /// Each call to `mach_host_self` adds a reference, so it's made once.
    private static let host = mach_host_self()
}
