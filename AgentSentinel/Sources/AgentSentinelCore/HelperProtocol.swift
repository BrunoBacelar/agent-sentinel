import Foundation
import Darwin

public enum HelperIdentity {
    public static let service = "local.agentsentinel.helper"
    public static let plist = "local.agentsentinel.helper.plist"
}

@objc public protocol LidHelperProtocol {
    func renewHold(_ enabled: Bool, batteryFloor: Int, reply: @escaping (String?) -> Void)
    func confirmContinuation(reply: @escaping (Bool) -> Void)
    func status(reply: @escaping (String) -> Void)
}

/// Monotonic, short-lived leases. Connection liveness alone never holds system sleep.
public struct HoldLease: Sendable {
    public private(set) var expiresAt: TimeInterval?
    public private(set) var minimumBattery = 20
    public init() {}
    public mutating func renew(enabled: Bool, minimumBattery: Int, uptime: TimeInterval) {
        self.minimumBattery = min(50, max(10, minimumBattery))
        expiresAt = enabled ? uptime + 45 : nil
    }
    public func shouldHold(uptime: TimeInterval, battery: Int?, onBattery: Bool, critical: Bool) -> Bool {
        guard !critical, let expiresAt, expiresAt > uptime else { return false }
        if onBattery, let battery, battery <= minimumBattery { return false }
        return true
    }
}

/// Limits how long the Mac may stay awake with the lid closed and nobody near it.
/// Only closed-lid time counts: opening the lid proves that someone is present and
/// renews the budget. Reconnecting an XPC client cannot restart it.
public struct ContinuousHoldBudget: Sendable {
    public static let maximum: TimeInterval = 8 * 3600
    public private(set) var startedAt: TimeInterval?
    public private(set) var requiresConfirmation = false
    public init(startedAt: TimeInterval? = nil, requiresConfirmation: Bool = false) {
        self.startedAt = startedAt
        self.requiresConfirmation = requiresConfirmation
    }
    /// An unknown lid state must be passed as closed.
    public mutating func allows(requested: Bool, lidClosed: Bool, uptime: TimeInterval) -> Bool {
        if !lidClosed {
            startedAt = nil
            requiresConfirmation = false
            return requested
        }
        if !requested {
            if !requiresConfirmation { startedAt = nil }
            return false
        }
        guard !requiresConfirmation else { return false }
        if startedAt == nil { startedAt = uptime }
        if uptime - (startedAt ?? uptime) >= Self.maximum {
            requiresConfirmation = true
            return false
        }
        return true
    }
    public mutating func confirm(uptime: TimeInterval) {
        startedAt = uptime
        requiresConfirmation = false
    }
}

/// Persisted start of the current closed-lid hold. It is only meaningful within the
/// boot that wrote it: a restart ends the hold, so it must never block the next one.
public struct HoldBudgetRecord: Codable, Equatable, Sendable {
    public let startedUptime: TimeInterval
    public let bootSession: String
    public init(startedUptime: TimeInterval, bootSession: String) {
        self.startedUptime = startedUptime
        self.bootSession = bootSession
    }
    /// Returns nil for records from another boot, older formats and damaged data.
    public static func restore(from data: Data, bootSession: String, uptime: TimeInterval) -> ContinuousHoldBudget? {
        guard !bootSession.isEmpty, let record = try? JSONDecoder().decode(Self.self, from: data),
              record.bootSession == bootSession, record.startedUptime.isFinite,
              record.startedUptime >= 0, record.startedUptime <= uptime else { return nil }
        return ContinuousHoldBudget(startedAt: record.startedUptime)
    }
}

/// Identifies the current boot. Unlike a date minus the uptime, it does not drift
/// while the Mac sleeps or when the clock is corrected.
public enum BootSession {
    public static var current: String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }
}
