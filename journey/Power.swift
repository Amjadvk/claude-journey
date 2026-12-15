import Foundation
import IOKit.ps

/// Watches the power source. "Low" means running on battery with 20% or less left, or on battery with
/// Low Power Mode on; plugging in always clears it. Reports changes only (on the main thread).
final class PowerWatch {
    var onChange: ((Bool) -> Void)?
    private(set) var low = false
    private var source: CFRunLoopSource?
    static let threshold = Int(ProcessInfo.processInfo.environment["JOURNEY_BATTERY_LOW"] ?? "") ?? 20

    func start() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<PowerWatch>.fromOpaque(ctx).takeUnretainedValue().check()
        }, ctx)?.takeRetainedValue() {
            source = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        }
        NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange,
                                               object: nil, queue: .main) { [weak self] _ in self?.check() }
        check(force: true)
    }

    /// (on battery, percent left), or nil on a Mac without a battery
    static func state() -> (onBattery: Bool, percent: Int)? {
        if let f = ProcessInfo.processInfo.environment["JOURNEY_FAKE_BATTERY"].flatMap(Int.init) { return (true, f) }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        let onBattery = (IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?) == kIOPSBatteryPowerValue
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return (onBattery, cur * 100 / max)
        }
        return nil
    }

    func check(force: Bool = false) {
        var now = false
        if let s = PowerWatch.state(), s.onBattery {
            now = s.percent <= PowerWatch.threshold || ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        if now != low || force {
            low = now
            DispatchQueue.main.async { [weak self] in self?.onChange?(now) }
        }
    }
}
