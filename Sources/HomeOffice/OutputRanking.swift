import Foundation

/// Outputs in order of preference, best first. Includes ones that aren't connected.
struct OutputRanking: Codable, Equatable {
    struct Device: Codable, Equatable, Identifiable {
        let uid: String
        let name: String

        var id: String { uid }
    }

    private(set) var devices: [Device] = []

    /// New devices go first: whoever connects one for the first time wants to hear it.
    mutating func add(_ connected: [Device]) {
        devices.insert(contentsOf: connected.filter { new in !devices.contains { $0.uid == new.uid } }, at: 0)
    }

    mutating func remove(_ uid: String) {
        devices.removeAll { $0.uid == uid }
    }

    func canMove(_ uid: String, by offset: Int) -> Bool {
        devices.firstIndex { $0.uid == uid }.map { devices.indices.contains($0 + offset) } ?? false
    }

    mutating func move(_ uid: String, by offset: Int) {
        guard canMove(uid, by: offset), let index = devices.firstIndex(where: { $0.uid == uid }) else { return }
        devices.swapAt(index, index + offset)
    }

    /// The output to use after devices came or went, or nil to leave it as it is.
    /// `current` is the one in use before that.
    func target(before: Set<String>, now: Set<String>, current: String?) -> String? {
        let best = devices.first { now.contains($0.uid) }?.uid
        let added = now.subtracting(before)
        if let best, added.contains(best) { return best }
        guard let current else { return best }
        if !now.contains(current) { return before.contains(current) ? best : nil }
        // Something less preferred connected, which macOS would switch to.
        return added.isEmpty ? nil : current
    }
}
