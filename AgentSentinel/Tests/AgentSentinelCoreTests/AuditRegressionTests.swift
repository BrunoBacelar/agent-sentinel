import Foundation
import Testing
@testable import AgentSentinelCore

struct AuditRegressionTests {
    @Test func offlineClockAdvancesAndDoesNotReviveAfterRollback() {
        let start = Date(timeIntervalSince1970: 10000)
        var clock = LicenseClock(greatestSeen: start)
        let result1 = clock.observe(start.addingTimeInterval(3600))
        #expect(result1)
        let result2 = !clock.observe(start)
        #expect(result2)
        #expect(clock.greatestSeen == start.addingTimeInterval(3600))
        let result3 = clock.observe(start.addingTimeInterval(3601))
        #expect(result3)
    }
    @Test func continuousBudgetNeedsExplicitConfirmationEvenAfterRequestsStop() {
        var budget = ContinuousHoldBudget()
        let result4 = budget.allows(requested: true, lidClosed: true, uptime: 100)
        #expect(result4)
        let result5 = budget.allows(requested: true, lidClosed: true, uptime: 100 + 8 * 3600 - 1)
        #expect(result5)
        let result6 = !budget.allows(requested: true, lidClosed: true, uptime: 100 + 8 * 3600)
        #expect(result6)
        let result7 = !budget.allows(requested: false, lidClosed: true, uptime: 101 + 8 * 3600)
        #expect(result7)
        let result8 = !budget.allows(requested: true, lidClosed: true, uptime: 102 + 8 * 3600)
        #expect(result8)
        budget.confirm(uptime: 103 + 8 * 3600)
        let result9 = budget.allows(requested: true, lidClosed: true, uptime: 104 + 8 * 3600)
        #expect(result9)
    }
    @Test func restoredBudgetDoesNotRestartItsEightHours() {
        var budget = ContinuousHoldBudget(startedAt: 100)
        let permitted = budget.allows(requested: true, lidClosed: true, uptime: 100 + 8 * 3600)
        #expect(!permitted)
        var blocked = ContinuousHoldBudget(requiresConfirmation: true)
        let restarted = blocked.allows(requested: true, lidClosed: true, uptime: 100)
        #expect(!restarted)
    }
    @Test func heldSystemSettingIsReadAgain() throws {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var disabled = false, reads = 0
        let controller = ClosedLidController(journal: dir.appendingPathComponent("owner.json"), readDisabled: { reads += 1; return disabled }, writeDisabled: { disabled = $0 })
        try controller.setEnabled(true)
        let before = reads
        try controller.setEnabled(true)
        #expect(reads > before)
        disabled = false
        #expect(throws: ClosedLidError.self) { try controller.setEnabled(true) }
    }
    @Test func failedInboxRemovalStillReturnsTheBatch() throws {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try EventInbox.write(AgentEvent(agent: "Codex", sessionID: "a", state: .working), to: dir)
        try EventInbox.write(AgentEvent(agent: "Claude Code", sessionID: "b", state: .working), to: dir)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        #expect(try EventInbox.drain(from: dir).count == 2)
    }
}
