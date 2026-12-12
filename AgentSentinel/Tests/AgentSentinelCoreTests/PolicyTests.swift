import Foundation
import Testing
@testable import AgentSentinelCore

struct PolicyTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func evaluate(_ registry: SessionRegistry, input: PolicyInput = PolicyInput(), after seconds: Double = 0) -> ProtectionDecision {
        PolicyEngine.evaluate(sessions: Array(registry.sessions.values), input: input, now: start.addingTimeInterval(seconds))
    }
    func event(_ id: String, _ state: SessionState, after seconds: Double = 0, lease: Double = 900) -> AgentEvent {
        AgentEvent(agent: "Codex", sessionID: id, state: state, timestamp: start.addingTimeInterval(seconds), leaseSeconds: lease)
    }

    @Test func idleDoesNotHold() { #expect(!evaluate(SessionRegistry()).shouldPreventIdleSleep) }

    @Test func multipleAgentsStayProtectedUntilLastEnds() {
        var registry = SessionRegistry()
        registry.apply(event("a", .working), now: start)
        registry.apply(event("b", .working), now: start)
        registry.apply(event("a", .completed, after: 1), now: start.addingTimeInterval(1))
        #expect(evaluate(registry, after: 2).activeCount == 1)
        #expect(evaluate(registry, after: 2).shouldPreventIdleSleep)
        registry.apply(event("b", .completed, after: 3), now: start.addingTimeInterval(3))
        #expect(!evaluate(registry, after: 4).shouldPreventIdleSleep)
    }

    @Test func agentActivityProtectsForSixHoursAndReleasesWhenLastTaskEnds() {
        var registry = SessionRegistry()
        let input = PolicyInput() // Automatic mode with no manual time limit.
        for seconds in stride(from: 0, through: 6 * 3600, by: 60) {
            registry.apply(event("long-task", .working, after: Double(seconds), lease: 90), now: start.addingTimeInterval(Double(seconds)))
            let state = evaluate(registry, input: input, after: Double(seconds + 20))
            #expect(state.shouldPreventIdleSleep)
            #expect(state.reason == .working)
        }
        registry.apply(event("long-task", .completed, after: 21621), now: start.addingTimeInterval(21621))
        #expect(!evaluate(registry, input: input, after: 21622).shouldPreventIdleSleep)
    }

    @Test func waitingGraceIsNotExtendedByDuplicateNotifications() {
        var registry = SessionRegistry()
        registry.apply(event("a", .waiting), now: start)
        registry.apply(event("a", .waiting, after: 250), now: start.addingTimeInterval(250))
        #expect(evaluate(registry, after: 299).reason == .waiting)
        #expect(evaluate(registry, after: 300).reason == .idle)
    }

    @Test func lateEventsCannotReviveCompletedWork() {
        var registry = SessionRegistry()
        registry.apply(event("a", .completed, after: 10), now: start.addingTimeInterval(10))
        let accepted = registry.apply(event("a", .working, after: 2), now: start.addingTimeInterval(11))
        #expect(!accepted)
        #expect(evaluate(registry, after: 11).reason == .idle)
    }

    @Test func staleWorkingSignalReleasesHold() {
        var registry = SessionRegistry()
        registry.apply(event("a", .working, lease: 90), now: start)
        #expect(evaluate(registry, after: 89).shouldPreventIdleSleep)
        #expect(!evaluate(registry, after: 90).shouldPreventIdleSleep)
    }

    @Test func heartbeatRenewsLongCommand() {
        var registry = SessionRegistry()
        registry.apply(event("a", .working, lease: 90), now: start)
        registry.apply(event("a", .working, after: 60, lease: 90), now: start.addingTimeInterval(60))
        #expect(evaluate(registry, after: 100).shouldPreventIdleSleep)
    }

    @Test func lowBatteryOverridesManualAndWorking() {
        var registry = SessionRegistry()
        registry.apply(event("a", .working), now: start)
        var input = PolicyInput()
        input.onBattery = true; input.batteryPercent = 20; input.manualUntil = start.addingTimeInterval(3600)
        #expect(evaluate(registry, input: input).reason == .lowBattery)
        #expect(!evaluate(registry, input: input).shouldPreventIdleSleep)
        input.onBattery = false
        #expect(evaluate(registry, input: input).shouldPreventIdleSleep)
    }

    @Test func criticalThermalOverridesAllWork() {
        var registry = SessionRegistry()
        registry.apply(event("a", .working), now: start)
        var input = PolicyInput(); input.criticalThermalState = true
        #expect(evaluate(registry, input: input).reason == .thermal)
    }

    @Test func pauseExpires() {
        var registry = SessionRegistry()
        registry.apply(event("a", .working), now: start)
        var input = PolicyInput(); input.pausedUntil = start.addingTimeInterval(60)
        #expect(evaluate(registry, input: input).reason == .paused)
        #expect(evaluate(registry, input: input, after: 60).reason == .working)
    }

    @Test func rejectsFutureAndMalformedEvents() {
        var registry = SessionRegistry()
        let future = registry.apply(event("a", .working, after: 1000), now: start)
        let empty = registry.apply(AgentEvent(agent: "", sessionID: "a", state: .working, timestamp: start), now: start)
        #expect(!future)
        #expect(!empty)
    }

    @Test func inboxRoundTripAndCorruptEventRecovery() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let e = event("a", .working)
        try EventInbox.write(e, to: folder)
        try Data("broken".utf8).write(to: folder.appendingPathComponent("broken.json"))
        let events = try EventInbox.drain(from: folder)
        #expect(events.count == 1)
        #expect(events.first?.id == e.id)
        #expect(try EventInbox.drain(from: folder).isEmpty)
    }

    @Test func oversizedInboxEventIsDiscarded() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try EventInbox.prepare(at: folder)
        try Data(repeating: 32, count: 70_000).write(to: folder.appendingPathComponent("oversized.json"))
        #expect(try EventInbox.drain(from: folder).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("oversized.json").path))
    }
}
