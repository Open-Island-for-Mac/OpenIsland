import Foundation
import IOKit.ps
import Observation

/// Internal battery state from IOKit power-source notifications.
@MainActor
@Observable
final class BatteryService {
    struct Snapshot: Equatable {
        var percent: Int
        var isCharging: Bool
        var onAC: Bool
        var isCharged: Bool
    }

    private(set) var snapshot: Snapshot?
    /// Low Power Mode, which turns the battery yellow. SystemEvents watches for it; the model
    /// passes each change on here so the open island's battery follows it.
    var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    @ObservationIgnored var onChange: ((Snapshot?, Snapshot) -> Void)?
    @ObservationIgnored private var source: CFRunLoopSource?

    func start() {
        snapshot = Self.read()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let service = Unmanaged<BatteryService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.refresh() }
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.source = source
    }

    private func refresh() {
        guard let next = Self.read(), next != snapshot else { return }
        let previous = snapshot
        snapshot = next
        onChange?(previous, next)
    }

    nonisolated private static func read() -> Snapshot? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maximum = description[kIOPSMaxCapacityKey] as? Int ?? 100
            let percent = maximum > 0 ? Int((Double(current) / Double(maximum) * 100).rounded()) : current
            return Snapshot(
                percent: min(max(percent, 0), 100),
                isCharging: description[kIOPSIsChargingKey] as? Bool ?? false,
                onAC: description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                isCharged: description[kIOPSIsChargedKey] as? Bool ?? false)
        }
        return nil
    }
}

#if DEBUG
extension BatteryService {
    func debugSet(_ value: Snapshot?, lowPower: Bool = false) {
        snapshot = value
        lowPowerMode = lowPower
    }
}
#endif
