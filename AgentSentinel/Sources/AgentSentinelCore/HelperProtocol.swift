import Foundation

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

/// Global continuous hold budget: reconnecting an XPC client cannot restart it.
public struct ContinuousHoldBudget: Sendable {
    public static let maximum: TimeInterval = 8 * 3600
    public private(set) var startedAt: TimeInterval?
    public private(set) var requiresConfirmation = false
    public init(startedAt: TimeInterval? = nil, requiresConfirmation: Bool = false) {
        self.startedAt = startedAt
        self.requiresConfirmation = requiresConfirmation
    }
    public mutating func allows(requested: Bool, uptime: TimeInterval) -> Bool {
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
