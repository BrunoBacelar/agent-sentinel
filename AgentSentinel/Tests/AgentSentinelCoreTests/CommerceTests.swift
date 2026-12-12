import Foundation
import CryptoKit
import Testing
@testable import AgentSentinelCore

struct CommerceTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let installation = UUID().uuidString
    func receipt(_ key: P256.Signing.PrivateKey, plan: String = "trial", end: Double? = 1_800_604_800) throws -> SignedLicenseReceipt {
        var claims: [String: Any] = ["v": 1, "aud": "agent-sentinel", "plan": plan, "installation_id": installation, "issued_at": start.timeIntervalSince1970,
            "organization_id": "org", "benefit_id": "benefit", "activation_id": "activation", "license_id": "license"]
        if let end { claims["valid_until"] = end }
        func b64(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
        let payload = b64(try JSONSerialization.data(withJSONObject: claims))
        return SignedLicenseReceipt(payload: payload, signature: b64(try key.signature(for: Data(payload.utf8)).rawRepresentation))
    }
    @Test func signedProofRejectsTamperingWrongDeviceAndExpiry() throws {
        let key = P256.Signing.PrivateKey()
        let proof = try receipt(key)
        #expect(try ReceiptVerifier.verify(proof, publicKey: key.publicKey.x963Representation, installationID: installation, now: start).plan == .trial)
        #expect(throws: (any Error).self) { try ReceiptVerifier.verify(proof, publicKey: key.publicKey.x963Representation, installationID: "another", now: start) }
        #expect(throws: (any Error).self) { try ReceiptVerifier.verify(proof, publicKey: key.publicKey.x963Representation, installationID: installation, now: start.addingTimeInterval(604800)) }
        var tampered = proof; tampered.payload += "A"
        #expect(throws: (any Error).self) { try ReceiptVerifier.verify(tampered, publicKey: key.publicKey.x963Representation, installationID: installation, now: start) }
        #expect(throws: (any Error).self) { try ReceiptVerifier.verify(proof, publicKey: P256.Signing.PrivateKey().publicKey.x963Representation, installationID: installation, now: start) }
    }
    @Test func annualCannotGrantUnlimitedOfflineAndLifetimeCan() throws {
        let key = P256.Signing.PrivateKey()
        #expect(throws: (any Error).self) { try ReceiptVerifier.verify(receipt(key, plan: "annual", end: nil), publicKey: key.publicKey.x963Representation, installationID: installation, now: start) }
        #expect(throws: (any Error).self) { try ReceiptVerifier.verify(receipt(key, plan: "annual", end: start.timeIntervalSince1970 + 604802), publicKey: key.publicKey.x963Representation, installationID: installation, now: start) }
        let lifetime = try receipt(key, plan: "lifetime", end: nil)
        #expect(try ReceiptVerifier.verify(lifetime, publicKey: key.publicKey.x963Representation, installationID: installation, now: start.addingTimeInterval(10 * 365 * 86400)).expiration == nil)
    }
    func sessions(_ ids: [String], at: Date? = nil) -> [AgentSession] {
        var registry = SessionRegistry()
        for id in ids { registry.apply(AgentEvent(agent: "Codex", sessionID: id, state: .working, timestamp: at ?? start), now: at ?? start) }
        return Array(registry.sessions.values)
    }
    @Test func expirationKeepsOnlyAdmittedRunAndDoesNotExtendAcrossRestarts() throws {
        var gate = CommercialAccessGate()
        #expect(gate.eligible(sessions(["old"]), unlocked: true, now: start).count == 1)
        let expiry = start.addingTimeInterval(10)
        #expect(gate.eligible(sessions(["old", "new"]), unlocked: false, now: expiry).map(\.id) == ["Codex:old"])
        gate = try JSONDecoder().decode(CommercialAccessGate.self, from: JSONEncoder().encode(gate))
        #expect(gate.eligible(sessions(["old", "new"]), unlocked: false, now: expiry.addingTimeInterval(86399)).count == 1)
        #expect(gate.eligible(sessions(["old", "new"]), unlocked: false, now: expiry.addingTimeInterval(86400)).isEmpty)
    }
    @Test func reusedSessionIDIsNewWorkAndSafetyStillOverridesGrace() {
        var gate = CommercialAccessGate()
        _ = gate.eligible(sessions(["same"]), unlocked: true, now: start)
        let nextRun = start.addingTimeInterval(5)
        #expect(gate.eligible(sessions(["same"], at: nextRun), unlocked: false, now: nextRun).isEmpty)
        _ = gate.eligible(sessions(["other"]), unlocked: true, now: start)
        let admitted = gate.eligible(sessions(["other"]), unlocked: false, now: nextRun)
        var input = PolicyInput(); input.onBattery = true; input.batteryPercent = 10
        #expect(PolicyEngine.evaluate(sessions: admitted, input: input, now: nextRun).reason == .lowBattery)
        input.criticalThermalState = true
        #expect(PolicyEngine.evaluate(sessions: admitted, input: input, now: nextRun).reason == .thermal)
    }
}
