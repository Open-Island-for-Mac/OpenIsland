import AppKit

/// Screen unlock and Low Power Mode changes.
@MainActor
final class SystemEvents {
    var onUnlock: (() -> Void)?
    var onLowPowerChange: ((Bool) -> Void)?

    private var tokens: [NSObjectProtocol] = []
    private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    func start() {
        tokens.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onUnlock?() }
            })
        tokens.append(NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.powerStateChanged() }
            })
    }

    private func powerStateChanged() {
        let now = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard now != lowPower else { return }
        lowPower = now
        onLowPowerChange?(now)
    }
}
