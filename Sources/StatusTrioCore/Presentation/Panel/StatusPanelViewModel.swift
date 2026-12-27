import AppKit
import Combine
import Foundation

@MainActor
protocol PanelPresentationUpdateScheduling: AnyObject {
    func schedule(_ update: @escaping @MainActor () -> Void)
}

@MainActor
private final class YieldingPanelPresentationUpdateScheduler: PanelPresentationUpdateScheduling {
    func schedule(_ update: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            await Task.yield()
            update()
        }
    }
}

@MainActor
private struct PanelSettingsFingerprint: Equatable {
    let sections: [PopupSection]
    let quickActionIDs: [QuickActionID]
    let quickActionColumns: QuickActionColumns
    let quickActionTileHeight: QuickActionTileHeight
    let showsBatteryPowerInfoBar: Bool
    let batteryPowerOptions: BatteryPowerDisplayOptions
    let showsBatteryPowerFlow: Bool
    let showsHighEnergyApps: Bool
    let showsLocalIPAddress: Bool
    let returnsToSummaryOnOpen: Bool
    let hiddenBrightnessDisplayIDs: Set<String>
    let showsChargeToFullNowButton: Bool
    let showsLegacyChargeToFullButton: Bool
    let showsBluetoothListeningMode: Bool
    let previewsBluetoothListeningMode: Bool
    let previewDeviceName: String
    let previewDeviceCount: Int
    let previewLanguageCode: String
    let showsBluetoothBatteryLevels: Bool
    let showsNearbyBluetoothBatteryDevices: Bool
    let bluetoothDeviceListOptions: BluetoothDeviceListOptions
    let outputDeviceListPreferences: AudioOutputListPreferences
    let inputDeviceListPreferences: AudioInputListPreferences
    let externalVolumeConfigurations: [String: ExternalVolumeConfiguration]
    let inputSourceMarkerStyle: InputSourceMarkerStyle

    init(settings: SettingsStore) {
        sections = settings.visiblePopupSections
        quickActionIDs = settings.quickActionIDs
        quickActionColumns = settings.quickActionColumns
        quickActionTileHeight = settings.quickActionTileHeight
        showsBatteryPowerInfoBar = settings.showsBatteryPowerInfoBar
        batteryPowerOptions = settings.batteryPowerDisplayOptions
        showsBatteryPowerFlow = settings.showsBatteryPowerFlow
        showsHighEnergyApps = settings.showsHighEnergyApps
        showsLocalIPAddress = settings.showsLocalIPAddress
        returnsToSummaryOnOpen = settings.returnsToSummaryOnOpen
        hiddenBrightnessDisplayIDs = settings.hiddenBrightnessDisplayIDs
        showsChargeToFullNowButton = settings.showsChargeToFullNowButton
        showsLegacyChargeToFullButton = settings.showsLegacyChargeToFullButton
        showsBluetoothListeningMode = settings.showsBluetoothListeningMode
        previewsBluetoothListeningMode = settings.previewsBluetoothListeningMode
        previewDeviceName = settings.bluetoothListeningModePreviewDeviceName
        previewDeviceCount = settings.bluetoothListeningModePreviewDeviceCount
        previewLanguageCode = settings.bluetoothListeningModePreviewLanguage
        showsBluetoothBatteryLevels = settings.showsBluetoothBatteryLevels
        showsNearbyBluetoothBatteryDevices = settings.showsNearbyBluetoothBatteryDevices
        bluetoothDeviceListOptions = settings.bluetoothDeviceListOptions
        outputDeviceListPreferences = settings.outputDeviceListPreferences
        inputDeviceListPreferences = settings.inputDeviceListPreferences
        externalVolumeConfigurations = settings.externalVolumeConfigurations
        inputSourceMarkerStyle = settings.inputSourceMarkerStyle
    }
}

@MainActor
final class StatusPanelViewModel: ObservableObject {

    struct RefreshRegions: OptionSet {
        let rawValue: UInt16
        static let batteryDetails = Self(rawValue: 1 << 0)
        static let wifiDetails = Self(rawValue: 1 << 1)
        static let wiredDetailsAndNetwork = Self(rawValue: 1 << 2)
        static let bluetooth = Self(rawValue: 1 << 3)
        static let all = Self(rawValue: 1 << 4)
        static let volume = Self(rawValue: 1 << 5)
        static let localIP = Self(rawValue: 1 << 6)
        static let audioInput = Self(rawValue: 1 << 7)
        static let inputSource = Self(rawValue: 1 << 8)
        static let vpn = Self(rawValue: 1 << 9)
    }

    private struct SourceDemand: OptionSet {
        let rawValue: UInt8
        static let bluetooth = Self(rawValue: 1 << 0)
        static let volume = Self(rawValue: 1 << 1)
        static let audioInput = Self(rawValue: 1 << 2)
        static let inputSource = Self(rawValue: 1 << 3)
        static let vpn = Self(rawValue: 1 << 4)
        static let localIP = Self(rawValue: 1 << 5)
    }
    @Published private(set) var battery: PanelSummaryState
    @Published private(set) var network: PanelSummaryState
    @Published private(set) var vpn: PanelSummaryState
    @Published private(set) var bluetooth: BluetoothPanelState
    /// Restarts discovery when connected audio membership changes. This is
    /// independent of the volume presentation because Bluetooth-only visibility
    /// also owns HUAWEI and AirPods listening-mode discovery.
    @Published private(set) var listeningModeTaskID = ""
    /// The volume row observes this model directly, so a volume tick
    /// invalidates only that row instead of the whole panel (#263). The view
    /// model stays the only writer and keeps the reference non-published.
    let volumeControl: VolumeControlModel

    /// Read-only passthrough for `StatusBarController`'s scroll handling and
    /// for tests. It is deliberately not `@Published`: publishing it here would
    /// re-create the full-panel invalidation this model exists to avoid.
    var volume: VolumePanelState { volumeControl.volume }
    @Published private(set) var brightness: BrightnessPanelState
    @Published private(set) var audioInput: AudioInputPanelState
    @Published private(set) var inputSource: InputSourcePanelState
    @Published private(set) var batteryDetails: PanelDetailState
    @Published private(set) var wifiDetails: WiFiPanelState
    @Published private(set) var wiredDetails: PanelDetailState
    @Published private(set) var chargeToFullNowPresentation: ChargeToFullNowPresentation = .hidden
    /// The action shown by every panel surface (summary card and battery
    /// details page). Both honor the Settings toggle; `chargeToFullNowPresentation`
    /// above keeps the controller state regardless of the toggle.
    @Published private(set) var displayedChargeToFullNowPresentation: ChargeToFullNowPresentation = .hidden
    @Published private(set) var visiblePopupSections: [PopupSection]
    @Published private(set) var route: StatusPanelRoute = .summary {
        didSet {
            guard route != oldValue else { return }
            routeDidChange?(route)
        }
    }
    @Published private(set) var detailPresentation: StatusPanelDetailPresentation = .inline
    /// How a menu-bar instance opened this presentation, if it did. Nil for
    /// the main icon and for ordinary panel use.
    ///
    /// `.detailOnly` keeps the historical behavior (the detail owns the panel,
    /// the summary and footer are hidden). `.withSummary` keeps the summary in
    /// the main window and hosts the detail beside it.
    @Published private(set) var instancePanelMode: InstancePanelMode?

    var isInstanceDetailOnly: Bool { instancePanelMode == .detailOnly }

    /// A menu-bar instance asked for the summary plus its detail, so the
    /// attached detail window is required even when the global alongside
    /// preference is off. Geometry can still fall back to an inline detail.
    var requiresAlongsideDetail: Bool { instancePanelMode == .withSummary }

    /// Called after `route` commits a new value, before the next render pass.
    /// The window owner places the attached detail from here; reading route
    /// from a `@Published` subscriber would see the not-yet-committed value.
    var routeDidChange: ((StatusPanelRoute) -> Void)?
    @Published private(set) var wifiDisclosure = WiFiPanelDisclosureState()
    /// The panel background actually drawn, after Reduce Transparency collapses
    /// it to `.solid`. The SwiftUI card layer reads this to pick the matching
    /// card surface instead of guessing from `ColorScheme`.
    @Published private(set) var effectivePanelBackgroundStyle: PanelBackgroundStyle
    @Published private(set) var effectiveLiquidGlassAppearance: LiquidGlassAppearance
    @Published private(set) var systemColorsRevision: Int = 0

    var usesFloatingGlassCards: Bool {
        effectivePanelBackgroundStyle == .liquidGlass
            && effectiveLiquidGlassAppearance.layout == .floatingCards
    }

    /// The summary sections actually rendered. The brightness section is
    /// dropped when every display is hidden, so a fully hidden list leaves no
    /// empty section or dangling separator behind (#241).
    var displayedSummarySections: [PopupSection] {
        Self.displayedSummarySections(
            visible: visiblePopupSections,
            brightnessIsEmpty: brightness.isEmpty
        )
    }

    /// Pure section filter behind `displayedSummarySections`. Kept static so
    /// the "all displays hidden drops the section" rule is unit-testable
    /// without standing up a live panel.
    nonisolated static func displayedSummarySections(
        visible: [PopupSection],
        brightnessIsEmpty: Bool
    ) -> [PopupSection] {
        guard brightnessIsEmpty else { return visible }
        return visible.filter { $0 != .brightness }
    }

    let store: SystemStatusStore
    let settings: SettingsStore
    /// Persisted per-list layout, shared with the views so a reopened panel can
    /// reserve last time's height while the lists re-read their rows.
    let layoutSnapshots: PanelListLayoutSnapshotStore
    /// The last collapsed height SwiftUI actually laid out for each output row,
    /// keyed by row identity and tagged with the layout it was measured for.
    /// Filled from `OutputDeviceRowHeightKey`, so the reopen snapshot records
    /// the real fallback layout (inline AirPods groups, a wrapped unavailable
    /// caption) instead of a mapper-only estimate, and a layout change retires
    /// the old value instead of preferring it forever.
    private var measuredOutputRowHeights: [PanelAudioDeviceID: MeasuredOutputRowHeight] = [:]

    private struct MeasuredOutputRowHeight: Equatable {
        let height: CGFloat
        let signature: OutputDeviceRowLayoutSignature
    }
    private let localization: Localization
    private let inputSourceController: InputSourceController
    private let chargeToFullNow: ChargeToFullNowController?
    private let vpnPower: VPNPowerController
    private let updateScheduler: any PanelPresentationUpdateScheduling
    let actions: StatusPanelActions
    private var cancellables: Set<AnyCancellable> = []
    private var sourceDemandCancellables: Set<AnyCancellable> = []
    private var subscribedSourceDemand: SourceDemand?
    @Published private var bluetoothPresentationRevision = 0
    /// The card's fine-grained metrics source. Deliberately not part of the
    /// panel's @Published snapshot: a 2-second tick must not re-render other
    /// sections or the icon.
    var hardwareMonitor: HardwareMonitorObservable { store.hardwareMetrics.observable }
    var topApps: TopAppsObservable { store.topApps.observable }
    /// Card tiles in the user's chosen order, filtered to enabled metrics.
    @Published private(set) var hardwareMonitorMetrics: [HardwareMonitorMetric]
    /// Shared per-metric colours shown on the card bars (same field as the ring).
    @Published private(set) var hardwareMonitorMetricColors: [HardwareMonitorMetric: IconRGBA]
    /// SSD ring colour. SSD usage is not a sampled metric, so it is not part of
    /// `hardwareMonitorMetricColors`; it still comes from settings so the panel
    /// and the settings colour row stay in sync.
    @Published private(set) var hardwareDiskRingColor: IconRGBA
    @Published private(set) var panelLevelSliderColor: PanelLevelSliderColorSelection
    @Published private(set) var panelLevelSliderMatchesBrightnessThickness: Bool
    @Published private(set) var statusPanelBoldTextEnabled: Bool
    @Published private(set) var statusPanelMediumTextEnabled: Bool
    @Published private(set) var statusPanelBoldAllTextEnabled: Bool
    @Published private(set) var statusPanelAllTextWeight: StatusPanelAllTextWeight

