import Foundation

public enum FallbackAction: Equatable, Sendable { case none, connectHotspot, connectPrimary }

public struct FallbackPolicy: Sendable {
    public private(set) var failedSince: TimeInterval?
    public private(set) var primarySeenSince: TimeInterval?
    public private(set) var lastSwitch = -Double.infinity
    public private(set) var attempts = 0
    public private(set) var manuallySuspended = false
    /// True only while on a hotspot this app joined by itself. Any other stay belongs to the user.
    public private(set) var ownsHotspot = false
    /// Earliest next return to the primary after one that failed.
    public private(set) var returnAfter = -Double.infinity
    private var userChoseHotspot = false
    private var returnFailures = 0
    private var returnedAt: TimeInterval?
    private var returnVerified = false
    private var lastPrimaryScan = -Double.infinity
    private var lastObservedSSID: String?
    private var lastNamedSSID: String?
    /// A return that never associated left the Mac without any network, after leaving a hotspot that worked.
    private var recoverAtOnce = false
    /// Consecutive joins of the hotspot that brought no Internet.
    private var deadHotspots = 0
    /// It never had Internet, or has been without it for 30 s.
    public func hotspotUseless(now: TimeInterval) -> Bool { failedSince.map { deadHotspots > 0 || now - $0 >= 30 } ?? false }
    public init() {}

    /// Starts a new batch of attempts. Ownership and the return backoff survive on
    /// purpose: this runs on every wake and every time the agents start or stop.
    public mutating func resetAttempts() { attempts = 0; failedSince = nil; manuallySuspended = false; deadHotspots = 0 }

    /// Scanning costs battery, so look for the primary only when the answer can change the next step.
    public func wantsPrimaryScan(now: TimeInterval) -> Bool {
        if !ownsHotspot { return lastObservedSSID == nil && failedSince != nil }
        return now >= returnDue(now: now) - 60 && now - lastPrimaryScan >= (primarySeenSince == nil && !hotspotUseless(now: now) ? 60 : 30)
    }

    /// `primaryVisible` is nil when no scan was made. A weak primary counts as near, but a hotspot
    /// that works is not left for it: that is what walking out of the house looks like.
    public mutating func observe(active: Bool, internet: Bool, currentSSID: String?, primary: String, hotspot: String, primaryVisible: Bool?, primaryStrong: Bool = true, now: TimeInterval) -> FallbackAction {
        let onHotspot = WiFiOriginPolicy.matches(currentSSID, hotspot)
        let onPrimary = WiFiOriginPolicy.matches(currentSSID, primary)
        if onHotspot {
            if !ownsHotspot { userChoseHotspot = true }
        } else if currentSSID != nil {
            ownsHotspot = false; userChoseHotspot = false
        } else if !active || !internet {
            // Whoever joins the hotspot after this gap, it was not this app.
            // With Internet still working macOS is only failing to report the name.
            ownsHotspot = false
        }
        if let currentSSID {
            // Each network gets its own patience; the time another one was offline does not count.
            if let lastNamedSSID, !WiFiOriginPolicy.matches(currentSSID, lastNamedSSID) { failedSince = nil }
            lastNamedSSID = currentSSID
        } else if lastObservedSSID != nil { failedSince = nil }
        defer { lastObservedSSID = currentSSID }
        if !active { failedSince = nil; primarySeenSince = nil; recoverAtOnce = false; attempts = 0; manuallySuspended = false; return .none }
        if let currentSSID, let previous = lastObservedSSID, !onHotspot, !onPrimary,
           !WiFiOriginPolicy.matches(currentSSID, previous) { manuallySuspended = true }
        guard !manuallySuspended, !WiFiOriginPolicy.canonical(hotspot).isEmpty else { return .none }
        if internet {
            failedSince = nil; attempts = 0; recoverAtOnce = false
            if onHotspot { deadHotspots = 0 }
        } else if failedSince == nil { failedSince = now }

        if onHotspot {
            returnedAt = nil; recoverAtOnce = false
            guard ownsHotspot, !primary.isEmpty, !WiFiOriginPolicy.matches(primary, hotspot) else { primarySeenSince = nil; return .none }
            if let primaryVisible {
                lastPrimaryScan = now
                primarySeenSince = primaryVisible && (primaryStrong || hotspotUseless(now: now)) ? primarySeenSince ?? now : nil
            }
            guard primaryVisible != nil, let seen = primarySeenSince, hotspotUseless(now: now) || now - seen >= 60, now >= returnDue(now: now) else { return .none }
            lastSwitch = now; primarySeenSince = nil
            return .connectPrimary
        }

        primarySeenSince = nil
        // Only a return that lasted proves the primary is healthy again.
        if let returned = returnedAt, now - returned >= 600 { returnedAt = nil; returnFailures = 0 }
        guard let failedSince else { returnVerified = true; return .none }
        let hurry = deadHotspots == 0 && (recoverAtOnce || returnedAt != nil && !returnVerified)
        // An associated Wi-Fi may only be slow. Without any SSID there is nothing to wait for, unless the
        // primary may still be in reach: then somebody is changing networks, or macOS is about to rejoin it.
        let alone = primary.isEmpty || primaryVisible == false
        guard hurry || now - failedSince >= (currentSSID != nil ? 30 : alone ? 8 : 45) else { return .none }
        if returnedAt != nil { delayNextReturn(now: now) }
        // A phone may start broadcasting late, so never stop trying. Observations
        // come every 10 s, which keeps the real spacing between 30 and 60 s.
        let spacing: TimeInterval = attempts == 0 ? 0 : attempts < 5 ? 30 : 50
        // With both networks offline, wait on the primary: its recovery is noticed there within 10 s.
        let pause = currentSSID == nil ? spacing : max(spacing, [0, 120, 300, 600][min(deadHotspots, 3)])
        guard hurry || now - lastSwitch >= pause else { return .none }
        attempts += 1; lastSwitch = now; recoverAtOnce = false
        return .connectHotspot
    }

