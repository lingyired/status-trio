import AppKit
import AudioToolbox
import Combine
import Foundation

private struct BluetoothDemandSettingsSnapshot: Equatable {
    var enabledPopupSections: Set<PopupSection> = []
    var centerSource: ConnectionCenterSource = .network
    var bluetoothNetworkIconDeviceAddress: String?
    var showsAppleDevicesAndBattery = false
    var refreshesAppleBatteriesInBackground = false
    var showsBluetoothBatteryLevels = false
    var showsBluetoothDeviceList = false
}

private enum BluetoothDemandSource: Hashable {
    case popover
    case settings
    case selectedDeviceIcon
    case iconBluetoothSource
    case backgroundRefresh
    case audioListeningModes
    case legacyToggle
    case authorizationRequest
}

struct BluetoothSettingsDemandToken: Hashable, Sendable {
    fileprivate let id = UUID()
}

/// The privileged-helper readiness the low-battery automation (#246) needs.
///
/// The automation writes Low Power Mode on the user's behalf, so it must not
/// act on a helper that is not actually usable (unregistered, waiting for
/// approval, or unresponsive). Injected so the store can be exercised without a
/// live daemon; production reads the one shared manager.
@MainActor
protocol HelperReadinessProviding {
    /// Whether the helper can serve a write right now.
    var isReady: Bool { get }
    /// Fires whenever `isReady` may have changed, so the automation can
    /// re-evaluate against the current battery snapshot instead of waiting for
    /// the next one.
    var readinessPublisher: AnyPublisher<Bool, Never> { get }
    /// Re-reads the helper's native status/readiness now (called on user action
    /// so a click never acts on a stale helper state).
    func refreshStatus()
    func setBackgroundRecoveryNeeded(_ needed: Bool)
    var recoveryProbePublisher: AnyPublisher<Void, Never> { get }
    func verifyForUse() async -> Bool
}

extension HelperReadinessProviding {
    func refreshStatus() {}
    func setBackgroundRecoveryNeeded(_ needed: Bool) {}
    var recoveryProbePublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    func verifyForUse() async -> Bool { isReady }
}

/// Production provider. Resolves the shared manager lazily so a store that
/// never binds the low-power settings does not touch the helper at all.
@MainActor
struct SharedHelperReadiness: HelperReadinessProviding {
    var isReady: Bool { PrivilegedHelperManager.shared.isReady }

    var readinessPublisher: AnyPublisher<Bool, Never> {
        PrivilegedHelperManager.shared.readinessPublisher
    }

    func refreshStatus() { PrivilegedHelperManager.shared.refreshForUse() }
    func setBackgroundRecoveryNeeded(_ needed: Bool) {
        PrivilegedHelperManager.shared.setBackgroundRecoveryNeeded(needed)
    }
    var recoveryProbePublisher: AnyPublisher<Void, Never> {
        PrivilegedHelperManager.shared.recoveryProbePublisher
    }
    func verifyForUse() async -> Bool { await PrivilegedHelperManager.shared.verifyForUse() }
}

extension PrivilegedHelperManager: HelperReadinessProviding {
    /// The same `isReady` rule the UI gates the switches with, re-published so
    /// the automation can re-evaluate when approval or responsiveness lands.
    func refreshStatus() { refreshForUse() }

    var readinessPublisher: AnyPublisher<Bool, Never> {
        Publishers.CombineLatest3($isEnabled, $status, $isHelperResponsive)
            .map { enabled, status, isResponsive in
                enabled && status != .notRegistered && isResponsive
            }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
}

@MainActor
final class SystemStatusStore: ObservableObject {
    let airPodsConversationCache = AirPodsConversationCache()

    static let popupDebounceInterval: Duration = .milliseconds(500)

    /// The fallback poll refreshes the battery on every tick: its percentage and
    /// charging state are drawn into the menu bar icon and cannot go stale.
    /// Wi-Fi and volume have push channels (CoreWLAN events, the network path
    /// monitor, CoreAudio property listeners) and are drawn into the same icon,
    /// so while neither the popover nor the Settings window is open they are
    /// refreshed every fourth tick as a watchdog against a missed event. Four
    /// ticks are 60 seconds at the default interval, 20 at the 5-second minimum
    /// and 240 at the 60-second maximum, next to a push path that has already
    /// reported every change it saw.
    static let hiddenFallbackTickStride = 4

    /// How many consecutive fallback ticks the display-asleep flag may skip
    /// before one tick runs anyway. A display-only sleep (screen saver, the
    /// display-sleep timer, or a Mac whose system sleep is off) is cleared only
    /// by `screensDidWakeNotification`; if that single notification is lost, an
    /// unbounded skip would freeze the battery reading drawn into the menu bar
    /// icon for the rest of the session. Twenty ticks are five minutes at the
    /// default interval, so a lost notification costs at most one refresh per
    /// cap.
    static let maximumDisplayAsleepSkips = 20

    /// Tolerance for the fallback poll. Without one, macOS must wake the CPU on
    /// an exact schedule to satisfy the timer, which is exactly what an idle
    /// menu bar app should not ask for; a fifth of the interval still samples
    /// often enough for a value that the push channels did not report.
    static func refreshSleepTolerance(for interval: Duration) -> Duration {
        interval / 5
    }

    @Published private(set) var wifiPowerIsChanging = false
    @Published private(set) var wifiPowerFailed = false
    /// The radio state the most recent summary/quick power request asked for.
    /// A failed write stays visible until a snapshot reports this state, since
    /// macOS can also change the radio from System Settings while the panel is
    /// open. A mismatched or missing interface leaves the failure in place.
    private var requestedWiFiPowerState: Bool?
    @Published private(set) var snapshot: StatusSnapshot
    @Published private(set) var popupSnapshot: StatusSnapshot
    /// The VPN row's value. Deliberately not part of `StatusSnapshot`: nothing
    /// in the menu bar or the Dock icon draws it, and folding it in would put a
    /// third signal on the snapshot's equality path for no rendering gain.
    @Published private(set) var vpnStatus: VPNStatus
    /// True while the popover is waiting for a Wi-Fi name it has not read yet.
    @Published private(set) var isResolvingWiFiName = false
    /// Whether the system marks the current path as bandwidth-restricted.
    /// Read from `NWPath.isConstrained` and shown on the network row. It stays
    /// out of `StatusSnapshot` on purpose: nothing draws it, so the icon render
    /// keys should not gain a signal for a popover-only label.
    @Published private(set) var isNetworkConstrained = false
    @Published private(set) var liveVolume: VolumeStatus
    @Published private(set) var liveBrightness: BrightnessStatus
    @Published private(set) var liveInput = AudioInputStatus.empty
    @Published private(set) var betterDisplayState = BetterDisplayCatalogUpdate(
        devices: [], availability: .idle
    )
    var betterDisplayDevices: [BetterDisplayDevice] { betterDisplayState.devices }
    var betterDisplayAvailability: BetterDisplayAvailability { betterDisplayState.availability }
    let batteryDetails: BatteryDetailsController
    /// The single owner of periodic whole-machine power reads shared by the
    /// icon centre slot, the panel summary and the details page.
    let powerSampling: PowerSamplingService
    /// The single owner of periodic hardware metrics (CPU/GPU usage, CPU
    /// temperature, fan RPM). Consumers register a demand; with no consumer it
    /// does no work at all.
    let hardwareMetrics: HardwareMetricsService
    /// The visible hardware detail page's on-demand top-application list.
    let topApps: TopAppsService
    let wifiNetworks: WiFiNetworkController
    /// The wired link's address configuration. Read while the popover is open on
    /// an Ethernet connection and dropped when either stops being true, so the
    /// row never shows the address of a link the user has left.
    let primaryLink: PrimaryLinkController
    /// The private LAN address. Popover-only state like `primaryLink`, and read
    /// only while the popover is open with the Local IP row switched on.
    let localIP: LocalIPController
    let bluetoothDevices: BluetoothDeviceController
    let bluetoothPower: BluetoothRadioPowerController
    /// The VPN summary row's start/stop path. It holds the system service ID,
    /// not a display name, and reports a confirmed transition or a bounded
    /// failure (#272).
    let vpnPower: VPNPowerController
    let mihomoTunnel: MihomoTunnelController
    let mobileBattery: MobileBatteryController
    let appleDeviceDiscovery: AppleDeviceDiscoveryController
    /// The AirPods listening-mode surface. A separate owner from `bluetoothDevices`
    /// (the plan's Option B): its own discovery/write lifecycle, so the delicate
    /// paired-device controller is not widened by it. The Bluetooth view drives it
    /// from the same appear/disappear and refresh hooks the device list uses.
    let bluetoothListeningModes: BluetoothListeningModeController
    /// The Low Power Mode write path. Dormant until the opt-in enables it, so
    /// the privileged helper is never contacted while the feature is off.
    let lowPowerMode: LowPowerModeController
    /// The High Power Mode write path (#235). Same helper as `lowPowerMode`,
    /// dormant for the same reason; the two bridges share the one LaunchDaemon.
    let highPowerMode: HighPowerModeController
    /// Keep-awake quick actions (#295): display assertion plus the helper-backed
    /// lid-close toggle. Dormant until the user turns one on.
    let sleepControl: SleepControlController
    /// System light/dark appearance quick action. Reads/writes through the
    /// runtime-resolved SkyLight entry points; inert when they are missing.
    let appearance: SystemAppearanceController
    /// Night Shift quick action. Reads/writes through a validated
    /// CoreBrightness client; inert when the ABI does not match.
    let nightShift: NightShiftController
    /// One-shot session commands (Lock Screen, Screen Saver).
    let sessionActions: SessionActionController
    /// The low-battery → Low Power Mode automation (#246).
    private let lowPowerAutoEnable = LowPowerAutoEnableController()
    /// The full-battery → Low Power Mode automation (#423). Independent of the
    /// one above: its own switch, its own cycle.
    private let lowPowerAutoDisable = LowPowerAutoDisableController()
    private var autoLowPowerVerificationTask: Task<Void, Never>?
    private var autoLowPowerVerificationRequested = false
    private var autoLowPowerHelperVerified = false
    /// Helper readiness for the #246 automation. Production reads the shared
    /// manager; tests inject a fake.
    private let helperReadiness: any HelperReadinessProviding

