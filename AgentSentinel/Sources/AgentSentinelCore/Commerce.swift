import Foundation
import CryptoKit

public enum LicensePlan: String, Codable, Sendable { case trial, lifetime, annual }
public struct SignedLicenseReceipt: Codable, Sendable {
    public var payload: String
    public var signature: String
    public init(payload: String, signature: String) { self.payload = payload; self.signature = signature }
}
public struct LicenseClaims: Codable, Sendable {
    public var v: Int
    public var aud: String
    public var plan: LicensePlan
    public var installation_id: String
    public var issued_at: TimeInterval
    public var valid_until: TimeInterval?
    public var organization_id: String?
    public var benefit_id: String?
    public var activation_id: String?
    public var license_id: String?
    public var expiration: Date? { valid_until.map(Date.init(timeIntervalSince1970:)) }
}
public enum ReceiptFailure: Error { case malformed, signature, wrongInstallation, expired, invalidClaims }
public enum ReceiptVerifier {
    public static func decodeBase64URL(_ string: String) -> Data? {
        let base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
    }
    public static func verify(_ receipt: SignedLicenseReceipt, publicKey: Data, installationID: String, now: Date = Date()) throws -> LicenseClaims {
        guard receipt.payload.count <= 16384, let bytes = decodeBase64URL(receipt.payload), let signatureData = decodeBase64URL(receipt.signature), signatureData.count == 64 else { throw ReceiptFailure.malformed }
        let key = try P256.Signing.PublicKey(x963Representation: publicKey)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: signatureData)
        guard key.isValidSignature(signature, for: Data(receipt.payload.utf8)) else { throw ReceiptFailure.signature }
        let claims = try JSONDecoder().decode(LicenseClaims.self, from: bytes)
        guard claims.installation_id == installationID else { throw ReceiptFailure.wrongInstallation }
        let timestamp = now.timeIntervalSince1970
        guard claims.v == 1, claims.aud == "agent-sentinel", claims.issued_at.isFinite, claims.issued_at <= timestamp + 300 else { throw ReceiptFailure.invalidClaims }
        if let end = claims.valid_until { guard end.isFinite, end > timestamp else { throw ReceiptFailure.expired } }
        if claims.plan == .trial || claims.plan == .annual {
            guard let end = claims.valid_until, end > claims.issued_at, end <= claims.issued_at + 7 * 86400 + 1 else { throw ReceiptFailure.invalidClaims }
        }
        if claims.plan != .trial {
            guard claims.organization_id?.isEmpty == false, claims.benefit_id?.isEmpty == false,
                  claims.activation_id?.isEmpty == false, claims.license_id?.isEmpty == false else { throw ReceiptFailure.invalidClaims }
        }
        return claims
    }
}

/// Admission is separate from energy safety. Losing a license cannot admit new work,
/// and never grants an indefinite hold to work admitted before expiry.
public struct CommercialAccessGate: Codable, Equatable, Sendable {
    private var admitted: [String: Date] = [:]
    private var previouslyUnlocked = false
    private var graceEndsAt: Date?
    public init() {}
    public mutating func eligible(_ sessions: [AgentSession], unlocked: Bool, now: Date) -> [AgentSession] {
        let running = sessions.filter { $0.state == .working || $0.state == .waiting }
        let identities = Dictionary(uniqueKeysWithValues: running.map { ($0.id, $0.startedAt) })
        admitted = admitted.filter { identities[$0.key] == $0.value }
        if unlocked {
            previouslyUnlocked = true; graceEndsAt = nil
            for session in running { admitted[session.id] = session.startedAt }
            return sessions
        }
        if previouslyUnlocked { previouslyUnlocked = false; graceEndsAt = now.addingTimeInterval(24 * 3600) }
        guard let end = graceEndsAt, now < end else { admitted.removeAll(); return [] }
        return running.filter { admitted[$0.id] == $0.startedAt }
    }
}

/// Persist the greatest observed wall-clock instant; ordinary offline ticks count too.
public struct LicenseClock: Codable, Sendable {
    public private(set) var greatestSeen: Date
    public init(greatestSeen: Date) { self.greatestSeen = greatestSeen }
    public mutating func observe(_ date: Date) -> Bool {
        let valid = date >= greatestSeen.addingTimeInterval(-300)
        greatestSeen = max(greatestSeen, date)
        return valid
    }
}
