import AppKit
import Combine
import Foundation
import IOKit.pwr_mgt
import PowerHelperProtocol
import os

/// Diagnostic log for lid-close sleep failures. The unified log is the channel
/// a user-facing bug report can be checked against, so each failure records its
/// stable code with the detail the daemon returned (#383).
private let lidSleepLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "SleepControl"
)

/// The timer choices offered next to each keep-awake toggle (#295).
enum SleepTimerDuration: String, CaseIterable, Identifiable, Sendable {
    case thirtyMinutes
    case oneHour
    case twoHours
    case fourHours
    case unlimited

    var id: Self { self }

    /// `nil` means "no limit".
    var timeInterval: TimeInterval? {
        switch self {
        case .thirtyMinutes: 30 * 60
        case .oneHour: 60 * 60
        case .twoHours: 2 * 60 * 60
        case .fourHours: 4 * 60 * 60
        case .unlimited: nil
        }
    }

    var localizationKey: LocalizationKey {
        switch self {
        case .thirtyMinutes: .quickActionsTimerThirtyMinutes
        case .oneHour: .quickActionsTimerOneHour
        case .twoHours: .quickActionsTimerTwoHours
        case .fourHours: .quickActionsTimerFourHours
        case .unlimited: .quickActionsTimerUnlimited
        }
    }

    /// The compact label on the time button: `30m`, `1h`, `2h`, `4h`, `∞`.
    var shortLabel: String {
        switch self {
        case .thirtyMinutes: "30m"
        case .oneHour: "1h"
        case .twoHours: "2\u{2009}h"
        case .fourHours: "4\u{2009}h"
        case .unlimited: "∞"
        }
    }
}

/// Why the lid-close toggle cannot be turned on right now (#295).
enum LidSleepUnavailableReason: Equatable, Sendable {
    case helperUnavailable
    case helperNeedsUpdate
    case requiresPower

    var localizationKey: LocalizationKey {
        switch self {
        case .helperUnavailable: .quickActionsHelperUnavailable
        case .helperNeedsUpdate: .quickActionsHelperNeedsUpdate
        case .requiresPower: .quickActionsRequiresPower
        }
    }
}

/// A non-error explanation shown when the lid toggle can't safely act. Kept
/// separate from `lastError` so it renders as neutral guidance, not a red
/// failure — e.g. another tool already set `disablesleep`, or the state can't
/// be read.
enum LidSleepExternalState: Equatable, Sendable {
    case managedExternally
    /// The helper did not answer (XPC timeout / cold start). This is transient:
    /// the click is retried automatically, and only the exhausted retries reach
    /// this state (#383).
    case helperStarting
    /// The helper answered with a value/error that cannot be interpreted.
    case stateUnreadable

    var localizationKey: LocalizationKey {
        switch self {
        case .managedExternally: .quickActionsLidSleepExternal
        case .helperStarting: .quickActionsLidSleepHelperStarting
        case .stateUnreadable: .quickActionsLidSleepUnreadable
        }
    }
}

/// Explicit Helper capability state (stage 2), so an old helper and a missing
/// helper are told apart instead of collapsing into one "needs update" flag.
/// Only a helper that has answered the version handshake at or above the
/// `disableSleep` protocol may receive `disableSleep` writes; the pre-probe
/// `.undetected`/`.detecting` states stay optimistic so startup does not dead-
/// click, and the probe refines them within the first runloop.
enum HelperCapability: Equatable, Sendable {
    case undetected
    case detecting
    case available
    case needsUpdate
    case unavailable

    /// Whether a `disableSleep` write may be attempted in this state.
    var supportsDisableSleep: Bool {
        switch self {
        case .available, .undetected, .detecting: return true
        case .needsUpdate, .unavailable: return false
        }
    }
}

/// A short, self-clearing notice shown in the card after an automatic change.
enum SleepControlNotice: Equatable, Sendable {
    case turnedOffUnplugged
    case turnedOffLowBattery
    case timerEnded

    var localizationKey: LocalizationKey {
        switch self {
        case .turnedOffUnplugged: .quickActionsTurnedOffUnplugged
        case .turnedOffLowBattery: .quickActionsTurnedOffLowBattery
        case .timerEnded: .quickActionsTurnedOffTimerEnded
        }
    }
}

/// The local "keep the display awake" assertion. Injected so the controller can
/// be exercised without touching IOKit.
protocol DisplaySleepAsserting: AnyObject {
    /// Acquires the assertion; `false` means the system refused it.
    func acquire() -> Bool
    func release()
}

/// The production assertion: `PreventUserIdleDisplaySleep` needs no privilege.
///
/// It is released when the app quits, so a crash cannot leave the display awake.
final class IOPMDisplaySleepAssertion: DisplaySleepAsserting {
    private var assertionID: IOPMAssertionID = 0
    private var isHeld = false

    func acquire() -> Bool {
        guard !isHeld else { return true }
        var id: IOPMAssertionID = 0
        let reason = "Status Trio is keeping the screen awake." as CFString
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &id
        )
        guard result == kIOReturnSuccess else { return false }
        assertionID = id
        isHeld = true
        return true
    }

    func release() {
        guard isHeld else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isHeld = false
    }
}

/// The local "keep the system awake" assertion (#395). Distinct from the
/// display assertion: it is `PreventUserIdleSystemSleep`, so the display may
/// still turn off on its usual schedule while the system is kept out of idle
/// sleep — the same semantics as `caffeinate -i`. It needs no privilege and
/// lives only as long as this process holds it.
protocol SystemSleepAsserting: AnyObject {
    /// Acquires the assertion; `false` means the system refused it.
    func acquire() -> Bool
    func release()
}

/// The production system-sleep assertion. Like the display assertion it is
/// released on stop/quit, so a crash cannot leave the Mac permanently awake.
final class IOPMSystemSleepAssertion: SystemSleepAsserting {
    private var assertionID: IOPMAssertionID = 0
    private var isHeld = false

    func acquire() -> Bool {
        guard !isHeld else { return true }
        var id: IOPMAssertionID = 0
        let reason = "Status Trio is keeping the system awake." as CFString
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &id
        )
        guard result == kIOReturnSuccess else { return false }
        assertionID = id
        isHeld = true
        return true
    }

    func release() {
        guard isHeld else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isHeld = false
    }
}

/// Records whether *this app* turned `disablesleep` on, so a later launch only
/// clears its own residue and never a value the user set by hand. `pmset`
/// `disablesleep` survives reboots, which makes the distinction matter.
protocol SleepOwnershipStoring: AnyObject {
    var ownsDisableSleep: Bool { get set }
    /// Keep-awake toggles explicitly left on with an unlimited timer. They are
    /// restored on the next launch so an app update does not silently turn
    /// them off (#470). Finite timed sessions are intentionally not restored.
    var keepsDisplayAwakeUnlimited: Bool { get set }
    var keepsSystemAwakeUnlimited: Bool { get set }
    var keepsLidAwakeUnlimited: Bool { get set }
    /// Last duration chosen in each keep-awake tile's menu. The preset is kept
    /// even while the tile is off, matching the in-session context-menu
    /// behavior; a finite running session is still not restored.
    var displayTimerPreset: SleepTimerDuration { get set }
    var systemTimerPreset: SleepTimerDuration { get set }
    var lidTimerPreset: SleepTimerDuration { get set }
}

extension SleepOwnershipStoring {
    var keepsDisplayAwakeUnlimited: Bool {
        get { false }
        set {}
    }

    var keepsSystemAwakeUnlimited: Bool {
        get { false }
        set {}
    }

    var keepsLidAwakeUnlimited: Bool {
        get { false }
        set {}
    }