    var effectivePanelAllTextWeight: StatusPanelAllTextWeight? {
        statusPanelBoldAllTextEnabled ? statusPanelAllTextWeight : nil
    }
    /// Legacy macOS 13–15 "立即充满电" row on the battery details page. Mirrored
    /// here so turning its setting off hides the row in an already-open panel;
    /// reading `SettingsStore` directly left the row visible until the panel
    /// was recreated.
    @Published private(set) var showsLegacyChargeToFullButton: Bool
    /// Broadband caps (Mbps) for the network-speed tiles.
    @Published private(set) var hardwareSpeedCapsMbps: [HardwareMonitorMetric: Double]
    /// Which hardware-summary blocks are visible.
    @Published private(set) var showsHardwareRings: Bool
    @Published private(set) var showsHardwareSummaryRow: Bool
    /// Whether detail pages show the ranked top-application list.
    @Published private(set) var showsHardwareTopApps: Bool
    /// Which ring cards and bottom info-bar items the summary draws; hidden
    /// items collapse so the rest divide the width evenly.
    @Published private(set) var enabledHardwareRingSlots: Set<HardwareRingSlot>
    @Published private(set) var enabledHardwareSummaryMetrics: Set<HardwareSummaryMetric>
    /// Unit style for network/disk rates in the summary row and the menu bar.
    @Published private(set) var hardwareSpeedUnitStyle: SpeedUnitStyle
    /// Unit style for the CPU/GPU ring-centre temperatures ("61°" / "61°C").
    @Published private(set) var hardwareTemperatureUnitStyle: TemperatureUnitStyle
    /// Whether the RAM ring reads as consumed/remaining/pressure; SSD stays used/remaining.
    @Published private(set) var memoryRingDisplayMode: MemoryRingDisplayMode
    @Published private(set) var ssdRingDisplayMode: RingValueDisplayMode
    @Published private(set) var cpuRingCenterContent: HardwareRingCenterContent
    @Published private(set) var gpuRingCenterContent: HardwareRingCenterContent
    @Published private(set) var hardwareTemperatureMonitoringEnabled: Bool
    /// Whether the four panel rings split their progress across the top gap
    /// (left half 0–50%, right half 50–100%) instead of absorbing it.
    @Published private(set) var hardwareRingSplitGapProgress: Bool
    /// Whether the SSD ring percentage pools ticked external volumes, and which
    /// external volume mount paths are ticked.
    @Published private(set) var hardwareSSDIncludeExternalInPercent: Bool
    @Published private(set) var hardwareSSDExternalVolumePaths: Set<String>

    private var isStarted = false
    private var bluetoothIsExpanded = false
    /// Whether the volume section has published a real, non-empty device list
    /// since the panel last started. Until it has, the section may draw the
    /// cached skeleton instead of an empty list.
    private var volumeDeviceRowsLoaded = false
    /// The last live volume reading delivered by the store. Used to tell a pure
    /// level change from a structural one (mute, devices, availability).
    private var lastLiveVolumeStatus: VolumeStatus?
    /// The newest level-only reading waiting for the next coalesced publish.
    private var pendingLevelVolumeStatus: VolumeStatus?
    private var levelVolumePublishTask: Task<Void, Never>?
    /// True while the wheel is driving the volume. Wheel events arrive slowly
    /// enough that the drag-tuning coalescer would only make the row lag behind
    /// the pointer, so those level changes publish on the same runloop.
    private var isWheelAdjustingVolume = false
    /// Coalesces non-gesture (background monitor) level changes to 10 Hz so the
    /// panel hosting view does not lay out the whole tree on every poll (#263).
    /// A user gesture — wheel or slider drag/click — bypasses this entirely and
    /// publishes each 30 Hz slider report, so the row stays glued to the pointer.
    static let levelVolumePublishInterval: Duration = .milliseconds(100)
    private var pendingRefreshRegions: RefreshRegions = []
    /// True while a battery tick is driving the charge-to-full demand, so the
    /// nested presentation publish does not read a not-yet-committed snapshot.
    private var isUpdatingChargeDemand = false
    private var lastPanelSettingsFingerprint: PanelSettingsFingerprint?
    private var panelSettingsCheckScheduled = false
    private var hardwareDemandRecomputeScheduled = false
    private var lifecycleGeneration = 0

    /// Tests observe deliveries from the single popup-snapshot subscription
    /// before scheduler coalescing. Production never assigns this closure.
    var popupSourceEventForTesting: (() -> Void)?

    var isShowingDetailPage: Bool { route != .summary }

    /// True whenever the summary page is on screen: either it is the route, or
    /// a selected detail page is shown alongside it.
    var isSummaryVisible: Bool {
        route == .summary || detailPresentation == .alongside
    }

    /// The open system-monitor detail page, if the route is one.
    private var activeDetailKind: HardwareDetailKind? {
        if case let .hardwareDetail(kind) = route { return kind }
        return nil
    }