    private let batteryMonitor: any BatteryMonitoring
    private var batteryBurstTask: Task<Void, Never>?
    private let wifiMonitor: any WiFiMonitoring
    private let connectionMonitor: (any NetworkConnectionMonitoring)?
    private let vpnMonitor: (any VPNMonitoring)?
    private let volumeMonitor: any VolumeMonitoring
    private let brightnessMonitor: any BrightnessMonitoring
    private let inputMonitor: (any AudioInputMonitoring)?
    private let volumeController: (any VolumeControlling)?
    private let volumeFeedback: (any VolumeFeedbackPlaying)?
    private let bluetoothProfilerCache: BluetoothProfilerReportCache
    private var refreshInterval: Duration
    private let nameResolutionTimeout: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let popupDebounceSleep: @Sendable (Duration) async throws -> Void
    private let wakeNotificationCenter: NotificationCenter
    private var monitorTasks: [Task<Void, Never>] = []
    private var vpnUpdateTask: Task<Void, Never>?
    private var isVPNActiveForPopover = false
    private var inputUpdateTask: Task<Void, Never>?
    private var inputSettingsCancellable: AnyCancellable?
    private var externalVolumeSettingsCancellable: AnyCancellable?
    private weak var boundExternalVolumeSettings: SettingsStore?
    private var externalBrightnessSettingsCancellable: AnyCancellable?
    private var brightnessScaleSettingsCancellable: AnyCancellable?
    private weak var boundExternalBrightnessSettings: SettingsStore?
    private var localIPSettingsCancellable: AnyCancellable?
    private var applicationEnergySettingsCancellable: AnyCancellable?
    private var isApplicationEnergyEnabled = false
    private var isApplicationEnergySystemAsleep = false
    private var isApplicationEnergyDisplayAsleep = false
    private var mobileBatterySettingsCancellable: AnyCancellable?
    private var lowPowerModeSettingsCancellable: AnyCancellable?
    private var lowPowerModeSnapshotCancellable: AnyCancellable?
    private var sleepControlPowerCancellable: AnyCancellable?
    private var lowPowerAutoEnableCancellable: AnyCancellable?
    /// The threshold and the helper readiness are preconditions of #246 rather
    /// than battery events, so each has its own subscription to re-evaluate.
    private var lowPowerAutoEnableThresholdCancellable: AnyCancellable?
    private var lowPowerAutoEnableReadinessCancellable: AnyCancellable?
    /// The #423 automation follows the same shape: its own switch, threshold,
    /// and readiness trigger, so a change to any of them re-evaluates the
    /// current snapshot instead of waiting for a battery tick.
    private var lowPowerAutoDisableCancellable: AnyCancellable?
    private var lowPowerAutoDisableThresholdCancellable: AnyCancellable?
    /// The settings that drive the low-battery automation. Weak so the store
    /// does not extend the settings lifetime past the app environment.
    private weak var boundLowPowerSettings: SettingsStore?
    private var appleDeviceSettingsCancellable: AnyCancellable?
    private var appleBackgroundSettingsCancellable: AnyCancellable?
    private var appleEligibilitySettingsCancellable: AnyCancellable?
    private var nearbyBLESettingsCancellables: Set<AnyCancellable> = []
    private var bluetoothSettingsCancellables: Set<AnyCancellable> = []
    private var bluetoothAuthorizationCancellable: AnyCancellable?
    private var inputSettingEnabled = false
    private var isInputEnabled = false
    private var refreshTask: Task<Void, Never>?
    private var lastFallbackRefreshAt: Date?
    private var fallbackTickCount = 0
    /// Consecutive fallback ticks skipped because the display was asleep. Reset
    /// by either wake notification and whenever a tick actually runs, so
    /// `maximumDisplayAsleepSkips` bounds how long a lost display-wake
    /// notification can stop the poll.
    private var displayAsleepSkipCount = 0
    private var popupPublishTask: Task<Void, Never>?
    private var wifiNameResolutionTask: Task<Void, Never>?
    /// Teardown-owned notification registrations.
    ///
    /// `deinit` is nonisolated, so these are `nonisolated(unsafe)`: they are only
    /// ever mutated on the main actor while the store is alive, and the one
    /// operation the teardown performs on them —
    /// `NotificationCenter.removeObserver(_:)` — is safe to call from any
    /// thread. This mirrors the existing `wakeObserver` pattern and avoids
    /// `MainActor.assumeIsolated`, which is a fatal assertion rather than a hop
    /// if the last reference is released off the main thread.
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var systemSleepObserver: NSObjectProtocol?
    nonisolated(unsafe) private var displaySleepObserver: NSObjectProtocol?
    nonisolated(unsafe) private var displayWakeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var diskTopologyObservers: [NSObjectProtocol] = []
    /// A Low Power Mode change can leave the rest of the battery reading
    /// identical, so `BatteryMonitor`'s re-read publishes no new snapshot and
    /// the controllers would stay stale. This documented Foundation event
    /// refreshes them directly; High Power Mode, which Foundation does not
    /// report, is covered by `powerModeNotifications`.
    nonisolated(unsafe) private var powerStateObserver: NSObjectProtocol?
    /// High Power Mode has no public Foundation notification; `powerd`'s notify
    /// key is the only event the app can observe for a system-side change.
    private let powerModeNotifications: any PowerModeNotificationMonitoring
    /// The last battery snapshot values the power-mode controllers were told
    /// about, so a power-source or Low Power Mode change re-reads both modes
    /// without polling the helper on every ordinary percentage update.
    private var lastBatteryLowPowerMode: Bool?
    private var lastBatteryConnectedToPower: Bool?
    private var lastPublishedSnapshot: StatusSnapshot?
    /// Optimistic display brightness while the backend confirms the write.
    private var pendingBrightnessScalars: [String: Double] = [:]
    /// The monitor's publication sequence when each optimistic target began.
    /// Any later publication supersedes the target, even if a confirmation was
    /// coalesced away by the update stream.
    private var pendingBrightnessSequences: [String: UInt64] = [:]
    /// Displays whose brightness is currently owned by an active pointer gesture
    /// (slider drag/wheel). While active, a stale read-back must not move the
    /// target; the pointer's value wins until the gesture ends.
    private var brightnessGestureDisplayIDs: Set<String> = []
    /// True while a pointer drag/click owns the volume slider. The panel reads
    /// this to skip its 10 Hz level coalescer so the row follows the gesture
    /// instead of lagging behind it. Wheel gestures are tracked separately by
    /// the panel view model; background monitor reads never set it, so those
    /// still coalesce.
    private(set) var isVolumeGestureActive = false
    /// Optimistic input gain while the input monitor confirms the write.
    private var pendingInputScalar: Double?
    private var pendingInputDeviceID: AudioDeviceID?
    private var hasStarted = false
    private var hasStopped = false
    @Published private(set) var isPopoverVisible = false
    private(set) var popoverOpenGeneration: UInt64 = 0
    @Published private(set) var trustedAppleDeviceCandidates: [AppleDeviceCandidate] = []
    /// Which Apple identities the last completed discovery actually returned.
    /// `nil` means no cycle has completed, so an empty list is not proof of
    /// absence. Used only to bound the display projection, never to delete the
    /// stored metadata.
    @Published private(set) var appleDeviceLastSuccessfulIDs: Set<AppleDeviceID>?
    @Published private(set) var trustedAppleDeviceDiscoveryGeneration: UInt64 = 0
    /// True while the display is asleep. The fallback poll skips its work then,
    /// because no menu bar or Dock tile is on screen to keep fresh.
    @Published private(set) var isDisplayAsleep = false
    /// Bumped on every system wake. UI owners use it to re-materialize state
    /// that macOS can leave stale across a full sleep, independent of the
    /// display-sleep flag.
    @Published private(set) var systemWakeGeneration: UInt64 = 0
    /// Bumped on every real screen wake, even when `isDisplayAsleep` was
    /// already cleared by an earlier system wake. A late external display must
    /// still get its post-wake check.
    @Published private(set) var displayWakeGeneration: UInt64 = 0
    private var isSettingsVisible = false
    private var isBrightnessSettingsVisible = false
    private var isBluetoothMonitoringSuspendedForPower = false
    private weak var boundBluetoothSettings: SettingsStore?
    private var hasBluetoothSettingsBinding = false
    private var bluetoothSettingsSnapshot = BluetoothDemandSettingsSnapshot()
    private var bluetoothSettingsDemandTokens: Set<BluetoothSettingsDemandToken> = []
    private var legacyBluetoothSettingsDemandClaimCount = 0
    private var isLegacyBluetoothDemandEnabled = false
    private var isIconBluetoothDemandActive = false
    private var isBluetoothAuthorizationRequestPending = false
    private var isReconcilingBluetoothDemand = false
    private var needsBluetoothDemandReconciliation = false
    private var appliedBluetoothDemandSources: Set<BluetoothDemandSource> = []
    private var bluetoothProfilerReaderToken: BluetoothProfilerReportCache.ReaderToken?
    /// Whether the wired link panel is the open detail panel. The controller
    /// itself follows the connection; this only records that the panel is on
    /// screen, which is what decides whether the built popover content can be
    /// kept for a rapid reopen.
    private var isPrimaryLinkPanelOpen = false
    /// Whether the Local IP row is switched on. The controller itself follows
    /// the popover's own visibility; this is the settings half of its
    /// activation, so the read runs only while the row is actually drawn.
    private var isLocalIPEnabled = false

    init(
        batteryMonitor: any BatteryMonitoring,
        wifiMonitor: any WiFiMonitoring,
        connectionMonitor: (any NetworkConnectionMonitoring)? = nil,
        vpnMonitor: (any VPNMonitoring)? = nil,
        volumeMonitor: any VolumeMonitoring,
        brightnessMonitor: any BrightnessMonitoring = BrightnessMonitor(),
        inputMonitor: (any AudioInputMonitoring)? = nil,
        volumeFeedback: (any VolumeFeedbackPlaying)? = VolumeFeedbackPlayer(),
        refreshInterval: Duration = .seconds(15),
        nameResolutionTimeout: Duration = .milliseconds(1500),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { interval in
            try await Task.sleep(
                for: interval,
                tolerance: SystemStatusStore.refreshSleepTolerance(for: interval)
            )
        },
        popupDebounceSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        wakeNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        batteryDetails: BatteryDetailsController = BatteryDetailsController(),
        powerSampling: PowerSamplingService = PowerSamplingService(),
        hardwareMetrics: HardwareMetricsService = HardwareMetricsService(),
        topApps: TopAppsService = TopAppsService(),
        wifiNetworks: WiFiNetworkController = WiFiNetworkController(),
        primaryLink: PrimaryLinkController = PrimaryLinkController(),
        localIP: LocalIPController = LocalIPController(),
        bluetoothDevices: BluetoothDeviceController = BluetoothDeviceController(),
        bluetoothPower: BluetoothRadioPowerController = BluetoothRadioPowerController(),
        bluetoothProfilerCache: BluetoothProfilerReportCache = .shared,
        mobileBattery: MobileBatteryController = MobileBatteryController(),
        appleDeviceDiscovery: AppleDeviceDiscoveryController = AppleDeviceDiscoveryController(),
        bluetoothListeningModes: BluetoothListeningModeController = BluetoothListeningModeController(),
        lowPowerMode: LowPowerModeController = LowPowerModeController(),
        highPowerMode: HighPowerModeController = HighPowerModeController(),
        sleepControl: SleepControlController = SleepControlController(),
        appearance: SystemAppearanceController = SystemAppearanceController(),
        nightShift: NightShiftController = NightShiftController(),
        sessionActions: SessionActionController = SessionActionController(),
        helperReadiness: (any HelperReadinessProviding)? = nil,
        powerModeNotifications: any PowerModeNotificationMonitoring = PowerModeNotificationMonitor(),
        vpnConnectionController: any VPNConnectionControlling = SystemVPNConnectionController(),
        mihomoTunnel: MihomoTunnelController = MihomoTunnelController(),
        initialSnapshot: StatusSnapshot = .placeholder
    ) {
        self.batteryMonitor = batteryMonitor
        self.wifiMonitor = wifiMonitor
        self.connectionMonitor = connectionMonitor
        self.vpnMonitor = vpnMonitor
        self.volumeMonitor = volumeMonitor
        self.brightnessMonitor = brightnessMonitor
        self.inputMonitor = inputMonitor
        self.volumeController = volumeMonitor as? any VolumeControlling
        self.volumeFeedback = volumeFeedback
        self.refreshInterval = refreshInterval
        self.nameResolutionTimeout = nameResolutionTimeout
        self.sleep = sleep
        self.popupDebounceSleep = popupDebounceSleep
        self.wakeNotificationCenter = wakeNotificationCenter
        self.batteryDetails = batteryDetails
        self.powerSampling = powerSampling
        self.hardwareMetrics = hardwareMetrics
        self.topApps = topApps
        batteryDetails.powerSampling = powerSampling
        self.wifiNetworks = wifiNetworks
        self.primaryLink = primaryLink
        self.localIP = localIP
        self.bluetoothDevices = bluetoothDevices
        self.bluetoothPower = bluetoothPower
        self.vpnPower = VPNPowerController(backend: vpnConnectionController, refresh: {})
        self.mihomoTunnel = mihomoTunnel
        self.bluetoothProfilerCache = bluetoothProfilerCache
        self.mobileBattery = mobileBattery
        self.appleDeviceDiscovery = appleDeviceDiscovery
        self.bluetoothListeningModes = bluetoothListeningModes
        bluetoothListeningModes.setConnectionObservationProvider { [weak bluetoothDevices] in
            bluetoothDevices?.connectionObservationSnapshot
        }
        self.lowPowerMode = lowPowerMode
        self.highPowerMode = highPowerMode
        self.sleepControl = sleepControl
        self.appearance = appearance
        self.nightShift = nightShift
        self.sessionActions = sessionActions
        self.helperReadiness = helperReadiness ?? SharedHelperReadiness()
        self.powerModeNotifications = powerModeNotifications
        self.snapshot = initialSnapshot
        self.popupSnapshot = initialSnapshot
        self.vpnStatus = .placeholder
        self.liveVolume = initialSnapshot.volume
        let initialOutput = initialSnapshot.volume.outputDevices.first(where: \.isCurrent) ?? initialSnapshot.volume.currentDevice
        airPodsConversationCache.updateRoute(initialOutput.map { PanelAudioDeviceID(id: $0.id, uid: $0.uid) })
        self.liveBrightness = initialSnapshot.brightness
        bluetoothAuthorizationCancellable = bluetoothDevices.$authorizationStatus
            .sink { [weak self] _ in
                guard let self else { return }
                self.reconcileBluetoothDemand()
            }
        vpnPower.refresh = { [weak self] in self?.vpnMonitor?.refresh() }
        mihomoTunnel.onUpdate = { [weak self] info in self?.applyMihomoTunnel(info) }
    }

    deinit {
        if let wakeObserver {
            wakeNotificationCenter.removeObserver(wakeObserver)
        }
        if let systemSleepObserver {
            wakeNotificationCenter.removeObserver(systemSleepObserver)
        }
        if let displaySleepObserver {
            wakeNotificationCenter.removeObserver(displaySleepObserver)
        }
        if let displayWakeObserver {
            wakeNotificationCenter.removeObserver(displayWakeObserver)
        }
        for observer in diskTopologyObservers {
            wakeNotificationCenter.removeObserver(observer)
        }
        if let powerStateObserver {
            NotificationCenter.default.removeObserver(powerStateObserver)
        }
        powerModeNotifications.stop()
        monitorTasks.forEach { $0.cancel() }
        inputUpdateTask?.cancel()
        refreshTask?.cancel()
        popupPublishTask?.cancel()
    }