    var displayTimerPreset: SleepTimerDuration {
        get { .unlimited }
        set {}
    }

    var systemTimerPreset: SleepTimerDuration {
        get { .unlimited }
        set {}
    }

    var lidTimerPreset: SleepTimerDuration {
        get { .unlimited }
        set {}
    }
}

final class UserDefaultsSleepOwnershipStore: SleepOwnershipStoring {
    static let key = "sleepControl.ownsDisableSleep"
    static let keepsDisplayAwakeKey = "sleepControl.keepsDisplayAwakeUnlimited"
    static let keepsSystemAwakeKey = "sleepControl.keepsSystemAwakeUnlimited"
    static let keepsLidAwakeKey = "sleepControl.keepsLidAwakeUnlimited"
    static let displayTimerKey = "sleepControl.displayTimer"
    static let systemTimerKey = "sleepControl.systemTimer"
    static let lidTimerKey = "sleepControl.lidTimer"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var ownsDisableSleep: Bool {
        get { defaults.bool(forKey: Self.key) }
        set { defaults.set(newValue, forKey: Self.key) }
    }

    var keepsDisplayAwakeUnlimited: Bool {
        get { defaults.bool(forKey: Self.keepsDisplayAwakeKey) }
        set { defaults.set(newValue, forKey: Self.keepsDisplayAwakeKey) }
    }

    var keepsSystemAwakeUnlimited: Bool {
        get { defaults.bool(forKey: Self.keepsSystemAwakeKey) }
        set { defaults.set(newValue, forKey: Self.keepsSystemAwakeKey) }
    }

    var keepsLidAwakeUnlimited: Bool {
        get { defaults.bool(forKey: Self.keepsLidAwakeKey) }
        set { defaults.set(newValue, forKey: Self.keepsLidAwakeKey) }
    }

    var displayTimerPreset: SleepTimerDuration {
        get { timer(forKey: Self.displayTimerKey) }
        set { defaults.set(newValue.rawValue, forKey: Self.displayTimerKey) }
    }

    var systemTimerPreset: SleepTimerDuration {
        get { timer(forKey: Self.systemTimerKey) }
        set { defaults.set(newValue.rawValue, forKey: Self.systemTimerKey) }
    }

    var lidTimerPreset: SleepTimerDuration {
        get { timer(forKey: Self.lidTimerKey) }
        set { defaults.set(newValue.rawValue, forKey: Self.lidTimerKey) }
    }

    private func timer(forKey key: String) -> SleepTimerDuration {
        defaults.string(forKey: key).flatMap(SleepTimerDuration.init(rawValue:)) ?? .unlimited
    }
}

/// Owns the three keep-awake toggles and their optional timers (#295, #395).
///
/// The display toggle is `PreventUserIdleDisplaySleep`; the system toggle is
/// `PreventUserIdleSystemSleep`, which lets the display still turn off but keeps
/// the Mac out of idle sleep. Both are local `IOPMAssertion`s that need no
/// privilege. The lid toggle goes through the privileged helper's
/// `pmset -a disablesleep` support (protocol version 3) and is only allowed on
/// external power. Display/system timers are single sleeping tasks, and power
/// changes arrive as battery snapshots the store already produces. The lid
/// session adds one bounded read-back guard (30 s) while it is actually active:
/// `pmset` has no complete external-write event, and silently losing protection
/// while showing "on" is the unsafe case in #435.
@MainActor
final class SleepControlController: ObservableObject {
    /// Turning the lid toggle off below this percentage keeps a battery-only Mac
    /// from being run flat with the lid shut. External-power-only gating already
    /// covers the common case; this is the explicit low-battery guard the issue
    /// asks for.
    static let lowBatteryThreshold = 20

    /// Behaviour options driven by Settings. Defaults keep the friendlier
    /// "allowed on battery" behaviour with low-battery auto-off still on.
    var allowsLidSleepOnBattery = true {
        didSet {
            guard allowsLidSleepOnBattery, !isStopped else { return }
            attemptPendingLidRestoreIfNeeded()
        }
    }
    var autoDisablesLidSleepOnLowBattery = true

    /// Independent "turn off the built-in display when the lid closes" option.
    /// It only takes effect while `isPreventingLidSleep` is true, and it never
    /// touches the user's "keep the display awake" toggle.
    var turnsOffBuiltinDisplayOnLidClose = true {
        didSet {
            guard oldValue != turnsOffBuiltinDisplayOnLidClose else { return }
            clamshellDisplay.isEnabled = turnsOffBuiltinDisplayOnLidClose
        }
    }

    @Published private(set) var isPreventingDisplaySleep = false
    @Published private(set) var displayTimer: SleepTimerDuration = .unlimited
    @Published private(set) var displayExpiry: Date?
    @Published private(set) var isPreventingSystemSleep = false
    @Published private(set) var systemTimer: SleepTimerDuration = .unlimited
    @Published private(set) var systemExpiry: Date?
    @Published private(set) var isPreventingLidSleep = false {
        didSet {
            guard oldValue != isPreventingLidSleep else { return }
            clamshellDisplay.isLidSleepActive = isPreventingLidSleep
        }
    }
    @Published private(set) var lidTimer: SleepTimerDuration = .unlimited
    @Published private(set) var lidExpiry: Date?
    @Published private(set) var isApplyingLidSleep = false
    /// Set when an external write turned `disablesleep` off and the bounded
    /// re-assert failed. The toggle is then honestly off and the panel shows a
    /// persistent explanation instead of pretending protection is active.
    @Published private(set) var lidProtectionLost = false
    @Published private(set) var helperCapability: HelperCapability = .undetected
    @Published private(set) var isHelperReady = false
    /// Non-error explanation for the lid toggle (external ownership / unreadable).
    @Published private(set) var lidSleepExternalState: LidSleepExternalState?
    /// Stable, language-neutral diagnostic code for the last lid-sleep failure
    /// (e.g. `DS-R4`), shown next to the copy so a user report is triageable.
    @Published private(set) var lidSleepFailureCode: String?
    /// The daemon's human detail for that code (pmset stderr, etc.); logged and
    /// kept for diagnostics, not shown inline.
    @Published private(set) var lidSleepFailureDetail: String?
    /// Best-effort names of processes currently holding a sleep-preventing power
    /// assertion, shown as "possibly X" when an external disablesleep is found.
    @Published private(set) var lidExternalOwnerNames: [String] = []
    /// Injectable for tests; defaults to reading the system IOPM assertions.
    var lidAssertionOwnerProvider: () -> [String] = SleepControlController.systemLidSleepAssertionOwners

    /// Kept for the existing "needs update" copy; derived from the capability.
    var helperNeedsUpdate: Bool { helperCapability == .needsUpdate }
    @Published private(set) var notice: SleepControlNotice?
    @Published private(set) var lastError: String?
    @Published private(set) var isOnExternalPower = true
    @Published private(set) var batteryPercentage = 100

    private let assertion: any DisplaySleepAsserting
    private let systemAssertion: any SystemSleepAsserting
    private let client: any DisableSleepClienting
    private let helperReadiness: any HelperReadinessProviding
    private let ownership: any SleepOwnershipStoring
    private let clamshellDisplay: any ClamshellDisplayCoordinating
    private let powerManagementNotifications: any PowerManagementNotificationMonitoring
    private let wakeNotificationCenter: NotificationCenter
    private let now: () -> Date

    private var displayOffTask: Task<Void, Never>?
    private var systemOffTask: Task<Void, Never>?
    private var lidOffTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var readinessCancellable: AnyCancellable?
    private var recoveryProbeCancellable: AnyCancellable?
    private var wakeObserver: NSObjectProtocol?
    private var hasStarted = false
    private var isStopped = false
    /// A persisted "合盖不睡眠 · 不限时" session from the previous launch is
    /// waiting for the helper, power policy and probe to allow restoring it.
    private var lidRestorePending = false