    init(
        store: SystemStatusStore,
        settings: SettingsStore,
        localization: Localization,
        actions: StatusPanelActions,
        updateScheduler: any PanelPresentationUpdateScheduling = YieldingPanelPresentationUpdateScheduler(),
        inputSourceController: InputSourceController? = nil,
        chargeToFullNow: ChargeToFullNowController? = nil,
        vpnPower: VPNPowerController? = nil
    ) {
        let resolvedInputSourceController = inputSourceController ?? InputSourceController()
        self.store = store
        self.settings = settings
        self.layoutSnapshots = PanelListLayoutSnapshotStore(defaults: settings.userDefaults)
        self.localization = localization
        self.inputSourceController = resolvedInputSourceController
        self.chargeToFullNow = chargeToFullNow
        self.vpnPower = vpnPower ?? store.vpnPower
        self.updateScheduler = updateScheduler
        self.actions = actions
        visiblePopupSections = settings.visiblePopupSections
        hardwareMonitorMetrics = settings.visibleHardwareMetrics
        hardwareMonitorMetricColors = settings.hardwareMonitorMetricColors
        hardwareDiskRingColor = settings.hardwareDiskRingColor
        panelLevelSliderColor = settings.panelLevelSliderColor
        panelLevelSliderMatchesBrightnessThickness =
            settings.panelLevelSliderMatchesBrightnessThickness
        statusPanelBoldTextEnabled = settings.statusPanelBoldTextEnabled
        statusPanelMediumTextEnabled = settings.statusPanelMediumTextEnabled
        statusPanelBoldAllTextEnabled = settings.statusPanelBoldAllTextEnabled
        statusPanelAllTextWeight = settings.statusPanelAllTextWeight
        showsLegacyChargeToFullButton = settings.showsLegacyChargeToFullButton
        showsHardwareRings = settings.showsHardwareRings
        showsHardwareSummaryRow = settings.showsHardwareSummaryRow
        showsHardwareTopApps = settings.showsHardwareTopApps
        enabledHardwareRingSlots = settings.enabledHardwareRingSlots
        enabledHardwareSummaryMetrics = settings.enabledHardwareSummaryMetrics
        hardwareSpeedUnitStyle = settings.hardwareSpeedUnitStyle
        hardwareTemperatureUnitStyle = settings.hardwareRingConfiguration.temperatureUnitStyle
        memoryRingDisplayMode = settings.memoryRingDisplayMode
        ssdRingDisplayMode = settings.ssdRingDisplayMode
        cpuRingCenterContent = settings.cpuRingCenterContent
        gpuRingCenterContent = settings.gpuRingCenterContent
        hardwareTemperatureMonitoringEnabled = settings.hardwareTemperatureMonitoringEnabled
        hardwareRingSplitGapProgress = settings.hardwareRingSplitGapProgress
        hardwareSSDIncludeExternalInPercent = settings.hardwareSSDIncludeExternalInPercent
        hardwareSSDExternalVolumePaths = settings.hardwareSSDExternalVolumePaths
        hardwareSpeedCapsMbps = [
            .downloadSpeed: settings.hardwareDownloadCapMbps,
            .uploadSpeed: settings.hardwareUploadCapMbps
        ]
        battery = PanelPresentationMapper.battery(
            store.popupSnapshot.battery,
            powerSample: store.powerSampling.systemPower,
            inputPower: store.powerSampling.inputPower,
            batteryPower: store.powerSampling.batteryPower,
            showsPowerInfoBar: settings.showsBatteryPowerInfoBar,
            localization: localization
        )
        network = PanelPresentationMapper.network(
            wifi: store.popupSnapshot.wifi,
            connection: store.popupSnapshot.connection,
            wired: store.primaryLink.details,
            isConstrained: store.isNetworkConstrained,
            isResolvingName: store.isResolvingWiFiName,
            // Read inline: `self`'s computed accessor is not available until
            // every stored property below is initialized.
            localIPAddress: settings.showsLocalIPAddress ? store.localIP.details.address : nil,
            localization: localization
        )
        vpn = PanelPresentationMapper.vpn(store.vpnStatus, localization: localization)
        bluetooth = .empty(localization: localization)
        volumeControl = VolumeControlModel(
            volume: AudioPanelMapper.volume(
                store.liveVolume,
                controllerAvailable: store.isVolumeControllerAvailable,
                externalVolumeConfiguration: Self.externalVolumeConfiguration(
                    for: store.liveVolume,
                    settings: settings
                ),
                deviceList: settings.outputDeviceListPreferences,
                showsAirPodsSystemControls: settings.showsSpatialAudioControls
                    || settings.showsConversationAwarenessControls,
                showsSpatialAudioControls: settings.showsSpatialAudioControls,
                showsConversationAwarenessControls: settings.showsConversationAwarenessControls,
                localization: localization
            )
        )
        audioInput = AudioPanelMapper.input(
            store.liveInput,
            deviceList: settings.inputDeviceListPreferences,
            localization: localization
        )
        inputSource = InputSourcePanelMapper.map(
            state: resolvedInputSourceController.state,
            failure: resolvedInputSourceController.selectionFailure,
            localization: localization,
            markerStyle: settings.inputSourceMarkerStyle
        )
        brightness = BrightnessPanelMapper.map(
            store.popupSnapshot.brightness,
            localization: localization,
            hiddenDisplayIDs: settings.hiddenBrightnessDisplayIDs
        )
        batteryDetails = PanelDetailMapper.battery(
            status: store.popupSnapshot.battery,
            details: store.batteryDetails.details,
            localization: localization,
            powerOptions: settings.batteryPowerDisplayOptions,
            showsPowerFlow: settings.showsBatteryPowerFlow,
            energyApps: settings.showsHighEnergyApps ? store.batteryDetails.energyApps.ranking : nil
        )
        wifiDetails = PanelDetailMapper.wifi(
            status: store.popupSnapshot.wifi,
            networks: store.wifiNetworks.networks,
            details: store.wifiNetworks.details,
            listState: store.wifiNetworks.state,
            localization: localization
        )
        wiredDetails = PanelDetailMapper.wired(details: store.primaryLink.details, localization: localization)
        effectivePanelBackgroundStyle = PanelBackgroundStyle.renderStyle(
            for: settings.panelBackgroundStyle,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        )
        effectiveLiquidGlassAppearance = settings.panelLiquidGlassAppearance
        refreshAll()
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        lifecycleGeneration &+= 1
        lastPanelSettingsFingerprint = PanelSettingsFingerprint(settings: settings)
        panelSettingsCheckScheduled = false
        hardwareDemandRecomputeScheduled = false
        let sections = settings.visiblePopupSections
        if visiblePopupSections != sections { visiblePopupSections = sections }
        let metrics = settings.visibleHardwareMetrics
        if hardwareMonitorMetrics != metrics { hardwareMonitorMetrics = metrics }
        if hardwareMonitorMetricColors != settings.hardwareMonitorMetricColors {
            hardwareMonitorMetricColors = settings.hardwareMonitorMetricColors
        }
        if hardwareDiskRingColor != settings.hardwareDiskRingColor {
            hardwareDiskRingColor = settings.hardwareDiskRingColor
        }
        if statusPanelBoldTextEnabled != settings.statusPanelBoldTextEnabled {
            statusPanelBoldTextEnabled = settings.statusPanelBoldTextEnabled
        }
        if statusPanelMediumTextEnabled != settings.statusPanelMediumTextEnabled {
            statusPanelMediumTextEnabled = settings.statusPanelMediumTextEnabled
        }
        if statusPanelBoldAllTextEnabled != settings.statusPanelBoldAllTextEnabled {
            statusPanelBoldAllTextEnabled = settings.statusPanelBoldAllTextEnabled
        }
        if statusPanelAllTextWeight != settings.statusPanelAllTextWeight {
            statusPanelAllTextWeight = settings.statusPanelAllTextWeight
        }
        let caps: [HardwareMonitorMetric: Double] = [
            .downloadSpeed: settings.hardwareDownloadCapMbps,
            .uploadSpeed: settings.hardwareUploadCapMbps
        ]
        if hardwareSpeedCapsMbps != caps { hardwareSpeedCapsMbps = caps }
        subscribeToPopupPresentationSources()
        subscribeToChargeToFullNow()
        subscribeToEffectivePanelBackgroundStyle()
        reconcileSourceSubscriptions()
        refreshAll()
        updatePowerSamplingDemand()
        updateHardwareMetricsDemand()

        // A no-battery Mac gets its panel title from the shared whole-machine
        // reading, and the provisional info bar shows the other rails; refresh
        // the row as soon as any shared sample changes.
        Publishers.CombineLatest3(
            store.powerSampling.$systemPower,
            store.powerSampling.$inputPower,
            store.powerSampling.$batteryPower
        )
            .sink { [weak self] systemPower, inputPower, batteryPower in
                guard let self else { return }
                if self.isVisible(.battery) {
                    let next = PanelPresentationMapper.battery(
                        self.store.popupSnapshot.battery,
                        powerSample: systemPower,
                        inputPower: inputPower,
                        batteryPower: batteryPower,
                        showsPowerInfoBar: self.settings.showsBatteryPowerInfoBar,
                        powerInfoBarIsLoading: !self.store.powerSampling.hasCompletedFirstRead,
                        localization: self.localization,
                        chargeToFullNow: self.displayedChargeToFullNowPresentation
                    )
                    if self.battery != next { self.battery = next }
                }
                if !self.isRouteAvailable(self.route) { self.closeCurrentPage() }
            }
            .store(in: &cancellables)

        settings.$showsBatteryPowerInfoBar
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] enabled in
                self?.updatePowerSamplingDemand(showsPowerInfoBar: enabled)
            }
            .store(in: &cancellables)

        store.$isPopoverVisible
            .dropFirst()
            .sink { [weak self] visible in
                self?.coalesceControllerUpdate([.bluetooth, .volume])
                self?.updateHardwareMetricsDemand(popoverVisible: visible)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            settings.$popupSectionOrder,
            settings.$enabledPopupSections
        )
            .dropFirst()
            .sink { [weak self] order, enabled in
                self?.settingsSectionsChanged(order: order, enabled: enabled)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            settings.$hardwareMonitorMetricOrder,
            settings.$enabledHardwareMonitorMetrics
        )
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .sink { [weak self] _, _ in
                guard let self else { return }
                let metrics = self.settings.visibleHardwareMetrics
                if self.hardwareMonitorMetrics != metrics { self.hardwareMonitorMetrics = metrics }
                self.updateHardwareMetricsDemand()
            }
            .store(in: &cancellables)

        settings.$hardwareMonitorMetricColors
            .removeDuplicates()
            .sink { [weak self] colors in
                guard let self else { return }
                if self.hardwareMonitorMetricColors != colors { self.hardwareMonitorMetricColors = colors }
            }
            .store(in: &cancellables)

        settings.$hardwareDiskRingColor
            .removeDuplicates()
            .sink { [weak self] color in
                guard let self else { return }
                if self.hardwareDiskRingColor != color { self.hardwareDiskRingColor = color }
            }
            .store(in: &cancellables)

        settings.samplingCadencePublisher
            .sink { [weak self] in self?.updateHardwareMetricsDemand() }
            .store(in: &cancellables)

        settings.$hardwareTopAppsRefreshSeconds
            .sink { [weak self] seconds in self?.updateHardwareMetricsDemand(topAppsSeconds: seconds) }
            .store(in: &cancellables)

        settings.$showsHardwareRings
            .removeDuplicates()
            .sink { [weak self] value in
                guard let self, self.showsHardwareRings != value else { return }
                self.showsHardwareRings = value
                self.scheduleHardwareDemandRecompute()
            }
            .store(in: &cancellables)

        settings.$showsHardwareSummaryRow
            .removeDuplicates()
            .sink { [weak self] value in
                guard let self, self.showsHardwareSummaryRow != value else { return }
                self.showsHardwareSummaryRow = value
                self.scheduleHardwareDemandRecompute()
            }
            .store(in: &cancellables)

        settings.$showsHardwareTopApps
            .removeDuplicates()
            .sink { [weak self] value in
                guard let self, self.showsHardwareTopApps != value else { return }
                self.showsHardwareTopApps = value
                self.updateHardwareMetricsDemand()
            }
            .store(in: &cancellables)

        settings.$enabledHardwareRingSlots
            .removeDuplicates()
            .sink { [weak self] slots in
                guard let self, self.enabledHardwareRingSlots != slots else { return }
                self.enabledHardwareRingSlots = slots
                self.scheduleHardwareDemandRecompute()
            }
            .store(in: &cancellables)

        settings.$enabledHardwareSummaryMetrics
            .removeDuplicates()
            .sink { [weak self] metrics in
                guard let self, self.enabledHardwareSummaryMetrics != metrics else { return }
                self.enabledHardwareSummaryMetrics = metrics
                self.scheduleHardwareDemandRecompute()
            }
            .store(in: &cancellables)

        settings.$hardwareSpeedUnitStyle
            .removeDuplicates()
            .sink { [weak self] style in
                guard let self, self.hardwareSpeedUnitStyle != style else { return }
                self.hardwareSpeedUnitStyle = style
            }
            .store(in: &cancellables)

        settings.$hardwareRingConfiguration
            .map(\.temperatureUnitStyle)
            .removeDuplicates()
            .sink { [weak self] style in
                guard let self, self.hardwareTemperatureUnitStyle != style else { return }
                self.hardwareTemperatureUnitStyle = style
            }
            .store(in: &cancellables)

        settings.$memoryRingDisplayMode
            .removeDuplicates()
            .sink { [weak self] mode in
                guard let self, self.memoryRingDisplayMode != mode else { return }
                self.memoryRingDisplayMode = mode
                // Pressure mode is the only RAM ring mode that samples the
                // pressure reading, so the demand set changes with the mode.
                self.scheduleHardwareDemandRecompute()
            }
            .store(in: &cancellables)

        settings.$ssdRingDisplayMode
            .removeDuplicates()
            .sink { [weak self] mode in
                guard let self, self.ssdRingDisplayMode != mode else { return }
                self.ssdRingDisplayMode = mode
            }
            .store(in: &cancellables)

        settings.$cpuRingCenterContent
            .removeDuplicates()
            .sink { [weak self] content in
                guard let self, self.cpuRingCenterContent != content else { return }
                self.cpuRingCenterContent = content
            }
            .store(in: &cancellables)

        settings.$gpuRingCenterContent
            .removeDuplicates()
            .sink { [weak self] content in
                guard let self, self.gpuRingCenterContent != content else { return }
                self.gpuRingCenterContent = content
            }
            .store(in: &cancellables)

        settings.$hardwareTemperatureMonitoringEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self, self.hardwareTemperatureMonitoringEnabled != enabled else { return }
                self.hardwareTemperatureMonitoringEnabled = enabled
                self.scheduleHardwareDemandRecompute()
            }
            .store(in: &cancellables)

        settings.$hardwareRingSplitGapProgress
            .removeDuplicates()
            .sink { [weak self] split in
                guard let self, self.hardwareRingSplitGapProgress != split else { return }
                self.hardwareRingSplitGapProgress = split
            }
            .store(in: &cancellables)

        settings.$hardwareSSDIncludeExternalInPercent
            .removeDuplicates()
            .sink { [weak self] include in
                guard let self, self.hardwareSSDIncludeExternalInPercent != include else { return }
                self.hardwareSSDIncludeExternalInPercent = include
            }
            .store(in: &cancellables)

        settings.$hardwareSSDExternalVolumePaths
            .removeDuplicates()
            .sink { [weak self] paths in
                guard let self, self.hardwareSSDExternalVolumePaths != paths else { return }
                self.hardwareSSDExternalVolumePaths = paths
            }
            .store(in: &cancellables)

        settings.$panelLevelSliderColor
            .removeDuplicates()
            .sink { [weak self] color in
                guard let self, self.panelLevelSliderColor != color else { return }
                self.panelLevelSliderColor = color
            }
            .store(in: &cancellables)

        settings.$panelLevelSliderMatchesBrightnessThickness
            .removeDuplicates()
            .sink { [weak self] matches in
                guard let self,
                      self.panelLevelSliderMatchesBrightnessThickness != matches else { return }
                self.panelLevelSliderMatchesBrightnessThickness = matches
            }
            .store(in: &cancellables)

        settings.$statusPanelBoldTextEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                if self.statusPanelBoldTextEnabled != enabled { self.statusPanelBoldTextEnabled = enabled }
            }
            .store(in: &cancellables)

        settings.$statusPanelMediumTextEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                if self.statusPanelMediumTextEnabled != enabled { self.statusPanelMediumTextEnabled = enabled }
            }
            .store(in: &cancellables)

        settings.$statusPanelBoldAllTextEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                if self.statusPanelBoldAllTextEnabled != enabled { self.statusPanelBoldAllTextEnabled = enabled }
            }
            .store(in: &cancellables)

        settings.$statusPanelAllTextWeight
            .removeDuplicates()
            .sink { [weak self] weight in
                guard let self else { return }
                if self.statusPanelAllTextWeight != weight { self.statusPanelAllTextWeight = weight }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$hardwareDownloadCapMbps, settings.$hardwareUploadCapMbps)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .sink { [weak self] download, upload in
                guard let self else { return }
                let caps: [HardwareMonitorMetric: Double] = [.downloadSpeed: download, .uploadSpeed: upload]
                if self.hardwareSpeedCapsMbps != caps { self.hardwareSpeedCapsMbps = caps }
            }
            .store(in: &cancellables)
        // Non-section settings are delivered from `willSet`; only queue the
        // remap here. The scheduler drains after this mutation commits, so its
        // refresh reads the new stored values.
        //
        // `objectWillChange` covers every one of the store's ~90 properties,
        // including ones no panel row reads (icon size, app icon, telemetry).
        // A snapshot of the settings the panel actually consumes gates the
        // remap, so a slider drag that does not affect the panel no longer
        // re-maps every row while it moves.
        settings.objectWillChange
            .sink { [weak self] in self?.schedulePanelSettingsCheck() }
            .store(in: &cancellables)
        localization.$resolvedLanguage
            .dropFirst()
            .sink { [weak self] _ in self?.coalesceControllerUpdate(.all) }
            .store(in: &cancellables)
    }

    /// Keeps the SwiftUI card surface in sync with the rendered panel background
    /// while the panel is open: a settings change and a Reduce Transparency
    /// toggle both recompute the effective style. This mirrors the AppKit layer's
    /// own calculation so the content and the window never disagree.
    private func subscribeToEffectivePanelBackgroundStyle() {
        settings.$panelBackgroundStyle
            .removeDuplicates()
            // @Published emits in willSet, so reading settings.panelBackgroundStyle
            // inside the sink would still return the old value. Use the emitted
            // style so the SwiftUI card surface updates in place instead of
            // waiting for the next panel reopen.
            .sink { [weak self] style in self?.applyEffectivePanelBackgroundStyle(for: style) }
            .store(in: &cancellables)
        Publishers.CombineLatest3(
            settings.$panelLiquidGlassTranslucency,
            settings.$panelLiquidGlassUsesAccentTint,
            settings.$panelLiquidGlassLayout
        )
            .map { LiquidGlassAppearance(translucency: $0, usesAccentTint: $1, layout: $2) }
            .removeDuplicates()
            .sink { [weak self] appearance in
                guard let self, self.effectiveLiquidGlassAppearance != appearance else { return }
                self.effectiveLiquidGlassAppearance = appearance
            }
            .store(in: &cancellables)
        NotificationCenter.default
            .publisher(for: NSColor.systemColorsDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.systemColorsRevision &+= 1
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshEffectivePanelBackgroundStyle() }
            .store(in: &cancellables)
    }

    private func refreshEffectivePanelBackgroundStyle() {
        applyEffectivePanelBackgroundStyle(for: settings.panelBackgroundStyle)
    }

    private func applyEffectivePanelBackgroundStyle(for style: PanelBackgroundStyle) {
        let next = PanelBackgroundStyle.renderStyle(
            for: style,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        )
        if next != effectivePanelBackgroundStyle {
            effectivePanelBackgroundStyle = next
        }
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        lifecycleGeneration &+= 1
        pendingRefreshRegions = []
        lastPanelSettingsFingerprint = nil
        panelSettingsCheckScheduled = false
        hardwareDemandRecomputeScheduled = false
        volumeDeviceRowsLoaded = false
        cancelLevelVolumePublish()
        lastLiveVolumeStatus = nil
        sourceDemandCancellables.removeAll()
        store.mihomoTunnel.deactivate()
        subscribedSourceDemand = nil
        chargeToFullNow?.clearDemand()
        chargeToFullNowPresentation = .hidden
        displayedChargeToFullNowPresentation = .hidden
        store.powerSampling.end(.panel)
        store.powerSampling.end(.powerInfoBar)
        store.hardwareMetrics.end(.panel)
        store.topApps.setDemand(nil)
        cancellables.removeAll()
    }

    func showBatteryPage(fromMenuBarInstance: Bool = false) {
        guard canOpenBatteryPage,
              fromMenuBarInstance || settings.visiblePopupSections.contains(.battery) else {
            showSummaryPage()
            return
        }
        if !fromMenuBarInstance {
            guard !closeOpenDetailIfAlreadyShowing(.battery) else { return }
        }
        guard transition(to: .battery) else { return }
        actions.batteryDetailsAppeared()
        refreshBatteryDetails()
    }

    func showWiFiPage(showsDetailsInitially: Bool, fromMenuBarInstance: Bool = false) {
        guard fromMenuBarInstance || settings.visiblePopupSections.contains(.network) else {
            showSummaryPage()
            return
        }
        if !fromMenuBarInstance {
            guard !closeOpenDetailIfAlreadyShowing(.wifi) else { return }
        }
        let opensNewPage = route != .wifi
        if opensNewPage {
            wifiDisclosure = WiFiPanelDisclosureState(
                showsDetails: showsDetailsInitially,
                showsMore: false
            )
        }
        guard transition(to: .wifi) else { return }
        actions.wifiDetailsOpened()
        refreshWiFiDetails()
    }

    func showWiredPage(fromMenuBarInstance: Bool = false) {
        guard fromMenuBarInstance || settings.visiblePopupSections.contains(.network) else {
            showSummaryPage()
            return
        }
        if !fromMenuBarInstance {
            guard !closeOpenDetailIfAlreadyShowing(.ethernet) else { return }
        }
        guard transition(to: .ethernet) else { return }
        actions.wiredDetailsOpened()
        refreshWiredDetailsAndNetwork()
    }

    func showInputSourcePage(fromMenuBarInstance: Bool = false) {
        guard fromMenuBarInstance || settings.visiblePopupSections.contains(.inputSource) else {
            showSummaryPage()
            return
        }
        if !fromMenuBarInstance {
            guard !closeOpenDetailIfAlreadyShowing(.inputSource) else { return }
        }
        transition(to: .inputSource)
    }

    /// Opens one unified system-monitor detail page. Requires the hardware
    /// monitor section to be visible (same gate as the summary), unless a
    /// menu-bar instance's explicit click action is the caller: that action is
    /// an intentional deep link and must not silently fall back to the summary.
    func showHardwareDetail(_ kind: HardwareDetailKind, fromMenuBarInstance: Bool = false) {
        guard fromMenuBarInstance || settings.visiblePopupSections.contains(.hardwareMonitor) else {
            showSummaryPage()
            return
        }
        if fromMenuBarInstance {
            // An instance's click action is a deep link, not the summary card's
            // "click the same entry again to close" toggle. Reopening after a
            // panel close must land on the same detail, not the summary.
            if route != .hardwareDetail(kind) {
                _ = transition(to: .hardwareDetail(kind))
            }
            return
        }
        guard !closeOpenDetailIfAlreadyShowing(.hardwareDetail(kind)) else { return }
        transition(to: .hardwareDetail(kind))
    }

    /// A detail opened directly by a neighbouring instance is not navigation
    /// inside the main panel. Keep manually chosen main-panel routes intact.
    func prepareForGroupedMainIcon() {
        guard instancePanelMode != nil else { return }
        setInstancePanelMode(nil)
        showSummaryPage()
    }

    func showSummaryPage() {
        closeCurrentPage()
    }

    /// Records how a menu-bar instance opened the panel and, for the
    /// detail-only mode, forces the detail inline exactly as before.
    func setInstancePanelMode(_ mode: InstancePanelMode?) {
        guard instancePanelMode != mode else { return }
        instancePanelMode = mode
        if mode == .detailOnly { setDetailPresentation(.inline) }
    }

    func setDetailPresentation(_ presentation: StatusPanelDetailPresentation) {
        guard detailPresentation != presentation else { return }
        detailPresentation = presentation
        updateHardwareMetricsDemand()
    }

    func setWiFiShowsDetails(_ showsDetails: Bool) {
        guard wifiDisclosure.showsDetails != showsDetails else { return }
        var next = wifiDisclosure
        next.showsDetails = showsDetails
        wifiDisclosure = next
    }

    func setWiFiShowsMore(_ showsMore: Bool) {
        guard wifiDisclosure.showsMore != showsMore else { return }
        var next = wifiDisclosure
        next.showsMore = showsMore
        wifiDisclosure = next
    }

    /// Re-enters the lightweight route after a close released the detail view
    /// and its collectors. This runs before the popover's first layout pass.
    func prepareForPresentation() {
        if settings.returnsToSummaryOnOpen {
            closeCurrentPage()
            return
        }
        guard store.isPopoverVisible, route != .summary else { return }
        guard isRouteAvailable(route) else {
            closeCurrentPage()
            return
        }
        switch route {
        case .summary:
            break
        case .battery:
            actions.batteryDetailsAppeared()
            refreshBatteryDetails()
        case .wifi:
            actions.wifiDetailsOpened()
            refreshWiFiDetails()
        case .ethernet:
            actions.wiredDetailsOpened()
            refreshWiredDetailsAndNetwork()
        case .inputSource, .hardwareDetail:
            break
        }
    }

    /// Called by the popover owner after presentation has stopped and while it
    /// is no longer visible. Enabled summaries stay available for an inexpensive
    /// restart; rows and detail payloads can be rebuilt from the store.
    func releaseInactivePresentationState() {
        guard !isStarted, !store.isPopoverVisible, !store.hasOpenPopoverPanel else { return }
        pendingRefreshRegions = []
        bluetoothIsExpanded = false
        volumeDeviceRowsLoaded = false
        bluetooth = bluetooth.releasingDeviceRows()
        batteryDetails = batteryDetails.releasingRows()
        wifiDetails = wifiDetails.releasingLists()
        wiredDetails = wiredDetails.releasingRows()
        if !isVisible(.battery) { battery = battery.releasingPresentation() }
        if !isVisible(.network) { network = network.releasingPresentation() }
        if !isVisible(.vpn) { vpn = vpn.releasingPresentation() }
        if isVisible(.volume) {
            volumeControl.update(volumeControl.volume.releasingDeviceRows())
        } else {
            volumeControl.update(volumeControl.volume.releasingPresentation())
        }
        if isVisible(.audioInput) {
            audioInput = audioInput.releasingDeviceRows()
        } else {
            audioInput = audioInput.releasingPresentation()
        }
        if isVisible(.bluetooth) {
            bluetooth = bluetooth.releasingDeviceRows()
        } else {
            bluetooth = .empty(localization: localization)
        }
        if isVisible(.inputSource) {
            inputSource = inputSource.releasingRows()
        } else {
            inputSource = inputSource.releasingPresentation()
        }
        if !isVisible(.bluetooth), !isVisible(.volume) {
            listeningModeTaskID = ""
        }
    }

    func setBluetoothExpanded(_ expanded: Bool) {
        guard bluetoothIsExpanded != expanded else { return }
        bluetoothIsExpanded = expanded
        if settings.visiblePopupSections.contains(.bluetooth) {
            refreshBluetooth()
        }
    }

    func refreshBluetooth() {
        let controller = store.bluetoothDevices
        let state = BluetoothPanelMapper.map(
            availability: controller.availability,
            devices: controller.devices,
            batteryLevels: controller.batteryLevels,
            actionStates: controller.deviceActionStates,
            nearbyDevices: controller.nearbyBatteryDevices,
            batteryLevelsReadFailed: controller.batteryLevelsReadFailed,
            isExpanded: bluetoothIsExpanded,
            options: settings.bluetoothDeviceListOptions,
            showsBatteryLevels: settings.showsBluetoothBatteryLevels,
            showsNearbyBatteryDevices: settings.showsNearbyBluetoothBatteryDevices,
            confirmingAddress: controller.pendingDisconnectConfirmation,
            localization: localization
        )
        if bluetooth != state { bluetooth = state }
        // The view reads the controller's row presentations directly. Publish a
        // lightweight revision so presentation-only changes still redraw without
        // retaining a second dictionary beside the controller.
        bluetoothPresentationRevision &+= 1
    }

    /// The address the network row shows, or `nil` while the setting is off or
    /// nothing has been read yet. Read through one place so the row cannot show
    /// an address a user has since switched off.
    private var resolvedLocalIPAddress: String? {
        guard settings.showsLocalIPAddress else { return nil }
        return store.localIP.details.address
    }

    private var outputPreferences: AudioOutputListPreferences {
        settings.outputDeviceListPreferences
    }

    private func mapVPN(_ status: VPNStatus) -> PanelSummaryState? {
        PanelPresentationMapper.vpn(
            status, powerState: vpnPower.state, localization: localization
        )
    }

    private func mapVolume(_ status: VolumeStatus) -> VolumePanelState {
        let previewConfiguration = currentPreviewConfiguration
        // Draw the cached skeleton only inside the window between reopening and
        // the first real device list of this presentation. A genuinely empty or
        // unavailable controller must not keep a stale skeleton on screen.
        let deviceListPlaceholder: PanelListLayoutSnapshot? =
            !volumeDeviceRowsLoaded
            && status.outputDevices.isEmpty
            && store.isVolumeControllerAvailable
            ? layoutSnapshots.snapshot(for: .volume).flatMap { $0.showsDeviceList ? $0 : nil }
            : nil
        return AudioPanelMapper.volume(
            status,
            controllerAvailable: store.isVolumeControllerAvailable,
            externalVolumeConfiguration: Self.externalVolumeConfiguration(
                for: status,
                settings: settings
            ),
            deviceList: outputPreferences,
            listeningModes: settings.showsBluetoothListeningMode ? store.bluetoothListeningModes : nil,
            listeningModeTaskID: makeListeningModeTaskID(outputDevices: status.outputDevices),
            previewDevices: ListeningModePreview.outputRows(for: previewConfiguration, volume: status.scalar),
            previewLanguageCode: previewConfiguration.languageCode,
            previewLocalization: PreviewLocalization.forCode(previewConfiguration.languageCode),
            deviceListPlaceholder: deviceListPlaceholder,
            showsAirPodsSystemControls: settings.showsSpatialAudioControls
                || settings.showsConversationAwarenessControls,
            showsSpatialAudioControls: settings.showsSpatialAudioControls,
            showsConversationAwarenessControls: settings.showsConversationAwarenessControls,
            localization: localization
        )
    }

    private static func externalVolumeConfiguration(
        for status: VolumeStatus,
        settings: SettingsStore
    ) -> ExternalVolumeConfiguration {
        let currentDevice = status.currentDevice
            ?? status.outputDevices.first(where: \.isCurrent)
        guard let uid = currentDevice?.uid?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !uid.isEmpty
        else {
            return .default
        }
        return settings.externalVolumeConfiguration(for: uid)
    }

    private var currentPreviewConfiguration: ListeningModePreview.Configuration {
        ListeningModePreview.Configuration(
            isEnabled: settings.isListeningModePreviewActive,
            deviceName: settings.bluetoothListeningModePreviewDeviceName,
            deviceCount: settings.bluetoothListeningModePreviewDeviceCount,
            languageCode: settings.bluetoothListeningModePreviewLanguage
        )
    }

    private func makeListeningModeTaskID(outputDevices: [AudioOutputDevice]) -> String {
        let configuration = ListeningModePreview.Configuration(
            isEnabled: settings.isListeningModePreviewActive,
            deviceName: settings.bluetoothListeningModePreviewDeviceName,
            deviceCount: settings.bluetoothListeningModePreviewDeviceCount,
            languageCode: settings.bluetoothListeningModePreviewLanguage
        )
        guard settings.showsBluetoothListeningMode else {
            // Master switch off: no real or preview listening-mode surface. A
            // stable non-empty tag lets the summary task mark this generation
            // "closed" and tear down discovery (see `listeningModeTaskID`).
            return "off::\(store.popoverOpenGeneration)"
        }
        let connected = BluetoothDevicePresentation.grouped(store.bluetoothDevices.devices).connected
            .filter { $0.isAirPods || $0.isHuaweiAudio || $0.isRedmiAudio || $0.isOppoAudio }
            .map { BluetoothBatteryReader.normalizedAddress($0.id) }
            .joined(separator: ",")
        let preview = configuration.isEnabled ? "|preview" : ""
        let synthetic = ListeningModePreview.devices(for: configuration)
            .map { BluetoothBatteryReader.normalizedAddress($0.id) }
            .joined(separator: ",")
        let outputs = outputDevices.map { String($0.id) }.joined(separator: ",")
        let current = outputDevices.filter { $0.isCurrent }.map { String($0.id) }.joined(separator: ",")
        return connected + preview + (synthetic.isEmpty ? "" : "|\(synthetic)")
            + "|outputs:\(outputs)|current:\(current)|visible:\(store.isPopoverVisible)"
            + "|open:\(store.popoverOpenGeneration)"
    }

    private func updateListeningModeTaskID(outputDevices: [AudioOutputDevice]) {
        guard isVisible(.bluetooth) || isVisible(.volume) else { return }
        let next = makeListeningModeTaskID(outputDevices: outputDevices)
        if listeningModeTaskID != next { listeningModeTaskID = next }
    }

    private func mapInput(_ status: AudioInputStatus) -> AudioInputPanelState {
        AudioPanelMapper.input(
            status,
            deviceList: settings.inputDeviceListPreferences,
            localization: localization
        )
    }

    private func subscribeToPopupPresentationSources() {
        store.$popupSnapshot
            .combineLatest(store.$isNetworkConstrained, store.$isResolvingWiFiName)
            .dropFirst()
            .sink { [weak self] snapshot, isConstrained, isResolvingName in
                self?.popupSourceEventForTesting?()
                self?.refreshPopupPanels(
                    snapshot: snapshot,
                    isConstrained: isConstrained,
                    isResolvingName: isResolvingName
                )
            }
            .store(in: &cancellables)
        store.batteryDetails.$details
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, store.batteryDetails.isActive else { return }
                coalesceControllerUpdate(.batteryDetails)
            }
            .store(in: &cancellables)
        store.batteryDetails.energyApps.$ranking
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, store.batteryDetails.isActive else { return }
                coalesceControllerUpdate(.batteryDetails)
            }
            .store(in: &cancellables)
        Publishers.CombineLatest3(
            store.wifiNetworks.$details,
            store.wifiNetworks.$networks,
            store.wifiNetworks.$state
        )
            .dropFirst()
            .sink { [weak self] _, _, _ in
                guard let self, store.wifiNetworks.isActive else { return }
                coalesceControllerUpdate(.wifiDetails)
            }
            .store(in: &cancellables)
        store.primaryLink.$details
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                if self.store.primaryLink.isActive
                    || self.isVisible(.network) {
                    self.coalesceControllerUpdate(.wiredDetailsAndNetwork)
                }
            }
            .store(in: &cancellables)
        store.localIP.$details
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, isVisible(.network) else { return }
                coalesceControllerUpdate(.localIP)
            }
            .store(in: &cancellables)
    }

    private func subscribeToChargeToFullNow() {
        guard let chargeToFullNow else {
            chargeToFullNowPresentation = .hidden
            displayedChargeToFullNowPresentation = .hidden
            return
        }

        chargeToFullNow.$presentation
            .removeDuplicates()
            .sink { [weak self] presentation in
                guard let self else { return }
                // A battery tick drives `updateChargeToFullNowDemand`, which
                // applies the resolved value with the delivered battery. A
                // publish from inside that call happens during `@Published`
                // willSet, so `store.popupSnapshot` is still the previous
                // value; skip here instead of mapping a stale battery.
                if isUpdatingChargeDemand { return }
                applyChargeToFullNowPresentation(
                    presentation,
                    battery: nil,
                    percentage: store.popupSnapshot.battery.percentage
                )
            }
            .store(in: &cancellables)

        // The Settings toggle gates both the summary card and the battery
        // details page. Refresh immediately on toggle so turning it off/on
        // updates either surface without waiting for the next battery tick.
        settings.$showsChargeToFullNowButton
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                // `@Published` emits before the stored property updates, so use
                // the emitted value rather than re-reading the store here.
                refreshDisplayedChargeToFullNowPresentation(settingEnabled: enabled)
                refreshBatterySummary()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(
            Publishers.CombineLatest(
                settings.$enabledPopupSections,
                settings.$popupSectionOrder
            )
                .map { enabled, order in
                    enabled.contains(.battery) && order.contains(.battery)
                }
                .removeDuplicates(),
            store.$isPopoverVisible.removeDuplicates(),
            store.$popupSnapshot
                .map(\.battery)
                .removeDuplicates()
        )
        .sink { [weak self] batterySectionVisible, popoverVisible, battery in
            self?.updateChargeToFullNowDemand(
                batterySectionVisible: batterySectionVisible,
                popoverVisible: popoverVisible,
                battery: battery
            )
        }
        .store(in: &cancellables)
    }

    /// Resolve the raw controller presentation against the displayed battery so
    /// the summary card and the battery detail page both hide the charge-to-full
    /// row at 100%. The controller keeps its session; only the rendered row is
    /// affected.
    private func applyChargeToFullNowPresentation(
        _ presentation: ChargeToFullNowPresentation,
        battery deliveredBattery: BatteryStatus?,
        percentage: Int
    ) {
        let resolved = presentation.hidingPanelActionAtFullCharge(percentage: percentage)
        let changed = resolved != chargeToFullNowPresentation
        if changed {
            chargeToFullNowPresentation = resolved
            refreshDisplayedChargeToFullNowPresentation()
        }
        // On a battery tick the delivered status is authoritative; reading
        // `store.popupSnapshot` here would see the previous value.
        if let deliveredBattery {
            refreshBatterySummary(status: deliveredBattery)
        } else if changed {
            refreshBatterySummary()
        }
    }

    private func refreshDisplayedChargeToFullNowPresentation(
        settingEnabled: Bool? = nil
    ) {
        let enabled = settingEnabled ?? settings.showsChargeToFullNowButton
        let next = enabled ? chargeToFullNowPresentation : .hidden
        if displayedChargeToFullNowPresentation != next {
            displayedChargeToFullNowPresentation = next
        }
    }

    /// True when the battery page has something to show: a real battery, or a
    /// whole-machine power reading on a Mac that has none.
    private var canOpenBatteryPage: Bool {
        store.popupSnapshot.battery.isPresent
            || (store.powerSampling.systemPower?.isFresh(at: Date()) ?? false)
    }

    /// The panel summary and a no-battery page need the shared sampler only
    /// while the customer can see them. The details page registers its own
    /// demand, so closing the panel never cuts a sample it is still using.
    /// The hardware card samples only while it is actually on screen: the
    /// panel is open, the summary is visible (as the route or beside a detail),
    /// and the section is visible. Switching pages, hiding the module or
    /// closing the panel ends the demand immediately, so a closed panel never
    /// keeps a hardware timer alive.
    private func updateHardwareMetricsDemand(popoverVisible: Bool? = nil,
                                             topAppsSeconds: Int? = nil) {
        // `@Published` publishes in willSet, so a subscriber must pass the new
        // value in rather than read `store.isPopoverVisible` (still the old one).
        let sectionOn = visiblePopupSections.contains(.hardwareMonitor)
        let popoverOpen = isStarted && (popoverVisible ?? store.isPopoverVisible)
        let detailKind = activeDetailKind
        // Instance deep links intentionally open a hardware page even when the
        // summary's hardware module is hidden; still register the detail demand
        // so that page is live rather than blank.
        let detailAllowed = sectionOn || (instancePanelMode != nil && detailKind != nil)
        let summaryVisible = popoverOpen && sectionOn && isSummaryVisible
        let detailVisible = popoverOpen && detailAllowed && detailKind != nil
        // Only the visible detail page pays for its structured payload and the
        // per-page expensive work (frequency for CPU, session totals for network).
        store.hardwareMetrics.setDetailDemand(detailVisible ? detailKind : nil)
        // The top-app list has its own preference and per-list floors.
        store.topApps.minimumIntervalSeconds =
            TimeInterval(topAppsSeconds ?? settings.hardwareTopAppsRefreshSeconds)
        store.topApps.setDemand(detailVisible && showsHardwareTopApps ? detailKind?.topAppMetric : nil)
        // Background history belongs to the app-lifetime controller, so closing
        // the panel (which stops this view model's subscriptions) cannot kill it.
        let summary = HardwareMetricDemandResolver.PanelSummaryInputs(
            showsHardwareRings: showsHardwareRings,
            enabledRingSlots: enabledHardwareRingSlots,
            showsHardwareSummaryRow: showsHardwareSummaryRow,
            enabledSummaryMetrics: enabledHardwareSummaryMetrics,
            showsCPUFrequency: showsHardwareRings
                && enabledHardwareRingSlots.contains(.cpu)
                && (cpuRingCenterContent == .frequency
                    || !settings.hardwareTemperatureMonitoringEnabled),
            memoryRingDisplayMode: memoryRingDisplayMode
        )
        let metrics = HardwareMetricDemandResolver.panelMetrics(
            summary: summaryVisible ? summary : nil,
            detailKind: detailVisible ? detailKind : nil
        )
        if metrics.isEmpty {
            store.hardwareMetrics.end(.panel)
        } else {
            // Opening a page only registers its demand; it never forces a read.
            // The summary snapshot already backs the page's primary values and
            // the structured payload arrives with the next scheduled sample.
            // Forcing one here re-read temperatures off-cadence and queried
            // IOAccelerator twice within a frame, which reports GPU usage as 0%
            // because utilisation covers the interval since the previous query.
            store.hardwareMetrics.begin(.panel, metrics: metrics)
        }
    }

    private func updatePowerSamplingDemand(showsPowerInfoBar: Bool? = nil) {
        let panelVisible = isStarted && (visiblePopupSections.contains(.battery)
            || (instancePanelMode != nil && route == .battery))
        if panelVisible {
            store.powerSampling.begin(.panel)
        } else {
            store.powerSampling.end(.panel)
        }
        // The provisional info bar needs the input and battery rails; without
        // it the sampler reads only the whole-machine total. Published settings
        // arrive before their stored value commits, so prefer the delivered value.
        let showsInfoBar = showsPowerInfoBar ?? settings.showsBatteryPowerInfoBar
        if panelVisible, showsInfoBar {
            store.powerSampling.begin(.powerInfoBar)
        } else {
            store.powerSampling.end(.powerInfoBar)
        }
    }

    /// Re-maps the visible battery row when the charge action changes, so the
    /// subtitle reflects the click before the system's charging flag catches up.
    private func refreshBatterySummary(status deliveredStatus: BatteryStatus? = nil) {
        guard isVisible(.battery) else { return }
        let next = PanelPresentationMapper.battery(
            deliveredStatus ?? store.popupSnapshot.battery,
            powerSample: store.powerSampling.systemPower,
            inputPower: store.powerSampling.inputPower,
            batteryPower: store.powerSampling.batteryPower,
            showsPowerInfoBar: settings.showsBatteryPowerInfoBar,
            powerInfoBarIsLoading: !store.powerSampling.hasCompletedFirstRead,
            localization: localization,
            chargeToFullNow: displayedChargeToFullNowPresentation
        )
        if battery != next { battery = next }
    }

    private func updateChargeToFullNowDemand(
        batterySectionVisible: Bool,
        popoverVisible: Bool,
        battery: BatteryStatus
    ) {
        guard isStarted, let chargeToFullNow else {
            chargeToFullNowPresentation = .hidden
            return
        }
        isUpdatingChargeDemand = true
        defer { isUpdatingChargeDemand = false }
        chargeToFullNow.update(
            ChargeToFullNowDemand(
                popoverVisible: popoverVisible,
                batterySectionVisible: batterySectionVisible,
                battery: battery
            )
        )
        applyChargeToFullNowPresentation(
            chargeToFullNow.presentation,
            battery: battery,
            percentage: battery.percentage
        )
    }

    private func reconcileSourceSubscriptions(
        deliveredSections: [PopupSection]? = nil
    ) {
        guard isStarted else { return }
        if let deliveredSections {
            if visiblePopupSections != deliveredSections {
                visiblePopupSections = deliveredSections
            }
        } else {
            applyCurrentSettingsSections()
        }
        var demand: SourceDemand = []
        if isVisible(.bluetooth) { demand.insert(.bluetooth) }
        if isVisible(.volume) {
            // AirPods listening mode and device identity are part of the audio
            // output presentation even when the Bluetooth section is hidden.
            demand.insert(.bluetooth)
            demand.insert(.volume)
        }
        if isVisible(.audioInput) { demand.insert(.audioInput) }
        if isVisible(.inputSource) { demand.insert(.inputSource) }
        if isVisible(.vpn) { demand.insert(.vpn) }
        if isVisible(.network) { demand.insert(.localIP) }
        guard demand != subscribedSourceDemand else { return }

        sourceDemandCancellables.removeAll()
        subscribedSourceDemand = demand

        if demand.contains(.vpn) {
            store.mihomoTunnel.activate()
            Publishers.CombineLatest(store.$vpnStatus, vpnPower.$state)
                .dropFirst()
                .compactMap { [weak self] status, powerState -> PanelSummaryState? in
                    guard let self, isVisible(.vpn) else { return nil }
                    return PanelPresentationMapper.vpn(
                        status, powerState: powerState, localization: localization
                    )
                }
                .removeDuplicates()
                .sink { [weak self] state in
                    guard let self, isVisible(.vpn) else { return }
                    publishVPN(state)
                }
                .store(in: &sourceDemandCancellables)
        }
        if !demand.contains(.vpn) { store.mihomoTunnel.deactivate() }
        if demand.contains(.volume) {
            store.$liveVolume
                .dropFirst()
                .sink { [weak self] status in
                    guard let self, isVisible(.volume) else { return }
                    receiveLiveVolume(status)
                }
                .store(in: &sourceDemandCancellables)
        }
        if demand.contains(.audioInput) {
            store.$liveInput
                .dropFirst()
                .map { [weak self] status -> AudioInputPanelState? in
                    guard let self, isVisible(.audioInput) else { return nil }
                    return mapInput(status)
                }
                .compactMap { $0 }
                .removeDuplicates()
                .sink { [weak self] state in
                    guard let self, isVisible(.audioInput) else { return }
                    publishAudioInput(state)
                }
                .store(in: &sourceDemandCancellables)
        }
        if demand.contains(.inputSource) {
            Publishers.CombineLatest(
                inputSourceController.$state,
                inputSourceController.$selectionFailure
            )
            .dropFirst()
            .sink { [weak self] state, failure in
                guard let self, isVisible(.inputSource) else { return }
                publishInputSource(state: state, failure: failure)
            }
            .store(in: &sourceDemandCancellables)
        }
        if demand.contains(.bluetooth) {
            let regions: RefreshRegions = isVisible(.volume) ? [.bluetooth, .volume] : .bluetooth
            if !demand.contains(.volume) {
                store.$liveVolume
                    .map(\.outputDevices)
                    .removeDuplicates()
                    .dropFirst()
                    .sink { [weak self] outputDevices in
                        guard let self, isVisible(.bluetooth), !isVisible(.volume) else { return }
                        updateListeningModeTaskID(outputDevices: outputDevices)
                    }
                    .store(in: &sourceDemandCancellables)
            }
            store.bluetoothDevices.objectWillChange
                .sink { [weak self] in
                    guard let self, isStarted,
                          isVisible(.bluetooth) || isVisible(.volume) else { return }
                    coalesceControllerUpdate(regions)
                }
                .store(in: &sourceDemandCancellables)
            store.bluetoothListeningModes.$presentations
                .dropFirst()
                .sink { [weak self] _ in
                    guard let self, isStarted,
                          isVisible(.bluetooth) || isVisible(.volume) else { return }
                    coalesceControllerUpdate(regions)
                }
                .store(in: &sourceDemandCancellables)
            // Discovery settling without a control must repaint the row from the
            // placeholder to the "unavailable" fallback (#354), so re-map when
            // the phase changes even though no presentation was published.
            store.bluetoothListeningModes.$airPodsDiscoveryPhase
                .dropFirst()
                .sink { [weak self] _ in
                    guard let self, isStarted,
                          isVisible(.bluetooth) || isVisible(.volume) else { return }
                    coalesceControllerUpdate(regions)
                }
                .store(in: &sourceDemandCancellables)
        }
    }

    private func isVisible(_ section: PopupSection) -> Bool {
        visiblePopupSections.contains(section)
    }

    private func refreshAll() {
        if showsLegacyChargeToFullButton != settings.showsLegacyChargeToFullButton {
            showsLegacyChargeToFullButton = settings.showsLegacyChargeToFullButton
        }
        applyCurrentSettingsSections()
        reconcileSourceSubscriptions()
        refreshPopupPanels()
        if isVisible(.vpn) {
            publishVPN(PanelPresentationMapper.vpn(store.vpnStatus, localization: localization))
        }
        if isVisible(.bluetooth) { refreshBluetooth() }
        if isVisible(.volume) {
            publishVolume(mapVolume(store.liveVolume))
        } else if isVisible(.bluetooth) {
            updateListeningModeTaskID(outputDevices: store.liveVolume.outputDevices)
        }
        if isVisible(.audioInput) {
            publishAudioInput(mapInput(store.liveInput))
        }
        if isVisible(.brightness) {
            let next = BrightnessPanelMapper.map(
                store.popupSnapshot.brightness,
                localization: localization,
                hiddenDisplayIDs: settings.hiddenBrightnessDisplayIDs
            )
            if brightness != next { brightness = next }
        }
        if isVisible(.inputSource) {
            publishInputSource(
                state: inputSourceController.state,
                failure: inputSourceController.selectionFailure
            )
        }
        if store.batteryDetails.isActive { refreshBatteryDetails() }
        if store.wifiNetworks.isActive { refreshWiFiDetails() }
        refreshWiredDetailsAndNetwork()
    }

    private func applyCurrentSettingsSections() {
        let sections = settings.visiblePopupSections
        if visiblePopupSections != sections { visiblePopupSections = sections }
    }

    private func settingsSectionsChanged(
        order: [PopupSection],
        enabled: Set<PopupSection>
    ) {
        let sections = order.filter { enabled.contains($0) }
        if visiblePopupSections != sections { visiblePopupSections = sections }
        reconcileSourceSubscriptions(deliveredSections: sections)
        updatePowerSamplingDemand()
        updateHardwareMetricsDemand()
        if !isRouteAvailable(route) { closeCurrentPage() }
        coalesceControllerUpdate(.all)
    }

    private func refreshPopupPanels(
        snapshot deliveredSnapshot: StatusSnapshot? = nil,
        isConstrained deliveredConstraint: Bool? = nil,
        isResolvingName deliveredResolutionState: Bool? = nil
    ) {
        let snapshot = deliveredSnapshot ?? store.popupSnapshot
        let isConstrained = deliveredConstraint ?? store.isNetworkConstrained
        let isResolvingName = deliveredResolutionState ?? store.isResolvingWiFiName
        if isVisible(.battery) {
            let batteryState = PanelPresentationMapper.battery(
                snapshot.battery,
                powerSample: store.powerSampling.systemPower,
                inputPower: store.powerSampling.inputPower,
                batteryPower: store.powerSampling.batteryPower,
                showsPowerInfoBar: settings.showsBatteryPowerInfoBar,
                localization: localization,
                chargeToFullNow: displayedChargeToFullNowPresentation
            )
            if battery != batteryState { battery = batteryState }
        }
        if isVisible(.network) {
            let networkState = PanelPresentationMapper.network(
                wifi: snapshot.wifi,
                connection: snapshot.connection,
                wired: store.primaryLink.details,
                isConstrained: isConstrained,
                isResolvingName: isResolvingName,
                localIPAddress: resolvedLocalIPAddress,
                localization: localization
            )
            if network != networkState { network = networkState }
        }
        if isVisible(.brightness) {
            let brightnessState = BrightnessPanelMapper.map(
                snapshot.brightness,
                localization: localization,
                hiddenDisplayIDs: settings.hiddenBrightnessDisplayIDs
            )
            if brightness != brightnessState { brightness = brightnessState }
        }
        if store.batteryDetails.isActive { refreshBatteryDetails(status: snapshot.battery) }
        if store.wifiNetworks.isActive { refreshWiFiDetails(status: snapshot.wifi) }
        if !isRouteAvailable(route) { closeCurrentPage() }
    }

    private func refreshBatteryDetails(status deliveredStatus: BatteryStatus? = nil) {
        guard store.batteryDetails.isActive else { return }
        store.batteryDetails.configure(options: settings.batteryPowerDisplayOptions,
            showsHighEnergyApps: settings.showsHighEnergyApps)
        let status = deliveredStatus ?? store.popupSnapshot.battery
        // The page can outlive a plugin or a charge-limit pulse. Keep the
        // collector's context aligned with the latest snapshot so the next
        // sample is collected for the state the user is actually looking at.
        store.batteryDetails.update(state: BatteryPowerState(status))
        let state = PanelDetailMapper.battery(
            status: status,
            details: store.batteryDetails.details,
            localization: localization,
            powerOptions: settings.batteryPowerDisplayOptions,
            showsPowerFlow: settings.showsBatteryPowerFlow,
            energyApps: settings.showsHighEnergyApps ? store.batteryDetails.energyApps.ranking : nil
        )
        if batteryDetails != state { batteryDetails = state }
    }

    private func refreshWiFiDetails(status deliveredStatus: WiFiStatus? = nil) {
        guard store.wifiNetworks.isActive else { return }
        let state = PanelDetailMapper.wifi(
            status: deliveredStatus ?? store.popupSnapshot.wifi,
            networks: store.wifiNetworks.networks,
            details: store.wifiNetworks.details,
            listState: store.wifiNetworks.state,
            localization: localization
        )
        if wifiDetails != state { wifiDetails = state }
    }

    private func refreshWiredDetailsAndNetwork() {
        if store.primaryLink.isActive {
            let wiredState = PanelDetailMapper.wired(
                details: store.primaryLink.details,
                localization: localization
            )
            if wiredDetails != wiredState { wiredDetails = wiredState }
        }
        if isVisible(.network) {
            let snapshot = store.popupSnapshot
            let networkState = PanelPresentationMapper.network(
                wifi: snapshot.wifi,
                connection: snapshot.connection,
                wired: store.primaryLink.details,
                isConstrained: store.isNetworkConstrained,
                isResolvingName: store.isResolvingWiFiName,
                localIPAddress: resolvedLocalIPAddress,
                localization: localization
            )
            if network != networkState { network = networkState }
        }
    }

    @discardableResult
    private func transition(to next: StatusPanelRoute) -> Bool {
        guard route != next else { return false }
        // Release the previous page without publishing a summary route in
        // between: one committed change keeps an attached detail window from
        // closing and reopening when the user switches pages beside it.
        if route != .summary { endCurrentPageActions() }
        route = next
        updateHardwareMetricsDemand()
        return true
    }

    /// Issue #369: clicking the entry for the detail page that is already open
    /// closes that detail page (returning the main panel to its summary) instead
    /// of re-entering the same page. The side panel is closed while the main
    /// popover stays open, matching the back button's page semantics. Hardware
    /// details match only the same `kind`, so a different card still switches.
    /// Returns true when the click was handled as a close.
    private func closeOpenDetailIfAlreadyShowing(_ target: StatusPanelRoute) -> Bool {
        guard route == target else { return false }
        showSummaryPage()
        return true
    }

    private func closeCurrentPage() {
        guard route != .summary else { return }
        endCurrentPageActions()
        route = .summary
        // Returning to the summary ends the instance's alongside deep link;
        // later card clicks are ordinary panel navigation again. Detail-only
        // has no summary to return to, so it keeps its mode until the panel
        // closes.
        if instancePanelMode == .withSummary { instancePanelMode = nil }
        updateHardwareMetricsDemand()
    }

    private func endCurrentPageActions() {
        switch route {
        case .battery:
            actions.batteryDetailsClosed()
        case .wifi:
            actions.wifiDetailsClosed()
        case .ethernet:
            actions.wiredDetailsClosed()
        case .inputSource, .hardwareDetail:
            break
        case .summary:
            break
        }
    }

    private func isRouteAvailable(_ route: StatusPanelRoute) -> Bool {
        let sections = settings.visiblePopupSections
        // A menu-bar instance's click action is a deliberate deep link: the
        // page it opened must survive the popover's data refreshes even when
        // the matching summary module is hidden. `show*Page(fromMenuBarInstance:)`
        // already accepts that entry; this keeps the open route consistent with
        // it. Data availability (battery present, wired connected) still applies.
        let instanceDeepLink = instancePanelMode != nil && self.route == route
        switch route {
        case .summary:
            return true
        case .battery:
            return (instanceDeepLink || sections.contains(.battery)) && canOpenBatteryPage
        case .wifi:
            return instanceDeepLink || sections.contains(.network)
        case .ethernet:
            return (instanceDeepLink || sections.contains(.network))
                && store.popupSnapshot.connection == .ethernet
        case .inputSource:
            return instanceDeepLink || sections.contains(.inputSource)
        case .hardwareDetail:
            return instanceDeepLink || sections.contains(.hardwareMonitor)
        }
    }


    /// Queues one settings check per run-loop turn. `objectWillChange` fires
    /// before the value is stored, so the comparison has to happen after a
    /// yield; by then a burst of writes has settled and the newest values are
    /// read once.
    /// Recomputes the hardware demand after settings have committed. `@Published`
    /// publishes in willSet, so a synchronous sink would read the previous value;
    /// yielding one turn lets the store commit, and the guard coalesces a burst of
    /// toggles into one begin/end evaluation instead of flapping the sampler.
    private func scheduleHardwareDemandRecompute() {
        guard isStarted, !hardwareDemandRecomputeScheduled else { return }
        hardwareDemandRecomputeScheduled = true
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.hardwareDemandRecomputeScheduled = false
            guard self.isStarted else { return }
            self.updateHardwareMetricsDemand()
        }
    }

    private func schedulePanelSettingsCheck() {
        guard isStarted, !panelSettingsCheckScheduled else { return }
        panelSettingsCheckScheduled = true
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.panelSettingsCheckScheduled = false
            guard self.isStarted else { return }
            let next = PanelSettingsFingerprint(settings: self.settings)
            guard next != self.lastPanelSettingsFingerprint else { return }
            self.lastPanelSettingsFingerprint = next
            self.coalesceControllerUpdate(.all)
        }
    }

    private func coalesceControllerUpdate(_ regions: RefreshRegions) {
        guard isStarted else { return }
        let shouldSchedule = pendingRefreshRegions.isEmpty
        pendingRefreshRegions.formUnion(regions)
        guard shouldSchedule else { return }
        let generation = lifecycleGeneration
        updateScheduler.schedule { [weak self] in
            guard let self, isStarted, lifecycleGeneration == generation,
                  !pendingRefreshRegions.isEmpty else { return }
            let regions = pendingRefreshRegions
            pendingRefreshRegions = []
            if regions.contains(.all) {
                refreshAll()
                return
            }
            if regions.contains(.batteryDetails), store.batteryDetails.isActive {
                refreshBatteryDetails()
            }
            if regions.contains(.wifiDetails), store.wifiNetworks.isActive {
                refreshWiFiDetails()
            }
            if regions.contains(.wiredDetailsAndNetwork) { refreshWiredDetailsAndNetwork() }
            if regions.contains(.bluetooth), isVisible(.bluetooth) { refreshBluetooth() }
            if regions.contains(.volume), isVisible(.volume) {
                publishVolume(mapVolume(store.liveVolume))
            } else if regions.contains(.bluetooth), isVisible(.bluetooth) {
                updateListeningModeTaskID(outputDevices: store.liveVolume.outputDevices)
            }
            if regions.contains(.localIP) { refreshWiredDetailsAndNetwork() }
            if regions.contains(.audioInput), isVisible(.audioInput) {
                publishAudioInput(mapInput(store.liveInput))
            }
            if regions.contains(.inputSource), isVisible(.inputSource) {
                publishInputSource(
                    state: inputSourceController.state,
                    failure: inputSourceController.selectionFailure
                )
            }
            if regions.contains(.vpn), isVisible(.vpn) {
                publishVPN(mapVPN(store.vpnStatus))
            }
        }
    }

    private func publishVPN(_ state: PanelSummaryState?) {
        guard let state, vpn != state else { return }
        vpn = state
    }

    /// Receives a raw live reading. A structural change (mute, device list,
    /// availability, control source, external transition) publishes at once; a
    /// pure level change is coalesced so a drag cannot invalidate the panel on
    /// every tick (#263).
    ///
    /// An active user gesture — a wheel event here, or a slider drag/click
    /// flagged on the store — bypasses the coalescer entirely so the row
    /// follows at the slider's 30 Hz report rate instead of the 10 Hz coalesced
    /// rate. Background monitor reads never set either flag, so they still
    /// coalesce.
    private func receiveLiveVolume(_ status: VolumeStatus) {
        let previous = lastLiveVolumeStatus
        lastLiveVolumeStatus = status
        if let previous,
           status.changesOnlyLevel(comparedTo: previous),
           !isWheelAdjustingVolume,
           !store.isVolumeGestureActive {
            pendingLevelVolumeStatus = status
            scheduleLevelVolumePublish()
        } else {
            publishVolume(mapVolume(status))
        }
    }

    /// Marks a wheel-driven volume change so the level publish skips the drag
    /// coalescer for the duration of one event.
    func beginWheelVolumeAdjustment() {
        isWheelAdjustingVolume = true
    }

    func endWheelVolumeAdjustment() {
        isWheelAdjustingVolume = false
    }

    private func scheduleLevelVolumePublish() {
        guard levelVolumePublishTask == nil else { return }
        levelVolumePublishTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: Self.levelVolumePublishInterval)
            } catch {
                return
            }
            guard let self else { return }
            self.levelVolumePublishTask = nil
            let status = self.pendingLevelVolumeStatus
            self.pendingLevelVolumeStatus = nil
            guard self.isStarted, self.isVisible(.volume), let status else { return }
            self.publishVolume(self.mapVolume(status))
        }
    }

    private func cancelLevelVolumePublish() {
        levelVolumePublishTask?.cancel()
        levelVolumePublishTask = nil
        pendingLevelVolumeStatus = nil
    }

    private func publishVolume(_ state: VolumePanelState) {
        // Any immediate publish supersedes a pending coalesced level.
        cancelLevelVolumePublish()
        if listeningModeTaskID != state.listeningModeTaskID {
            listeningModeTaskID = state.listeningModeTaskID
        }
        guard volumeControl.update(state) else { return }
        guard !state.rows.isEmpty else {
            // The list is gone: the persisted reopen snapshot stays valid, but
            // no in-memory measurement may survive to be applied to a later
            // list under a recycled identity.
            measuredOutputRowHeights.removeAll()
            return
        }
        // Once real rows are back, remember the collapsed layout so the next
        // open can reserve its height, and mark the section as loaded so it stops
        // asking for the skeleton.
        volumeDeviceRowsLoaded = true
        saveVolumeLayoutSnapshot(state)
    }

    /// Records the collapsed heights SwiftUI laid out for the output rows.
    ///
    /// A report is accepted only when its layout signature still matches the
    /// row's current one: a late report from a skeleton, an inline fallback or
    /// a previous caption must not overwrite the height of the layout now on
    /// screen. Entries for rows that disappeared, or whose layout changed, are
    /// retired here as well as on every volume publish, so cleanup never hangs
    /// on a SwiftUI callback alone.
    func recordOutputRowHeights(_ reports: [PanelAudioDeviceID: OutputDeviceRowHeightReport]) {
        guard !reports.isEmpty else { return }
        let state = volumeControl.volume
        guard !state.rows.isEmpty else {
            measuredOutputRowHeights.removeAll()
            return
        }
        let expected = retireStaleMeasurements(for: state.rows)
        for (key, report) in reports {
            guard let signature = expected[key],
                  report.signature == signature,
                  report.height.isFinite, report.height > 0 else { continue }
            measuredOutputRowHeights[key] = MeasuredOutputRowHeight(
                height: report.height,
                signature: signature
            )
        }
        saveVolumeLayoutSnapshot(state)
    }

    /// Drops every cached measurement whose row disappeared or whose layout
    /// changed since it was measured, and returns the signatures the current
    /// rows would report now.
    ///
    /// This runs on every volume publish as well as on every SwiftUI report, so
    /// invalidation never depends on a preference callback alone.
    private func retireStaleMeasurements(
        for rows: [PanelAudioDeviceRow]
    ) -> [PanelAudioDeviceID: OutputDeviceRowLayoutSignature] {
        let expected = expectedLayoutSignatures(for: rows)
        measuredOutputRowHeights = measuredOutputRowHeights.filter { key, entry in
            expected[key] == entry.signature
        }
        return expected
    }

    /// The layout signature each row would report right now. The row measures at
    /// its real width; the panel is a fixed 330-point surface with a 14-point
    /// inset, so the model side uses the same content width. A mismatch only
    /// drops the measurement (the estimate still draws), never a wrong height.
    private func expectedLayoutSignatures(
        for rows: [PanelAudioDeviceRow]
    ) -> [PanelAudioDeviceID: OutputDeviceRowLayoutSignature] {
        let language = localization.resolvedLanguage.rawValue
        let boldText = statusPanelBoldTextEnabled
        return Dictionary(uniqueKeysWithValues: rows.map { row in
            (row.key, OutputDeviceRowLayoutSignature.resolve(
                for: row,
                width: VolumeDeviceRowMetrics.contentWidth,
                language: language,
                boldText: boldText
            ))
        })
    }

    private func saveVolumeLayoutSnapshot(_ state: VolumePanelState) {
        guard !state.rows.isEmpty else {
            // The list is gone: the persisted reopen snapshot stays valid, but
            // no in-memory measurement may survive to be applied to a later
            // list under a recycled identity.
            measuredOutputRowHeights.removeAll()
            return
        }
        _ = retireStaleMeasurements(for: state.rows)
        let measured = measuredOutputRowHeights.mapValues(\.height)
        let snapshot = PanelListLayoutSnapshot(
            rowHeights: VolumeDeviceRowMetrics.rowHeights(
                for: state.visibleRows(expanded: false),
                measured: measured
            ),
            hasExpansionButton: state.hasHiddenRows,
            showsDeviceList: state.showsDeviceList
        )
        layoutSnapshots.save(snapshot.isEmpty ? nil : snapshot, for: .volume)
    }

    private func publishAudioInput(_ state: AudioInputPanelState) {
        guard audioInput != state else { return }
        audioInput = state
    }

    private func publishInputSource(
        state: InputSourceState,
        failure: InputSourceController.SelectionFailure?
    ) {
        let next = InputSourcePanelMapper.map(
            state: state,
            failure: failure,
            localization: localization,
            markerStyle: settings.inputSourceMarkerStyle
        )
        guard inputSource != next else { return }
        inputSource = next
    }
}

