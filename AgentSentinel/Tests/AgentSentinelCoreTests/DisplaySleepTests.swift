import Testing
@testable import AgentSentinelCore

struct DisplaySleepTests {
    @Test func idlePausedAndSafetyDoNotPreventDisplaySleep() {
        for reason in [ProtectionReason.idle, .disabled, .paused, .lowBattery, .thermal] {
            let decision = ProtectionDecision(shouldPreventIdleSleep: false, reason: reason, activeCount: 0)
            #expect(DisplaySleepPolicy.canSleep(decision: decision, powerActive: false))
        }
    }
    @Test func workingWaitingAndManualRequireAnEstablishedSystemHold() {
        for reason in [ProtectionReason.working, .waiting, .manual] {
            let decision = ProtectionDecision(shouldPreventIdleSleep: true, reason: reason, activeCount: 1)
            #expect(!DisplaySleepPolicy.canSleep(decision: decision, powerActive: false))
            #expect(DisplaySleepPolicy.canSleep(decision: decision, powerActive: true))
        }
    }
}