    // Serialized lid-sleep coordinator (stage 1). All `disableSleep` writes flow
    // through one worker so concurrent/rapid requests cannot complete out of
    // order; the desired state is the source of truth and the worker converges
    // the real system state toward it.
    private var lidWorkerTask: Task<Void, Never>?
    private var lidWorkerRunning = false
    private var lidInFlightWrite = false
    private var desiredLidSleep = false
    private var lidDisableAttempts = 0
    private var lidPendingRecovery = false {
        didSet {
            guard lidPendingRecovery != oldValue, !isStopped else { return }
            helperReadiness.setBackgroundRecoveryNeeded(lidPendingRecovery)
        }
    }
    /// Bumped whenever the user's lid intent changes. A residual recovery read
    /// (or its retry) that started under an older generation must not act on the
    /// newer session — otherwise a stale "off" reading can clear a fresh marker
    /// or turn off a session the user just enabled.
    private var lidIntentGeneration = 0
    /// Set when startup wants the worker to clean up our own leftover value.
    private var lidRecoveryRequested = false
    /// A recovery read is out; quit must not block on it.
    private var isRecoveringResidual = false
    private var lidForeignActive = false
    /// The message this controller last put into the shared `lastError`, so a
    /// successful lid operation can clear its own stale error without wiping a
    /// newer display/system error.
    private var lastLidErrorMessage: String?
    /// Coalesces a burst of power-preference notifications (an external tool
    /// commonly launches several `pmset` children in one go) into one read.
    private var lidVerificationTask: Task<Void, Never>?
    private var lidVerificationGeneration = 0
    /// The low-frequency session check. Insomnia/Lidless-style lid utilities
    /// re-read the real flag while a session is active because `pmset` has no
    /// reliable "another process changed me" event for every writer. It runs
    /// only while this app holds an active lid session and is cancelled on
    /// off/timer/quit.
    private var lidVerificationLoopTask: Task<Void, Never>?
    /// True while a read-back recovery write is running, so the worker knows a
    /// failure means protection was lost rather than a user toggle failing.
    private var lidReassertInProgress = false
    /// The timer state captured when an external reset triggers recovery. The
    /// original deadline must survive the re-assert.
    private var lidPreservedTimer: SleepTimerDuration?
    private var lidPreservedExpiry: Date?
    private let lidDisableRetryDelays: [TimeInterval]
    /// Delay before the single in-session retry of an unconfirmed enable.
    private let lidRecoveryRetryDelay: TimeInterval
    /// Debounce before reading the real state after a power-preference signal.
    private let lidVerificationDebounce: TimeInterval
    /// Delay after a system wake before reading the real state. A wake can
    /// deliver several notifications while the helper is still settling.
    private let lidWakeVerificationDelay: TimeInterval
    /// Interval of the in-session read-back guard, mirroring the community
    /// norm for lid-close utilities. Injectable so tests do not wait 30 s.
    private let lidVerificationInterval: TimeInterval
    /// Delays between retries of the initial `disablesleep` read. A cold helper
    /// that is still launching answers the first XPC request too late, so one or
    /// two retries turn that timeout into a normal enable (#383).
    private let lidReadRetryDelays: [TimeInterval]

    init(
        assertion: any DisplaySleepAsserting = IOPMDisplaySleepAssertion(),
        systemAssertion: any SystemSleepAsserting = IOPMSystemSleepAssertion(),
        client: any DisableSleepClienting = XPCPrivilegedHighPowerClient(),
        helperReadiness: any HelperReadinessProviding = SharedHelperReadiness(),
        ownership: any SleepOwnershipStoring = UserDefaultsSleepOwnershipStore(),
        clamshellDisplay: (any ClamshellDisplayCoordinating)? = nil,
        powerManagementNotifications: any PowerManagementNotificationMonitoring =
            PowerManagementNotificationMonitor(),
        wakeNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        now: @escaping () -> Date = Date.init,
        lidDisableRetryDelays: [TimeInterval] = [1, 3, 9],
        lidRecoveryRetryDelay: TimeInterval = 2,
        lidVerificationDebounce: TimeInterval = 0.5,
        lidWakeVerificationDelay: TimeInterval = 1,
        lidVerificationInterval: TimeInterval = 30,
        lidReadRetryDelays: [TimeInterval] = [0.5, 1]
    ) {
        self.assertion = assertion
        self.systemAssertion = systemAssertion
        self.client = client
        self.helperReadiness = helperReadiness
        self.ownership = ownership
        self.clamshellDisplay = clamshellDisplay ?? ClamshellDisplayCoordinator()
        self.powerManagementNotifications = powerManagementNotifications
        self.wakeNotificationCenter = wakeNotificationCenter
        self.now = now
        self.lidDisableRetryDelays = lidDisableRetryDelays
        self.lidRecoveryRetryDelay = lidRecoveryRetryDelay
        self.lidVerificationDebounce = lidVerificationDebounce
        self.lidWakeVerificationDelay = lidWakeVerificationDelay
        self.lidVerificationInterval = lidVerificationInterval
        self.lidReadRetryDelays = lidReadRetryDelays
        self.isHelperReady = helperReadiness.isReady
        // Optimistic before the first probe (keeps startup from dead-clicking);
        // a known-missing helper is unavailable immediately.
        self.helperCapability = helperReadiness.isReady ? .undetected : .unavailable
        self.displayTimer = ownership.displayTimerPreset
        self.systemTimer = ownership.systemTimerPreset
        self.lidTimer = ownership.lidTimerPreset
    }

    /// Why the lid toggle is unavailable, or `nil` when it can be turned on.
    var lidUnavailableReason: LidSleepUnavailableReason? {
        if isPreventingLidSleep { return nil }
        if !isHelperReady { return .helperUnavailable }
        switch helperCapability {
        case .needsUpdate: return .helperNeedsUpdate
        case .unavailable: return .helperUnavailable
        case .undetected, .detecting, .available: break
        }
        if !isOnExternalPower && !allowsLidSleepOnBattery { return .requiresPower }
        return nil
    }

    var canEnableLidSleep: Bool { lidUnavailableReason == nil }

    /// Whether quitting must first restore `disablesleep 0`.
    var needsTerminationCleanup: Bool {
        isPreventingLidSleep || ownership.ownsDisableSleep || lidWorkerRunning
            || lidInFlightWrite || lidPendingRecovery || desiredLidSleep
    }

    // MARK: - Lifecycle

