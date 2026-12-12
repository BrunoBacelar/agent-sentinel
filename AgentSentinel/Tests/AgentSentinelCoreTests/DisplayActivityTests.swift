import Testing
@testable import AgentSentinelCore

struct DisplayActivityTests {
    @Test func onlyWorkingAgentsHoldDisplaysAndSafetyAlwaysWins() {
        for reason in [ProtectionReason.disabled, .paused, .lowBattery, .thermal, .working, .waiting, .manual, .idle] {
            let decision = ProtectionDecision(shouldPreventIdleSleep: true, reason: reason, activeCount: 2)
            #expect(DisplayActivityPolicy.shouldHold(enabled: true, decision: decision, powerActive: true,
                displaysAsleep: false, sessionInactive: false) == (reason == .working))
        }
        let working = ProtectionDecision(shouldPreventIdleSleep: true, reason: .working, activeCount: 1)
        #expect(!DisplayActivityPolicy.shouldHold(enabled: false, decision: working, powerActive: true, displaysAsleep: false, sessionInactive: false))
        #expect(!DisplayActivityPolicy.shouldHold(enabled: true, decision: working, powerActive: false, displaysAsleep: false, sessionInactive: false))
        #expect(!DisplayActivityPolicy.shouldHold(enabled: true, decision: working, powerActive: true, displaysAsleep: true, sessionInactive: false))
        #expect(!DisplayActivityPolicy.shouldHold(enabled: true, decision: working, powerActive: true, displaysAsleep: false, sessionInactive: true))
        let finished = ProtectionDecision(shouldPreventIdleSleep: false, reason: .idle, activeCount: 0)
        #expect(!DisplayActivityPolicy.shouldHold(enabled: true, decision: finished, powerActive: true, displaysAsleep: false, sessionInactive: false))
    }
}