    func start() {
        guard !hasStarted, !hasStopped else { return }
        hasStarted = true
        updateApplicationEnergyDemand()
        wifiMonitor.setDetailsVisible(false)
        volumeMonitor.setDetailsVisible(false)
        brightnessMonitor.setDetailsVisible(false)

        wakeObserver = wakeNotificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.systemWakeGeneration &+= 1
                // Either wake notification self-heals the flag: a wake cycle
                // that delivers only this one must not leave the fallback poll
                // disabled for the rest of the session. A dark or network wake
                // can fire with the display still off, so the poll resumes
                // until the next display-sleep notification; bounded
                // over-polling is the safe direction, permanent staleness is
                // not.
                self.isDisplayAsleep = false
                // Rebuild the CPU tick baseline and refresh hardware metrics once
                // a card consumer exists again.
                self.hardwareMetrics.wake()
                self.topApps.wake()
                // Unlike the icon fallback poll, an energy scan must stay
                // paused through a dark wake while the display is still off.
                self.isApplicationEnergySystemAsleep = false
                self.updateApplicationEnergyDemand()
                self.bluetoothDevices.setSystemSleeping(false)
                self.volumeMonitor.setDisplayAsleep(false)
                self.brightnessMonitor.setDisplayAsleep(false)
                self.brightnessMonitor.topologyChanged()
                self.displayAsleepSkipCount = 0
                self.reconcileBluetoothDemand()
                self.recoverAll()
                self.refreshAll()
            }
        }

