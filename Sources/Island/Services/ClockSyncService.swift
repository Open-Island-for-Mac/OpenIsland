import AppKit
import Foundation
import Observation

/// Mirrors timers started with Siri or the Clock app ("Hey Siri, set a timer for 5 minutes").
///
/// macOS keeps them in the Clock daemon's preferences (domain com.apple.mobiletimerd). Observed
/// on macOS 27.2: MTTimers → MTTimers → [{"$MTTimer": …}] where a running timer has
/// MTTimerState 3 and MTTimerFireTime {"$MTTimerDate": {"MTTimerTimeDate": <fire date>}}, a
/// stopped one MTTimerState 1 and {"$MTTimerTimeInterval": {"MTTimerTimeInterval": seconds}}.
/// Island only reads this; it can't pause Apple's timers, so it offers to open Clock instead.
@MainActor
@Observable
final class ClockSyncService {
    struct ClockTimer: Identifiable, Equatable {
        enum State: Equatable {
            case running(fireDate: Date)
            case paused(remaining: TimeInterval)
        }

        let id: String
        var title: String
        var duration: TimeInterval
        var state: State
        var fromSiri: Bool

        func remaining(at date: Date) -> TimeInterval {
            switch state {
            case .running(let fireDate): max(0, fireDate.timeIntervalSince(date))
            case .paused(let remaining): remaining
            }
        }

        func fractionRemaining(at date: Date) -> Double {
            duration > 0 ? min(1, remaining(at: date) / duration) : 0
        }

        var isPaused: Bool {
            if case .paused = state { return true }
            return false
        }

        /// The open island's label beside the countdown: "Paused" while it is, so a stopped
        /// countdown doesn't look stuck; otherwise the timer's name.
        var islandTitle: String { isPaused ? "Paused" : title }
    }

    private(set) var timers: [ClockTimer] = []

    /// The timer to show: the one finishing soonest, running before paused.
    var primary: ClockTimer? {
        let now = Date()
        return timers.min { a, b in
            if a.isPaused != b.isPaused { return !a.isPaused }
            return a.remaining(at: now) < b.remaining(at: now)
        }
    }

    @ObservationIgnored var onFinished: ((ClockTimer) -> Void)?

    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var lastFileDate: Date?
    @ObservationIgnored private var finishTask: Task<Void, Never>?

    private static let domain = "com.apple.mobiletimerd" as CFString
    nonisolated private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.apple.mobiletimerd.plist")
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on {
            startWatching()
            refresh()
        } else {
            watcher?.cancel()
            watcher = nil
            finishTask?.cancel()
            timers = []
        }
    }

    func openClock() {
        let url = URL(fileURLWithPath: "/System/Applications/Clock.app")
        NSWorkspaceOpener.open(url)
    }

    // MARK: Reading

    func refresh() {
        guard enabled else { return }
        CFPreferencesAppSynchronize(Self.domain)
        let value = CFPreferencesCopyAppValue("MTTimers" as CFString, Self.domain)
        let next = Self.parse(value, now: Date())
        if next != timers { timers = next }
        scheduleFinish()
    }

    /// Pure parser for the MTTimers value, kept separate so it can be checked against samples.
    nonisolated static func parse(_ value: Any?, now: Date) -> [ClockTimer] {
        guard let outer = value as? [String: Any], let list = outer["MTTimers"] as? [[String: Any]] else { return [] }
        return list.compactMap { entry -> ClockTimer? in
            guard let timer = entry["$MTTimer"] as? [String: Any],
                  let id = timer["MTTimerID"] as? String else { return nil }
            let state = (timer["MTTimerState"] as? NSNumber)?.intValue ?? 0
            let fire = timer["MTTimerFireTime"] as? [String: Any]
            let fireDate = (fire?["$MTTimerDate"] as? [String: Any])?["MTTimerTimeDate"] as? Date
            let interval = ((fire?["$MTTimerTimeInterval"] as? [String: Any])?["MTTimerTimeInterval"] as? NSNumber)?.doubleValue
            let duration = (timer["MTTimerDuration"] as? NSNumber)?.doubleValue ?? interval ?? 0
            let title = (timer["MTTimerTitle"] as? String).flatMap { $0.isEmpty || $0 == "CURRENT_TIMER" ? nil : $0 }
            let fromSiri = timer["MTTimerSiriContext"] != nil

            let parsed: ClockTimer.State
            switch state {
            case 3:
                guard let fireDate, fireDate > now.addingTimeInterval(-1) else { return nil }
                parsed = .running(fireDate: fireDate)
            case 2:
                guard let interval, interval > 0 else { return nil }
                parsed = .paused(remaining: interval)
            default:
                return nil
            }
            return ClockTimer(id: id, title: title ?? (fromSiri ? "Siri Timer" : "Timer"),
                              duration: max(duration, 1), state: parsed, fromSiri: fromSiri)
        }
    }

    // MARK: Watching

    /// cfprefsd replaces the plist when the Clock daemon saves, so watch the folder and
    /// re-read only when this file's modification date moves. No polling.
    private func startWatching() {
        let folder = Self.plistURL.deletingLastPathComponent().path
        let fd = open(folder, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.folderChanged() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
        lastFileDate = Self.fileDate()
    }

    private func folderChanged() {
        let date = Self.fileDate()
        guard date != lastFileDate else { return }
        lastFileDate = date
        refresh()
    }

    nonisolated private static func fileDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: plistURL.path))?[.modificationDate] as? Date
    }

    /// Tell the island when the soonest running timer reaches zero.
    private func scheduleFinish() {
        finishTask?.cancel()
        let running = timers.compactMap { timer -> (ClockTimer, Date)? in
            if case .running(let fireDate) = timer.state { return (timer, fireDate) }
            return nil
        }
        guard let (timer, fireDate) = running.min(by: { $0.1 < $1.1 }) else { return }
        finishTask = Task { [weak self] in
            let delay = fireDate.timeIntervalSinceNow
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let self, !Task.isCancelled else { return }
            self.timers.removeAll { $0.id == timer.id }
            self.onFinished?(timer)
            self.scheduleFinish()
        }
    }
}

/// Opens apps for the clock mirror.
@MainActor
enum NSWorkspaceOpener {
    static func open(_ url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

#if DEBUG
extension ClockSyncService {
    func debugSet(_ value: [ClockTimer]) {
        timers = value
    }
}
#endif
