import Foundation
import Testing
@testable import AgentSentinelCore

/// Copies the order and the 10 s cadence of HotspotCoordinator.tick over an imaginary neighbourhood.
private struct World {
    var policy = FallbackPolicy()
    var now = 0.0
    var ssid: String? = "Home"
    var active = true
    var homeVisible = true, homeInternet = true, homeStrong = true
    var phoneVisible = true, phoneInternet = true
    var switches: [(time: Double, action: FallbackAction)] = []
    var scans = 0
    var offline = 0.0

    var internet: Bool { ssid == "Home" ? homeInternet : ssid == "Phone" ? phoneInternet : false }
    func times(_ action: FallbackAction) -> [Double] { switches.filter { $0.action == action }.map(\.time) }

    mutating func run(until end: Double) {
        while now < end {
            if ssid == "Home", !homeVisible { ssid = nil }
            if ssid == "Phone", !phoneVisible { ssid = nil }
            let scan = active && policy.wantsPrimaryScan(now: now)
            if scan { scans += 1 }
            let action = policy.observe(active: active, internet: active ? internet : true, currentSSID: ssid, primary: "Home", hotspot: "Phone", primaryVisible: scan ? homeVisible : nil, primaryStrong: homeStrong, now: now)
            var step = 10.0
            if action != .none {
                switches.append((now, action))
                let target = action == .connectHotspot ? "Phone" : "Home"
                let connected = target == "Phone" ? phoneVisible : homeVisible
                if connected { ssid = target }
                policy.completed(action, connected: connected, internet: internet, now: now)
                if connected, action == .connectPrimary, !internet { step = 1 }
            }
            if !internet { offline += step }
            now += step
        }
    }
}

struct HotspotReliabilityTests {
    // MARK: 1. The hotspot is left only by whoever joined it

    @Test func hotspotJoinedByTheUserIsNeverLeft() {
        var world = World()
        world.run(until: 60)
        world.ssid = "Phone"
        world.run(until: 4 * 3600)
        #expect(world.switches.isEmpty)
        #expect(world.scans == 0)
        #expect(world.ssid == "Phone")
    }
    @Test func launchingOnTheHotspotNeverLeavesIt() {
        var world = World(ssid: "Phone")
        world.run(until: 4 * 3600)
        #expect(world.switches.isEmpty)
        #expect(!world.policy.ownsHotspot)
    }
    @Test func manualJoinAfterAFailedAttemptBelongsToTheUser() {
        var world = World(homeInternet: false, phoneVisible: false)
        world.run(until: 45)
        #expect(world.times(.connectHotspot).count == 1)
        world.phoneVisible = true; world.homeInternet = true; world.ssid = "Phone"
        world.run(until: 7200)
        #expect(world.switches.count == 1)
        #expect(world.ssid == "Phone")
    }
    @Test func aFailedAttemptNeverClaimsTheHotspot() {
        // The user joins before the next observation, so nothing else could undo a wrong claim.
        var policy = FallbackPolicy()
        for time in [0.0, 10] { _ = observe(&policy, ssid: nil, internet: false, at: time) }
        policy.completed(.connectHotspot, connected: false, internet: false, now: 15)
        for time in stride(from: 20.0, through: 3600, by: 10) {
            let action = policy.observe(active: true, internet: true, currentSSID: "Phone", primary: "Home", hotspot: "Phone", primaryVisible: true, now: time)
            #expect(action == .none)
        }
        #expect(!policy.ownsHotspot)
    }
    @Test func manualJoinWhileIdleReplacesTheAppsOwnership() {
        var world = World(homeInternet: false)
        world.run(until: 60)
        #expect(world.policy.ownsHotspot)
        world.active = false; world.homeInternet = true; world.ssid = "Home"
        world.run(until: 120)
        world.ssid = "Phone"
        world.run(until: 180)
        world.active = true
        world.run(until: 7200)
        #expect(world.times(.connectPrimary).isEmpty)
    }
    @Test func reconnectingTheUsersHotspotKeepsItTheirs() {
        var world = World(ssid: "Phone")
        world.run(until: 60)
        world.phoneVisible = false
        world.run(until: 100)
        world.phoneVisible = true
        world.run(until: 7200)
        #expect(!world.times(.connectHotspot).isEmpty)
        #expect(world.times(.connectPrimary).isEmpty)
        #expect(world.ssid == "Phone")
    }
    @Test func returnsHomeAfterItsOwnSwitch() {
        var world = World(homeVisible: false)
        world.run(until: 600)
        #expect(world.times(.connectHotspot) == [10])
        #expect(world.policy.ownsHotspot)
        world.homeVisible = true
        world.run(until: 7200)
        #expect(world.times(.connectPrimary).count == 1)
        #expect(world.times(.connectPrimary)[0] <= 600 + 130)
        #expect(world.switches.count == 2)
        #expect(world.ssid == "Home")
    }
    @Test func aMissingNameWithInternetKeepsOwnershipButARealGapDoesNot() {
        for (internet, owned) in [(true, true), (false, false)] {
            var policy = ownedHotspot(at: 0)
            _ = policy.observe(active: true, internet: internet, currentSSID: nil, primary: "Home", hotspot: "Phone", primaryVisible: nil, now: 10)
            _ = policy.observe(active: true, internet: true, currentSSID: "Phone", primary: "Home", hotspot: "Phone", primaryVisible: nil, now: 20)
            #expect(policy.ownsHotspot == owned)
        }
    }

