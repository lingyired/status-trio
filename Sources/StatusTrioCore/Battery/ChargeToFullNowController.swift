import Combine
import Foundation

struct ChargeToFullNowDemand: Equatable, Sendable {
    let popoverVisible: Bool
    let batterySectionVisible: Bool
    let battery: BatteryStatus

    /// Capability, panel visibility and live battery state decide whether the
    /// action may run. The Settings toggle does not participate: it only
    /// controls whether the summary card shows the row, while the battery
    /// details page always shows it when the action is applicable.
    var showsSurface: Bool {
        popoverVisible
            && batterySectionVisible
            && battery.isPresent
    }

    var canStartChargeToFull: Bool {
        showsSurface
            && battery.isConnectedToPower
            && !battery.isCharged
            && battery.percentage < 100
    }
}

enum ChargeToFullNowPresentation: Equatable, Sendable {
    case hidden
    case available
    case applying
    case chargingToFull
    /// Charging to full while the user has not enabled the cancel feature.
    /// The row stays visible as a status, but it is not interactive.
    case chargingToFullWithoutCancel
    case failed
    case unavailable
    case cancelling
    case cancelFailed(reason: ChargeToFullNowFailure)

    var showsButton: Bool {
        switch self {
        case .hidden, .unavailable:
            false
        case .available,
             .applying,
             .chargingToFull,
             .chargingToFullWithoutCancel,
             .failed,
             .cancelling,
             .cancelFailed:
            true
        }
    }

    var isApplying: Bool {
        self == .applying
    }

    var isChargingToFull: Bool {
        self == .chargingToFull || self == .chargingToFullWithoutCancel
    }

    var isCancelling: Bool {
        self == .cancelling
    }
}

extension ChargeToFullNowPresentation {
    /// The panel hides the charge-to-full action once the displayed battery
    /// reaches 100%. The controller may still hold a session and macOS may
    /// keep finishing the charge in the background, so the session and its
    /// cancel/restore logic must stay intact; only the rendered row is hidden.
    /// Cancellation states stay visible so a failure is never hidden from the
    /// user.
    func hidingPanelActionAtFullCharge(percentage: Int) -> ChargeToFullNowPresentation {
        guard percentage >= 100 else { return self }
        switch self {
        case .available, .chargingToFull, .chargingToFullWithoutCancel, .applying:
            return .hidden
        case .hidden, .unavailable, .failed, .cancelling, .cancelFailed:
            return self
        }
    }
}

@MainActor
final class ChargeToFullNowController: ObservableObject {
    @Published private(set) var presentation: ChargeToFullNowPresentation = .hidden

    var capability: ChargeToFullNowCapability {
        backend.capability
    }

    var isSettingAvailable: Bool {
        capability.isAvailable
    }

    private let backend: any BatteryChargeControlling
    private let sessionStore: any ChargeToFullNowSessionStoring
    /// The user's charge limit (80–95), set in Settings → Battery. Cancelling
    /// Charge to Full Now writes this value back explicitly; macOS does not
    /// report the pre-override limit while its own temporary override runs.
    private let restoreLimit: () -> Int
    /// Whether the user enabled the separate cancel feature. Off by default:
    /// cancelling writes the system charge limit, so the panel must not offer
    /// it until the user opts in.
    private let cancelEnabled: () -> Bool
    private let now: () -> Date
    private var currentDemand: ChargeToFullNowDemand?
    private var session: ChargeToFullNowSession?
    private var isApplying = false
    private var isCancelling = false
    private var hasObservedTemporaryOverride = false
    /// After a request is accepted, powerd can take up to ~10s to reflect the
    /// temporary override. Keep the session (and its cancel row) for this long
    /// before treating a missing override as an ended/never-engaged session.
    private static let sessionEngageGrace: TimeInterval = 20

    init(
        backend: any BatteryChargeControlling,
        sessionStore: any ChargeToFullNowSessionStoring =
            VolatileChargeToFullNowSessionStore(),
        restoreLimit: @escaping () -> Int = { 80 },
        cancelEnabled: @escaping () -> Bool = { true },
        now: @escaping () -> Date = Date.init
    ) {
        self.backend = backend
        self.sessionStore = sessionStore
        self.restoreLimit = restoreLimit
        self.cancelEnabled = cancelEnabled
        self.now = now
        session = sessionStore.load()
    }

