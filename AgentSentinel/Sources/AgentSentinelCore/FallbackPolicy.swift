import Foundation

public enum FallbackAction: Equatable, Sendable { case none, connectHotspot, connectPrimary }

public struct FallbackPolicy: Sendable {
    public private(set) var failedSince: TimeInterval?
    public private(set) var primarySeenSince: TimeInterval?
    public private(set) var lastSwitch = -Double.infinity
    public private(set) var attempts = 0
    public private(set) var manuallySuspended = false
    private var lastObservedSSID: String?
    private var expectedSSID: String?
    public init() {}
    public mutating func resetAttempts() { attempts = 0; failedSince = nil; manuallySuspended = false }
    public mutating func observe(active: Bool, internet: Bool, currentSSID: String?, primary: String, hotspot: String, primaryVisible: Bool, now: TimeInterval) -> FallbackAction {
        if !active { failedSince = nil; primarySeenSince = nil; attempts = 0; manuallySuspended = false; lastObservedSSID = currentSSID; return .none }
        if let expectedSSID, currentSSID == expectedSSID { self.expectedSSID = nil }
        if let currentSSID, let previous = lastObservedSSID, currentSSID != previous,
           currentSSID != expectedSSID, currentSSID != hotspot, currentSSID != primary { manuallySuspended = true }
        lastObservedSSID = currentSSID
        guard !manuallySuspended, !primary.isEmpty, !hotspot.isEmpty, primary != hotspot else { return .none }
        if currentSSID == hotspot {
            failedSince = nil
            if primaryVisible { if primarySeenSince == nil { primarySeenSince = now } }
            else { primarySeenSince = nil }
            if let seen = primarySeenSince, now - seen >= 60, now - lastSwitch >= 120 {
                expectedSSID = primary; lastSwitch = now; primarySeenSince = nil
                return .connectPrimary
            }
            return .none
        }
        primarySeenSince = nil
        if internet { failedSince = nil; attempts = 0; return .none }
        if failedSince == nil { failedSince = now }
        // A phone may only become reachable after leaving the building. Resume
        // a bounded retry batch after cooling down instead of giving up forever.
        if attempts >= 3, now - lastSwitch >= 300 { attempts = 0 }
        guard now - (failedSince ?? now) >= 8, attempts < 3, now - lastSwitch >= Double(max(1, attempts)) * 30 else { return .none }
        attempts += 1; expectedSSID = hotspot; lastSwitch = now
        return .connectHotspot
    }
}
