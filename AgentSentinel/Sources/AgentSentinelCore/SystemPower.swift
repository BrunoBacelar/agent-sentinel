import Foundation
import IOKit
import IOKit.ps

/// What the kernel has in force right now, from IOPMrootDomain.
public enum SystemPower {
    public static func flag(_ key: String) -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }
    public static var sleepDisabled: Bool { flag("SleepDisabled") ?? false }
    /// False only when the kernel answers and does not mention a lid.
    public static var hasLid: Bool { flag("AppleClamshellState") != nil || flag("SleepDisabled") == nil }
    /// Closed and without the charger and external display that make a closed Mac a desktop.
    /// Nil when the Mac does not say, which includes every Mac without a lid.
    public static var closedUnattended: Bool? {
        guard let closed = flag("AppleClamshellState"), let causesSleep = flag("AppleClamshellCausesSleep") else { return nil }
        return isUnattended(closed: closed, causesSleep: causesSleep, charger: onCharger, externalDisplay: externalDisplayConnected)
    }
    /// The kernel may keep saying that the lid causes sleep on a Mac in use at a desk, so a yes is checked
    /// against the hardware. A display alone is not enough: on battery the Mac may be on its way into a bag.
    public static func isUnattended(closed: Bool, causesSleep: Bool, charger: @autoclosure () -> Bool, externalDisplay: @autoclosure () -> Bool) -> Bool {
        closed && causesSleep && !(charger() && externalDisplay())
    }
    /// False when the power source cannot be read.
    private static var onCharger: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return source as String == kIOPMACPowerKey
    }
    /// Read from the display controllers because the helper runs as a system service, outside the graphical session.
    /// Outputs with nothing plugged in are also listed, without the attributes of a display.
    private static var externalDisplayConnected: Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebuffer"), &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        while case let output = IOIteratorNext(iterator), output != 0 {
            defer { IOObjectRelease(output) }
            func property(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(output, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            if property("external") as? Bool == true, let display = property("DisplayAttributes") as? [String: Any], display["ProductAttributes"] != nil { return true }
        }
        return false
    }
}

/// When to ask a closed Mac to sleep after protection ends. The kernel re-evaluates a closed lid only on
/// lid, power or display events, so without this it would stay on inside a bag.
public struct ClosedLidSleep: Sendable {
    /// A lease that ran out means the app died, not that the work ended: leave time for it to come back.
    public static let lapsedGrace: TimeInterval = 300
    private var due: TimeInterval?
    public init() {}
    public mutating func shouldSleep(wasHolding: Bool, holding: Bool, lapsed: Bool, closed: Bool, uptime: TimeInterval) -> Bool {
        guard closed, !holding else { due = nil; return false }
        if wasHolding { due = uptime + (lapsed ? Self.lapsedGrace : 0) }
        guard let due else { return false }
        return uptime >= due
    }
    /// Until the request succeeds it is repeated.
    public mutating func finish() { due = nil }
}
