import Foundation
import IOKit.pwr_mgt

/// Does not change the user's lock or screensaver settings.
final class DisplayActivityController {
    private var displayID: IOPMAssertionID = 0
    private var activityID: IOPMAssertionID = 0
    private var lastActivity = -Double.infinity
    private(set) var isHolding = false
    private(set) var failed = false

    func update(enabled: Bool, uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard enabled else { release(); return }
        if !isHolding {
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "Agent Sentinel: active agent display protection" as CFString, &displayID)
            failed = result != kIOReturnSuccess
            guard !failed else { return }
            isHolding = true
        }
        // Renew short activity assertions only while the caller permits it.
        if uptime - lastActivity >= 2 {
            let result = IOPMAssertionDeclareUserActivity("Agent Sentinel: active agent" as CFString,
                                                        kIOPMUserActiveLocal, &activityID)
            failed = result != kIOReturnSuccess
            if failed { release(); failed = true } else { lastActivity = uptime }
        }
    }

    func release() {
        if displayID != 0 { IOPMAssertionRelease(displayID); displayID = 0 }
        if activityID != 0 { IOPMAssertionRelease(activityID); activityID = 0 }
        isHolding = false
        lastActivity = -Double.infinity
        failed = false
    }

    deinit { release() }
}
