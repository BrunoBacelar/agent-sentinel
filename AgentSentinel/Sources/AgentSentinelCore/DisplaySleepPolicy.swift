import Foundation

/// The screens may sleep without tasks. If task policy requests a system hold,
/// establish that hold before switching the displays off.
public enum DisplaySleepPolicy {
    public static func canSleep(decision: ProtectionDecision, powerActive: Bool) -> Bool {
        !decision.shouldPreventIdleSleep || powerActive
    }
}
