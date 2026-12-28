import Foundation
import Observation

@MainActor
@Observable
final class StopwatchService {
    private(set) var startedAt: Date?
    private(set) var accumulated: TimeInterval = 0
    private(set) var laps: [TimeInterval] = []
    /// Counts resets, so a stopwatch started again afterwards is a new run (a hidden one comes back).
    private(set) var runID = 0

    var isRunning: Bool { startedAt != nil }
    var isActive: Bool { isRunning || accumulated > 0 }

    func elapsed(at date: Date) -> TimeInterval {
        accumulated + (startedAt.map { date.timeIntervalSince($0) } ?? 0)
    }

    func start() {
        guard startedAt == nil else { return }
        startedAt = Date()
    }

    func pause() {
        guard let startedAt else { return }
        accumulated += Date().timeIntervalSince(startedAt)
        self.startedAt = nil
    }

    func toggle() {
        isRunning ? pause() : start()
    }

    func lap() {
        guard isRunning else { return }
        laps.insert(elapsed(at: Date()), at: 0)
        if laps.count > 20 { laps.removeLast() }
    }

    func reset() {
        startedAt = nil
        accumulated = 0
        laps = []
        runID += 1
    }

    #if DEBUG
    func accumulatedForDebug(_ value: TimeInterval) { accumulated = value }
    func lapForDebug(_ value: TimeInterval) { laps.append(value) }
    #endif

    static func format(_ interval: TimeInterval, hundredths: Bool = false) -> String {
        let total = max(0, interval)
        let minutes = Int(total) / 60
        let seconds = Int(total) % 60
        if hundredths {
            let centis = Int((total - total.rounded(.down)) * 100)
            return String(format: "%02d:%02d.%02d", minutes, seconds, centis)
        }
        let hours = minutes / 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes % 60, seconds)
                         : String(format: "%d:%02d", minutes, seconds)
    }
}