    func update(_ demand: ChargeToFullNowDemand) {
        currentDemand = demand
        guard !isApplying, !isCancelling else { return }
        guard demand.showsSurface else {
            publish(.hidden)
            return
        }
        // An unsupported machine still gets a details-page explanation instead
        // of an empty, silent action area (#280).
        guard capability.isAvailable else {
            publish(.unavailable)
            return
        }
        // On battery there is no charging to report. The user may unplug in the
        // middle of a charge-to-full session; keep the stored session so the row
        // can come back when power returns, but hide every charging state now.
        guard demand.battery.isConnectedToPower else {
            publish(.hidden)
            return
        }

        let state = backend.readState()

        if state.errorMessage != nil {
            if session != nil {
                publish(.cancelFailed(reason: .unavailable))
            } else {
                publish(.unavailable)
            }
            return
        }

        if session != nil, state.hasActiveChargeLimit {
            if mayBeStaleActiveLimit(state) {
                publishCharging()
                return
            }
            // A later valid active limit means the override was ended or
            // replaced, including by the user or another app. End the stale
            // session; an explicit Cancel still writes the configured target.
            clearSession()
        }

        if let activeSession = session {
            hasObservedTemporaryOverride =
                hasObservedTemporaryOverride || state.indicatesTemporaryOverride
            let withinEngageGrace =
                now().timeIntervalSince(activeSession.acceptedAt)
                    < Self.sessionEngageGrace
            // Keep the cancel row while the system still reports the temporary
            // override, while the battery is charging, or during the short
            // window right after a just-accepted request.
            if state.indicatesTemporaryOverride
                || demand.battery.isCharging
                || (withinEngageGrace && !hasObservedTemporaryOverride) {
                publishCharging()
                return
            }
            // The override is gone and nothing is charging: the request never
            // engaged or the system already finished. End the stale session so
            // the panel cannot get stuck on "Charging to 100%".
            clearSession()
        }

        // macOS can start the same temporary override from its own battery
        // menu. There is no session, but the configured restore limit makes the
        // same cancellation available. Once the battery is full, unplugged, or
        // already charged there is nothing left to cancel, so the row
        // disappears like it does for the native action.
        if demand.canStartChargeToFull, state.indicatesTemporaryOverride {
            publishCharging()
            return
        }

        guard demand.canStartChargeToFull else {
            publish(.hidden)
            return
        }
        publish(Self.offersChargeToFull(demand: demand, state: state) ? .available : .hidden)
    }

    /// Whether the live state means the user can start charging to full right
    /// now.
    ///
    /// A native sub-100% charge limit is *not* required: macOS shows its own
    /// "Charge to Full Now" action whenever the Mac is plugged in, not full and
    /// can be forced to charge. With an active charge limit the existing flow
    /// stays unchanged (it also shows while charging toward the limit); without
    /// one, offer the action only while charging is paused and the system
    /// reports the pause is overridable (for example Optimized Battery Charging
    /// at ~80% with the charge limit at 100%).
    private static func offersChargeToFull(
        demand: ChargeToFullNowDemand,
        state: ChargeToFullNowDeviceState
    ) -> Bool {
        guard demand.canStartChargeToFull else { return false }
        // An overridable pause (Optimized Battery Charging and similar) is its
        // own case: it resumes charging without changing any user charge limit.
        if !demand.battery.isCharging, state.chargingOverrideAllowed == true {
            return true
        }
        if state.hasActiveChargeLimit { return true }
        return false
    }