    func start() {
        guard !hasStarted, !isStopped else { return }
        hasStarted = true
        lidProtectionLost = false
        restorePersistedLocalKeepAwake()
        if ownership.keepsLidAwakeUnlimited {
            lidTimer = .unlimited
            ownership.lidTimerPreset = .unlimited
        }
        lidRestorePending = ownership.keepsLidAwakeUnlimited
        readinessCancellable = helperReadiness.readinessPublisher
            .sink { [weak self] ready in
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped else { return }
                    self.isHelperReady = ready
                    if ready {
                        self.probeHelperAndRecover()
                    } else {
                        self.helperCapability = .unavailable
                    }
                }
            }
        recoveryProbeCancellable = helperReadiness.recoveryProbePublisher.sink { [weak self] in
            guard let self, self.lidPendingRecovery, !self.lidWorkerRunning else { return }
            self.probeHelperAndRecover()
        }
        powerManagementNotifications.start { [weak self] in
            self?.scheduleLidStateVerification()
        }
        wakeObserver = wakeNotificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped else { return }
                self.scheduleLidStateVerification(after: self.lidWakeVerificationDelay)
            }
        }
        if ownership.ownsDisableSleep, !isHelperReady { lidPendingRecovery = true }
        clamshellDisplay.isEnabled = turnsOffBuiltinDisplayOnLidClose
        clamshellDisplay.isLidSleepActive = isPreventingLidSleep
        clamshellDisplay.start()
        probeHelperAndRecover()
    }

    /// Cancels timers and releases the local assertion. Does not touch
    /// `disablesleep`; that needs the async `shutdown()`.
    func stop() {
        guard !isStopped else { return }
        isStopped = true
        lidRestorePending = false
        if lidPendingRecovery { helperReadiness.setBackgroundRecoveryNeeded(false) }
        readinessCancellable?.cancel()
        readinessCancellable = nil
        recoveryProbeCancellable?.cancel()
        recoveryProbeCancellable = nil
        powerManagementNotifications.stop()
        if let wakeObserver {
            wakeNotificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        displayOffTask?.cancel()
        systemOffTask?.cancel()
        lidOffTask?.cancel()
        lidWorkerTask?.cancel()
        lidVerificationTask?.cancel()
        lidVerificationTask = nil
        lidVerificationLoopTask?.cancel()
        lidVerificationLoopTask = nil
        noticeTask?.cancel()
        displayOffTask = nil
        systemOffTask = nil
        lidOffTask = nil
        noticeTask = nil
        if isPreventingDisplaySleep {
            assertion.release()
            isPreventingDisplaySleep = false
        }
        if isPreventingSystemSleep {
            systemAssertion.release()
            isPreventingSystemSleep = false
        }
        clamshellDisplay.stop()
    }

    /// Restores the system default before the app quits. Best effort: a helper
    /// that cannot be reached keeps the ownership marker so the next launch
    /// retries the cleanup.
    func shutdown() async {
        // Refuse new enables and stop timers first, then let any in-flight write
        // settle before issuing the clear so a late enable cannot land after it.
        desiredLidSleep = false
        if !isStopped { stop() }
        // A helper read that never answers must not hang quit; recovery only ever
        // clears the same value this path writes.
        if let task = lidWorkerTask, !isRecoveringResidual { _ = await task.value }
        guard ownership.ownsDisableSleep || isPreventingLidSleep || lidInFlightWrite else {
            isPreventingLidSleep = false
            return
        }
        guard helperReadiness.isReady, helperCapability.supportsDisableSleep,
              helperCapability != .needsUpdate else { return }
        let confirmation = await writeAndConfirmLidSleep(false)
        if confirmation.observed == false {
            ownership.ownsDisableSleep = false
            isPreventingLidSleep = false
            lidPendingRecovery = false
        }
    }

    // MARK: - Display sleep

    func setDisplaySleep(_ enabled: Bool) {
        guard !isStopped, enabled != isPreventingDisplaySleep else { return }
        if enabled {
            guard assertion.acquire() else {
                lastError = "The display-sleep assertion was refused."
                return
            }
            isPreventingDisplaySleep = true
            scheduleDisplayAutoOff()
            syncPersistedDisplayAwakeIntent()
        } else {
            assertion.release()
            isPreventingDisplaySleep = false
            cancelDisplayTimer()
            syncPersistedDisplayAwakeIntent()
        }
    }

    func setDisplayTimer(_ duration: SleepTimerDuration) {
        displayTimer = duration
        if ownership.displayTimerPreset != duration {
            ownership.displayTimerPreset = duration
        }
        guard isPreventingDisplaySleep else { return }
        scheduleDisplayAutoOff()
        syncPersistedDisplayAwakeIntent()
    }

    private func scheduleDisplayAutoOff() {
        displayOffTask?.cancel()
        displayOffTask = nil
        guard let interval = displayTimer.timeInterval else {
            displayExpiry = nil
            return
        }
        displayExpiry = now().addingTimeInterval(interval)
        displayOffTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled, let self else { return }
            self.displayTimerFired()
        }
    }

    /// The end of a display timer. Internal so tests exercise it without waiting.
    func displayTimerFired() {
        guard isPreventingDisplaySleep else { return }
        setDisplaySleep(false)
        showNotice(.timerEnded)
    }

    private func cancelDisplayTimer() {
        displayOffTask?.cancel()
        displayOffTask = nil
        displayExpiry = nil
    }

    // MARK: - Persisted unlimited keep-awake (#470)

    /// Re-acquires the local assertions that were left on with an unlimited
    /// timer before the last quit/update. Both are process-local, so they must
    /// be recreated on every launch.
    private func restorePersistedLocalKeepAwake() {
        if ownership.keepsDisplayAwakeUnlimited {
            displayTimer = .unlimited
            ownership.displayTimerPreset = .unlimited
            if assertion.acquire() {
                isPreventingDisplaySleep = true
                scheduleDisplayAutoOff()
            } else {
                ownership.keepsDisplayAwakeUnlimited = false
            }
        }
        if ownership.keepsSystemAwakeUnlimited {
            systemTimer = .unlimited
            ownership.systemTimerPreset = .unlimited
            if systemAssertion.acquire() {
                isPreventingSystemSleep = true
                scheduleSystemAutoOff()
            } else {
                ownership.keepsSystemAwakeUnlimited = false
            }
        }
    }

    private func syncPersistedDisplayAwakeIntent() {
        let keep = isPreventingDisplaySleep && displayTimer == .unlimited
        if ownership.keepsDisplayAwakeUnlimited != keep {
            ownership.keepsDisplayAwakeUnlimited = keep
        }
    }

    private func syncPersistedSystemAwakeIntent() {
        let keep = isPreventingSystemSleep && systemTimer == .unlimited
        if ownership.keepsSystemAwakeUnlimited != keep {
            ownership.keepsSystemAwakeUnlimited = keep
        }
    }

    private func syncPersistedLidAwakeIntent() {
        let active = isPreventingLidSleep || lidReassertInProgress
        let keep = active && lidTimer == .unlimited
        if ownership.keepsLidAwakeUnlimited != keep {
            ownership.keepsLidAwakeUnlimited = keep
        }
    }

    private func clearPersistedLidAwakeIntent() {
        if ownership.keepsLidAwakeUnlimited {
            ownership.keepsLidAwakeUnlimited = false
        }
    }

    /// Restores a persisted lid session only once the helper has answered the
    /// version probe and the current power policy allows it. Waiting avoids
    /// losing the intent to a cold helper or a transient on-battery launch.
    private func attemptPendingLidRestoreIfNeeded() {
        guard lidRestorePending, !isStopped, !isPreventingLidSleep,
              !lidWorkerRunning, !lidInFlightWrite, !desiredLidSleep else { return }
        guard isHelperReady, helperCapability == .available else { return }
        guard canEnableLidSleep else { return }
        if !isOnExternalPower, autoDisablesLidSleepOnLowBattery,
           batteryPercentage <= Self.lowBatteryThreshold {
            return
        }
        lidRestorePending = false
        requestLidState(true)
    }

    // MARK: - System sleep (no privilege, #395)

    /// Keeps the system out of idle sleep while still letting the display turn
    /// off on its normal schedule (`caffeinate -i` semantics). Unlike the lid
    /// toggle this is allowed on battery and is not subject to the lid power
    /// policy; it is a personal keep-awake choice, not a lid-closed safeguard.
    func setSystemSleep(_ enabled: Bool) {
        guard !isStopped, enabled != isPreventingSystemSleep else { return }
        if enabled {
            guard systemAssertion.acquire() else {
                lastError = "The system-sleep assertion was refused."
                return
            }
            isPreventingSystemSleep = true
            scheduleSystemAutoOff()
            syncPersistedSystemAwakeIntent()
        } else {
            systemAssertion.release()
            isPreventingSystemSleep = false
            cancelSystemTimer()
            syncPersistedSystemAwakeIntent()
        }
    }

    func setSystemTimer(_ duration: SleepTimerDuration) {
        systemTimer = duration
        if ownership.systemTimerPreset != duration {
            ownership.systemTimerPreset = duration
        }
        guard isPreventingSystemSleep else { return }
        scheduleSystemAutoOff()
        syncPersistedSystemAwakeIntent()
    }

    private func scheduleSystemAutoOff() {
        systemOffTask?.cancel()
        systemOffTask = nil
        guard let interval = systemTimer.timeInterval else {
            systemExpiry = nil
            return
        }
        systemExpiry = now().addingTimeInterval(interval)
        systemOffTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled, let self else { return }
            self.systemTimerFired()
        }
    }

    /// The end of a system-awake timer. Internal so tests exercise it without
    /// waiting.
    func systemTimerFired() {
        guard isPreventingSystemSleep else { return }
        setSystemSleep(false)
        showNotice(.timerEnded)
    }

    private func cancelSystemTimer() {
        systemOffTask?.cancel()
        systemOffTask = nil
        systemExpiry = nil
    }

    // MARK: - Lid sleep (helper-backed, serialized)

    /// Requests the desired lid-sleep state. Every actual `disableSleep` write is
    /// funnelled through one serial worker, so rapid toggles or an unplug during
    /// an in-flight enable cannot leave the system on battery with the lid awake.
    func setLidSleep(_ enabled: Bool) {
        guard !isStopped else { return }
        // Re-fetch the helper's state on every user click so it never acts on a
        // stale readiness/external value.
        helperReadiness.refreshStatus()
        if enabled {
            guard canEnableLidSleep else { return }
            lidRestorePending = false
        } else {
            lidRestorePending = false
            clearPersistedLidAwakeIntent()
        }
        requestLidState(enabled)
    }

    func setLidTimer(_ duration: SleepTimerDuration) {
        lidTimer = duration
        if ownership.lidTimerPreset != duration {
            ownership.lidTimerPreset = duration
        }
        if lidReassertInProgress {
            // The user picked a new duration while the recovery write was in
            // flight; honour it instead of restoring the old deadline when the
            // write lands.
            lidPreservedTimer = duration
            let expiry = duration.timeInterval.map { now().addingTimeInterval($0) }
            lidPreservedExpiry = expiry
            if let expiry {
                scheduleLidAutoOff(until: expiry)
            } else {
                cancelLidTimer()
            }
            syncPersistedLidAwakeIntent()
            return
        }
        guard isPreventingLidSleep else { return }
        scheduleLidAutoOff()
        syncPersistedLidAwakeIntent()
    }

    private func requestLidState(_ enabled: Bool) {
        guard !isStopped else { return }
        if !enabled {
            lidRestorePending = false
            clearPersistedLidAwakeIntent()
            cancelLidReassertState()
            cancelLidVerificationLoop()
        }
        if enabled == desiredLidSleep, !lidWorkerRunning,
           isPreventingLidSleep == enabled, !lidPendingRecovery {
            return
        }
        if enabled != desiredLidSleep { lidIntentGeneration &+= 1 }
        desiredLidSleep = enabled
        startLidWorkerIfNeeded()
    }

    /// One bounded in-session retry for an unconfirmed enable. It runs after the
    /// current worker has returned; if the helper is still unreachable the
    /// durable marker waits for quit/relaunch instead of looping forever.
    private func scheduleLidRecoveryRetry() {
        guard !isStopped else { return }
        let generation = lidIntentGeneration
        let delay = lidRecoveryRetryDelay
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !self.isStopped, self.lidPendingRecovery,
                  self.lidIntentGeneration == generation,
                  !self.lidWorkerRunning else { return }
            self.startLidWorkerIfNeeded()
        }
    }

    private func startLidWorkerIfNeeded() {
        guard !lidWorkerRunning, !isStopped else { return }
        lidWorkerRunning = true
        isApplyingLidSleep = true
        lidWorkerTask = Task { [weak self] in
            await self?.runLidWorker()
        }
    }

    private enum LidWriteOutcome: Equatable {
        case applied
        case superseded
        case blockedByPolicy
        case retryableFailure
        case failed
    }

    private struct LidWriteConfirmation {
        let reply: Bool?
        let writeError: Error?
        let observed: Bool?
        let readError: Error?
    }

    /// The helper write reply is a request result, not proof of the system
    /// state. Always confirm with an independent read, even when the write
    /// request fails, so an old helper cannot report a successful state it
    /// could not observe.
    private func writeAndConfirmLidSleep(_ enabled: Bool) async -> LidWriteConfirmation {
        var reply: Bool?
        var writeError: Error?
        do {
            reply = try await client.setDisableSleep(enabled)
        } catch {
            writeError = error
        }
        var observed: Bool?
        var readError: Error?
        do {
            observed = try await client.readDisableSleep()
        } catch {
            readError = error
        }
        return LidWriteConfirmation(
            reply: reply,
            writeError: writeError,
            observed: observed,
            readError: readError
        )
    }

    private func runLidWorker() async {
        defer {
            lidWorkerRunning = false
            isApplyingLidSleep = false
            lidWorkerTask = nil
        }
        while !isStopped {
            if lidRecoveryRequested {
                lidRecoveryRequested = false
                await performResidualRecovery()
                if lidPendingRecovery, !desiredLidSleep { return }
                continue
            }
            let target = desiredLidSleep
            if target == isPreventingLidSleep && !lidPendingRecovery {
                return
            }
            if target {
                // Re-check after any previous await: an unplug during an in-flight
                // enable must flip the target off before we ever write `1`.
                if !canEnableLidSleep {
                    abandonLidEnableAttempt()
                    if isPreventingLidSleep { continue }
                    return
                }
                let generation = lidIntentGeneration
                switch await performEnableLidSleep(generation: generation) {
                case .applied, .superseded:
                    continue
                case .blockedByPolicy:
                    abandonLidEnableAttempt()
                    if isPreventingLidSleep { continue }
                    return
                case .retryableFailure, .failed:
                    abandonLidEnableAttempt()
                    return
                }
            } else {
                switch await performDisableLidSleep() {
                case .applied, .superseded:
                    continue
                case .retryableFailure:
                    lidDisableAttempts += 1
                    if lidDisableAttempts <= lidDisableRetryDelays.count {
                        let delay = lidDisableRetryDelays[lidDisableAttempts - 1]
                        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                        continue
                    }
                    lidPendingRecovery = true
                    return
                case .blockedByPolicy, .failed:
                    return
                }
            }
        }
    }

    private func abandonLidEnableAttempt() {
        desiredLidSleep = false
        if lidReassertInProgress { markLidProtectionLost() }
        syncPersistedLidAwakeIntent()
        if ownership.ownsDisableSleep {
            lidPendingRecovery = true
            scheduleLidRecoveryRetry()
        }
    }

    private static let foreignActiveMessage =
        "Lid sleep was already disabled by another tool; Status Trio will not change it."

    private func performEnableLidSleep(generation: Int) async -> LidWriteOutcome {
        guard generation == lidIntentGeneration, !isStopped else {
            return .superseded
        }
        guard desiredLidSleep else { return .blockedByPolicy }
        guard canEnableLidSleep else { return .blockedByPolicy }

        // Ensure the helper is actually usable before we talk to it. The
        // `.undetected`/`.detecting` states are optimistic, so a version
        // handshake may still be running; wait for the existing probe (bounded)
        // instead of firing a request that a cold daemon cannot answer (#383).
        if helperCapability == .undetected || helperCapability == .detecting {
            _ = await helperReadiness.verifyForUse()
        }
        guard generation == lidIntentGeneration, !isStopped else {
            return .superseded
        }
        guard desiredLidSleep else { return .blockedByPolicy }
        guard canEnableLidSleep else { return .blockedByPolicy }
        if expireLidSessionIfNeeded(generation: generation) { return .superseded }

        // Never claim ownership of a value the user (or another tool) set first.
        // A cold helper can miss the very first read; retry the transient
        // timeout before deciding the state is unreadable (#383).
        switch await readDisableSleepForEnable(generation: generation) {
        case .value(let current):
            // A successful read proves the state is reachable again, so any
            // earlier "starting"/"unreadable" notice is stale.
            clearTransientLidState()
            if expireLidSessionIfNeeded(generation: generation) { return .superseded }
            return await applyEnableLidSleep(current: current, generation: generation)
        case .superseded:
            return .superseded
        case let .helperStarting(code, detail):
            lidSleepExternalState = .helperStarting
            recordLidFailure(code: code, detail: detail)
            return .failed
        case let .unreadable(code, detail):
            lidSleepExternalState = .stateUnreadable
            recordLidFailure(code: code, detail: detail)
            return .failed
        }
    }

    /// The outcome of trying to read the current `disablesleep` value when the
    /// user enables lid sleep.
    private enum LidReadResult {
        case value(Bool)
        /// The user's intent changed (or the controller stopped) mid-retry.
        case superseded
        /// The helper never answered within the bounded retries.
        case helperStarting(code: String, detail: String)
        /// The helper answered, but not with a usable value.
        case unreadable(code: String, detail: String)
    }

    private func readDisableSleepForEnable(generation: Int) async -> LidReadResult {
        var attempt = 0
        while true {
            if isStopped || generation != lidIntentGeneration { return .superseded }
            guard desiredLidSleep else { return .superseded }
            do {
                return .value(try await client.readDisableSleep())
            } catch {
                if isStopped || generation != lidIntentGeneration {
                    return .superseded
                }
                guard desiredLidSleep else { return .superseded }
                let transient = Self.isTransientHelperFailure(error)
                let (code, detail) = Self.diagnostic(for: error)
                // Only a missing helper (XPC timeout / not yet up) is worth
                // retrying. A daemon-side rejection is a real read failure.
                guard transient, attempt < lidReadRetryDelays.count else {
                    return transient
                        ? .helperStarting(code: code, detail: detail)
                        : .unreadable(code: code, detail: detail)
                }
                let delay = lidReadRetryDelays[attempt]
                attempt += 1
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                if isStopped || generation != lidIntentGeneration { return .superseded }
                guard desiredLidSleep else { return .superseded }
                // The helper may have finished booting while we waited.
                _ = await helperReadiness.verifyForUse()
            }
        }
    }

    private static func isTransientHelperFailure(_ error: Error) -> Bool {
        guard let error = error as? HighPowerModeClientError else {
            // Any other transport-level failure (connection interruption,
            // invalidation) behaves like "helper not reachable yet": retry it.
            return true
        }
        switch error {
        case .helperUnavailable: return true
        // The daemon answered but rejected/failed the read: a real read failure.
        case .rejected: return false
        }
    }

    /// Stable code + loggable detail for any failure on the lid path. Daemon
    /// rejections carry a `DS-*` code inside their payload; a helper that never
    /// answered is tagged `DS-H1`; anything else falls back to `DS-X0`.
    static func diagnostic(for error: Error) -> (code: String, detail: String) {
        guard let clientError = error as? HighPowerModeClientError else {
            return ("DS-X0", error.localizedDescription)
        }
        switch clientError {
        case let .rejected(payload):
            let decoded = DisableSleepDiagnostic.decode(payload)
            return (decoded.code?.rawValue ?? "DS-R0", decoded.detail)
        case .helperUnavailable:
            return ("DS-H1", "helper did not answer (XPC timeout/unavailable)")
        }
    }

    private func recordLidFailure(code: String, detail: String) {
        lidSleepFailureCode = code
        lidSleepFailureDetail = detail
        lidSleepLogger.error(
            "lid sleep failure \(code, privacy: .public): \(detail, privacy: .public)"
        )
    }

    private func setLidErrorMessage(_ message: String) {
        lastLidErrorMessage = message
        lastError = message
    }

    private func clearLidErrorMessageIfOwned() {
        if let lastLidErrorMessage, lastError == lastLidErrorMessage {
            lastError = nil
        }
        lastLidErrorMessage = nil
    }

    private func clearTransientLidState() {
        switch lidSleepExternalState {
        case .helperStarting, .stateUnreadable:
            lidSleepExternalState = nil
            lidSleepFailureCode = nil
            lidSleepFailureDetail = nil
        default: break
        }
    }

    private func applyEnableLidSleep(current: Bool, generation: Int) async -> LidWriteOutcome {
        if generation != lidIntentGeneration || isStopped {
            if current {
                if ownership.ownsDisableSleep { lidPendingRecovery = true }
            } else {
                ownership.ownsDisableSleep = false
                lidPendingRecovery = false
                if !desiredLidSleep {
                    lidDisableAttempts = 0
                    cancelLidTimer()
                }
            }
            return .superseded
        }
        if expireLidSessionIfNeeded(generation: generation) { return .superseded }
        guard desiredLidSleep, !isStopped, canEnableLidSleep else {
            return .blockedByPolicy
        }
        if expireLidSessionIfNeeded(generation: generation) { return .superseded }
        if current {
            if ownership.ownsDisableSleep {
                isPreventingLidSleep = true
                lidPendingRecovery = false
                lidProtectionLost = false
                clearLidErrorMessageIfOwned()
                finishLidReassertIfNeeded()
                syncPersistedLidAwakeIntent()
                return .applied
            }
            lidForeignActive = true
            lidExternalOwnerNames = lidAssertionOwnerProvider()
            lidSleepExternalState = .managedExternally
            return .failed
        }
        // Persist the intent *before* the write so a crash mid-write is recovered
        // on the next launch (this is the durable pending-cleanup record).
        ownership.ownsDisableSleep = true
        lidInFlightWrite = true
        let confirmation = await writeAndConfirmLidSleep(true)
        lidInFlightWrite = false

        let stateIsKnown = confirmation.observed != nil
        let onNow = confirmation.observed == true
        if expireLidSessionIfNeeded(generation: generation) {
            if onNow {
                ownership.ownsDisableSleep = true
                lidPendingRecovery = true
            } else if stateIsKnown {
                ownership.ownsDisableSleep = false
                lidPendingRecovery = false
            } else {
                lidPendingRecovery = ownership.ownsDisableSleep
            }
            return .superseded
        }
        if generation != lidIntentGeneration || isStopped {
            if onNow {
                lidPendingRecovery = true
            } else if stateIsKnown {
                ownership.ownsDisableSleep = false
                lidPendingRecovery = false
            } else {
                lidPendingRecovery = true
            }
            return .superseded
        }
        if onNow {
            isPreventingLidSleep = true
            lidForeignActive = false
            lidSleepExternalState = nil
            lidSleepFailureCode = nil
            lidSleepFailureDetail = nil
            lidExternalOwnerNames = []
            lidPendingRecovery = false
            lidProtectionLost = false
            clearLidErrorMessageIfOwned()
            finishLidReassertIfNeeded()
            syncPersistedLidAwakeIntent()
            return .applied
        }
        guard stateIsKnown else {
            // The write may have landed even though both the reply and the
            // read were lost. Keep the durable marker and hand the cleanup to
            // the bounded recovery path; clearing it here could leave the
            // system permanently unable to sleep after a restart.
            lidPendingRecovery = true
            lidSleepExternalState = .stateUnreadable
            let cause = confirmation.readError
                ?? confirmation.writeError
                ?? HighPowerModeClientError.helperUnavailable
            let (code, detail) = Self.diagnostic(for: cause)
            recordLidFailure(code: code, detail: detail)
            setLidErrorMessage(
                "The helper did not confirm lid sleep prevention; cleanup will be retried. [\(code)]"
            )
            return .retryableFailure
        }
        ownership.ownsDisableSleep = false
        let code = DisableSleepDiagnostic.writeObservedMismatch.rawValue
        recordLidFailure(
            code: code,
            detail: "helper reply=\(String(describing: confirmation.reply)) "
                + "readback=\(String(describing: confirmation.observed))"
        )
        setLidErrorMessage("The helper did not apply lid sleep prevention. [\(code)]")
        return .failed
    }

    private func performDisableLidSleep() async -> LidWriteOutcome {
        guard ownership.ownsDisableSleep || isPreventingLidSleep || lidInFlightWrite else {
            isPreventingLidSleep = false
            lidPendingRecovery = false
            cancelLidTimer()
            return .applied
        }
        lidInFlightWrite = true
        let confirmation = await writeAndConfirmLidSleep(false)
        lidInFlightWrite = false
        if confirmation.observed == false {
            isPreventingLidSleep = false
            ownership.ownsDisableSleep = false
            lidSleepExternalState = nil
            lidSleepFailureCode = nil
            lidSleepFailureDetail = nil
            lidExternalOwnerNames = []
            lidPendingRecovery = false
            lidDisableAttempts = 0
            cancelLidReassertState()
            cancelLidTimer()
            clearLidErrorMessageIfOwned()
            return .applied
        }
        let (code, detail): (String, String)
        if let cause = confirmation.readError ?? confirmation.writeError {
            (code, detail) = Self.diagnostic(for: cause)
        } else {
            code = DisableSleepDiagnostic.writeObservedMismatch.rawValue
            detail = "helper reply=\(String(describing: confirmation.reply)) "
                + "readback=\(String(describing: confirmation.observed))"
        }
        recordLidFailure(code: code, detail: detail)
        setLidErrorMessage("The helper did not clear lid sleep prevention. [\(code)]")
        return .retryableFailure
    }

    /// Schedules the lid auto-off at `expiry` when one is supplied. A recovery
    /// re-assert passes the deadline captured before the external reset, so the
    /// original timer keeps running instead of restarting.
    private func scheduleLidAutoOff(until expiry: Date? = nil) {
        lidOffTask?.cancel()
        lidOffTask = nil
        guard let interval = lidTimer.timeInterval else {
            lidExpiry = nil
            return
        }
        let deadline = expiry ?? now().addingTimeInterval(interval)
        lidExpiry = deadline
        let remaining = max(0, deadline.timeIntervalSince(now()))
        lidOffTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled, let self else { return }
            self.lidTimerFired()
        }
    }

    /// The end of a lid timer. Internal so tests exercise it without waiting.
    func lidTimerFired() {
        guard isPreventingLidSleep || lidReassertInProgress else { return }
        requestLidState(false)
        showNotice(.timerEnded)
    }

    private func cancelLidTimer() {
        lidOffTask?.cancel()
        lidOffTask = nil
        lidExpiry = nil
    }

    // MARK: - Power policy

    /// Feeds the current battery reading. Turning the lid toggle off when the
    /// Mac leaves external power (or the battery gets low) is the safety rule
    /// the issue asks for.
    func updatePowerState(battery: BatteryStatus) {
        let onExternalPower = battery.isPresent ? battery.isConnectedToPower : true
        let powerSourceChanged = onExternalPower != isOnExternalPower
        isOnExternalPower = onExternalPower
        batteryPercentage = battery.percentage
        applyLidPowerPolicy()
        // A source change is also the point where another power-management tool
        // is most likely to have rewritten `disablesleep`. Read the real value
        // instead of trusting the last confirmed session state (#435).
        if powerSourceChanged {
            scheduleLidStateVerification()
        }
        attemptPendingLidRestoreIfNeeded()
    }

    /// Re-applies the battery policy after a power/battery or settings change.
    /// Only acts while on battery:
    ///  - low battery + auto-off → turn off (low-battery notice);
    ///  - battery disallowed → turn off (unplugged notice);
    ///  - otherwise keep running (allowed on battery).
    func applyLidPowerPolicy() {
        guard !isOnExternalPower else { return }
        let wasActive = isPreventingLidSleep || lidWorkerRunning
            || desiredLidSleep || lidInFlightWrite
        guard wasActive else { return }
        let isLow = batteryPercentage <= Self.lowBatteryThreshold
        if autoDisablesLidSleepOnLowBattery && isLow {
            requestLidState(false)
            showNotice(.turnedOffLowBattery)
        } else if !allowsLidSleepOnBattery {
            requestLidState(false)
            showNotice(.turnedOffUnplugged)
        }
    }

    // MARK: - Drift detection (issue #435)

    /// Called when a user-visible surface opens: show the real state before the
    /// user reads the toggle, even if the periodic guard has not fired yet.
    func verifyLidStateIfActive() {
        guard !isStopped, desiredLidSleep, isPreventingLidSleep else { return }
        scheduleLidStateVerification(after: 0)
    }

    /// Coalesces a burst of power-preference notifications into one bounded
    /// read. Only an active, app-owned lid-sleep session is worth checking; an
    /// idle controller does no work.
    private func scheduleLidStateVerification(after delay: TimeInterval? = nil) {
        guard !isStopped, desiredLidSleep, isPreventingLidSleep else { return }
        lidVerificationGeneration &+= 1
        let generation = lidVerificationGeneration
        lidVerificationTask?.cancel()
        let delay = delay ?? lidVerificationDebounce
        lidVerificationTask = Task { [weak self] in
            if delay > 0 {
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, let self,
                  self.lidVerificationGeneration == generation else { return }
            await self.performLidStateVerification()
        }
    }

    /// Reads the real system value for an active session. A false value means
    /// another tool rewrote `disablesleep`; the user's session is still valid,
    /// so try one bounded re-assert before declaring the protection lost.
    private func performLidStateVerification() async {
        guard !isStopped, desiredLidSleep, isPreventingLidSleep,
              !lidWorkerRunning, !lidInFlightWrite, !lidPendingRecovery,
              !isApplyingLidSleep else { return }
        let generation = lidIntentGeneration
        do {
            let observed = try await client.readDisableSleep()
            guard !Task.isCancelled, !isStopped,
                  generation == lidIntentGeneration,
                  desiredLidSleep, isPreventingLidSleep else { return }
            guard !observed else { return }
            handleExternalLidReset()
        } catch {
            // A read failure is not evidence of drift. Keep the last confirmed
            // state and let the next power event retry.
        }
    }

    private func handleExternalLidReset() {
        guard !isStopped, desiredLidSleep, isPreventingLidSleep else { return }
        lidSleepLogger.notice(
            "SleepDisabled was changed externally; re-asserting the active lid-sleep session"
        )
        // The confirmed off value no longer belongs to us: clearing the claim
        // keeps a failed re-assert from later cleaning up another tool's value.
        ownership.ownsDisableSleep = false
        lidPreservedTimer = lidTimer
        lidPreservedExpiry = lidExpiry
        lidReassertInProgress = true
        // The system really is off right now; showing the toggle on would lie
        // until the re-assert lands.
        isPreventingLidSleep = false
        startLidWorkerIfNeeded()
    }

    /// Applies the timer captured before an external reset. Without this a
    /// recovery would silently restart a finite timer from zero.
    private func finishLidReassertIfNeeded() {
        guard let preservedTimer = lidPreservedTimer else {
            scheduleLidAutoOff()
            startLidVerificationLoopIfNeeded()
            syncPersistedLidAwakeIntent()
            return
        }
        lidTimer = preservedTimer
        if ownership.lidTimerPreset != preservedTimer {
            ownership.lidTimerPreset = preservedTimer
        }
        let expiry = lidPreservedExpiry
        lidPreservedTimer = nil
        lidPreservedExpiry = nil
        lidReassertInProgress = false
        if let expiry {
            scheduleLidAutoOff(until: expiry)
        } else {
            lidOffTask?.cancel()
            lidOffTask = nil
            lidExpiry = nil
        }
        startLidVerificationLoopIfNeeded()
        syncPersistedLidAwakeIntent()
    }

    private func cancelLidReassertState() {
        lidReassertInProgress = false
        lidPreservedTimer = nil
        lidPreservedExpiry = nil
    }

    /// A recovery may still have been running when the original deadline
    /// arrived. Re-check the current effective deadline around every await so
    /// an expired session cannot write enable or briefly report itself active.
    private func expireLidSessionIfNeeded(generation: Int) -> Bool {
        guard generation == lidIntentGeneration,
              !isStopped,
              desiredLidSleep,
              isPreventingLidSleep || lidReassertInProgress,
              let expiry = lidReassertInProgress ? lidPreservedExpiry : lidExpiry,
              now() >= expiry else { return false }
        lidTimerFired()
        cancelLidTimer()
        return true
    }

    private func startLidVerificationLoopIfNeeded() {
        guard hasStarted, lidVerificationLoopTask == nil, !isStopped else { return }
        let interval = lidVerificationInterval
        lidVerificationLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    return
                }
                guard let self, !self.isStopped, self.desiredLidSleep else { return }
                guard !self.lidWorkerRunning, !self.lidInFlightWrite,
                      !self.lidPendingRecovery else { continue }
                if self.isPreventingLidSleep {
                    await self.performLidStateVerification()
                }
            }
        }
    }

    private func cancelLidVerificationLoop() {
        lidVerificationLoopTask?.cancel()
        lidVerificationLoopTask = nil
    }

    /// Stops presenting the re-assert as active while retaining durable
    /// ownership until a later read or write confirms the system is off.
    private func markLidProtectionLost() {
        lidReassertInProgress = false
        lidPreservedTimer = nil
        lidPreservedExpiry = nil
        desiredLidSleep = false
        isPreventingLidSleep = false
        lidPendingRecovery = ownership.ownsDisableSleep
        lidDisableAttempts = 0
        cancelLidTimer()
        cancelLidVerificationLoop()
        lidProtectionLost = true
        lidSleepExternalState = nil
        clearPersistedLidAwakeIntent()
        clearLidErrorMessageIfOwned()
        recordLidFailure(
            code: "DS-E1",
            detail: "SleepDisabled was changed externally and the bounded re-assert failed"
        )
    }

    // MARK: - Helper probing / residual recovery

    private func probeHelperAndRecover() {
        guard !isStopped, isHelperReady else {
            if !isHelperReady { helperCapability = .unavailable }
            return
        }
        helperCapability = .detecting
        Task { [weak self] in
            guard let self else { return }
            do {
                let version = try await self.client.protocolVersion()
                guard !self.isStopped else { return }
                self.helperCapability =
                    version < PowerHelperProtocolVersion.disableSleep ? .needsUpdate : .available
            } catch {
                guard !self.isStopped else { return }
                // A helper that answers readiness but cannot name a version is a
                // pre-handshake (old) helper: treat it as needing an update.
                self.helperCapability = self.isHelperReady ? .needsUpdate : .unavailable
            }
            await self.recoverResidualIfOwned()
            if self.lidPendingRecovery, self.isPreventingLidSleep {
                self.startLidWorkerIfNeeded()
            }
            self.attemptPendingLidRestoreIfNeeded()
        }
    }

    /// Only clears `disablesleep` when *we* set it and it is still on. A value
    /// the user set through another tool is left untouched.
    private func recoverResidualIfOwned() async {
        // Residual cleanup is for a leftover value, never for a toggle the user
        // is intentionally holding on. Without this guard a readiness blip
        // during an active session would silently turn lid sleep back off.
        guard !lidRestorePending, !isPreventingLidSleep, !desiredLidSleep,
              !lidWorkerRunning, !lidInFlightWrite, !isStopped else { return }
        guard ownership.ownsDisableSleep,
              helperReadiness.isReady,
              helperCapability.supportsDisableSleep,
              helperCapability != .needsUpdate else { return }
        // Run through the same serial worker as user toggles so a recovery read
        // and a toggle can never race each other.
        lidRecoveryRequested = true
        startLidWorkerIfNeeded()
        await lidWorkerTask?.value
    }

    /// Clears our own leftover `disablesleep` value. Runs inside the lid worker,
    /// so it never overlaps an enable/disable write, and re-checks the user's
    /// intent after every await before touching state.
    private func performResidualRecovery() async {
        isRecoveringResidual = true
        defer { isRecoveringResidual = false }
        let generation = lidIntentGeneration
        guard canContinueResidualRecovery(generation),
              ownership.ownsDisableSleep,
              helperReadiness.isReady,
              helperCapability.supportsDisableSleep,
              helperCapability != .needsUpdate else { return }
        guard let current = try? await client.readDisableSleep() else {
            if canContinueResidualRecovery(generation) { lidPendingRecovery = true }
            return
        }
        // A later read that succeeds means the earlier "couldn't read" notice is
        // no longer true; don't leave it hanging in the card (#383).
        if canContinueResidualRecovery(generation) { clearTransientLidState() }
        guard canContinueResidualRecovery(generation) else { return }
        if !current {
            ownership.ownsDisableSleep = false
            lidPendingRecovery = false
            return
        }
        let confirmation = await writeAndConfirmLidSleep(false)
        // A toggle that arrived while the write was out owns the session now.
        guard canContinueResidualRecovery(generation) else { return }
        guard confirmation.observed == false else {
            lidPendingRecovery = true
            return
        }
        ownership.ownsDisableSleep = false
        isPreventingLidSleep = false
        lidPendingRecovery = false
    }

    private func canContinueResidualRecovery(_ generation: Int) -> Bool {
        generation == lidIntentGeneration && !isStopped
            && !desiredLidSleep && !isPreventingLidSleep
    }

    // MARK: - Notices

    /// Best-effort list of app names holding a sleep-preventing power assertion.
    /// macOS does not record who set `disablesleep`, so this is only a hint.
    nonisolated static func systemLidSleepAssertionOwners() -> [String] {
        var assertionRef: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertionRef) == kIOReturnSuccess,
              let cf = assertionRef?.takeRetainedValue() else { return [] }
        let dict = cf as NSDictionary
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var names: [String] = []
        for case let key as NSNumber in dict.allKeys {
            let pid = pid_t(key.intValue)
            if pid == ownPID { continue }
            guard let assertions = dict[key] as? [[String: Any]] else { continue }
            let prevents = assertions.contains { item in
                (item[kIOPMAssertionTypeKey as String] as? String)?.contains("Prevent") == true
            }
            guard prevents else { continue }
            if let name = NSRunningApplication(processIdentifier: pid)?.localizedName,
               !name.isEmpty {
                names.append(name)
            }
        }
        var seen = Set<String>()
        var unique: [String] = []
        for name in names where !seen.contains(name) {
            seen.insert(name)
            unique.append(name)
        }
        return Array(unique.prefix(3))
    }

    private func showNotice(_ value: SleepControlNotice) {
        notice = value
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }
}