        systemSleepObserver = wakeNotificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isApplicationEnergySystemAsleep = true
                self?.updateApplicationEnergyDemand()
                // The system gate alone pauses nearby BLE here. The display
                // gate is a real display signal: only `screensDidSleep` sets
                // it, so a wake cycle that never sends `screensDidWake` does
                // not strand the scanner behind a stale display flag.
                self?.bluetoothDevices.setSystemSleeping(true)
                self?.reconcileBluetoothDemand()
                // Stop hardware sampling and discard any in-flight read while
                // the machine is asleep.
                self?.hardwareMetrics.sleep()
                self?.topApps.sleep()
            }
        }

        displaySleepObserver = wakeNotificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isDisplayAsleep = true
                self?.isApplicationEnergyDisplayAsleep = true
                self?.updateApplicationEnergyDemand()
                self?.bluetoothDevices.setDisplaySleeping(true)
                self?.volumeMonitor.setDisplayAsleep(true)
                self?.brightnessMonitor.setDisplayAsleep(true)
            }
        }

        displayWakeObserver = wakeNotificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // A real screen wake, even when the display-sleep flag was
                // already cleared by an earlier system wake. UI owners use this
                // to redo the final post-wake check once the screen topology is
                // actually ready.
                self.displayWakeGeneration &+= 1
                self.isDisplayAsleep = false
                self.isApplicationEnergyDisplayAsleep = false
                // System wake remains the primary path; a display wake can
                // also resume collectors left parked by a missed system wake.
                self.hardwareMetrics.wake(from: .display)
                self.topApps.wake()
                // A display wake also proves that the system is awake, even
                // when its separate system-wake notification was missed.
                self.isApplicationEnergySystemAsleep = false
                self.updateApplicationEnergyDemand()
                self.bluetoothDevices.setDisplaySleeping(false)
                // The display wake proves the system is awake, so clear both
                // gates even when the separate system wake was missed.
                self.bluetoothDevices.setSystemSleeping(false)
                self.volumeMonitor.setDisplayAsleep(false)
                self.brightnessMonitor.setDisplayAsleep(false)
                self.brightnessMonitor.topologyChanged()
                self.displayAsleepSkipCount = 0
                self.reconcileBluetoothDemand()
                self.recoverAll()
                self.refreshAll()
            }
        }

        diskTopologyObservers = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
            wakeNotificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.hasStopped else { return }
                    self.hardwareMetrics.diskTopologyDidChange()
                }
            }
        }

        powerStateObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPowerModeControllers()
            }
        }
        powerModeNotifications.start { [weak self] in
            self?.refreshPowerModeControllers()
        }

        batteryMonitor.start()
        sleepControl.start()
        sleepControl.updatePowerState(battery: snapshot.battery)
        sleepControlPowerCancellable = $snapshot
            .map(\.battery)
            .removeDuplicates()
            .sink { [weak self] battery in
                Task { @MainActor [weak self] in
                    self?.sleepControl.updatePowerState(battery: battery)
                }
            }
        wifiMonitor.start()
        connectionMonitor?.start()
        volumeMonitor.start()
        brightnessMonitor.start()

        if let inputMonitor {
            let inputUpdates = inputMonitor.updates
            inputUpdateTask = Task { [weak self] in
                for await value in inputUpdates {
                    guard let self else { return }
                    self.applyInput(value)
                }
            }
            inputMonitor.setEnabled(inputSettingEnabled)
            isInputEnabled = inputSettingEnabled
            if inputSettingEnabled {
                inputMonitor.setVisible(isPopoverVisible)
                inputMonitor.setDeviceListVisible(isSettingsVisible)
            }
        }

        let batteryUpdates = batteryMonitor.updates
        let wifiUpdates = wifiMonitor.updates
        let connectionUpdates = connectionMonitor?.updates
        let volumeUpdates = volumeMonitor.updates
        let brightnessUpdates = brightnessMonitor.updates
        let betterDisplayCatalogUpdates = volumeMonitor.betterDisplayCatalogUpdates
        var tasks = [
            Task { [weak self] in
                for await value in batteryUpdates {
                    guard let self else { return }
                    self.applyBattery(value)
                }
            },
            Task { [weak self] in
                for await value in wifiUpdates {
                    guard let self else { return }
                    self.applyWiFi(value)
                }
            },
            Task { [weak self] in
                for await value in volumeUpdates {
                    guard let self else { return }
                    self.applyVolume(value)
                }
            },
            Task { [weak self] in
                for await value in brightnessUpdates {
                    guard let self else { return }
                    self.applyBrightness(value)
                }
            },
            Task { [weak self] in
                for await value in betterDisplayCatalogUpdates {
                    guard let self else { return }
                    self.applyBetterDisplayCatalog(value)
                }
            }
        ]
        if let connectionUpdates {
            tasks.append(Task { [weak self] in
                for await value in connectionUpdates {
                    guard let self else { return }
                    self.applyConnection(value)
                }
            })
        }
        monitorTasks = tasks
        reconcileBluetoothDemand()

        startRefreshTask()
    }

    /// Starts (or restarts) the fallback wait loop with the current interval.
    ///
    /// #255: a cadence change must take effect immediately, so changing the
    /// interval cancels the in-flight wait and starts a fresh one. This only
    /// touches the wait task — the hardware monitors keep their own tasks and
    /// are never restarted, and no immediate extra tick is scheduled.
    private func startRefreshTask() {
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let sleep = self?.sleep, let interval = self?.refreshInterval else { return }
                do {
                    try await sleep(interval)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                self?.fallbackRefreshTick()
            }
        }
    }

    func stop() {
        guard !hasStopped else { return }
        hasStopped = true
        isInputEnabled = false
        inputSettingsCancellable?.cancel()
        inputSettingsCancellable = nil
        externalVolumeSettingsCancellable?.cancel()
        externalVolumeSettingsCancellable = nil
        brightnessScaleSettingsCancellable?.cancel()
        brightnessScaleSettingsCancellable = nil
        applicationEnergySettingsCancellable?.cancel()
        applicationEnergySettingsCancellable = nil
        batteryDetails.energyApps.stop()
        mobileBatterySettingsCancellable?.cancel()
        mobileBatterySettingsCancellable = nil
        lowPowerModeSettingsCancellable?.cancel()
        lowPowerModeSettingsCancellable = nil
        lowPowerModeSnapshotCancellable?.cancel()
        lowPowerModeSnapshotCancellable = nil
        sleepControlPowerCancellable?.cancel()
        sleepControlPowerCancellable = nil
        sleepControl.stop()
        lowPowerAutoEnableCancellable?.cancel()
        lowPowerAutoEnableCancellable = nil
        lowPowerAutoEnableThresholdCancellable?.cancel()
        lowPowerAutoEnableThresholdCancellable = nil
        lowPowerAutoEnableReadinessCancellable?.cancel()
        lowPowerAutoEnableReadinessCancellable = nil
        lowPowerAutoDisableCancellable?.cancel()
        lowPowerAutoDisableCancellable = nil
        lowPowerAutoDisableThresholdCancellable?.cancel()
        lowPowerAutoDisableThresholdCancellable = nil
        resetAutoLowPowerVerification()
        boundLowPowerSettings = nil
        appleDeviceSettingsCancellable?.cancel()
        appleDeviceSettingsCancellable = nil
        appleBackgroundSettingsCancellable?.cancel()
        appleBackgroundSettingsCancellable = nil
        appleEligibilitySettingsCancellable?.cancel()
        appleEligibilitySettingsCancellable = nil
        nearbyBLESettingsCancellables.removeAll()
        bluetoothSettingsCancellables.removeAll()
        bluetoothAuthorizationCancellable?.cancel()
        bluetoothAuthorizationCancellable = nil
        bluetoothSettingsDemandTokens.removeAll()
        legacyBluetoothSettingsDemandClaimCount = 0
        isIconBluetoothDemandActive = false
        boundBluetoothSettings = nil
        inputUpdateTask?.cancel()
        inputUpdateTask = nil
        inputMonitor?.stop()
        stopVPNMonitoringForPopover()

        if let wakeObserver {
            wakeNotificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let systemSleepObserver {
            wakeNotificationCenter.removeObserver(systemSleepObserver)
            self.systemSleepObserver = nil
        }
        if let displaySleepObserver {
            wakeNotificationCenter.removeObserver(displaySleepObserver)
            self.displaySleepObserver = nil
        }
        if let displayWakeObserver {
            wakeNotificationCenter.removeObserver(displayWakeObserver)
            self.displayWakeObserver = nil
        }
        for observer in diskTopologyObservers {
            wakeNotificationCenter.removeObserver(observer)
        }
        if let powerStateObserver {
            NotificationCenter.default.removeObserver(powerStateObserver)
            self.powerStateObserver = nil
        }
        diskTopologyObservers.removeAll()
        powerModeNotifications.stop()
        lowPowerMode.onSuccessfulWrite = nil
        highPowerMode.onSuccessfulWrite = nil

        powerSampling.stopAll()
        hardwareMetrics.stopAll()
        topApps.stop()
        batteryDetails.deactivate()
        mobileBattery.stop()
        lowPowerMode.stop()
        highPowerMode.stop()
        lowPowerAutoEnable.reset()
        appleDeviceDiscovery.stop()
        batteryMonitor.stop()
        wifiMonitor.stop()
        connectionMonitor?.stop()
        volumeMonitor.stop()
        brightnessMonitor.stop()
        pendingBrightnessScalars.removeAll()
        pendingBrightnessSequences.removeAll()
        brightnessGestureDisplayIDs.removeAll()
        isVolumeGestureActive = false
        monitorTasks.forEach { $0.cancel() }
        monitorTasks.removeAll()
        refreshTask?.cancel()
        refreshTask = nil
        popupPublishTask?.cancel()
        popupPublishTask = nil
        clearWiFiNameResolution()
        wifiNetworks.deactivate()
        primaryLink.deactivate()
        localIP.deactivate()
        bluetoothDevices.releaseTransientState()
        releaseBluetoothProfilerReader()
        bluetoothListeningModes.shutdown()
    }

    var isVolumeControlAvailable: Bool {
        volumeController != nil && liveVolume.canSetVolume
    }

    var isVolumeControllerAvailable: Bool { volumeController != nil }

    func setVolume(_ scalar: Double) {
        guard !hasStopped,
              volumeController != nil,
              liveVolume.canSetVolume,
              scalar.isFinite else {
            return
        }
        let previousScalar = liveVolume.scalar
        let clampedScalar = min(1, max(0, scalar))
        var nextVolume = liveVolume.replacingScalar(clampedScalar)
        if clampedScalar > 0, liveVolume.isAutoMuted {
            // Raising the level restores sound; mirror the controller's
            // automatic unmute here so the mute icon does not lag behind the
            // read-back. A user's manual mute has isAutoMuted == false and is
            // left untouched.
            nextVolume = nextVolume.replacingMuted(false)
        }
        liveVolume = nextVolume
        publish(snapshot.replacingVolume(liveVolume), immediately: true)
        volumeController?.setVolume(liveVolume.scalar ?? 0)

        // The system plays its own feedback only for the volume changes it
        // mediates; a CoreAudio write is not one of them, so the tick comes
        // from here. Clamping makes a scroll past either end ask for the same
        // scalar again, and that repeat must stay silent.
        if previousScalar != liveVolume.scalar {
            volumeFeedback?.playVolumeChangeFeedback()
        }
    }

    /// Marks the start of a pointer drag/click on the volume slider so the
    /// panel can publish level changes without coalescing them.
    func beginVolumeAdjustment() {
        guard !hasStopped else { return }
        isVolumeGestureActive = true
    }

    func finishVolumeAdjustment() {
        isVolumeGestureActive = false
        volumeController?.flushPendingVolume()
    }

    func toggleMute() {
        guard !hasStopped,
              volumeController != nil,
              liveVolume.canMute else {
            return
        }
        liveVolume = liveVolume.replacingMuted(!liveVolume.isMuted)
        publish(snapshot.replacingVolume(liveVolume), immediately: true)
        volumeController?.toggleMute()
    }

    /// Set the Wi-Fi radio from a surface that is not the Wi-Fi list demand,
    /// such as the status-panel summary row or the menu-bar right-click quick
    /// action. The write goes through the quick-action path so it does not
    /// require an active detail list, and the monitor is refreshed on
    /// completion instead of waiting for the next poll.
    func setWiFiPower(_ enabled: Bool) {
        guard !hasStopped, snapshot.wifi.state != .unavailable, !wifiPowerIsChanging else { return }
        wifiPowerIsChanging = true
        wifiPowerFailed = false
        requestedWiFiPowerState = enabled
        wifiNetworks.setPowerFromQuickAction(enabled) { [weak self] changed in
            guard let self, !self.hasStopped else { return }
            self.wifiPowerIsChanging = false
            self.wifiPowerFailed = !changed
            self.wifiMonitor.refresh()
        }
    }

    /// #272: the VPN summary row's power switch. The controller resolves the
    /// target from the current service list and confirms through the framework
    /// callback before the row leaves its changing state.
    func setVPNPower(_ enabled: Bool) {
        Task { [vpnPower, vpnStatus] in
            await vpnPower.setPower(enabled, status: vpnStatus)
        }
    }

    /// Menu-bar quick action: toggle the Wi-Fi radio while the panel is closed.
    /// No confirmation step (unlike Bluetooth), so it just flips the current
    /// radio state. `.unavailable` means there is no Wi-Fi interface to toggle.
    func toggleWiFiPower() {
        guard !hasStopped, snapshot.wifi.state != .unavailable else { return }
        let isOff = snapshot.wifi.state == .off
        setWiFiPower(isOff)
    }

    func selectOutputDevice(_ device: AudioOutputDevice) {
        guard !hasStopped else { return }
        volumeController?.selectOutputDevice(device.id)
    }

    @discardableResult
    func requestWiFiNameAccess() -> WiFiNameAccessRequestResult {
        guard !hasStopped else { return .notNeeded }
        return wifiMonitor.requestNameAccess()
    }

    func requestBluetoothAuthorization() {
        guard !hasStopped else { return }
        isBluetoothAuthorizationRequestPending = true
        bluetoothDevices.prepareForPresentation()
        reconcileBluetoothDemand()
    }

    func refreshPermissionStatuses(completion: (@MainActor () -> Void)? = nil) {
        guard !hasStopped else {
            completion?()
            return
        }
        bluetoothDevices.refreshAuthorizationStatus()
        reconcileBluetoothDemand()
        completion?()
    }

    /// Cached Wi-Fi name access last reported by Core Location. Reading this never
    /// asks locationd and never waits on a Wi-Fi scan.
    var wifiNameAccess: WiFiNameAccess {
        wifiMonitor.nameAccess
    }

    /// The route where a refused Bluetooth grant is restored. This is not the
    /// Bluetooth pane the gear opens — that one toggles the radio, while a refusal
    /// lives under Privacy & Security. First entry decides the destination; the
    /// second covers the URL scheme itself failing to open.
    static let bluetoothPermissionSettingsURLs: [URL] = [
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Bluetooth",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
    ]
    .compactMap(URL.init(string:))

    /// Opens the Privacy & Security pane where a refused Bluetooth grant is
    /// restored. This is not the Bluetooth pane the gear opens — that one toggles
    /// the radio, while a refusal lives under Privacy & Security.
    func openBluetoothPermissionSettings() {
        for url in Self.bluetoothPermissionSettingsURLs where NSWorkspace.shared.open(url) {
            return
        }
    }

    /// The route where a refused Wi-Fi location grant is restored. Lives under
    /// Privacy & Security, because macOS reads a Wi-Fi name via location services.
    static let locationSettingsURLs: [URL] = [
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocationServices",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"
    ]
    .compactMap(URL.init(string:))

    /// Opens the Privacy & Security pane where a refused Wi-Fi location grant is
    /// restored. Unlike the Bluetooth pane route (which toggles the radio), the
    /// refusal lives under Privacy & Security.
    func openLocationSettings() {
        for url in Self.locationSettingsURLs where NSWorkspace.shared.open(url) {
            return
        }
    }

    func setBluetoothDeviceMonitoringEnabled(_ enabled: Bool) {
        guard !hasStopped else { return }
        isLegacyBluetoothDemandEnabled = enabled
        isBluetoothMonitoringSuspendedForPower = false
        if enabled {
            bluetoothDevices.prepareForPresentation()
        }
        reconcileBluetoothDemand()
    }

    /// Marks the icon's Bluetooth source (an AirPods ring, or a Bluetooth
    /// centre) as an owning consumer of the controller. The menu bar icon is
    /// always visible, so its source needs the device rows and live levels in
    /// the background. Without a demand source here the ordinary empty-demand
    /// path calls `releaseTransientState()`, which resets availability and
    /// drops the rows the icon reads — leaving the icon and the panel stuck on
    /// their loading placeholder. Called by the icon demand wiring.
    func setIconBluetoothDemand(_ active: Bool) {
        guard !hasStopped, isIconBluetoothDemandActive != active else { return }
        isIconBluetoothDemandActive = active
        reconcileBluetoothDemand()
    }

    /// The Bluetooth page owns a consumer only while it is actually visible.
    /// Merely opening Settings on another page must not start CoreBluetooth.
    func setBluetoothSettingsVisible(_ visible: Bool) {
        guard !hasStopped else { return }
        if visible, hasStarted {
            bluetoothDevices.prepareForPresentation()
            legacyBluetoothSettingsDemandClaimCount += 1
            reconcileBluetoothDemand()
        } else if !visible, legacyBluetoothSettingsDemandClaimCount > 0 {
            legacyBluetoothSettingsDemandClaimCount -= 1
            reconcileBluetoothDemand()
        }
    }

    func setBluetoothPower(_ enabled: Bool) async {
        guard !hasStopped else { return }
        guard bluetoothDevices.authorization == .allowed else { return }
        guard await bluetoothPower.setPower(enabled), !hasStopped else { return }
        isBluetoothMonitoringSuspendedForPower = !enabled
        if !enabled {
            // The radio is now off and monitoring is suspended, so no new read
            // will overwrite the cached rows. Drop them (and the stale connected
            // markers they carry) before the demand reconciliation clears the
            // in-memory devices, so the panel never draws last-known devices as
            // if they were live while the radio shows powered off.
            bluetoothDevices.clearCachedDevicesForPowerOff()
        }
        reconcileBluetoothDemand()
    }

    func beginBluetoothSettingsDemand() -> BluetoothSettingsDemandToken? {
        guard !hasStopped, hasStarted else { return nil }
        // Called only when the page is about to be shown, but the canonical
        // authorization value is always safe to publish without starting
        // CoreBluetooth.
        bluetoothDevices.prepareForPresentation()
        let token = BluetoothSettingsDemandToken()
        bluetoothSettingsDemandTokens.insert(token)
        reconcileBluetoothDemand()
        return token
    }

    func endBluetoothSettingsDemand(_ token: BluetoothSettingsDemandToken) {
        guard !hasStopped,
              bluetoothSettingsDemandTokens.remove(token) != nil else {
            return
        }
        reconcileBluetoothDemand()
    }

    /// Binds demand inputs without retaining the settings object itself. Every
    /// consumer uses the value delivered by Combine: `@Published` publishes from
    /// `willSet`, so reading `settings` inside the sink would observe the prior
    /// value during a same-turn toggle.
    func bindBluetoothSettings(_ settings: SettingsStore) {
        guard !hasStopped else { return }
        let previouslyNeededVolumeDetails = needsVolumeDetails
        boundBluetoothSettings = settings
        hasBluetoothSettingsBinding = true
        bluetoothSettingsSnapshot = Self.bluetoothDemandSettingsSnapshot(settings)
        bluetoothSettingsCancellables.removeAll()

        let panelAndDisplay = Publishers.CombineLatest4(
            settings.$enabledPopupSections,
            settings.$connectionCenterSource,
            settings.$bluetoothNetworkIconDeviceAddress,
            settings.$showsAppleDevicesAndBattery
        )
        let backgroundAndRows = Publishers.CombineLatest3(
            settings.$refreshesAppleBatteriesInBackground,
            settings.$showsBluetoothBatteryLevels,
            settings.$showsBluetoothDeviceList
        )

        Publishers.CombineLatest(panelAndDisplay, backgroundAndRows)
            .sink { [weak self] panelAndDisplay, backgroundAndRows in
                guard let self else { return }
                let previouslyNeededVolumeDetails = self.needsVolumeDetails
                self.bluetoothSettingsSnapshot = BluetoothDemandSettingsSnapshot(
                    enabledPopupSections: panelAndDisplay.0,
                    centerSource: panelAndDisplay.1,
                    bluetoothNetworkIconDeviceAddress: panelAndDisplay.2,
                    showsAppleDevicesAndBattery: panelAndDisplay.3,
                    refreshesAppleBatteriesInBackground: backgroundAndRows.0,
                    showsBluetoothBatteryLevels: backgroundAndRows.1,
                    showsBluetoothDeviceList: backgroundAndRows.2
                )
                self.updateVolumeDetailsAfterSettingsChange(
                    previouslyNeeded: previouslyNeededVolumeDetails
                )
                self.updateBrightnessDetailsVisibility()
                self.reconcileBluetoothDemand()
            }
            .store(in: &bluetoothSettingsCancellables)

        updateVolumeDetailsAfterSettingsChange(
            previouslyNeeded: previouslyNeededVolumeDetails
        )
        reconcileBluetoothDemand()
    }

    private static func bluetoothDemandSettingsSnapshot(
        _ settings: SettingsStore
    ) -> BluetoothDemandSettingsSnapshot {
        BluetoothDemandSettingsSnapshot(
            enabledPopupSections: settings.enabledPopupSections,
            centerSource: settings.connectionCenterSource,
            bluetoothNetworkIconDeviceAddress: settings.bluetoothNetworkIconDeviceAddress,
            showsAppleDevicesAndBattery: settings.showsAppleDevicesAndBattery,
            refreshesAppleBatteriesInBackground: settings.refreshesAppleBatteriesInBackground,
            showsBluetoothBatteryLevels: settings.showsBluetoothBatteryLevels,
            showsBluetoothDeviceList: settings.showsBluetoothDeviceList
        )
    }

    private func currentBluetoothDemandSources() -> Set<BluetoothDemandSource> {
        var sources: Set<BluetoothDemandSource> = []

        if isIconBluetoothDemandActive {
            sources.insert(.iconBluetoothSource)
        }

        let isPopoverBluetoothVisible: Bool
        if hasBluetoothSettingsBinding {
            isPopoverBluetoothVisible = isPopoverVisible
                && bluetoothSettingsSnapshot.enabledPopupSections.contains(.bluetooth)
            if !bluetoothSettingsDemandTokens.isEmpty
                || legacyBluetoothSettingsDemandClaimCount > 0 {
                sources.insert(.settings)
            }
            if bluetoothSettingsSnapshot.centerSource == .bluetoothDevice,
               bluetoothSettingsSnapshot.bluetoothNetworkIconDeviceAddress?.isEmpty == false {
                sources.insert(.selectedDeviceIcon)
            }
            let backgroundEligible = bluetoothSettingsSnapshot.showsAppleDevicesAndBattery
                && bluetoothSettingsSnapshot.showsBluetoothBatteryLevels
                && bluetoothSettingsSnapshot.showsBluetoothDeviceList
            if backgroundEligible,
               bluetoothSettingsSnapshot.refreshesAppleBatteriesInBackground {
                sources.insert(.backgroundRefresh)
            }
            if isPopoverVisible,
               bluetoothSettingsSnapshot.enabledPopupSections.contains(.volume),
               (
                   liveVolume.currentDevice?.isBluetoothAudio == true
                       || liveVolume.outputDevices.contains(where: \.isBluetoothAudio)
               ) {
                sources.insert(.audioListeningModes)
            }
        } else {
            // The pre-binding API is kept for tests and embedders. Production
            // binds settings before start and is gated by the snapshot above.
            isPopoverBluetoothVisible = isPopoverVisible
        }

        if isPopoverBluetoothVisible {
            sources.insert(.popover)
        }
        if isLegacyBluetoothDemandEnabled {
            sources.insert(.legacyToggle)
        }
        if isBluetoothAuthorizationRequestPending {
            sources.insert(.authorizationRequest)
        }
        return sources
    }

    private func reconcileBluetoothDemand() {
        guard !hasStopped else { return }
        if hasBluetoothSettingsBinding && !hasStarted {
            return
        }
        if isReconcilingBluetoothDemand {
            needsBluetoothDemandReconciliation = true
            return
        }
        isReconcilingBluetoothDemand = true
        while !hasStopped {
            needsBluetoothDemandReconciliation = false
            reconcileBluetoothDemandOnce()
            if !needsBluetoothDemandReconciliation {
                break
            }
        }
        if !hasStopped {
            isReconcilingBluetoothDemand = false
        }
    }

    private func reconcileBluetoothDemandOnce() {
        let previousSources = appliedBluetoothDemandSources
        let sources = currentBluetoothDemandSources()
        appliedBluetoothDemandSources = sources
        let popoverNeedsBluetooth = sources.contains(.popover)

        if popoverNeedsBluetooth {
            bluetoothDevices.prepareForPresentation()
            bluetoothDevices.holdVisibleSurface(
                BluetoothDeviceController.popoverSurfaceToken
            )
        } else {
            bluetoothDevices.releaseVisibleSurface(
                BluetoothDeviceController.popoverSurfaceToken
            )
        }

        let canActivateWithoutExplicitIntent = BluetoothPanelActivation.shouldActivate(
            authorization: bluetoothDevices.authorization
        )
        let explicitAuthorizationRequest = sources.contains(.authorizationRequest)
        let explicitActivation = sources.contains(.legacyToggle) || explicitAuthorizationRequest
        let shouldRead = !isBluetoothMonitoringSuspendedForPower
            && !sources.isEmpty
            && (canActivateWithoutExplicitIntent || explicitActivation)

        if shouldRead {
            if !bluetoothDevices.isActive {
                acquireBluetoothProfilerReader()
                bluetoothDevices.activate()
            } else if popoverNeedsBluetooth,
                      !previousSources.contains(.popover),
                      bluetoothDevices.availability == .available {
                // The state monitor reports its value only when it starts. A
                // panel opened while a background or Settings demand is already
                // active needs an explicit fresh read.
                bluetoothDevices.refresh()
            }
            if explicitAuthorizationRequest,
               bluetoothDevices.authorization != .notDetermined {
                // An explicit permission action is one-shot once the system
                // grant is already decided. A not-determined grant remains the
                // owner until the prompt resolves, so deactivation cannot cancel
                // an in-flight decision.
                isBluetoothAuthorizationRequestPending = false
                needsBluetoothDemandReconciliation = true
            }
            return
        }

        if bluetoothDevices.isActive {
            bluetoothDevices.deactivate()
        }
        bluetoothDevices.releaseTransientState()
        releaseBluetoothProfilerReader()
        if popoverNeedsBluetooth {
            // The read is intentionally idle without authorization, but the row
            // still needs to explain why and offer its explicit permission action.
            bluetoothDevices.prepareForPresentation()
        }
        if sources.isEmpty {
            bluetoothProfilerCache.resetIfUnused()
        }
    }

    private func acquireBluetoothProfilerReader() {
        guard bluetoothProfilerReaderToken == nil else { return }
        bluetoothProfilerReaderToken = bluetoothProfilerCache.acquireReader()
    }

    private func releaseBluetoothProfilerReader() {
        guard let token = bluetoothProfilerReaderToken else { return }
        bluetoothProfilerReaderToken = nil
        bluetoothProfilerCache.releaseReader(token)
    }

    func closeBatteryDetails() {
        batteryDetails.deactivate()
    }

    func refreshForPopoverOpening() {
        setPopoverVisible(true)
    }

    /// Re-reads the battery immediately and twice more shortly after. A legacy
    /// (firmware) charge command can change the charging state without an IOPS
    /// power-source notification, so the panel subtitle would otherwise stay on
    /// "已连接电源" until the fallback poll. The short burst covers the moment the
    /// hardware actually flips between charging and not charging.
    func refreshBatteryBurst() {
        batteryMonitor.refresh()
        batteryBurstTask?.cancel()
        batteryBurstTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self, !self.hasStopped else { return }
            self.batteryMonitor.refresh()
            try? await Task.sleep(for: .milliseconds(1300))
            guard !Task.isCancelled, !self.hasStopped else { return }
            self.batteryMonitor.refresh()
        }
    }

    func bindExternalVolumeSettings(_ settings: SettingsStore) {
        guard !hasStopped else { return }
        boundExternalVolumeSettings = settings
        volumeMonitor.setExternalVolumeConfigurations(
            settings.externalVolumeConfigurations
        )
        externalVolumeSettingsCancellable = settings.$externalVolumeConfigurations
            .removeDuplicates()
            .sink { [weak self] configurations in
                self?.volumeMonitor.setExternalVolumeConfigurations(configurations)
            }
    }

    func bindExternalBrightnessSettings(_ settings: SettingsStore) {
        guard !hasStopped else { return }
        boundExternalBrightnessSettings = settings
        brightnessMonitor.setExternalBrightnessConfigurations(
            settings.externalBrightnessConfigurations
        )
        externalBrightnessSettingsCancellable = settings.$externalBrightnessConfigurations
            .removeDuplicates()
            .sink { [weak self] configurations in
                self?.brightnessMonitor.setExternalBrightnessConfigurations(configurations)
            }
        brightnessMonitor.setUseBetterDisplayCombinedBrightness(
            settings.useBetterDisplayCombinedBrightness
        )
        brightnessScaleSettingsCancellable = settings.$useBetterDisplayCombinedBrightness
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.brightnessMonitor.setUseBetterDisplayCombinedBrightness(enabled)
            }
    }

    func refreshBetterDisplayDevices() {
        guard !hasStopped else { return }
        betterDisplayState = BetterDisplayCatalogUpdate(
            devices: betterDisplayState.devices,
            availability: .discovering,
            isCatalogLoaded: false,
            outputUID: betterDisplayState.outputUID,
            displayUUID: betterDisplayState.displayUUID
        )
        volumeMonitor.refreshBetterDisplayDevices()
    }

    func setRefreshInterval(_ interval: Duration) {
        guard interval != refreshInterval else { return }
        refreshInterval = interval
        // Only replace the wait when the store is actually running. Called
        // before start() it just records the value the first wait should use;
        // called after stop() it must not resurrect polling.
        guard hasStarted, !hasStopped else { return }
        startRefreshTask()
        // A power-source switch can shorten the interval. If the last poll is
        // already older than the new interval, read now instead of waiting a
        // full new cycle at the old cadence.
        let seconds = TimeInterval(interval.components.seconds)
        if let lastFallbackRefreshAt,
           Date().timeIntervalSince(lastFallbackRefreshAt) >= seconds {
            fallbackRefreshTick()
        }
    }

    func setPopoverVisible(_ visible: Bool) {
        guard !hasStopped else { return }
        // Preserve reopen events even when presentation updates coalesce a close
        // and an open into a single visible snapshot.
        if visible && !isPopoverVisible { popoverOpenGeneration &+= 1 }
        isPopoverVisible = visible
        // Closing can interrupt a drag before its end callback runs; never leave
        // the panel bypassing the level coalescer past the gesture.
        if !visible { isVolumeGestureActive = false }
        // The system's own state may have changed while the popover was closed
        // (Control Center, the battery menu), so re-read it through the helper
        // before the battery row shows a stale Low Power Mode value.
        if visible {
            // A visible user surface repairs a missed display-wake signal
            // without resuming background work during network-only wakes.
            isApplicationEnergySystemAsleep = false
            isApplicationEnergyDisplayAsleep = false
            updateApplicationEnergyDemand()
            // The popover being visible proves the display is on, so a missed
            // screensDidWake must not leave nearby BLE paused either; it also
            // proves the system is awake, so clear both gates.
            bluetoothDevices.setDisplaySleeping(false)
            bluetoothDevices.setSystemSleeping(false)
            lowPowerMode.refresh()
            highPowerMode.refresh()
            sleepControl.verifyLidStateIfActive()
        }
        mobileBattery.setSurfaceVisible(visible)
        updateAppleRefreshDemand()
        inputMonitor?.setVisible(visible)
        if !visible { batteryDetails.deactivate() }
        updateDetailsVisibility()
        updatePrimaryLinkActivation()
        updateLocalIPActivation()

        guard visible else {
            bluetoothListeningModes.stop()
            stopVPNMonitoringForPopover()
            clearWiFiNameResolution()
            reconcileBluetoothDemand()
            // A confirmation is answered inside the panel, so closing the panel
            // cancels an unanswered one. The popover retains its content view
            // controller after a close, which is why this belongs here rather
            // than in the views: their own disappear hooks do not run.
            bluetoothDevices.cancelDisconnectConfirmation()
            return
        }
        popupPublishTask?.cancel()
        popupPublishTask = nil
        startVPNMonitoringForPopover()
        popupSnapshot = snapshot
        startWiFiNameResolutionIfNeeded()
        reconcileBluetoothDemand()
        refreshAll()
        wifiNetworks.refresh(nameAccess: popupSnapshot.wifi.nameAccess)
    }

    func setSettingsVisible(_ visible: Bool) {
        guard !hasStopped, isSettingsVisible != visible else { return }
        isSettingsVisible = visible
        // Closing the window hides the Brightness tab without necessarily
        // running its `onDisappear`, so clear the demand here too.
        if !visible { isBrightnessSettingsVisible = false }
        updateDetailsVisibility()
        inputMonitor?.setDeviceListVisible(visible)

        if visible {
            refreshAll()
        }
    }

    /// The brightness settings tab is on screen. Reading brightness is
    /// demand-gated, so the monitor should stay alive while the user is on the
    /// tab, but not while they browse other tabs.
    func setBrightnessSettingsVisible(_ visible: Bool) {
        guard !hasStopped, isBrightnessSettingsVisible != visible else { return }
        isBrightnessSettingsVisible = visible
        updateBrightnessDetailsVisibility()
    }

    /// Manual retry from the Brightness settings page: clear the cached failure
    /// for one display and probe it again.
    func retryBrightness(displayID: String) {
        guard !hasStopped else { return }
        brightnessMonitor.retry(displayID: displayID)
    }

    func activateWiFiPanel() {
        guard !hasStopped else { return }
        wifiNetworks.activate(nameAccess: popupSnapshot.wifi.nameAccess)
    }

    /// Leaving the Wi-Fi page stops its scan loop. The page also holds a
    /// 30-second periodic scan and a `networksetup` subprocess per scan, and the
    /// popover can stay open on another page for a long time.
    func closeWiFiDetails() {
        wifiNetworks.deactivate()
    }

    /// Records that the popover is showing the wired link panel. Unlike the
    /// Wi-Fi page there is nothing to start here — the wired controller follows
    /// the popover's own visibility and the connection — but the panel still
    /// keeps SwiftUI state that decides whether the built content can be reused.
    func activatePrimaryLinkPanel() {
        guard !hasStopped else { return }
        isPrimaryLinkPanelOpen = true
    }

    func closePrimaryLinkPanel() {
        isPrimaryLinkPanelOpen = false
    }

    func closePopoverDetails() {
        wifiNetworks.deactivate()
        closePrimaryLinkPanel()
        closeBatteryDetails()
        bluetoothDevices.releaseVisibleSurface(BluetoothDeviceController.popoverSurfaceToken)
    }

    /// Whether a popover detail panel (Wi-Fi, wired link, Bluetooth, or battery)
    /// is currently open. Query this before `setPopoverVisible(false)`: the
    /// battery page stops its collector when its view disappears, and that
    /// happens while the popover is already closing.
    var hasOpenPopoverPanel: Bool {
        wifiNetworks.isActive || isPrimaryLinkPanelOpen || batteryDetails.isActive
    }

    func refreshAll() {
        guard !hasStopped else { return }
        batteryMonitor.refresh()
        wifiMonitor.refresh()
        volumeMonitor.refresh()
    }

    /// One fallback tick. `refreshAll()` remains the unconditional refresh for
    /// popover opening, Settings opening and wake recovery; this one is the
    /// steady-state poll and only pays for what the menu bar icon and the Dock
    /// icon are currently drawing.
    private func fallbackRefreshTick() {
        guard !hasStopped else { return }
        lastFallbackRefreshAt = Date()

        // Asleep skips this tick's work: the timer keeps ticking, the stride
        // counter does not advance, and either wake notification clears the flag
        // and resumes full refreshes. The skip must still be bounded, because a
        // display-only sleep is cleared by `screensDidWakeNotification` alone —
        // if that one notification is lost, skipping forever would freeze the
        // battery percentage drawn into the menu bar icon while the display is
        // on. `maximumDisplayAsleepSkips` runs a tick anyway once per cap.
        if isDisplayAsleep {
            displayAsleepSkipCount &+= 1
            guard displayAsleepSkipCount >= Self.maximumDisplayAsleepSkips else { return }
        }
        displayAsleepSkipCount = 0
        fallbackTickCount &+= 1
        batteryMonitor.refresh()

        let showsStatusUI = isPopoverVisible || isSettingsVisible
        guard showsStatusUI || fallbackTickCount % Self.hiddenFallbackTickStride == 0 else { return }
        wifiMonitor.refresh()
        volumeMonitor.refresh()
    }

    private func recoverAll() {
        batteryMonitor.recover()
        wifiMonitor.recover()
        connectionMonitor?.recover()
        if isVPNActiveForPopover {
            vpnMonitor?.recover()
        }
        volumeMonitor.recover()
        inputMonitor?.recover()
    }

    private func startVPNMonitoringForPopover() {
        guard !isVPNActiveForPopover, let vpnMonitor else { return }
        isVPNActiveForPopover = true
        let updates = vpnMonitor.updates
        vpnUpdateTask = Task { [weak self] in
            for await value in updates {
                guard let self else { return }
                self.applyVPN(value)
            }
        }
        vpnMonitor.start()
    }

    private func stopVPNMonitoringForPopover() {
        guard isVPNActiveForPopover else { return }
        isVPNActiveForPopover = false
        vpnUpdateTask?.cancel()
        vpnUpdateTask = nil
        vpnMonitor?.stop()
    }

    private var needsVolumeDetails: Bool {
        let popoverNeedsDetails = !hasBluetoothSettingsBinding
            || bluetoothSettingsSnapshot.enabledPopupSections.contains(.volume)
            || bluetoothSettingsSnapshot.enabledPopupSections.contains(.bluetooth)
        return isSettingsVisible || (isPopoverVisible && popoverNeedsDetails)
    }

    private func updateVolumeDetailsAfterSettingsChange(previouslyNeeded: Bool) {
        let needed = needsVolumeDetails
        guard needed != previouslyNeeded else { return }
        volumeMonitor.setDetailsVisible(needed)
        // Visibility entry points already call refreshAll(). A section enabled
        // inside an open popover has no such entry point, so fill its list now.
        if needed { volumeMonitor.refresh() }
    }

    private func updateDetailsVisibility() {
        wifiMonitor.setDetailsVisible(isPopoverVisible)
        volumeMonitor.setDetailsVisible(needsVolumeDetails)
        updateBrightnessDetailsVisibility()
    }

    private var needsBrightnessDetails: Bool {
        (isPopoverVisible
            && bluetoothSettingsSnapshot.enabledPopupSections.contains(.brightness))
            || isBrightnessSettingsVisible
    }

    private func updateBrightnessDetailsVisibility() {
        let needed = needsBrightnessDetails
        brightnessMonitor.setDetailsVisible(needed)
        if needed {
            brightnessMonitor.refresh()
        } else {
            // The optimistic target only exists to bridge one open panel's write
            // to its read-back. Once no brightness surface is visible it must
            // not pin the value, or reopening would keep showing a stale target
            // instead of the display's actual brightness.
            pendingBrightnessScalars.removeAll()
            pendingBrightnessSequences.removeAll()
            brightnessGestureDisplayIDs.removeAll()
        }
    }

    func bindInputSettings(_ settings: SettingsStore) {
        guard !hasStopped else { return }
        inputSettingsCancellable = settings.$enabledPopupSections
            .map { $0.contains(.audioInput) }
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.setInputEnabled(enabled)
            }
    }

    /// Binds the Local IP address read to its Settings toggle.
    ///
    /// The read only runs while the toggle is on, so the address is not looked
    /// up for a user who never enabled it, and switching it on while the
    /// popover is already open fills the row without a reopen.
    func bindLocalIPSettings(_ settings: SettingsStore) {
        guard !hasStopped else { return }
        localIPSettingsCancellable = settings.$showsLocalIPAddress
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                self.isLocalIPEnabled = enabled
                self.updateLocalIPActivation()
            }
    }

    func bindApplicationEnergySettings(_ settings: SettingsStore) {
        guard !hasStopped else { return }
        applicationEnergySettingsCancellable = settings.$showsHighEnergyApps
            .combineLatest(settings.$highEnergyAppsRefreshIntervalSeconds)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] enabled, intervalSeconds in
                guard let self else { return }
                self.isApplicationEnergyEnabled = enabled
                self.batteryDetails.energyApps.setBackgroundInterval(
                    .seconds(Int(intervalSeconds.rounded()))
                )
                self.updateApplicationEnergyDemand()
            }
    }

    private func updateApplicationEnergyDemand() {
        updateSleepSuspension()
        batteryDetails.energyApps.setBackgroundMonitoringEnabled(hasStarted && !hasStopped && isApplicationEnergyEnabled)
    }

    /// Shared sleep gate for the samplers the store owns: while the system or
    /// the display is asleep, no surface can show what they read. Registered
    /// demands survive, so a resume restores exactly the surfaces that existed
    /// before sleep. A missed wake is repaired by the popover-visible path.
    private func updateSleepSuspension() {
        let suspended = isApplicationEnergySystemAsleep || isApplicationEnergyDisplayAsleep
        batteryDetails.energyApps.setSuspended(suspended)
        powerSampling.setSuspended(suspended)
    }

    func bindMobileBatterySettings(_ settings: SettingsStore) {
        guard !hasStopped else { return }
        nearbyBLESettingsCancellables.removeAll()
        settings.$showsAppleDevicesAndBattery
            .combineLatest(settings.$nearbyBLESelections, settings.$hiddenBluetoothDeviceAddresses,
                           settings.$showsBluetoothBatteryLevels)
            .combineLatest(settings.$showsBluetoothDeviceList)
            .sink { [weak self] values, listVisible in
                let (enabled, selections, hidden, batteryEnabled) = values
                let expandedHidden = BluetoothDeviceListPresentation.expandedAliasIDs(
                    forHiddenIDs: hidden,
                    among: self?.appleDeviceAliasRows(for: settings) ?? []
                )
                self?.bluetoothDevices.configureNearbyBLEDevices(
                    enabled: enabled, knownIDs: Set(selections.map(\.id)),
                    hiddenIDs: Set(expandedHidden.compactMap { BluetoothDeviceIdentity.bleUUID(from: $0) }),
                    batteryLevelsEnabled: batteryEnabled,
                    listVisible: listVisible,
                    persistedSelections: selections
                )
            }.store(in: &nearbyBLESettingsCancellables)
        bluetoothDevices.$nearbyBatteryDevices
            .sink { [weak settings] readings in settings?.updateNearbyBLEMetadata(readings) }
            .store(in: &nearbyBLESettingsCancellables)
        mobileBatterySettingsCancellable = settings.$showsBluetoothBatteryLevels
            .combineLatest(
                settings.$showsAppleDevicesAndBattery,
                settings.$showsBluetoothDeviceList
            )
            .map { $0.0 && $0.1 && $0.2 }
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.mobileBattery.setReadingEnabled(enabled)
            }
        appleDeviceSettingsCancellable = settings.$showsAppleDevicesAndBattery
            .combineLatest(
                appleDeviceDiscovery.$candidates,
                appleDeviceDiscovery.$lastSuccessfulCandidateIDs
            )
            .sink { [weak self, weak settings] enabled, candidates, lastSuccessfulIDs in
                self?.trustedAppleDeviceCandidates = candidates
                self?.trustedAppleDeviceDiscoveryGeneration = self?.appleDeviceDiscovery.discoveryGeneration ?? 0
                self?.appleDeviceLastSuccessfulIDs = lastSuccessfulIDs
                guard enabled else { return }
                settings?.updateTrustedAppleDeviceMetadata(candidates)
            }
        appleBackgroundSettingsCancellable = settings.$refreshesAppleBatteriesInBackground
            .combineLatest(settings.$appleBatteryRefreshIntervalMinutes)
            .sink { [weak self] enabled, intervalMinutes in
                self?.mobileBattery.setBackgroundRefresh(
                    enabled: enabled,
                    interval: .seconds(intervalMinutes * 60)
                )
                self?.appleDeviceDiscovery.setRefreshInterval(.seconds(intervalMinutes * 60))
                Task { @MainActor [weak self] in self?.updateAppleRefreshDemand() }
            }
        appleEligibilitySettingsCancellable = settings.$showsAppleDevicesAndBattery
            .combineLatest(
                settings.$showsBluetoothBatteryLevels,
                settings.$showsBluetoothDeviceList,
                settings.$enabledPopupSections
            )
            .sink { [weak self] masterEnabled, _, _, _ in
                guard let self else { return }
                self.appleDeviceDiscovery.setEnabled(masterEnabled)
                Task { @MainActor [weak self] in self?.updateAppleRefreshDemand() }
            }
        settings.$hiddenBluetoothDeviceAddresses
            .sink { [weak self, weak settings] values in
                guard let self, let settings else { return }
                let expandedHidden = BluetoothDeviceListPresentation.expandedAliasIDs(
                    forHiddenIDs: values,
                    among: self.appleDeviceAliasRows(for: settings)
                )
                let hidden = Set(expandedHidden.compactMap { rowID -> AppleDeviceID? in
                    if let uuid = BluetoothDeviceIdentity.bleUUID(from: rowID) { return .ble(uuid) }
                    guard let candidate = (settings.trustedAppleDeviceMetadata + self.trustedAppleDeviceCandidates).first(where: {
                        BluetoothDeviceIdentity.preferenceKey($0.id.rowID) == BluetoothDeviceIdentity.preferenceKey(rowID)
                    }) else { return nil }
                    return candidate.id
                })
                self.mobileBattery.revokeDeviceIDs(hidden)
                Task { @MainActor [weak self] in self?.updateAppleRefreshDemand() }
            }.store(in: &nearbyBLESettingsCancellables)
        appleDeviceDiscovery.setEnabled(settings.showsAppleDevicesAndBattery)
        appleDeviceDiscovery.setRefreshInterval(.seconds(settings.appleBatteryRefreshIntervalMinutes * 60))
        self.boundAppleRefreshSettings = settings
        trustedAppleDeviceCandidates = appleDeviceDiscovery.candidates
        trustedAppleDeviceDiscoveryGeneration = appleDeviceDiscovery.discoveryGeneration
        appleDeviceLastSuccessfulIDs = appleDeviceDiscovery.lastSuccessfulCandidateIDs
        updateAppleRefreshDemand()
    }

    private weak var boundAppleRefreshSettings: SettingsStore?

    /// Binds the Low Power Mode opt-in to the write controller and seeds its
    /// displayed value from the battery snapshot the app already reads.
    func bindLowPowerModeSettings(_ settings: SettingsStore) {
        guard !hasStopped else { return }
        boundLowPowerSettings = settings
        lowPowerModeSettingsCancellable = settings.$controlsLowPowerMode
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                // Both modes ride the one helper opt-in: the daemon controls
                // both power-mode writes and must not be contacted unless the
                // user asked for it.
                self.lowPowerMode.setEnabled(enabled)
                self.highPowerMode.setEnabled(enabled)
                // The automation needs this opt-in too (#246), and the battery
                // may already be low: re-evaluate now instead of waiting for the
                // next snapshot.
                self.evaluateLowPowerAutoEnable(
                    battery: self.snapshot.battery, controlsOverride: enabled
                )
                self.evaluateLowPowerAutoDisable(
                    battery: self.snapshot.battery, controlsOverride: enabled
                )
            }
        lowPowerModeSnapshotCancellable = $snapshot
            .map(\.battery)
            .removeDuplicates()
            .sink { [weak self] battery in
                guard let self else { return }
                self.handleBatteryPowerModeSnapshot(battery)
                self.evaluateLowPowerAutoEnable(battery: battery)
                self.evaluateLowPowerAutoDisable(battery: battery)
            }
        // The daemon clears the other mode itself, so a successful switch must
        // re-read the counterpart instead of leaving its old state on screen.
        lowPowerMode.onSuccessfulWrite = { [weak self] in
            self?.highPowerMode.refresh()
        }
        highPowerMode.onSuccessfulWrite = { [weak self] in
            self?.lowPowerMode.refresh()
        }
        lowPowerAutoEnableCancellable = settings.$autoEnablesLowPowerMode
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                // Enabling the automation while the battery is already low must
                // not wait for the next snapshot to act.
                self.evaluateLowPowerAutoEnable(
                    battery: self.snapshot.battery, automationOverride: enabled
                )
            }
        // The threshold and the helper's readiness are preconditions of #246,
        // not battery events: a change to either re-evaluates the current
        // snapshot at once.
        lowPowerAutoEnableThresholdCancellable = settings.$autoLowPowerThreshold
            .removeDuplicates()
            .sink { [weak self] threshold in
                guard let self else { return }
                self.evaluateLowPowerAutoEnable(
                    battery: self.snapshot.battery, thresholdOverride: threshold
                )
            }
        lowPowerAutoEnableReadinessCancellable = helperReadiness.readinessPublisher
            .removeDuplicates()
            .sink { [weak self] ready in
                guard let self else { return }
                self.evaluateLowPowerAutoEnable(
                    battery: self.snapshot.battery, readinessOverride: ready
                )
                self.evaluateLowPowerAutoDisable(
                    battery: self.snapshot.battery, readinessOverride: ready
                )
                // Helper approval changes which state is readable: before it,
                // the probes fail quietly; afterwards they can report the real
                // mode. Re-read both without waiting for a battery snapshot.
                if ready { self.refreshPowerModeControllers() }
            }
        lowPowerAutoDisableCancellable = settings.$autoDisablesLowPowerModeAtThreshold
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                // Enabling the automation while the battery is already high
                // must not wait for the next snapshot to act.
                self.evaluateLowPowerAutoDisable(
                    battery: self.snapshot.battery, automationOverride: enabled
                )
            }
        // The auto-disable threshold is a precondition of #423, not a battery
        // event: moving it re-evaluates the current snapshot at once.
        lowPowerAutoDisableThresholdCancellable = settings.$lowPowerAutoDisableThreshold
            .removeDuplicates()
            .sink { [weak self] threshold in
                guard let self else { return }
                self.evaluateLowPowerAutoDisable(
                    battery: self.snapshot.battery, thresholdOverride: threshold
                )
            }
    }

    /// Re-reads both power-mode controllers on a system signal. The helper is
    /// only contacted when the opt-in enabled the controllers.
    private func refreshPowerModeControllers() {
        guard !hasStopped else { return }
        lowPowerMode.refresh()
        highPowerMode.refresh()
    }

    /// Battery-sourced power-mode signals only: a power source or Low Power
    /// Mode change means the exclusive High Power Mode may have flipped too.
    /// Ordinary percentage ticks stay out of the helper, and this never adds a
    /// timer — `BatteryMonitor` already emits these snapshots.
    private func handleBatteryPowerModeSnapshot(_ battery: BatteryStatus) {
        lowPowerMode.updateFromSystemRead(battery.isLowPowerMode)
        let previousLowPower = lastBatteryLowPowerMode
        let previousPowerSource = lastBatteryConnectedToPower
        lastBatteryLowPowerMode = battery.isLowPowerMode
        lastBatteryConnectedToPower = battery.isConnectedToPower
        guard let previousLowPower, let previousPowerSource,
              battery.isLowPowerMode != previousLowPower
                || battery.isConnectedToPower != previousPowerSource
        else { return }
        refreshPowerModeControllers()
    }

    /// #246: Low Power Mode follows the existing low-battery threshold, but
    /// only while running on battery and only once per low-battery cycle. Both
    /// the automation switch and the helper-backed control must be on, and the
    /// helper must actually be usable for the write.
    private func evaluateLowPowerAutoEnable(
        battery: BatteryStatus,
        controlsOverride: Bool? = nil,
        automationOverride: Bool? = nil,
        thresholdOverride: Double? = nil,
        readinessOverride: Bool? = nil
    ) {
        guard let settings = boundLowPowerSettings else { return }
        // @Published emits in willSet, so subscribers pass the incoming value
        // instead of reading the property's previous value during delivery.
        let isEnabled = (automationOverride ?? settings.autoEnablesLowPowerMode)
            && (controlsOverride ?? settings.controlsLowPowerMode)
            && HighPowerModeController.supportsCurrentPlatform
        let threshold = thresholdOverride ?? settings.autoLowPowerThreshold
        if autoLowPowerVerificationRequested, autoLowPowerVerificationTask == nil,
           let readinessOverride {
            autoLowPowerHelperVerified = readinessOverride
        }
        guard lowPowerAutoEnable.updateCycle(battery: battery, threshold: threshold, isEnabled: isEnabled) else {
            if !isEnabled || battery.isConnectedToPower || (battery.isPresent && battery.rawPercentage != nil) {
                resetAutoLowPowerVerification()
            }
            return
        }
        guard !lowPowerAutoEnable.didAutoEnableThisCycle else { return }
        if !autoLowPowerVerificationRequested {
            autoLowPowerVerificationRequested = true
            autoLowPowerVerificationTask = Task { [weak self, helperReadiness] in
                guard !Task.isCancelled else { return }
                let ready = await helperReadiness.verifyForUse()
                guard !Task.isCancelled, let self else { return }
                self.autoLowPowerVerificationTask = nil
                self.evaluateLowPowerAutoEnable(battery: self.snapshot.battery, readinessOverride: ready)
            }
            return
        }
        // A battery update alone must not reuse cached readiness after a failed
        // verification. A later positive readiness event can still finish this cycle.
        guard autoLowPowerVerificationTask == nil, autoLowPowerHelperVerified else { return }
        if lowPowerAutoEnable.evaluate(battery: battery, threshold: threshold, isEnabled: true) {
            lowPowerMode.setLowPowerMode(true)
        }
    }

    /// #423: Low Power Mode is switched back off once the battery reaches the
    /// auto-disable threshold. The automation switch, the helper-backed
    /// control, and a usable helper must all be on; the power source is
    /// irrelevant, because charging to a level is the usual case.
    ///
    /// The helper readiness is read from the current state rather than verified
    /// per cycle: an unusable helper leaves the cycle armed, so the positive
    /// readiness event that follows still performs the one write.
    private func evaluateLowPowerAutoDisable(
        battery: BatteryStatus,
        controlsOverride: Bool? = nil,
        automationOverride: Bool? = nil,
        thresholdOverride: Double? = nil,
        readinessOverride: Bool? = nil
    ) {
        guard let settings = boundLowPowerSettings else { return }
        // The snapshot before `start()` is the 100% placeholder. It must not
        // consume the high-battery cycle: a launch at 70% with Low Power Mode
        // on has to turn the mode off once the first real reading arrives.
        guard hasStarted else { return }
        // @Published emits in willSet, so subscribers pass the incoming value
        // instead of reading the property's previous value during delivery.
        let isEnabled = (automationOverride ?? settings.autoDisablesLowPowerModeAtThreshold)
            && (controlsOverride ?? settings.controlsLowPowerMode)
            && HighPowerModeController.supportsCurrentPlatform
        let threshold = thresholdOverride ?? settings.lowPowerAutoDisableThreshold
        guard lowPowerAutoDisable.evaluate(
            battery: battery,
            threshold: threshold,
            isEnabled: isEnabled,
            isHelperReady: readinessOverride ?? helperReadiness.isReady
        ) else { return }
        lowPowerMode.setLowPowerMode(false)
    }

    private func resetAutoLowPowerVerification() {
        autoLowPowerVerificationTask?.cancel()
        autoLowPowerVerificationTask = nil
        autoLowPowerVerificationRequested = false
        autoLowPowerHelperVerified = false
    }

    private func updateAppleRefreshDemand() {
        guard let settings = boundAppleRefreshSettings else { return }
        let eligible = settings.showsAppleDevicesAndBattery
            && settings.showsBluetoothBatteryLevels
            && settings.showsBluetoothDeviceList
        let background = eligible && settings.refreshesAppleBatteriesInBackground
        let foreground = eligible && isPopoverVisible && settings.enabledPopupSections.contains(.bluetooth)
        appleDeviceDiscovery.setEnabled(eligible)
        let hiddenKeys = Set(BluetoothDeviceListPresentation.expandedAliasIDs(
            forHiddenIDs: settings.hiddenBluetoothDeviceAddresses,
            among: appleDeviceAliasRows(for: settings)
        ).map { BluetoothDeviceIdentity.preferenceKey($0) })
        if background || foreground {
            appleDeviceDiscovery.request("system-status.apple-refresh")
            let backgroundIDs: Set<AppleDeviceID> = settings.refreshesAppleBatteriesInBackground
                ? Set(AppleDeviceCatalog.candidates(trusted: settings.trustedAppleDeviceMetadata)
                    .filter { !hiddenKeys.contains(BluetoothDeviceIdentity.preferenceKey($0.id.rowID)) }
                    .map(\.id))
                : []
            mobileBattery.setBackgroundAuthorizedDeviceIDs(backgroundIDs)
            let bleIDs: Set<UUID> = background
                ? Set(settings.nearbyBLESelections.filter { $0.vendor == .apple }
                    .filter { !hiddenKeys.contains(BluetoothDeviceIdentity.preferenceKey(BluetoothDeviceIdentity.bleRowID($0.id))) }
                    .map(\.id))
                : []
            bluetoothDevices.setNearbyBLEBackgroundRefresh(
                enabled: background,
                selectedIDs: bleIDs,
                interval: .seconds(settings.appleBatteryRefreshIntervalMinutes * 60)
            )
        } else {
            appleDeviceDiscovery.release("system-status.apple-refresh")
            mobileBattery.setBackgroundAuthorizedDeviceIDs([])
            bluetoothDevices.setNearbyBLEBackgroundRefresh(enabled: false, selectedIDs: [])
        }
    }

    private func appleDeviceAliasRows(for settings: SettingsStore) -> [BluetoothDevice] {
        let options = settings.bluetoothDeviceListOptions
        let unhiddenOptions = BluetoothDeviceListOptions(
            showsList: options.showsList,
            maxVisibleDevices: options.maxVisibleDevices,
            order: options.order,
            hidesGhostDevices: options.hidesGhostDevices,
            revealedGhostDeviceAddresses: options.revealedGhostDeviceAddresses
        )
        let trustedRows = AppleDeviceCatalog.projection(
            candidates: AppleDeviceCatalog.currentCandidates(
                history: settings.trustedAppleDeviceMetadata,
                discovered: trustedAppleDeviceCandidates,
                lastSuccessfulIDs: appleDeviceLastSuccessfulIDs,
                trustedSnapshots: mobileBattery.snapshots,
                now: Date()
            ),
            trustedSnapshots: mobileBattery.snapshots,
            options: unhiddenOptions
        ).rows.map(\.device)
        let nearbyRows = NearbyBLEDeviceCatalog.panelRows(
            selections: settings.nearbyBLESelections,
            readings: bluetoothDevices.nearbyBatteryDevices,
            failures: bluetoothDevices.nearbyBLEReadFailures,
            options: unhiddenOptions,
            now: Date()
        ).map(\.device)
        return trustedRows + nearbyRows
    }

    func selectInputDevice(_ id: AudioDeviceID) {
        guard !hasStopped else { return }
        inputMonitor?.select(id)
    }

    func setInputScalar(_ value: Double, requestID: UUID = UUID()) {
        guard !hasStopped else { return }
        inputMonitor?.setScalar(value, requestID: requestID)
        // Follow the slider/wheel immediately instead of waiting for the gain
        // read-back; the read-back reconciles below.
        guard value.isFinite, liveInput.canSetVolume else { return }
        let clamped = min(1, max(0, value))
        pendingInputScalar = clamped
        pendingInputDeviceID = liveInput.defaultDeviceID
        var optimistic = liveInput
        optimistic.scalar = clamped
        liveInput = optimistic
    }

    private func clearPendingInputScalar() {
        pendingInputScalar = nil
        pendingInputDeviceID = nil
    }

    func toggleInputMute() {
        guard !hasStopped else { return }
        inputMonitor?.toggleMute()
    }

    private func setInputEnabled(_ enabled: Bool) {
        guard !hasStopped else { return }
        inputSettingEnabled = enabled
        guard hasStarted else { return }

        isInputEnabled = enabled
        if !enabled { clearPendingInputScalar() }
        inputMonitor?.setEnabled(enabled)
        // The monitor keeps the two surfaces separate: the popover owns the
        // 1 Hz usage poll, while Settings only keeps the device inventory live.
        inputMonitor?.setVisible(isPopoverVisible)
        inputMonitor?.setDeviceListVisible(isSettingsVisible)
    }

    private func applyInput(_ value: AudioInputStatus) {
        guard !hasStopped, isInputEnabled else { return }
        if let pending = pendingInputScalar {
            if value.defaultDeviceID != pendingInputDeviceID
                || !value.canSetVolume
                || value.scalar == nil {
                clearPendingInputScalar()
            } else if let incoming = value.scalar, abs(incoming - pending) <= 0.02 {
                clearPendingInputScalar()
            } else {
                // A read-back queued before the write must not undo the gain the
                // user is currently scrolling.
                var reconciled = value
                reconciled.scalar = pending
                if liveInput != reconciled { liveInput = reconciled }
                return
            }
        }
        if liveInput != value { liveInput = value }
    }

    /// Starts and stops the wired link read.
    ///
    /// It runs only while both conditions hold: the popover is open, and the
    /// primary connection is Ethernet. Nothing draws the address in any other
    /// state, and the read walks the system configuration store, which is not a
    /// cost to pay on Wi-Fi. Because the second condition is sampled here rather
    /// than in the view, plugging a cable in while the popover is open starts
    /// the read on the connection change itself.
    private func updatePrimaryLinkActivation() {
        guard !hasStopped else { return }
        if isPopoverVisible, snapshot.connection == .ethernet {
            primaryLink.activate()
        } else {
            primaryLink.deactivate()
        }
    }

    /// Starts and stops the LAN address read.
    ///
    /// It runs only while both conditions hold: the popover is open, and the
    /// Local IP row is switched on. Nothing draws the address in any other
    /// state, and the read walks the interface list, which is not a cost to pay
    /// for a row the user has not enabled.
    private func updateLocalIPActivation() {
        guard !hasStopped else { return }
        if isPopoverVisible, isLocalIPEnabled {
            localIP.activate()
        } else {
            localIP.deactivate()
        }
    }
    private func applyBattery(_ value: BatteryStatus) {
        publish(snapshot.replacingBattery(value))
    }

    private func applyWiFi(_ value: WiFiStatus) {
        let associationChanged = snapshot.wifi.state.isNetworkAssociated != value.state.isNetworkAssociated
            || snapshot.wifi.ssid != value.ssid
        publish(snapshot.replacingWiFi(value))
        if associationChanged {
            // A cached scan carries the BSSID from the previous association.
            // Bypass its cadence floor when the system reports a new Wi-Fi
            // association so the details page cannot mark the old network.
            wifiNetworks.refreshNow(nameAccess: value.nameAccess)
        } else {
            wifiNetworks.refresh(nameAccess: value.nameAccess)
        }
    }

    private func applyConnection(_ path: NetworkPathSnapshot) {
        // Guarded the way `applyVolume` guards its reading: an unchanged value
        // would re-render every observer of this `@Published` on every path
        // update, and `NWPathMonitor` reports often enough for that to matter.
        if isNetworkConstrained != path.constrained {
            isNetworkConstrained = path.constrained
        }
        publish(snapshot.replacingConnection(path.connection))
        updatePrimaryLinkActivation()
        // The LAN address follows the primary link even when the connection
        // kind does not change — a cable swap, or a VPN taking the default
        // route — so a fresh read is asked for on every path update.
        localIP.refresh()
    }

    private func applyVPN(_ value: VPNStatus) {
        // The monitor owns the interface/service reading; the Mihomo
        // attribution is refreshed by its own controller, so a network tick
        // must not erase the current attribution.
        var next = value
        next.mihomoTunnel = vpnStatus.mihomoTunnel
        if next != vpnStatus {
            vpnStatus = next
        }
    }

    private func applyMihomoTunnel(_ info: MihomoTunnelInfo?) {
        var next = vpnStatus
        next.mihomoTunnel = info
        if next != vpnStatus {
            vpnStatus = next
        }
    }

    private func applyVolume(_ value: VolumeStatus) {
        let current = value.outputDevices.first(where: \.isCurrent) ?? value.currentDevice
        airPodsConversationCache.updateRoute(current.map { PanelAudioDeviceID(id: $0.id, uid: $0.uid) })
        // `liveVolume` drives the popover's volume section through
        // `objectWillChange`, and `publish` only dedupes the snapshot. Writing an
        // unchanged reading here re-rendered every volume observer on every
        // fallback tick, which the equality below stops.
        if value != liveVolume {
            liveVolume = value
        }
        publish(snapshot.replacingVolume(value))
        associateCurrentBetterDisplayOutputIfNeeded()
        reconcileBluetoothDemand()
    }

    private func applyBrightness(_ value: BrightnessStatus) {
        let reconciled = reconcilePendingBrightness(value)
        if reconciled != liveBrightness {
            liveBrightness = reconciled
        }
        publish(snapshot.replacingBrightness(reconciled))
    }

    /// Applies the optimistic scalar the user just produced until the monitor
    /// confirms it. A stale read-back (queued before the write) must not drag
    /// the panel back to the old value.
    private func reconcilePendingBrightness(_ value: BrightnessStatus) -> BrightnessStatus {
        guard !pendingBrightnessScalars.isEmpty else { return value }
        let displayIDs = Set(value.displays.map(\.id))
        pendingBrightnessScalars = pendingBrightnessScalars.filter { displayIDs.contains($0.key) }
        pendingBrightnessSequences = pendingBrightnessSequences.filter {
            pendingBrightnessScalars[$0.key] != nil
        }
        guard !pendingBrightnessScalars.isEmpty else { return value }

        var displays = value.displays
        for index in displays.indices {
            let display = displays[index]
            guard let pending = pendingBrightnessScalars[display.id] else { continue }
            // While the pointer owns this display, a read-back (even one that
            // arrives with a higher sequence) must not move the slider. Keep
            // showing the pending target as adjustable; do not drop it.
            if brightnessGestureDisplayIDs.contains(display.id) {
                displays[index] = DisplayBrightness(
                    id: display.id,
                    name: display.name,
                    isBuiltin: display.isBuiltin,
                    scalar: pending,
                    canAdjust: true,
                    backend: display.backend,
                    source: display.source,
                    readSequence: display.readSequence
                )
                continue
            }
            // A publication made after this write began is authoritative, even
            // if the write's own confirmation was coalesced out of the stream.
            // Only readings already queued before the target was set are kept
            // from dragging the slider back.
            if let sequence = display.readSequence,
               let baseline = pendingBrightnessSequences[display.id],
               sequence > baseline {
                pendingBrightnessScalars.removeValue(forKey: display.id)
                pendingBrightnessSequences.removeValue(forKey: display.id)
                continue
            }
            guard display.canAdjust, let incoming = display.scalar else {
                // The backend reported the display as unreadable/unavailable:
                // drop the optimistic value so the failure is visible.
                pendingBrightnessScalars.removeValue(forKey: display.id)
                pendingBrightnessSequences.removeValue(forKey: display.id)
                continue
            }
            if abs(incoming - pending) <= 0.02 {
                pendingBrightnessScalars.removeValue(forKey: display.id)
                pendingBrightnessSequences.removeValue(forKey: display.id)
            } else {
                displays[index] = display.replacingScalar(pending)
            }
        }
        return BrightnessStatus(
            displays: displays,
            transitionGeneration: value.transitionGeneration
        )
    }

    func setBrightness(_ scalar: Double, forDisplayID displayID: String) {
        guard !hasStopped, scalar.isFinite, !displayID.isEmpty else { return }
        let clamped = min(1, max(0, scalar))
        let previousTarget = pendingBrightnessScalars[displayID]
        pendingBrightnessScalars[displayID] = clamped
        pendingBrightnessSequences[displayID] = brightnessMonitor.latestUpdateSequence(forDisplayID: displayID)
        // Publish the target immediately so the panel follows the wheel/drag
        // instead of waiting for the DDC read-back.
        if let index = liveBrightness.displays.firstIndex(where: { $0.id == displayID }) {
            var displays = liveBrightness.displays
            displays[index] = displays[index].replacingScalar(clamped)
            liveBrightness = BrightnessStatus(
                displays: displays,
                transitionGeneration: liveBrightness.transitionGeneration
            )
            publish(snapshot.replacingBrightness(liveBrightness), immediately: true)
        }
        // A pointer held at an edge keeps asking for the same scalar during a
        // gesture. Repeat writes of the identical target update the optimistic
        // value as usual but skip the redundant hardware write. Scoped to an
        // active gesture so a later legitimate rewrite to the same 0/1 value
        // (wheel, external change, re-seeking the edge) is never swallowed.
        if brightnessGestureDisplayIDs.contains(displayID),
           let previousTarget, abs(previousTarget - clamped) <= 1e-6 {
            return
        }
        brightnessMonitor.setBrightness(clamped, forDisplayID: displayID)
    }

    func beginBrightnessAdjustment(displayID: String) {
        guard !hasStopped, !displayID.isEmpty else { return }
        brightnessGestureDisplayIDs.insert(displayID)
    }

    func finishBrightnessAdjustment(displayID: String) {
        guard !hasStopped, !displayID.isEmpty else { return }
        brightnessGestureDisplayIDs.remove(displayID)
        brightnessMonitor.finishBrightnessAdjustment(displayID: displayID)
    }

    private func applyBetterDisplayCatalog(_ value: BetterDisplayCatalogUpdate) {
        guard betterDisplayState != value else { return }
        betterDisplayState = value
        associateCurrentBetterDisplayOutputIfNeeded()
    }

    private func associateCurrentBetterDisplayOutputIfNeeded() {
        guard !hasStopped, liveVolume.controlSource != .native,
              let settings = boundExternalVolumeSettings,
              let uid = liveVolume.currentDevice?.uid,
              betterDisplayState.outputUID == uid,
              betterDisplayState.isCatalogLoaded,
              let uuid = betterDisplayState.automaticDisplayUUID,
              betterDisplayState.devices.contains(where: { $0.uuid == uuid })
        else { return }
        let configuration = settings.externalVolumeConfiguration(for: uid)
        guard configuration.backend == .betterDisplay,
              configuration.betterDisplayUUID == nil
        else { return }
        settings.setExternalVolumeConfiguration(
            .init(backend: .betterDisplay, betterDisplayUUID: uuid), for: uid
        )
    }

    private func publish(_ next: StatusSnapshot, immediately: Bool = false) {
        guard !hasStopped else { return }
        reconcileWiFiPowerFailure(with: next.wifi)
        let changed = next != lastPublishedSnapshot
        if changed {
            lastPublishedSnapshot = next
            snapshot = next
        }
        guard immediately else {
            if changed { schedulePopupSnapshot(next) }
            return
        }
        // Interactive writes (wheel/drag) must not wait for the popup debounce:
        // a burst of wheel events keeps cancelling it, so the panel only updated
        // after the gesture stopped.
        //
        // setPopoverVisible(true) runs before presentPopover calls popover.show,
        // so this stays true through the open animation: an interaction that
        // starts while the panel is appearing is applied, never dropped.
        guard isPopoverVisible else { return }
        popupPublishTask?.cancel()
        popupPublishTask = nil
        if popupSnapshot != next { applyPopupSnapshot(next) }
    }

    /// Clears a stale power-change failure once the snapshot reports the radio
    /// state the last request asked for. The single snapshot-update entry point
    /// runs this, so a system-side change or a later successful write clears the
    /// message without waiting for another power action.
    private func reconcileWiFiPowerFailure(with wifi: WiFiStatus) {
        guard let requested = requestedWiFiPowerState, wifi.state != .unavailable else { return }
        guard WiFiPowerControlVisibility.isRadioOn(state: wifi.state) == requested else { return }
        requestedWiFiPowerState = nil
        wifiPowerFailed = false
    }

    private func schedulePopupSnapshot(_ next: StatusSnapshot) {
        guard isPopoverVisible else { return }
        if isResolvingWiFiName, !next.wifi.isAwaitingName {
            // The name the popover is waiting for just arrived: show it right away
            // instead of leaving the row blank for the full debounce interval.
            popupPublishTask?.cancel()
            popupPublishTask = nil
            applyPopupSnapshot(next)
            return
        }
        popupPublishTask?.cancel()
        popupPublishTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.popupDebounceSleep(Self.popupDebounceInterval)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self.applyPopupSnapshot(next)
        }
    }

    private func applyPopupSnapshot(_ next: StatusSnapshot) {
        popupSnapshot = next
        if isResolvingWiFiName, !next.wifi.isAwaitingName {
            clearWiFiNameResolution()
        }
    }

    /// Leaves the Wi-Fi row blank right after the popover opens until the name arrives.
    private func startWiFiNameResolutionIfNeeded() {
        guard isPopoverVisible, popupSnapshot.wifi.isAwaitingName else {
            clearWiFiNameResolution()
            return
        }
        guard !isResolvingWiFiName else { return }

        isResolvingWiFiName = true
        let timeout = nameResolutionTimeout
        let sleep = popupDebounceSleep
        wifiNameResolutionTask = Task { @MainActor [weak self] in
            do {
                try await sleep(timeout)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            // The read never delivered a name: fall back to the plain state text.
            self.isResolvingWiFiName = false
        }
    }

    private func clearWiFiNameResolution() {
        wifiNameResolutionTask?.cancel()
        wifiNameResolutionTask = nil
        isResolvingWiFiName = false
    }
}

