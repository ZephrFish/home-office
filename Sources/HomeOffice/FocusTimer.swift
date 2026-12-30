import Foundation
import Observation

/// A stretch of work followed by a break.
@MainActor @Observable
final class FocusTimer {
    enum Phase {
        case work, rest
    }

    struct Session: Equatable {
        let phase: Phase
        /// Length of the work, in minutes.
        let minutes: Int
        let start: Date
        let end: Date
    }

    enum Event: Equatable {
        case began
        /// The work is over, by itself or stopped.
        case ended
        case restBegan(minutes: Int)
        case restEnded
    }

    private(set) var session: Session?

    /// Name of the mode to switch to while working.
    var mode = UserDefaults.standard.string(forKey: "focusMode") {
        didSet { UserDefaults.standard.set(mode, forKey: "focusMode") }
    }

    @ObservationIgnored var onEvent: (Event) -> Void = { _ in }
    @ObservationIgnored private var run: Task<Void, Never>?
    /// Seconds in a minute, shorter in tests.
    @ObservationIgnored private let minute: TimeInterval

    init(minute: TimeInterval = 60) {
        self.minute = minute
    }

    static func rest(after minutes: Int) -> Int { minutes / 5 }

    func start(minutes: Int) {
        stop()
        let work = begin(.work, minutes, of: minutes)
        onEvent(.began)
        run = Task {
            try? await Task.sleep(for: .seconds(work))
            guard !Task.isCancelled else { return }
            let rest = Self.rest(after: minutes)
            let pause = begin(.rest, rest, of: minutes)
            onEvent(.ended)
            onEvent(.restBegan(minutes: rest))
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            session = nil
            onEvent(.restEnded)
        }
    }

    func stop() {
        run?.cancel()
        run = nil
        let wasWorking = session?.phase == .work
        session = nil
        if wasWorking { onEvent(.ended) }
    }

    /// Returns how many seconds the phase lasts.
    private func begin(_ phase: Phase, _ length: Int, of minutes: Int) -> TimeInterval {
        let start = Date()
        let seconds = Double(length) * minute
        session = Session(phase: phase, minutes: minutes, start: start, end: start.addingTimeInterval(seconds))
        return seconds
    }
}