    // MARK: 2. A primary without Internet causes no flapping

    @Test func deadPrimaryIsRetriedWithGrowingPauses() {
        var world = World(homeInternet: false)
        world.run(until: 4 * 3600)
        let returns = world.times(.connectPrimary), joins = world.times(.connectHotspot)
        let pauses = zip(returns, returns.dropFirst()).map { $1 - $0 }
        #expect(joins[0] == 30)
        #expect(returns.count == 6)
        for (pause, expected) in zip(pauses, [600.0, 1800, 3600, 3600, 3600]) { #expect(abs(pause - expected) <= 30) }
        // Back on the hotspot right after each failed return.
        #expect(joins.count == returns.count + 1)
        for (left, back) in zip(returns, joins.dropFirst()) { #expect(back - left <= 1) }
        #expect(world.offline <= 45)
        #expect(world.ssid == "Phone")
    }
    @Test func aRepairedPrimaryClearsTheBackoffOnlyAfterItLasts() {
        var world = World(homeInternet: false)
        world.run(until: 300)
        #expect(world.times(.connectPrimary).count == 1)
        world.homeInternet = true
        world.run(until: 1000)
        #expect(world.times(.connectPrimary).count == 2)
        // It fails again within ten minutes: the next pause is the second one.
        world.homeInternet = false
        world.run(until: 1100)
        #expect(world.ssid == "Phone")
        #expect(world.policy.returnAfter - world.now > 1500)
        world.homeInternet = true
        world.run(until: 4000)
        #expect(world.ssid == "Home")
        // After a stay that lasted, a new failure starts from the short pause.
        world.homeInternet = false
        world.run(until: 4200)
        #expect(world.policy.returnAfter - world.now <= 600)
    }
    @Test func wakeAndTaskChangesKeepOwnershipAndBackoff() {
        var world = World(homeInternet: false)
        world.run(until: 300)
        let returnAfter = world.policy.returnAfter
        world.policy.resetAttempts()
        world.active = false; world.run(until: 330); world.active = true
        #expect(world.policy.ownsHotspot)
        #expect(world.policy.returnAfter == returnAfter)
        world.run(until: returnAfter - 10)
        #expect(world.times(.connectPrimary).count == 1)
    }
    @Test func aReturnThatCannotAssociateAlsoBacksOff() {
        var policy = ownedHotspot(at: 0)
        policy.completed(.connectPrimary, connected: false, internet: false, now: 200)
        #expect(policy.ownsHotspot)
        #expect(policy.returnAfter == 800)
        #expect(!policy.wantsPrimaryScan(now: 700))
        #expect(policy.wantsPrimaryScan(now: 740))
    }
    @Test func aDeadHotspotDoesNotWaitForTheBackoff() {
        var world = World(homeInternet: false)
        world.run(until: 300)
        world.homeInternet = true; world.phoneInternet = false
        world.run(until: 520)
        #expect(world.ssid == "Home")
        #expect(world.now < world.policy.returnAfter)
    }
    @Test func attemptsRestartOnceTheHotspotHasInternet() {
        var policy = FallbackPolicy()
        for time in stride(from: 0.0, through: 80, by: 10) { _ = observe(&policy, ssid: nil, internet: false, home: false, at: time) }
        #expect(policy.attempts == 3)
        policy.completed(.connectHotspot, connected: true, internet: false, now: 85)
        #expect(policy.attempts == 3)
        _ = observe(&policy, ssid: "Phone", internet: true, at: 90)
        #expect(policy.attempts == 0)
    }

    // MARK: 3. Offline with work active never goes quiet

    @Test func hotspotIsRetriedForAsLongAsWorkIsActive() {
        var world = World(homeVisible: false, phoneVisible: false)
        world.run(until: 2 * 3600)
        let joins = world.times(.connectHotspot)
        #expect(joins[0] == 10)
        for (first, next) in zip(joins, joins.dropFirst()) { #expect((30...60).contains(next - first)) }
        #expect(world.now - joins.last! <= 60)
        world.phoneVisible = true
        world.run(until: 2 * 3600 + 70)
        #expect(world.ssid == "Phone")
        world.active = false; world.phoneVisible = false
        let count = world.switches.count
        world.run(until: 3 * 3600)
        #expect(world.switches.count == count)
    }
    @Test func theHotspotIsRetriedEvenWithoutAKnownPrimary() {
        var policy = FallbackPolicy()
        _ = policy.observe(active: true, internet: true, currentSSID: "Phone", primary: "", hotspot: "Phone", primaryVisible: nil, now: 0)
        _ = policy.observe(active: true, internet: false, currentSSID: nil, primary: "", hotspot: "Phone", primaryVisible: nil, now: 10)
        let action = policy.observe(active: true, internet: false, currentSSID: nil, primary: "", hotspot: "Phone", primaryVisible: nil, now: 20)
        #expect(action == .connectHotspot)
    }

    // MARK: 4. Calls that never return

    @Test func blockedCallsReleaseTheCallerAndDoNotPileUp() async throws {
        let gate = DispatchSemaphore(value: 0), log = Log()
        let start = Date()
        for _ in 0..<3 {
            await #expect(throws: BoundedCall.TimedOut.self) {
                try await BoundedCall.run(seconds: 0.1) { call -> Int in gate.wait(); log.add(call.expired); return 1 }
            }
        }
        #expect(Date().timeIntervalSince(start) < 5)
        // With three threads already lost, another call is refused without running.
        await #expect(throws: BoundedCall.TimedOut.self) { try await BoundedCall.run(seconds: 5) { _ in log.add(false) } }
        for _ in 0..<3 { gate.signal() }
        for _ in 0..<500 where log.values.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(log.values == [true, true, true])
        try await Task.sleep(for: .milliseconds(50))
        #expect(try await BoundedCall.run(seconds: 5) { call in call.expired ? 0 : 2 } == 2)
        await #expect(throws: CocoaError.self) { try await BoundedCall.run(seconds: 5) { _ -> Int in throw CocoaError(.featureUnsupported) } }
    }

    // MARK: 6. Names

    // MARK: Found in review

    /// The menu drops the old Wi-Fi first and the iPhone can take half a minute to answer.
    @Test func aSlowManualJoinIsNotTakenOver() {
        for phase in stride(from: 0.0, to: 10, by: 1) {
            for length in stride(from: 5.0, through: 35, by: 5) {
                // The moment to change by hand is when home has just lost the Internet.
                for offlineBefore in [0.0, 5, 15, 25] {
                    for strong in [true, false] {
                        var world = World(); world.now = phase; world.homeStrong = strong
                        world.run(until: 100 - offlineBefore)
                        world.homeInternet = offlineBefore == 0
                        world.run(until: 100)
                        world.ssid = nil
                        world.run(until: 100 + length)
                        world.ssid = "Phone"
                        world.run(until: 3600)
                        #expect(world.switches.isEmpty, "fase \(phase), \(length) s, \(offlineBefore) s sem Internet")
                        #expect(world.ssid == "Phone")
                    }
                }
            }
        }
    }
    @Test func aPrimaryInReachThatNeverComesBackStillEndsOnTheHotspot() {
        var world = World()
        world.run(until: 60)
        world.ssid = nil
        world.run(until: 130)
        #expect(world.times(.connectHotspot).first.map { $0 >= 105 && $0 <= 120 } == true)
    }
    @Test func theTimeOfflineOnTheHotspotDoesNotCountAgainstHome() {
        var policy = FallbackPolicy()
        for time in stride(from: 100.0, to: 200, by: 10) { _ = observe(&policy, ssid: "Phone", internet: false, at: time) }
        #expect(observe(&policy, ssid: "Home", internet: false, at: 200) == .none)
        #expect(observe(&policy, ssid: "Home", internet: false, at: 230) == .connectHotspot)
    }
    @Test func aReturnThatLosesBothNetworksRecoversAtOnce() {
        var policy = ownedHotspot(at: 0)
        policy.completed(.connectPrimary, connected: false, internet: false, now: 300)
        #expect(observe(&policy, ssid: nil, internet: false, at: 301) == .connectHotspot)
    }
    @Test func aHotspotWithoutDataSendsTheMacHomeSoon() {
        var world = World(); world.phoneInternet = false
        world.run(until: 60); world.homeInternet = false
        world.run(until: 105); world.homeInternet = true
        world.run(until: 600)
        #expect(world.ssid == "Home")
        #expect(world.offline <= 80)
    }
    @Test func aWeakPrimaryIsWorthLeavingOnlyADeadHotspot() {
        for data in [true, false] {
            var world = World(); world.homeStrong = false; world.phoneInternet = data
            world.run(until: 60); world.homeInternet = false
            world.run(until: 120); world.homeInternet = true
            world.run(until: 1800)
            #expect(world.ssid == (data ? "Phone" : "Home"))
            #expect(world.offline <= 80)
        }
    }
    @Test func aHotspotThatRunsOutOfDataIsLeftForAWeakPrimary() {
        var world = World(); world.homeStrong = false
        world.run(until: 60); world.homeInternet = false
        world.run(until: 300); world.homeInternet = true
        world.run(until: 3600)
        #expect(world.ssid == "Phone")
        world.phoneInternet = false
        world.run(until: 3700)
        #expect(world.ssid == "Home")
    }
    @Test func aFailedReturnGoesStraightBackOnlyToAHotspotThatWorked() {
        for data in [true, false] {
            var policy = FallbackPolicy()
            _ = observe(&policy, ssid: "Home", internet: false, at: 0)
            #expect(observe(&policy, ssid: "Home", internet: false, at: 30) == .connectHotspot)
            policy.completed(.connectHotspot, connected: true, internet: true, now: 35)
            for time in stride(from: 40.0, through: 200, by: 10) { _ = observe(&policy, ssid: "Phone", internet: data, at: time) }
            policy.completed(.connectPrimary, connected: false, internet: false, now: 205)
            let first = observe(&policy, ssid: nil, internet: false, at: 206)
            let second = observe(&policy, ssid: nil, internet: false, at: 216)
            #expect((first == .connectHotspot) == data)
            #expect(second == .none)
        }
    }
    @Test func anAbandonedSwitchDoesNotDelayTheNextOne() {
        var policy = FallbackPolicy()
        _ = observe(&policy, ssid: "Home", internet: false, at: 0)
        #expect(observe(&policy, ssid: "Home", internet: false, at: 30) == .connectHotspot)
        policy.abandoned()
        #expect(observe(&policy, ssid: nil, internet: false, home: false, at: 36) == .none)
        #expect(observe(&policy, ssid: nil, internet: false, home: false, at: 46) == .connectHotspot)
    }
    @Test func withBothNetworksOfflineTheMacWaitsAtHome() {
        var world = World(); world.homeInternet = false; world.phoneInternet = false
        world.run(until: 3600)
        #expect(world.times(.connectHotspot).count <= 9)
        #expect(world.ssid == "Home")
        world.homeInternet = true
        let before = world.offline
        world.run(until: 3700)
        #expect(world.offline == before)
    }
    @Test func aJoinThatFinishesLateStillBelongsToTheApp() {
        var policy = FallbackPolicy()
        for time in [0.0, 30] { _ = observe(&policy, ssid: "Home", internet: false, at: time) }
        policy.completed(.connectHotspot, connected: false, internet: false, now: 60)
        _ = observe(&policy, ssid: "Phone", internet: true, at: 62)
        policy.joinedLate(now: 62.2)
        #expect(policy.ownsHotspot)
        #expect(observe(&policy, ssid: "Phone", internet: true, at: 72) == .none)
        #expect(policy.ownsHotspot)
    }

    @Test func namesMatchDespiteApostrophesAndSpaces() {
        #expect(WiFiOriginPolicy.matches("Alex’s iPhone", " Alex's iPhone "))
        #expect(WiFiOriginPolicy.matches("Alex’s\u{00A0}iPhone", "Alex‘s iPhone\u{00A0}"))
        #expect(!WiFiOriginPolicy.matches("Home-1234", "Home-1234-5G"))
        #expect(!WiFiOriginPolicy.matches("Phone", "phone"))
        #expect(!WiFiOriginPolicy.matches(nil, "Phone"))
        #expect(!WiFiOriginPolicy.matches(" ", ""))
    }
    @Test func theHotspotNeverBecomesTheReturnNetwork() {
        #expect(WiFiOriginPolicy.origin(currentSSID: "Alex’s iPhone", hotspotSSID: "Alex's iPhone", previous: "Home") == "Home")
        #expect(WiFiOriginPolicy.origin(currentSSID: "Phone", hotspotSSID: "Ph", previous: "Home", hotspotSettled: false) == "Home")
        #expect(WiFiOriginPolicy.origin(currentSSID: "Phone", hotspotSSID: "Phone", previous: "Phone") == "")
        #expect(WiFiOriginPolicy.origin(currentSSID: nil, hotspotSSID: "Phone", previous: "Phone") == "")
        #expect(WiFiOriginPolicy.origin(currentSSID: "Office", hotspotSSID: "Phone", previous: "Phone") == "Office")
    }
    @Test func aDifferentApostropheStillCountsAsTheHotspot() {
        var policy = FallbackPolicy()
        for time in stride(from: 0.0, through: 600, by: 10) {
            let action = policy.observe(active: true, internet: true, currentSSID: "Alex’s iPhone", primary: "Home", hotspot: "Alex's iPhone", primaryVisible: true, now: time)
            #expect(action == .none)
        }
        #expect(!policy.manuallySuspended)
    }

    // MARK: 7. Confirmation time

    @Test func aSlowWiFiGetsMoreTimeThanAMissingOne() {
        for (ssid, delay) in [("Home", 30.0), (nil, 8)] as [(String?, Double)] {
            var policy = FallbackPolicy()
            #expect(observe(&policy, ssid: ssid, internet: false, home: false, at: 0) == .none)
            #expect(observe(&policy, ssid: ssid, internet: false, home: false, at: delay - 1) == .none)
            #expect(observe(&policy, ssid: ssid, internet: false, home: false, at: delay) == .connectHotspot)
        }
        var policy = FallbackPolicy()
        for time in stride(from: 0.0, through: 600, by: 10) {
            #expect(observe(&policy, ssid: "Home", internet: time.truncatingRemainder(dividingBy: 30) == 0, at: time) == .none)
        }
    }

    // MARK: Battery

    @Test func scansForThePrimaryStayRare() {
        var world = World(homeVisible: false)
        world.run(until: 3600)
        #expect((30...60).contains(world.scans))
        var dead = World(homeInternet: false)
        dead.run(until: 300)
        dead.scans = 0
        dead.run(until: dead.policy.returnAfter - 70)
        #expect(dead.scans == 0)
    }

    private func observe(_ policy: inout FallbackPolicy, ssid: String?, internet: Bool, home: Bool? = nil, at now: Double) -> FallbackAction {
        policy.observe(active: true, internet: internet, currentSSID: ssid, primary: "Home", hotspot: "Phone", primaryVisible: home, now: now)
    }
    private func ownedHotspot(at now: Double) -> FallbackPolicy {
        var policy = FallbackPolicy()
        policy.completed(.connectHotspot, connected: true, internet: true, now: now)
        return policy
    }
}
private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [Bool] = []
    var values: [Bool] { lock.withLock { entries } }
    func add(_ value: Bool) { lock.withLock { entries.append(value) } }
}
