import Foundation
import Testing
@testable import AgentSentinelCore

struct ReliabilityTests {
    func folder(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try EventInbox.prepare(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }
    func age(_ url: URL, by seconds: TimeInterval) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-seconds)], ofItemAtPath: url.path)
    }

    /// A budget left over from a previous boot must not block closed-lid protection.
    @Test func budgetFromAnotherBootNeverBlocksProtection() throws {
        let data = try JSONEncoder().encode(HoldBudgetRecord(startedUptime: 50, bootSession: "A"))
        #expect(HoldBudgetRecord.restore(from: data, bootSession: "B", uptime: 100) == nil)
        #expect(HoldBudgetRecord.restore(from: Data(#"{"startedUptime":50,"bootEpoch":1797900000}"#.utf8), bootSession: "B", uptime: 100) == nil)
        #expect(HoldBudgetRecord.restore(from: Data("damaged".utf8), bootSession: "A", uptime: 100) == nil)
        #expect(HoldBudgetRecord.restore(from: data, bootSession: "", uptime: 100) == nil)
    }
    @Test func budgetSurvivesAHelperRestartWithinTheSameBoot() throws {
        let data = try JSONEncoder().encode(HoldBudgetRecord(startedUptime: 50, bootSession: "A"))
        var budget = try #require(HoldBudgetRecord.restore(from: data, bootSession: "A", uptime: 100))
        #expect(budget.startedAt == 50)
        let allowed = budget.allows(requested: true, lidClosed: true, uptime: 50 + 8 * 3600)
        #expect(!allowed)
    }
    @Test func onlyClosedLidTimeCountsAndOpeningTheLidRenewsTheLimit() {
        var budget = ContinuousHoldBudget()
        let openForDays = budget.allows(requested: true, lidClosed: false, uptime: 100 * 3600)
        #expect(openForDays && budget.startedAt == nil)
        let closed = budget.allows(requested: true, lidClosed: true, uptime: 200 * 3600)
        #expect(closed)
        let limited = !budget.allows(requested: true, lidClosed: true, uptime: 208 * 3600)
        #expect(limited && budget.requiresConfirmation)
        let reopened = budget.allows(requested: true, lidClosed: false, uptime: 209 * 3600)
        #expect(reopened && !budget.requiresConfirmation)
        let closedAgain = budget.allows(requested: true, lidClosed: true, uptime: 209 * 3600 + 5)
        #expect(closedAgain)
    }
    @Test func bootIdentityIsAvailable() { #expect(UUID(uuidString: BootSession.current) != nil) }

    @Test func backlogNeverHidesTheNewestEvent() throws {
        try folder { dir in
            let payload = try JSONEncoder().encode(AgentEvent(agent: "Old", sessionID: "old", state: .working))
            for index in 0..<900 {
                let url = dir.appendingPathComponent("00000000-\(index).json")
                try payload.write(to: url)
                try age(url, by: 600)
            }
            let latest = dir.appendingPathComponent("FFFFFFFF.json")
            try JSONEncoder().encode(AgentEvent(agent: "Claude Code", sessionID: "now", state: .working)).write(to: latest)
            #expect(try EventInbox.drain(from: dir).contains { $0.sessionID == "now" })
        }
    }
    @Test func expiredEventsAreDiscardedWithoutBeingRead() throws {
        try folder { dir in
            for index in 0..<700 {
                let url = dir.appendingPathComponent("\(index).json")
                try Data("{}".utf8).write(to: url)
                try age(url, by: 2 * 86_400)
            }
            #expect(try EventInbox.drain(from: dir).isEmpty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        }
    }

    @Test func hooksReopenTheAppOncePerInterval() throws {
        try folder { dir in
            let presence = AppPresence(directory: dir, bootSession: "A")
            let first = presence.shouldRelaunch(), second = presence.shouldRelaunch()
            #expect(first && !second)
            #expect(presence.shouldRelaunch(now: Date().addingTimeInterval(61)))
        }
    }
    @Test func quittingIsRespectedUntilRestartOrReopen() throws {
        try folder { dir in
            let presence = AppPresence(directory: dir, bootSession: "A")
            presence.recordUserQuit()
            #expect(presence.userQuit && !presence.shouldRelaunch())
            #expect(!AppPresence(directory: dir, bootSession: "B").userQuit)
            presence.recordLaunch()
            #expect(!presence.userQuit)
        }
    }
    @Test func processLookupFindsOnlyWhatIsRunning() throws {
        try folder { dir in
            let name = "probe-" + UUID().uuidString.prefix(8)
            let probe = dir.appendingPathComponent(name)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: probe)
            let process = Process()
            process.executableURL = probe; process.arguments = ["20"]
            #expect(!AppPresence(processName: name).isRunning)
            try process.run()
            #expect(AppPresence(processName: name).isRunning)
            process.terminate(); process.waitUntilExit()
            #expect(!AppPresence(processName: name).isRunning)
        }
    }

    @Test func aLongBuildKeepsProtectionUntilTheAgentExits() {
        let start = Date()
        var registry = SessionRegistry()
        registry.apply(AgentEvent(agent: "Claude Code", sessionID: "a", state: .working, timestamp: start, leaseSeconds: AgentEvent.longestLease, pid: 4242), now: start)
        let later = start.addingTimeInterval(80 * 60)
        registry.releaseExited(at: later) { _ in true }
        #expect(PolicyEngine.evaluate(sessions: Array(registry.sessions.values), input: PolicyInput(), now: later).reason == .working)
        registry.releaseExited(at: later) { $0 != 4242 }
        #expect(!PolicyEngine.evaluate(sessions: Array(registry.sessions.values), input: PolicyInput(), now: later).shouldPreventIdleSleep)
    }
    @Test func aSilentAgentCannotHoldTheMacForever() {
        let start = Date()
        var registry = SessionRegistry()
        registry.apply(AgentEvent(agent: "Claude Code", sessionID: "a", state: .working, timestamp: start, leaseSeconds: 999_999, pid: 1), now: start)
        let later = start.addingTimeInterval(91 * 60)
        #expect(!PolicyEngine.evaluate(sessions: Array(registry.sessions.values), input: PolicyInput(), now: later).shouldPreventIdleSleep)
    }
    @Test func aFailedTurnKeepsAShortMargin() {
        let start = Date()
        var registry = SessionRegistry()
        registry.apply(AgentEvent(agent: "Claude Code", sessionID: "a", state: .failed, timestamp: start), now: start)
        let sessions = Array(registry.sessions.values)
        #expect(PolicyEngine.evaluate(sessions: sessions, input: PolicyInput(), now: start.addingTimeInterval(299)).reason == .waiting)
        #expect(!PolicyEngine.evaluate(sessions: sessions, input: PolicyInput(), now: start.addingTimeInterval(301)).shouldPreventIdleSleep)
    }
    @Test func eventsFromOlderVersionsStillDecode() throws {
        let old = Data(#"{"id":"\#(UUID().uuidString)","agent":"Codex","sessionID":"x","state":"working","project":"","timestamp":0,"leaseSeconds":900}"#.utf8)
        #expect(try JSONDecoder().decode(AgentEvent.self, from: old).pid == nil)
    }

    @Test func theNextTurnFindsTheMacStillProtected() {
        let start = Date()
        var registry = SessionRegistry()
        registry.apply(AgentEvent(agent: "Claude Code", sessionID: "a", state: .completed, timestamp: start), now: start)
        var input = PolicyInput(); input.finishedGrace = 120
        let sessions = Array(registry.sessions.values)
        #expect(PolicyEngine.evaluate(sessions: sessions, input: input, now: start.addingTimeInterval(119)).shouldPreventIdleSleep)
        #expect(!PolicyEngine.evaluate(sessions: sessions, input: input, now: start.addingTimeInterval(121)).shouldPreventIdleSleep)
    }
    @Test func reopeningTheAppRemembersARunningBuildOnlyWithinTheSameBoot() throws {
        let start = Date()
        var registry = SessionRegistry()
        registry.apply(AgentEvent(agent: "Claude Code", sessionID: "a", state: .working, timestamp: start, leaseSeconds: AgentEvent.longestLease, pid: 4242), now: start)
        let data = try registry.snapshot(bootSession: "A")
        #expect(SessionRegistry(restoring: data, bootSession: "A", now: start).sessions == registry.sessions)
        #expect(SessionRegistry(restoring: data, bootSession: "B", now: start).sessions.isEmpty)
        #expect(SessionRegistry(restoring: Data("damaged".utf8), bootSession: "A").sessions.isEmpty)
    }

    /// The panel used to say "awake" while the service was refusing closed-lid protection.
    @Test func onlyAConfirmedHoldSaysTheLidCanBeClosed() {
        let working = ProtectionDecision(shouldPreventIdleSleep: true, reason: .working, activeCount: 1)
        func outlook(_ lid: LidState, _ decision: ProtectionDecision, requested: Bool = true, power: Bool = true) -> Outlook {
            Outlook.evaluate(decision: decision, powerActive: power, lidRequested: requested, lid: lid)
        }
        #expect(outlook(.holding, working) == .safe)
        #expect(outlook(.external, working) == .safe)
        #expect(outlook(.safety, working) == .atRisk(.safety))
        for lid in [LidState.off, .ready, .approval, .limit, .safety, .updating, .error] { #expect(outlook(lid, working) != .safe) }
        #expect(outlook(.ready, working) == .preparing)
        #expect(Outlook.evaluate(decision: working, powerActive: true, lidRequested: true, lid: .ready, unconfirmedFor: 10) == .atRisk(.service))
        #expect(outlook(.limit, working) == .atRisk(.limit))
        #expect(outlook(.approval, working) == .atRisk(.approval))
        #expect(outlook(.holding, working, power: false) == .atRisk(.power))
        #expect(outlook(.off, working, requested: false) == .awakeLidOpen)
        let drained = ProtectionDecision(shouldPreventIdleSleep: false, reason: .lowBattery, activeCount: 1)
        #expect(outlook(.ready, drained) == .atRisk(.battery))
        #expect(outlook(.ready, ProtectionDecision(shouldPreventIdleSleep: false, reason: .idle, activeCount: 0)) == .resting)
    }

    /// Releasing protection does not make a closed Mac sleep by itself.
    @Test func aClosedMacSleepsWhenTheWorkEndsButWaitsForAnAppThatDied() {
        typealias Step = (wasHolding: Bool, holding: Bool, lapsed: Bool, closed: Bool, uptime: TimeInterval)
        func sleeps(_ steps: Step...) -> [Bool] {
            var plan = ClosedLidSleep()
            return steps.map {
                let due = plan.shouldSleep(wasHolding: $0.wasHolding, holding: $0.holding, lapsed: $0.lapsed, closed: $0.closed, uptime: $0.uptime)
                if due { plan.finish() }
                return due
            }
        }
        #expect(sleeps((true, false, false, true, 100), (false, false, false, true, 102)) == [true, false])
        // The app died: five minutes to come back.
        #expect(sleeps((true, false, true, true, 100), (false, false, false, true, 399), (false, false, false, true, 400)) == [false, false, true])
        #expect(sleeps((true, false, true, true, 100), (false, true, false, true, 160), (true, true, false, true, 162)) == [false, false, false])
        // With the lid open, closing it later is up to macOS.
        #expect(sleeps((true, false, false, false, 100), (false, false, false, true, 102)) == [false, false])
    }

    /// With displays and charger connected, the kernel still said that the closed lid causes sleep:
    /// the Mac slept at the desk whenever the last agent finished.
    @Test func aClosedMacWithDisplayAndChargerIsInUse() {
        func unattended(closed: Bool = true, causesSleep: Bool = true, charger: Bool, display: Bool) -> Bool {
            SystemPower.isUnattended(closed: closed, causesSleep: causesSleep, charger: charger, externalDisplay: display)
        }
        #expect(!unattended(charger: true, display: true))
        #expect(unattended(charger: false, display: true))
        #expect(unattended(charger: true, display: false))
        #expect(unattended(charger: false, display: false))
        #expect(!unattended(causesSleep: false, charger: false, display: false))
        #expect(!unattended(closed: false, charger: false, display: false))

        let closed = unattended(charger: true, display: true)
        var plan = ClosedLidSleep(), budget = ContinuousHoldBudget()
        let sleeps = plan.shouldSleep(wasHolding: true, holding: false, lapsed: false, closed: closed, uptime: 100)
        let held = (0...24).map { budget.allows(requested: true, lidClosed: closed, uptime: Double($0) * 3600) }
        #expect(!sleeps && held.allSatisfy { $0 })
    }

    @Test func aRefusedSleepRequestIsRepeated() {
        var plan = ClosedLidSleep()
        let first = plan.shouldSleep(wasHolding: true, holding: false, lapsed: false, closed: true, uptime: 100)
        let second = plan.shouldSleep(wasHolding: false, holding: false, lapsed: false, closed: true, uptime: 102)
        plan.finish()
        let third = plan.shouldSleep(wasHolding: false, holding: false, lapsed: false, closed: true, uptime: 104)
        #expect([first, second, third] == [true, true, false])
    }

    /// Subagents share the session: a short tool must not shorten the wait for another one's build.
    @Test func aShortToolDoesNotEndTheProtectionOfALongBuild() {
        let start = Date()
        var registry = SessionRegistry()
        func event(_ offset: TimeInterval, _ state: SessionState = .working, lease: TimeInterval = AgentEvent.turnLease, started: String? = nil, finished: String? = nil) {
            registry.apply(AgentEvent(agent: "Claude Code", sessionID: "a", state: state, timestamp: start.addingTimeInterval(offset), leaseSeconds: lease, pid: 1, startedTool: started, finishedTool: finished), now: start.addingTimeInterval(offset))
        }
        func works(at minutes: Double) -> Bool {
            PolicyEngine.evaluate(sessions: Array(registry.sessions.values), input: PolicyInput(), now: start.addingTimeInterval(minutes * 60)).shouldPreventIdleSleep
        }
        event(0, lease: AgentEvent.longestLease, started: "build")
        event(1, lease: AgentEvent.longestLease, started: "short")
        event(11, finished: "short")
        #expect(works(at: 60))
        event(12, finished: "build")
        #expect(works(at: 29) && !works(at: 31))
        event(20, lease: AgentEvent.longestLease, started: "other")
        event(21, .interrupted)
        #expect(!works(at: 1))
    }

    @Test func interruptingOrAskingForOneToolDoesNotStopTheOthers() {
        let start = Date()
        func session(_ events: (offset: TimeInterval, state: SessionState, started: String?, finished: String?, actor: String?)...) -> AgentSession? {
            var registry = SessionRegistry()
            for event in events {
                registry.apply(AgentEvent(agent: "Claude Code", sessionID: "a", state: event.state, timestamp: start.addingTimeInterval(event.offset),
                                          leaseSeconds: event.started == nil ? AgentEvent.turnLease : AgentEvent.longestLease, pid: 1, startedTool: event.started, finishedTool: event.finished, actor: event.actor), now: start.addingTimeInterval(60))
            }
            return registry.sessions.values.first
        }
        #expect(session((0, .working, "build", nil, "sub"), (1, .working, "b", nil, nil), (5, .interrupted, nil, "b", nil))?.state == .working)
        #expect(session((0, .working, "b", nil, nil), (5, .interrupted, nil, "b", nil))?.state == .interrupted)
        #expect(session((0, .working, "build", nil, "sub"), (5, .interrupted, nil, nil, nil))?.state == .interrupted)
        #expect(session((0, .working, "build", nil, "sub"), (1, .working, "b", nil, nil), (2, .waiting, nil, nil, nil))?.state == .working)
        // The first tool was refused and never reported its end.
        #expect(session((0, .working, "refused", nil, nil), (1, .working, "b", nil, nil), (2, .waiting, nil, nil, nil))?.state == .waiting)
        // The same request twice: first from the subagent, then as a notification without its name.
        #expect(session((0, .working, "b", nil, "sub"), (1, .waiting, nil, nil, "sub"), (7, .waiting, nil, nil, nil))?.state == .waiting)
        // The build's event was read after a more recent one.
        let late = session((1, .working, nil, "x", nil), (0.99, .working, "build", nil, nil))
        #expect(late?.leaseExpiresAt == start.addingTimeInterval(0.99 + AgentEvent.longestLease))
    }

    @Test func onlyWakeupsThatFireSoonKeepTheMacAwake() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 14))) // quarta-feira
        func due(_ schedule: String) -> Bool { WakeupSchedule.isDue(schedule, within: 5400, now: now, calendar: calendar) }
        #expect(due("5 14 23 12 *") && due("*/20 * * * *") && due("0 15 * * 1-5") && due("0 15 * * 3"))
        #expect(!due("5 14 24 12 *") && !due("0 9 * * 1-5") && !due("0 15 * * 4") && !due("") && !due("amanhã"))
    }
}