    /// Read-only diagnostics for the Settings pane. Ignores whether the
    /// popover is open; the Settings toggle decides whether callers show them.
    func hiddenReasons(
        battery: BatteryStatus,
        batterySectionVisible: Bool
    ) -> [ChargeToFullNowHiddenReason] {
        if case let .unavailable(reason) = capability {
            return [Self.hiddenReason(for: reason)]
        }

        // Battery, section visibility, power and charge level can block
        // independently, so report every applicable one. An absent battery
        // already explains why power/charge reasons are not meaningful.
        var reasons: [ChargeToFullNowHiddenReason] = []
        if !battery.isPresent {
            reasons.append(.noBattery)
        }
        if !batterySectionVisible {
            reasons.append(.batterySectionHidden)
        }
        if battery.isPresent {
            if !battery.isConnectedToPower {
                reasons.append(.disconnectedFromPower)
            }
            if battery.isCharged || battery.percentage >= 100 {
                reasons.append(.fullyCharged)
            }
        }
        guard reasons.isEmpty else { return reasons }

        // Ignore whether the popover is open: the Settings toggle alone decides
        // whether the caller shows these diagnostics.
        let demand = ChargeToFullNowDemand(
            popoverVisible: true,
            batterySectionVisible: true,
            battery: battery
        )
        guard demand.canStartChargeToFull else { return reasons }

        // An operation already in flight is not a hidden reason; a transient
        // missing limit during the write must not be misreported.
        if isApplying || isCancelling { return [] }

        let state = backend.readState()

        if state.errorMessage != nil {
            return [.stateReadFailed]
        }

        // A session or a native temporary override means the limit is
        // intentionally absent right now; never call that "no limit".
        if session != nil { return [] }
        if state.indicatesTemporaryOverride { return [] }

        // The action is visible, so there is nothing to explain: this includes
        // a paused charge without a native sub-100% limit.
        if Self.offersChargeToFull(demand: demand, state: state) { return [] }

        if Self.isUnrecognizedChargeLimit(state) {
            return [.unrecognizedChargeLimitState]
        }
        // Paused but the system does not report the pause as overridable.
        if !battery.isCharging {
            return [.unrecognizedChargeLimitState]
        }
        // Charging normally with no native limit: nothing is hidden that the
        // user needs to act on. The action returns once charging pauses and the
        // system reports the pause as overridable (Optimized Battery Charging).
        return []
    }

    private static func hiddenReason(
        for reason: ChargeToFullNowUnavailableReason
    ) -> ChargeToFullNowHiddenReason {
        switch reason {
        case .unsupportedSystem: .unsupportedSystem
        case .unsupportedArchitecture: .unsupportedArchitecture
        case .frameworkUnavailable: .frameworkUnavailable
        case .apiUnavailable: .apiUnavailable
        case .mclUnsupported: .mclUnsupported
        }
    }

    /// A limit value was reported but does not form a usable active limit:
    /// either an enabled flag without a recognizable limit, or a raw state the
    /// app does not understand (temporary override was already handled).
    private static func isUnrecognizedChargeLimit(
        _ state: ChargeToFullNowDeviceState
    ) -> Bool {
        guard state.errorMessage == nil else { return false }
        switch state.mclEnabledRawValue {
        case 0:
            return false
        case 1:
            return state.reportedChargeLimit == nil
        default:
            return true
        }
    }

    func clearDemand() {
        currentDemand = nil
        if !isApplying, !isCancelling {
            publish(.hidden)
        }
    }

    func performPrimaryAction() {
        switch presentation {
        case .chargingToFull, .cancelFailed:
            requestCancelChargeToFullNow()
        case .available, .failed:
            requestChargeToFullNow()
        case .hidden, .applying, .cancelling, .unavailable,
             .chargingToFullWithoutCancel:
            break
        }
    }

    /// Menu-bar quick action: perform the same start/cancel toggle as the panel
    /// button, but without requiring the panel to be open.
    ///
    /// It synthesizes a demand as if the battery section were visible, then
    /// reuses `update` + `performPrimaryAction` so all the capability, live-state
    /// and restore-limit logic stays in one place. Returns whether an action was
    /// actually available; callers fall back to the context menu when it is not,
    /// so an impossible quick action never becomes a silent no-op.
    @discardableResult
    func performQuickToggle(battery: BatteryStatus) -> Bool {
        guard capability.isAvailable else { return false }

        update(
            ChargeToFullNowDemand(
                popoverVisible: true,
                batterySectionVisible: true,
                battery: battery
            )
        )

        switch presentation {
        case .available, .failed:
            performPrimaryAction()
            return true
        case .hidden, .applying, .cancelling, .unavailable, .chargingToFull,
             .chargingToFullWithoutCancel, .cancelFailed:
            // The quick action only starts charging; cancelling stays an
            // explicit panel button so a menu shortcut cannot stop a charge.
            return false
        }
    }

