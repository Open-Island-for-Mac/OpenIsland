import Foundation
import Observation

@MainActor
@Observable
final class TimerService {
    enum Phase: Equatable {
        case idle
        case running(end: Date)
        case paused(remaining: TimeInterval)
        case finished
    }

    private(set) var phase: Phase = .idle
    private(set) var total: TimeInterval = 0
    /// Counts timers started, so a restarted or replaced timer is a new run (a hidden one comes back).
    private(set) var runID = 0
    @ObservationIgnored var onFinish: (() -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lastLength: TimeInterval = 0
    @ObservationIgnored private var napGuard: NSObjectProtocol?

    var isActive: Bool {
        switch phase {
        case .running, .paused: true
        case .idle, .finished: false
        }
    }

    var isPaused: Bool {
        if case .paused = phase { return true }
        return false
    }

    func start(minutes: Int) {
        start(seconds: TimeInterval(minutes * 60))
    }

    func start(seconds: TimeInterval) {
        guard seconds > 0 else { return }
        total = seconds
        lastLength = seconds
        runID += 1
        phase = .running(end: Date().addingTimeInterval(seconds))
        schedule()
    }

    func pause() {
        guard case .running(let end) = phase else { return }
        task?.cancel()
        endNapGuard()
        phase = .paused(remaining: max(0, end.timeIntervalSinceNow))
    }

    func resume() {
        guard case .paused(let remaining) = phase else { return }
        phase = .running(end: Date().addingTimeInterval(remaining))
        schedule()
    }

    func add(_ seconds: TimeInterval) {
        switch phase {
        case .running(let end):
            phase = .running(end: end.addingTimeInterval(seconds))
            total += seconds
            schedule()
        case .paused(let remaining):
            phase = .paused(remaining: remaining + seconds)
            total += seconds
        case .idle, .finished:
            break
        }
    }

    func cancel() {
        task?.cancel()
        endNapGuard()
        phase = .idle
    }

    func acknowledge() {
        if phase == .finished { phase = .idle }
    }

    func restart() {
        start(seconds: lastLength > 0 ? lastLength : 60)
    }

    func remaining(at date: Date) -> TimeInterval {
        switch phase {
        case .running(let end): max(0, end.timeIntervalSince(date))
        case .paused(let remaining): remaining
        case .idle, .finished: 0
        }
    }

    func fractionRemaining(at date: Date) -> Double {
        total > 0 ? min(1, remaining(at: date) / total) : 0
    }

    static func format(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.up))
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private func schedule() {
        task?.cancel()
        guard case .running(let end) = phase else {
            endNapGuard()
            return
        }
        if napGuard == nil {
            napGuard = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: "A timer is running")
        }
        task = Task { [weak self] in
            let delay = end.timeIntervalSinceNow
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let self, !Task.isCancelled, case .running(let current) = self.phase, current == end else { return }
            self.phase = .finished
            self.endNapGuard()
            self.onFinish?()
        }
    }

    private func endNapGuard() {
        if let napGuard { ProcessInfo.processInfo.endActivity(napGuard) }
        napGuard = nil
    }

    #if DEBUG
    /// A `total`-long timer with `remaining` left, running or paused, for snapshots. Nothing is
    /// scheduled, so it never finishes.
    func debugSet(total: TimeInterval, remaining: TimeInterval, paused: Bool = false) {
        task?.cancel()
        self.total = total
        lastLength = total
        runID += 1
        phase = paused ? .paused(remaining: remaining) : .running(end: Date().addingTimeInterval(remaining))
    }
    #endif
}
