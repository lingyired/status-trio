import Foundation

/// Turns Low Power Mode back off once the battery reaches the user's
/// auto-disable threshold (issue #423).
///
/// This is deliberately independent of `LowPowerAutoEnableController` (#246):
/// its own switch and its own threshold, so a user can run either automation
/// without the other. The power source is not part of the decision either —
/// charging back up to a level is the usual reason to leave Low Power Mode, and
/// the input power may be lower than what the Mac draws.
///
/// The automation fires at most once per high-battery cycle. A cycle starts at
/// or above the threshold with a readable battery and ends when the battery
/// falls back below it. Without that bound, a user who turns Low Power Mode
/// back on above the threshold would immediately have it switched off again.
@MainActor
final class LowPowerAutoDisableController {
    private(set) var didAutoDisableThisCycle = false

    /// Evaluates one battery snapshot. Returns `true` when the caller should
    /// write Low Power Mode off; `false` means there is nothing to do.
    ///
    /// - Parameters:
    ///   - battery: The current battery snapshot.
    ///   - threshold: The auto-disable percentage, 0...100.
    ///   - isEnabled: Whether the user turned the automation on, together with
    ///     the helper-backed control it needs.
    ///   - isHelperReady: Whether the privileged helper can actually serve the
    ///     write. Defaulted for the cycle-focused unit tests; the store always
    ///     passes the helper's real readiness.
    func evaluate(
        battery: BatteryStatus,
        threshold: Double,
        isEnabled: Bool,
        isHelperReady: Bool = true
    ) -> Bool {
        guard updateCycle(battery: battery, threshold: threshold, isEnabled: isEnabled) else { return false }
        // The helper readiness is a precondition for acting, not part of the
        // battery cycle: without it this snapshot cannot write, so the cycle
        // stays unconsumed and may still fire once the helper is usable.
        guard isHelperReady else { return false }
        guard !didAutoDisableThisCycle else { return false }

        // Consume the cycle even when the mode is already off: the user's
        // manual change must not be overridden for the rest of this battery
        // cycle.
        didAutoDisableThisCycle = true
        return battery.isLowPowerMode
    }

    /// Whether the snapshot is inside a high-battery cycle. Readable battery
    /// data is required: an unknown reading neither enters nor ends a cycle.
    func updateCycle(battery: BatteryStatus, threshold: Double, isEnabled: Bool) -> Bool {
        guard isEnabled else {
            reset()
            return false
        }
        guard battery.isPresent, battery.rawPercentage != nil else { return false }
        guard Double(battery.percentage) >= threshold else {
            reset()
            return false
        }
        return true
    }

    /// Re-arms the automation, used when the feature is turned off and the next
    /// enable should be treated as a fresh intent.
    func reset() {
        didAutoDisableThisCycle = false
    }
}