private extension BluetoothPanelState {
    func releasingDeviceRows() -> Self {
        BluetoothPanelState(
            summary: summary,
            summaryBatterySegments: summaryBatterySegments,
            hasConnectedDevices: hasConnectedDevices,
            batteryReadTaskID: batteryReadTaskID,
            pairedRows: [],
            nearbyRows: [],
            errorText: errorText,
            showsPairedHeading: false,
            canExpand: false,
            confirmationAddress: confirmationAddress,
            showsBatteryLevels: showsBatteryLevels,
            showsNearbyBatteryDevices: showsNearbyBatteryDevices
        )
    }
}

private extension PanelSummaryState {
    func releasingPresentation() -> Self {
        PanelSummaryState(
            title: "",
            subtitle: "",
            measurements: nil,
            symbol: .symbol(name: "square", variableValue: nil, fallback: nil),
            tint: .secondary,
            accessibilityLabel: "",
            accessibilityValue: "",
            showsSettings: false,
            intent: .none
        )
    }
}

private extension VolumePanelState {
    func releasingDeviceRows() -> Self {
        VolumePanelState(
            summary: summary,
            scalar: scalar,
            percentageText: percentageText,
            outputIdentity: outputIdentity,
            interactionIdentity: interactionIdentity,
            muted: muted,
            isAutoMuted: isAutoMuted,
            muteState: muteState,
            canAdjust: canAdjust,
            canMute: canMute,
            muteSymbol: muteSymbol,
            muteHelp: muteHelp,
            sliderLabel: sliderLabel,
            showsDeviceList: false,
            deviceListPlaceholder: nil,
            rows: [],
            previewRows: [],
            visibleLimit: visibleLimit,
            expandLabel: expandLabel,
            collapseLabel: collapseLabel,
            listeningModeTaskID: listeningModeTaskID,
            previewLanguageCode: previewLanguageCode
        )
    }