    /// Reports what a requested switch achieved. Ownership comes only from here:
    /// inferring it from the request would claim a hotspot the user joined after a failed attempt.
    public mutating func completed(_ action: FallbackAction, connected: Bool, internet: Bool, now: TimeInterval) {
        switch action {
        case .none: break
        case .connectHotspot:
            guard connected else { return }
            ownsHotspot = !userChoseHotspot; failedSince = nil
            if internet { attempts = 0; deadHotspots = 0 } else { deadHotspots += 1 }
        case .connectPrimary:
            guard connected else { delayNextReturn(now: now); recoverAtOnce = !hotspotUseless(now: now); return }
            ownsHotspot = false; failedSince = nil; returnedAt = now; returnVerified = internet
        }
    }

    /// The network changed under the scan and nothing was tried, so the next attempt does not wait for this one.
    public mutating func abandoned() { attempts = 0 }

    /// The app's own association finished after its deadline, when it had already been reported as failed.
    public mutating func joinedLate(now: TimeInterval) { ownsHotspot = true; userChoseHotspot = false; failedSince = nil; lastSwitch = now }

    /// With the hotspot itself offline, waiting out the backoff would protect nothing.
    private func returnDue(now: TimeInterval) -> TimeInterval {
        hotspotUseless(now: now) ? lastSwitch + (returnFailures == 0 ? 20 : 120) : max(lastSwitch + 120, returnAfter)
    }
    private mutating func delayNextReturn(now: TimeInterval) {
        returnAfter = now + [600, 1800, 3600][min(returnFailures, 2)]
        returnFailures += 1; returnedAt = nil
    }
}

/// Runs a blocking system call on its own thread and stops waiting for it after a
/// deadline. The result of a call that outlives the deadline is discarded.
public final class BoundedCall: @unchecked Sendable {
    public struct TimedOut: CustomNSError {
        public static let errorDomain = "AgentSentinel.Timeout"
        public init() {}
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stuck = 0
    private static let timers = DispatchQueue(label: "local.agentsentinel.deadlines")
    private var waiting = true
    /// Lets a late call stop before a step with side effects.
    public var expired: Bool { Self.lock.withLock { !waiting } }

    public static func run<T: Sendable>(seconds: Double, _ work: @escaping @Sendable (BoundedCall) throws -> T) async throws -> T {
        // A call that never returns keeps its thread, so repeated attempts must not pile them up.
        guard lock.withLock({ stuck < 3 }) else { throw TimedOut() }
        let call = BoundedCall()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try work(call) }
                if call.claim(stuck: -1, ifWaiting: false) { continuation.resume(with: result) }
            }
            timers.asyncAfter(deadline: .now() + seconds) {
                if call.claim(stuck: 1, ifWaiting: true) { continuation.resume(throwing: TimedOut()) }
            }
        }
    }
    /// Only the first of result and deadline may resume the caller.
    private func claim(stuck change: Int, ifWaiting: Bool) -> Bool {
        Self.lock.withLock {
            defer { waiting = false }
            if waiting == ifWaiting { Self.stuck += change }
            return waiting
        }
    }
}

/// Tells a call already running on another thread that its reason is gone.
public final class Cancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    public init() {}
    public var isCancelled: Bool { lock.withLock { value } }
    public func cancel() { lock.withLock { value = true } }
}
