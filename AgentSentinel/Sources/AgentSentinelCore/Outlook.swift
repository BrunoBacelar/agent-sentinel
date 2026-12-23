import Foundation

public enum LidState: String, Sendable {
    case off = "disabled", ready, holding, approval, limit, safety, updating, error
    /// Another tool already keeps the Mac awake with the lid closed; the service takes over when it stops.
    case external
}

/// The only question that matters before leaving: can the lid be closed now?
public enum Outlook: Equatable, Sendable {
    /// A helper that never answers must not pass for one that is about to.
    public static let confirmationTimeout: TimeInterval = 10

    case resting
    /// The user paused protection or switched automatic mode off.
    case suspended
    /// Work is protected against inactivity; closed-lid protection was not requested.
    case awakeLidOpen
    case preparing
    case safe
    case atRisk(Risk)

    public enum Risk: String, Sendable { case approval, limit, service, safety, battery, thermal, power }

    public static func evaluate(decision: ProtectionDecision, powerActive: Bool, lidRequested: Bool, lid: LidState, unconfirmedFor: TimeInterval = 0) -> Outlook {
        guard decision.shouldPreventIdleSleep else {
            switch decision.reason {
            case .lowBattery where decision.activeCount > 0: return .atRisk(.battery)
            case .thermal where decision.activeCount > 0: return .atRisk(.thermal)
            case .paused, .disabled: return .suspended
            default: return .resting
            }
        }
        guard powerActive else { return .atRisk(.power) }
        guard lidRequested else { return .awakeLidOpen }
        switch lid {
        case .holding, .external: return .safe
        case .ready, .updating: return unconfirmedFor < confirmationTimeout ? .preparing : .atRisk(.service)
        case .approval, .off: return .atRisk(.approval)
        case .limit: return .atRisk(.limit)
        case .safety: return .atRisk(.safety)
        case .error: return .atRisk(.service)
        }
    }
}
