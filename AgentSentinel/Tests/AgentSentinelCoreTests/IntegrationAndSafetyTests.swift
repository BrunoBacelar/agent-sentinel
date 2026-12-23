import Foundation
import Testing
@testable import AgentSentinelCore

struct IntegrationAndSafetyTests {
    func fixture(_ body: (URL, IntegrationManager) throws -> Void) throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try body(home, IntegrationManager(home: home, cli: URL(fileURLWithPath: "/usr/bin/true")))
    }
    @Test func setupPreservesOtherHooksAndSettingsAndIsIdempotent() throws {
        try fixture { home, manager in
            let config = manager.configURL(.claude)
            try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            let original = Data(#"{"env":{"EXAMPLE":"preserve"},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo existing"}]}]}}"#.utf8)
            try original.write(to: config)
            try manager.configure(.claude)
            let first = try Data(contentsOf: config)
            try manager.configure(.claude)
            #expect(try Data(contentsOf: config) == first)
            let object = try JSONSerialization.jsonObject(with: first) as! [String: Any]
            #expect((object["env"] as? [String:String])?["EXAMPLE"] == "preserve")
            #expect(String(data: first, encoding: .utf8)!.contains("echo existing"))
            let backups = home.appendingPathComponent("Library/Application Support/AgentSentinel/Backups")
            #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).count == 1)
            try manager.remove(.claude)
            let removed = try Data(contentsOf: config)
            #expect(!String(data: removed, encoding: .utf8)!.contains("agent-sentinel-v1"))
            #expect(String(data: removed, encoding: .utf8)!.contains("echo existing"))
        }
    }
    /// An update can add or drop events. Hooks from another version show as not configured, but can still be removed.
    @Test func hooksFromAnotherVersionAreNotConfiguredButCanBeRemoved() throws {
        try fixture { _, manager in
            func state(_ agent: AgentKind) -> DetectedAgent { manager.detect().first { $0.id == agent }! }
            func configured(_ agent: AgentKind) -> Bool { state(agent).configured }
            for agent in AgentKind.allCases {
                #expect(!configured(agent))
                try manager.configure(agent)
                #expect(configured(agent))
                let url = manager.configURL(agent)
                var object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
                var hooks = object["hooks"] as! [String: Any]
                hooks.removeValue(forKey: agent.events[2]); object["hooks"] = hooks
                try JSONSerialization.data(withJSONObject: object).write(to: url)
                #expect(!configured(agent) && state(agent).hasHooks)
                try manager.configure(agent)
                #expect(configured(agent))
                hooks[agent.events[2]] = hooks[agent.events[0]]; hooks["Retired"] = hooks[agent.events[0]]; object["hooks"] = hooks
                try JSONSerialization.data(withJSONObject: object).write(to: url)
                #expect(!configured(agent) && state(agent).hasHooks)
                try manager.remove(agent)
                #expect(!configured(agent) && !state(agent).hasHooks)
            }
        }
    }
    @Test func cursorSchemaAndRemoval() throws {
        try fixture { _, manager in
            try manager.configure(.cursor)
            let data = try Data(contentsOf: manager.configURL(.cursor))
            let object = try JSONSerialization.jsonObject(with: data) as! [String:Any]
            #expect(object["version"] as? Int == 1)
            let hooks = object["hooks"] as! [String:Any]
            #expect((hooks["stop"] as? [[String:Any]])?.first?["command"] is String)
            try manager.remove(.cursor)
            let removed = try JSONSerialization.jsonObject(with: Data(contentsOf: manager.configURL(.cursor))) as! [String:Any]
            #expect((removed["hooks"] as! [String:Any]).isEmpty)
        }
    }
    @Test func malformedConfigurationIsNeverOverwritten() throws {
        try fixture { _, manager in
            let config = manager.configURL(.codex)
            try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            let malformed = Data("not json".utf8); try malformed.write(to: config)
            #expect(throws: (any Error).self) { try manager.configure(.codex) }
            #expect(try Data(contentsOf: config) == malformed)
        }
    }
    @Test func symbolicConfigurationIsRejected() throws {
        try fixture { home, manager in
            let config = manager.configURL(.claude)
            try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            let other = home.appendingPathComponent("other.json"); try Data("{}".utf8).write(to: other)
            try FileManager.default.createSymbolicLink(at: config, withDestinationURL: other)
            #expect(throws: (any Error).self) { try manager.configure(.claude) }
            #expect(try Data(contentsOf: other) == Data("{}".utf8))
        }
    }
    @Test func helperLeaseExpiresWithMonotonicTimeAndSafetyWins() {
        var lease = HoldLease()
        lease.renew(enabled: true, minimumBattery: 20, uptime: 100)
        #expect(lease.shouldHold(uptime: 144, battery: 60, onBattery: true, critical: false))
        #expect(!lease.shouldHold(uptime: 145, battery: 60, onBattery: true, critical: false))
        #expect(!lease.shouldHold(uptime: 101, battery: 20, onBattery: true, critical: false))
        #expect(!lease.shouldHold(uptime: 101, battery: 60, onBattery: false, critical: true))
        lease.renew(enabled: false, minimumBattery: 20, uptime: 102)
        #expect(!lease.shouldHold(uptime: 103, battery: 60, onBattery: true, critical: false))
    }
    @Test func shortNetworkFailuresAndInactiveWorkNeverSwitch() {
        var policy = FallbackPolicy()
        let outcome1 = policy.observe(active: true, internet: false, currentSSID: "Home", primary: "Home", hotspot: "Phone", primaryVisible: false, now: 0)
        #expect(outcome1 == .none)
        let outcome2 = policy.observe(active: true, internet: false, currentSSID: "Home", primary: "Home", hotspot: "Phone", primaryVisible: false, now: 7)
        #expect(outcome2 == .none)
        let outcome3 = policy.observe(active: false, internet: false, currentSSID: "Home", primary: "Home", hotspot: "Phone", primaryVisible: false, now: 10)
        #expect(outcome3 == .none)
    }
    @Test func manualNetworkChoiceSuspendsAutomation() {
        var policy = FallbackPolicy()
        _ = policy.observe(active: true, internet: true, currentSSID: "Home", primary: "Home", hotspot: "Phone", primaryVisible: false, now: 0)
        let outcome8 = policy.observe(active: true, internet: false, currentSSID: "Cafe", primary: "Home", hotspot: "Phone", primaryVisible: false, now: 100)
        #expect(outcome8 == .none)
        #expect(policy.manuallySuspended)
    }
}
