import Foundation
import IOKit.ps

/// Battery, Low Power Mode and thermal state, read once at the start of each session.
nonisolated enum PowerState {
    static var isOnBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPSBatteryPowerValue
    }

    static var isLowPowerMode: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    static var isHot: Bool {
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical
    }

    /// How often to refresh live text: 700 ms on power, 1.2 s on battery, doubled when the Mac is hot.
    static func liveInterval() -> Duration {
        let base: Duration = isOnBattery ? .milliseconds(1200) : .milliseconds(700)
        return isHot ? base * 2 : base
    }
}
