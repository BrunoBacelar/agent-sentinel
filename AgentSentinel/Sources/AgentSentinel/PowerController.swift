import Foundation
import IOKit.pwr_mgt
import IOKit.ps

final class PowerController {
    private var assertionID: IOPMAssertionID = 0
    private(set) var isHolding = false
    private(set) var lastError: IOReturn?

    func setHolding(_ enabled: Bool) {
        guard enabled != isHolding else { return }
        if enabled {
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Agent Sentinel: active local work" as CFString, &assertionID)
            lastError = result == kIOReturnSuccess ? nil : result
            isHolding = result == kIOReturnSuccess
        } else {
            let result = IOPMAssertionRelease(assertionID)
            lastError = result == kIOReturnSuccess ? nil : result
            if result == kIOReturnSuccess { isHolding = false }
        }
    }

    deinit { if isHolding { IOPMAssertionRelease(assertionID) } }

    static func battery() -> (percent: Int?, onBattery: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, false) }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return (Int(Double(current) / Double(maximum) * 100), description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
        }
        return (nil, false)
    }
}
