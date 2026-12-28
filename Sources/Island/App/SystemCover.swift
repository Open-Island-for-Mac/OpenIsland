import AppKit

/// Knows when the system takes over the screen (lock, screen saver, sleep, fast user switching,
/// logout), so Open Island can step out of the way at once and come back only after macOS has
/// finished its own animation. Distributed notifications use `.deliverImmediately`: AppKit holds
/// them while the app is inactive otherwise. The undocumented loginwindow broadcasts are backed by
/// a watchdog in case an "off" broadcast is missed.
@MainActor
final class SystemCover: NSObject {
    enum Reason: Hashable { case screenSaver, locked, shield, displaysAsleep, systemSleep, sessionInactive, poweringOff }

    var onCover: (() -> Void)?
    var onUncover: ((_ afterUnlock: Bool) -> Void)?
    private(set) var reasons: Set<Reason> = []
    var isCovered: Bool { !reasons.isEmpty }

    private var sawLock = false
    private var tokens: [NSObjectProtocol] = []
    private var settle: DispatchWorkItem?
    private var watchdog: Timer?

    /// Undocumented loginwindow broadcasts (all present in macOS 27.2 loginwindow strings).
    private static let broadcasts: [String: (Reason, Bool)] = [
        "com.apple.screenIsLocked": (.locked, true),
        "com.apple.screenIsUnlocked": (.locked, false),
        "com.apple.screensaver.didlaunch": (.screenSaver, true),
        "com.apple.screensaver.didstart": (.screenSaver, true),
        "com.apple.screensaver.didstop": (.screenSaver, false),
        "com.apple.shieldWindowRaised": (.shield, true),
        "com.apple.shieldWindowLowered": (.shield, false),
    ]

    func start() {
        // Documented; NSWorkspace notifications arrive only on NSWorkspace's own center.
        let ws = NSWorkspace.shared.notificationCenter
        let documented: [(Notification.Name, Reason, Bool)] = [
            (NSWorkspace.willSleepNotification, .systemSleep, true),
            (NSWorkspace.didWakeNotification, .systemSleep, false),
            (NSWorkspace.screensDidSleepNotification, .displaysAsleep, true),
            (NSWorkspace.screensDidWakeNotification, .displaysAsleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionInactive, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionInactive, false),
            (NSWorkspace.willPowerOffNotification, .poweringOff, true),
        ]
        for (name, reason, on) in documented {
            tokens.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.set(reason, on) }
            })
        }
        let dnc = DistributedNotificationCenter.default()
        for name in Self.broadcasts.keys {
            dnc.addObserver(self, selector: #selector(broadcast(_:)), name: Notification.Name(name),
                            object: nil, suspensionBehavior: .deliverImmediately)
        }
        if Self.screenIsLocked() || !Self.onConsole() { reasons.insert(.locked); sawLock = true; startWatchdog() }
    }

    @objc private func broadcast(_ note: Notification) {
        guard let (reason, on) = Self.broadcasts[note.name.rawValue] else { return }
        set(reason, on)
    }

    private func set(_ reason: Reason, _ on: Bool) {
        let wasCovered = isCovered
        if on {
            reasons.insert(reason)
            if reason == .locked { sawLock = true }
            if reason == .poweringOff {
                // Nothing reports a cancelled logout; come back if Island is still alive in 30 s.
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                    MainActor.assumeIsolated { self?.set(.poweringOff, false) }
                }
            }
            settle?.cancel()
            settle = nil
            if !wasCovered { onCover?(); startWatchdog() }
            return
        }
        reasons.remove(reason)
        // Unlocking means the saver, the shield and display sleep are over too.
        if reason == .locked { reasons.subtract([.shield, .screenSaver, .displaysAsleep]) }
        if wasCovered, !isCovered { scheduleUncover() }
    }

    /// screenIsUnlocked arrives as the system's unlock animation starts; let it finish first.
    private func scheduleUncover(after delay: TimeInterval = 0.6) {
        settle?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isCovered else { return }
                if Self.screenIsLocked() { self.reasons.insert(.locked); self.sawLock = true; return }
                self.watchdog?.invalidate()
                self.watchdog = nil
                let afterUnlock = self.sawLock
                self.sawLock = false
                self.onUncover?(afterUnlock)
            }
        }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Only the undocumented reasons can get stuck (their "off" broadcast missed); the documented
    /// NSWorkspace ones always come in pairs. Re-check every 2 s while covered.
    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.heal() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func heal() {
        let undocumented: Set<Reason> = [.locked, .shield, .screenSaver]
        guard isCovered, reasons.isSubset(of: undocumented) else { return }
        let saverRunning = !NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.ScreenSaver.Engine").isEmpty
        guard !Self.screenIsLocked(), Self.onConsole(), !saverRunning else { return }
        reasons.subtract(undocumented)
        scheduleUncover(after: 0)
    }

    /// Documented function, undocumented key: present (true) only while the screen is locked.
    static func screenIsLocked() -> Bool {
        let d = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (d?["CGSSessionScreenIsLocked"] as? Bool) == true
    }

    /// Documented key (kCGSessionOnConsoleKey): false while this user's session is switched out.
    static func onConsole() -> Bool {
        let d = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (d?[kCGSessionOnConsoleKey as String] as? Bool) ?? true
    }
}