private extension VolumeStatus {
    func replacingScalar(_ scalar: Double) -> VolumeStatus {
        VolumeStatus(
            scalar: scalar,
            isMuted: isMuted,
            deviceName: deviceName,
            currentDevice: currentDevice,
            outputDevices: outputDevices,
            canSetVolume: canSetVolume, canMute: canMute,
            isAutoMuted: isAutoMuted,
            muteState: muteState,
            externalVolumeTransitionGeneration:
                externalVolumeTransitionGeneration,
            controlSource: controlSource
        )
    }

    func replacingMuted(_ isMuted: Bool) -> VolumeStatus {
        // A mute change is a user-controlled state; it never carries the app's
        // automatic-mute ownership.
        VolumeStatus(
            scalar: scalar,
            isMuted: isMuted,
            deviceName: deviceName,
            currentDevice: currentDevice,
            outputDevices: outputDevices,
            canSetVolume: canSetVolume, canMute: canMute,
            isAutoMuted: false,
            muteState: isMuted ? .muted : .unmuted,
            externalVolumeTransitionGeneration:
                externalVolumeTransitionGeneration,
            controlSource: controlSource
        )
    }
}

extension StatusSnapshot {
    func replacingBattery(_ value: BatteryStatus) -> StatusSnapshot {
        StatusSnapshot(battery: value, wifi: wifi, connection: connection, volume: volume, brightness: brightness)
    }
}

private extension StatusSnapshot {
    func replacingWiFi(_ value: WiFiStatus) -> StatusSnapshot {
        StatusSnapshot(battery: battery, wifi: value, connection: connection, volume: volume, brightness: brightness)
    }

    func replacingConnection(_ value: NetworkConnection) -> StatusSnapshot {
        StatusSnapshot(battery: battery, wifi: wifi, connection: value, volume: volume, brightness: brightness)
    }

    func replacingVolume(_ value: VolumeStatus) -> StatusSnapshot {
        StatusSnapshot(battery: battery, wifi: wifi, connection: connection, volume: value, brightness: brightness)
    }

    func replacingBrightness(_ value: BrightnessStatus) -> StatusSnapshot {
        StatusSnapshot(battery: battery, wifi: wifi, connection: connection, volume: volume, brightness: value)
    }
}