    func releasingPresentation() -> Self {
        VolumePanelState(
            summary: summary.releasingPresentation(),
            scalar: scalar,
            percentageText: percentageText,
            outputIdentity: outputIdentity,
            interactionIdentity: interactionIdentity,
            muted: muted,
            isAutoMuted: isAutoMuted,
            muteState: muteState,
            canAdjust: false,
            canMute: false,
            muteSymbol: muteSymbol,
            muteHelp: muteHelp,
            sliderLabel: sliderLabel,
            showsDeviceList: false,
            deviceListPlaceholder: nil,
            rows: [],
            previewRows: [],
            visibleLimit: visibleLimit,
            expandLabel: expandLabel,
            collapseLabel: collapseLabel,
            listeningModeTaskID: listeningModeTaskID,
            previewLanguageCode: previewLanguageCode
        )
    }
}

private extension AudioInputPanelState {
    func releasingDeviceRows() -> Self {
        AudioInputPanelState(
            summary: summary,
            selectedDeviceIdentity: selectedDeviceIdentity,
            scalar: scalar,
            percentageText: percentageText,
            muteSymbol: muteSymbol,
            muteTint: muteTint,
            muteHelp: muteHelp,
            muteState: muteState,
            canAdjust: false,
            canMute: false,
            isBusy: isBusy,
            errorText: errorText,
            showsDeviceList: false,
            rows: [],
            visibleLimit: visibleLimit,
            expandLabel: expandLabel,
            collapseLabel: collapseLabel,
            sliderLabel: sliderLabel,
            usageText: usageText,
            completedScalarRequestID: nil
        )
    }

