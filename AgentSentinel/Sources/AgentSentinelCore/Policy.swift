import Foundation

public enum ProtectionReason: String, Codable, Sendable {
    case disabled, paused, lowBattery, thermal, working, waiting, manual, idle
}

public struct PolicyInput: Sendable {
    public var enabled = true
    public var pausedUntil: Date?
    public var manualUntil: Date?
    public var batteryPercent: Int?
    public var onBattery = false
    public var batteryFloor = 20
    public var criticalThermalState = false
    public var waitingGrace: TimeInterval = 300
    /// The next turn often starts seconds after the last one ends: queued messages, loops, remote replies.
    public var finishedGrace: TimeInterval = 0
    public init() {}
}

public struct ProtectionDecision: Equatable, Sendable {
    public var shouldPreventIdleSleep: Bool
    public var reason: ProtectionReason
    public var activeCount: Int
    public init(shouldPreventIdleSleep: Bool, reason: ProtectionReason, activeCount: Int) {
        self.shouldPreventIdleSleep = shouldPreventIdleSleep
        self.reason = reason
        self.activeCount = activeCount
    }
}

public enum PolicyEngine {
    public static func evaluate(sessions: [AgentSession], input: PolicyInput, now: Date) -> ProtectionDecision {
        let active = sessions.filter { $0.state == .working && !$0.isStale(at: now) }.count
        func decision(_ enabled: Bool, _ reason: ProtectionReason) -> ProtectionDecision {
            .init(shouldPreventIdleSleep: enabled, reason: reason, activeCount: active)
        }
        if !input.enabled { return decision(false, .disabled) }
        if input.criticalThermalState { return decision(false, .thermal) }
        if input.onBattery, let battery = input.batteryPercent, battery <= input.batteryFloor { return decision(false, .lowBattery) }
        if let pause = input.pausedUntil, pause > now { return decision(false, .paused) }
        if active > 0 { return decision(true, .working) }
        if let manual = input.manualUntil, manual > now { return decision(true, .manual) }
        // A failed turn, often a brief network loss, gets the same margin to be resumed remotely.
        let waiting = sessions.contains { session in
            if session.state == .completed { return now < session.updatedAt.addingTimeInterval(input.finishedGrace) }
            guard let since = session.state == .failed ? session.updatedAt : session.waitingSince,
                  session.state == .waiting || session.state == .failed else { return false }
            return now < since.addingTimeInterval(input.waitingGrace)
        }
        return waiting ? decision(true, .waiting) : decision(false, .idle)
    }
}
