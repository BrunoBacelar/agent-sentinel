public enum DisplayActivityPolicy {
    public static func shouldHold(enabled: Bool, decision: ProtectionDecision, powerActive: Bool,
                                  displaysAsleep: Bool, sessionInactive: Bool) -> Bool {
        enabled && powerActive && decision.shouldPreventIdleSleep && decision.reason == .working
            && decision.activeCount > 0 && !displaysAsleep && !sessionInactive
    }
}