    func releasingPresentation() -> Self {
        releasingDeviceRows()
    }
}

private extension InputSourcePanelState {
    func releasingRows() -> Self {
        InputSourcePanelState(
            title: title,
            currentName: currentName,
            rows: [],
            emptyMessage: emptyMessage,
            failureText: failureText,
            openSettingsLabel: openSettingsLabel
        )
    }

    func releasingPresentation() -> Self {
        InputSourcePanelState(
            title: "",
            currentName: nil,
            rows: [],
            emptyMessage: nil,
            failureText: nil,
            openSettingsLabel: ""
        )
    }
}

private extension PanelDetailState {
    func releasingRows() -> Self {
        PanelDetailState(
            title: title,
            rows: [],
            isLoading: false,
            errorText: errorText,
            explanation: nil,
            lifecycleIdentity: lifecycleIdentity
        )
    }
}

private extension WiFiPanelState {
    func releasingLists() -> Self {
        WiFiPanelState(
            detail: detail.releasingRows(),
            collapsedDetailRowCount: collapsedDetailRowCount,
            showMoreTitle: showMoreTitle,
            showLessTitle: showLessTitle,
            personalHotspotRows: [],
            knownRows: [],
            otherRows: [],
            powerIsOn: powerIsOn,
            canSetPower: canSetPower,
            canRefresh: false,
            isScanning: false,
            message: message,
            messageIntent: messageIntent,
            showsConnectionDetails: showsConnectionDetails
        )
    }
}

@MainActor
private extension BluetoothPanelState {
    static func empty(localization: Localization) -> BluetoothPanelState {
        BluetoothPanelState(
            summary: PanelSummaryState(
                title: localization.string(.bluetoothTitle),
                subtitle: "",
                measurements: nil,
                symbol: .symbol(name: "bluetooth", variableValue: nil, fallback: "antenna.radiowaves.left.and.right"),
                tint: .secondary,
                accessibilityLabel: localization.string(.bluetoothTitle),
                accessibilityValue: "",
                showsSettings: true,
                intent: .none
            ),
            summaryBatterySegments: nil,
            hasConnectedDevices: false,
            batteryReadTaskID: "false-",
            pairedRows: [],
            nearbyRows: [],
            errorText: nil,
            showsPairedHeading: false,
            canExpand: false,
            confirmationAddress: nil,
            showsBatteryLevels: false,
            showsNearbyBatteryDevices: false
        )
    }
}