    func requestChargeToFullNow() {
        guard !isApplying,
              !isCancelling,
              session == nil,
              let requestedDemand = currentDemand,
              requestedDemand.canStartChargeToFull,
              capability.isAvailable else {
            return
        }

        let state = backend.readState()
        if state.errorMessage != nil {
            publish(.unavailable)
            return
        }
        guard Self.offersChargeToFull(demand: requestedDemand, state: state) else {
            publish(.hidden)
            return
        }

        // Every accepted request gets a session: the user's configured limit
        // is the cancel target whether macOS was holding a charge limit or an
        // Optimized Battery Charging pause. No extra precondition is needed.
        isApplying = true
        publish(.applying)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await backend.chargeToFullNow()
            isApplying = false
            if result.succeeded {
                let accepted = ChargeToFullNowSession(
                    originalLimit: state.reportedChargeLimit,
                    acceptedAt: now()
                )
                session = accepted
                hasObservedTemporaryOverride = false
                sessionStore.save(accepted)
            }

            guard let currentDemand,
                  currentDemand.showsSurface else {
                publish(.hidden)
                return
            }
            if result.succeeded {
                publishCharging()
            } else {
                publish(.failed)
            }
        }
    }

    /// Cancelling Charge to Full Now writes the user's configured limit back.
    ///
    /// The configured value is the only target: macOS does not report the
    /// pre-override limit while its temporary override runs, and the user
    /// chooses the restore value in Settings. No session, recorded original
    /// limit or second confirmation is required.
    func requestCancelChargeToFullNow() {
        guard !isApplying,
              !isCancelling,
              cancelEnabled(),
              currentDemand?.showsSurface == true,
              capability.isAvailable else {
            return
        }

        beginRestore(limit: clampedRestoreLimit())
    }

    private func beginRestore(limit: Int) {
        isCancelling = true
        publish(.cancelling)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await backend.restoreChargeLimit(to: limit)
            isCancelling = false
            let verification = backend.readState()
            let verified = result.succeeded
                && Self.restoreIsVerified(limit: limit, state: verification)

            if verified {
                clearSession()
            }

            guard let currentDemand,
                  currentDemand.showsSurface else {
                publish(.hidden)
                return
            }

            if verified {
                publish(
                    Self.offersChargeToFull(
                        demand: currentDemand,
                        state: verification
                    )
                    ? .available
                    : .hidden
                )
                return
            }

            let reason = result.failure
                ?? (result.succeeded ? .verificationFailed : .rejected)
            publish(.cancelFailed(reason: reason))
        }
    }

    /// The restored target must be stored as a sub-100 limit again. MCL can
    /// still be disengaged or primed for a moment right after the write, so
    /// every non-override shape counts; requiring `raw == 1` failed healthy
    /// restores.
    static func restoreIsVerified(
        limit: Int,
        state: ChargeToFullNowDeviceState
    ) -> Bool {
        guard state.errorMessage == nil else { return false }
        return state.mclEnabledRawValue != 3
            && state.reportedChargeLimit == limit
    }

    private func clampedRestoreLimit() -> Int {
        let requested = restoreLimit()
        let clamped = min(
            Int(SettingsStore.chargeToFullRestoreLimitRange.upperBound),
            max(Int(SettingsStore.chargeToFullRestoreLimitRange.lowerBound), requested)
        )
        return (clamped / 5) * 5
    }

    private func clearSession() {
        session = nil
        hasObservedTemporaryOverride = false
        sessionStore.clear()
    }

    private func mayBeStaleActiveLimit(
        _ state: ChargeToFullNowDeviceState
    ) -> Bool {
        guard let session,
              !hasObservedTemporaryOverride,
              state.reportedChargeLimit == session.originalLimit else {
            return false
        }
        // The measured override took up to 10 seconds to appear in PowerUI.
        // A bounded grace period is evaluated only on demand, with no timer.
        let elapsed = now().timeIntervalSince(session.acceptedAt)
        return (0..<15).contains(elapsed)
    }

    private func publishCharging() {
        publish(cancelEnabled() ? .chargingToFull : .chargingToFullWithoutCancel)
    }

    private func publish(_ next: ChargeToFullNowPresentation) {
        // A write can finish after an unplug tick updated the demand. Its
        // completion must not resurrect a charging label on battery power.
        let next = (next == .chargingToFull || next == .chargingToFullWithoutCancel)
            && currentDemand?.battery.isConnectedToPower == false ? .hidden : next
        guard presentation != next else { return }
        presentation = next
    }
}
