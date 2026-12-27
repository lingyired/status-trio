import AppKit
import Combine
import SwiftUI
import os

private let coldOpenLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "ColdOpen"
)

private let statusBarLifecycleLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "StatusBarLifecycle"
)

private struct UncheckedSendableNSEvent: @unchecked Sendable {
    let event: NSEvent
}

private struct StatusBarAccessibilityKey: Equatable {
    let snapshot: StatusSnapshot
    let language: AppLanguage
}

/// Debounces the menu-bar repair that follows display and system wake.
///
/// Both wake notifications can arrive within a few hundred milliseconds, and a
/// wait cancelled by the newer notification must not repair the item. A plain
/// `try?` around the sleep swallowed `CancellationError` and repaired
/// immediately, so a cancelled wait now returns without repairing and a
/// completed wait rechecks cancellation and the display-sleep state.
@MainActor
final class StatusItemWakeRepairScheduler {
    static let delay: Duration = .milliseconds(500)

    private let sleeper: @Sendable (Duration) async throws -> Void
    private let shouldRepair: @MainActor () -> Bool
    private let repair: @MainActor () -> Void
    private var task: Task<Void, Never>?

    init(
        sleeper: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        shouldRepair: @escaping @MainActor () -> Bool,
        repair: @escaping @MainActor () -> Void
    ) {
        self.sleeper = sleeper
        self.shouldRepair = shouldRepair
        self.repair = repair
    }

    func schedule() {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            // A task cancelled before it starts must not begin the wait at all.
            guard !Task.isCancelled else { return }
            do {
                try await sleeper(Self.delay)
            } catch {
                return
            }
            guard !Task.isCancelled, shouldRepair() else { return }
            repair()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

@MainActor
final class StatusBarController: NSObject {
    static let popoverToggleLockoutInterval: TimeInterval = 0.25
    /// Bounds the "this close came from the current click's mouse-down" record
    /// so a later opening click is not suppressed. Kept short: a same-click
    /// mouse-up follows its mouse-down within the physical press.
    static let popoverReopenSuppressionInterval: TimeInterval = 0.35
    static let popoverContentReleaseDelay: TimeInterval = 5

    /// Draws the monochrome template base the menu bar hands to the system.
    typealias MenuBarBaseRenderer = @MainActor (
        _ scene: IconSceneState,
        _ size: Double,
        _ scale: CGFloat,
        _ appearance: NSAppearance
    ) -> NSImage?

    /// Draws the custom-colour overlay. `phase` is `nil` for the resting overlay
    /// and the clock's phase while the charging effect animates.
    typealias MenuBarOverlayRenderer = @MainActor (
        _ scene: IconSceneState,
        _ size: Double,
        _ scale: CGFloat,
        _ appearance: NSAppearance,
        _ phase: ChargingEffectPhase?
    ) -> CGImage?

    enum ClickKind: Equatable {
        case left
        case right
    }

    /// What a status-item click should do for the current panel state.
    /// Hover-presented panels are pinned by the first click, not closed.
    enum StatusItemClickAction: Equatable {
        case present
        case pin
        case close
    }

    static func statusItemClickAction(
        isShown: Bool,
        presentedByHover: Bool
    ) -> StatusItemClickAction {
        guard isShown else { return .present }
        return presentedByHover ? .pin : .close
    }

    /// The side detail window follows the summary's frame through layout
    /// notifications. A summary drop animation would make it chase and jitter,
    /// so that mode uses one shared fade for both windows instead.
    static func resolvedRevealStyle(
        _ requested: AnchoredStatusPanel.RevealStyle,
        sideDetailsEnabled: Bool,
        animation: PanelOpenAnimation = .fade
    ) -> AnchoredStatusPanel.RevealStyle {
        switch animation {
        case .none:
            return .none
        case .drop:
            return requested == .hoverDrop || requested == .hoverFade ? .hoverDrop : .drop
        case .slide:
            return .slide
        case .quick:
            return .quick
        case .fade:
            break
        }
        guard requested == .hoverDrop, sideDetailsEnabled else { return requested }
        return .hoverFade
    }

    private let statusItem: NSStatusItem
    /// Defaults domain that owns the main status item's position. Injected so
    /// tests do not write the user's real menu-bar preferences.
    private let statusItemDefaults: UserDefaults
    private let popover = AnchoredStatusPanel()
    /// The attached detail window shown when "show details alongside" is on.
    private let detailPanel = AnchoredStatusPanel()
    /// The height each detail route last kept while attached. A detail page
    /// fills part of its content asynchronously, so its first measurement on a
    /// reopen is short; starting from this height keeps the side window from
    /// growing beside a summary that has already settled.
    private var detailHeightMemory = StatusPanelDetailHeightMemory()
    /// The route whose content the attached detail window currently shows.
    /// A route change reaches the window before its new content has been
    /// measured, so the frame at that instant still belongs to the previous
    /// route and must not be recorded as the new route's height.
    private var detailPresentedRoute: StatusPanelRoute?
    private var detailCoordinator = StatusPanelDetailCoordinator()
    private var detailCancellables = Set<AnyCancellable>()
    private var isDetailPanelClosing = false
    /// The current presentation's origin. The Dock route bounds the attached
    /// detail to the summary's height; the menu bar route lets it grow past it.
    private var isDockPresented = false
    private let store: SystemStatusStore
    private let settings: SettingsStore
    private let panelActions: StatusPanelActions
    /// Retained so the right-click quick action can reuse the same
    /// charge-to-full start/cancel path the panel button uses.
    private let chargeToFullNow: ChargeToFullNowController?
    private let legacyChargeLimit: LegacyChargeLimitController?
    private let panelViewModel: StatusPanelViewModel
    private let iconPresentation: IconPresentationViewModel
    private let localization: Localization
    private let renderMenuBarBase: MenuBarBaseRenderer
    private let renderMenuBarOverlay: MenuBarOverlayRenderer
    private let accessibilityValueDidChange: @MainActor (String) -> Void
    private let popoverContentReleaseSleeper: @Sendable (Duration) async throws -> Void
    private let activatesApplicationForPopover: @MainActor () -> Void
    /// Whether the app currently runs as a regular app (Dock icon, its own
    /// windows on a desktop Space). See `presentPopover` for why a forced
    /// activation is withheld in that state.
    private let isApplicationRegular: @MainActor () -> Bool
    private let backgroundUITesting: BackgroundUITestingConfiguration
    let chargingEffectClock: ChargingEffectClock
    private var iconPresentationCancellable: AnyCancellable?
    private var accessibilityCancellable: AnyCancellable?
    /// The single accessibility update waiting on the main actor, so a burst of
    /// emissions cannot queue one stale update per value.
    private var accessibilityUpdateTask: Task<Void, Never>?
    private var chargingEffectCancellable: AnyCancellable?
    private var chargingEffectPreferenceCancellable: AnyCancellable?
    private var currentChargingEffectPhase: ChargingEffectPhase?
    private var isMenuBarChargingEffectEnabled: Bool
    private var screenParametersCancellable: AnyCancellable?
    private var refreshIntervalCancellable: AnyCancellable?
    private var powerDemandCancellable: AnyCancellable?
    private var panelBackgroundCancellable: AnyCancellable?
    private var panelLiquidGlassCancellable: AnyCancellable?
    private var systemColorsCancellable: AnyCancellable?
    private var reduceTransparencyCancellable: AnyCancellable?
    /// Issue #406: forces the user's appearance on the two panel windows only.
    private var appAppearance: AppWindowAppearance?
    private var lidPolicyCancellables: Set<AnyCancellable> = []
    private var hoverPreferenceCancellable: AnyCancellable?
    /// Issue #355: whether hover-to-show is active. Off unless the user opts in.
    private var isHoverPresentationEnabled = false
    private var hoverIntent = PopoverHoverIntent()
    private var hoverTask: Task<Void, Never>?
    /// True only while the panel was opened by hovering and is still in its
    /// auto-hide form. Clicking the status item pins it into the normal,
    /// click-opened state instead of closing it.
    private var popoverPresentedByHover = false
    /// The custom menu-bar instance whose click currently owns the visible
    /// panel; nil for the main status-item click. A click on the same owner
    /// toggles the panel closed instead of re-presenting it.
    private(set) var presentedInstanceID: UUID?
    /// The last instance that owned a presentation, retained across the
    /// mouse-down close so the matching mouse-up can be recognised as a toggle.
    private(set) var lastPresentedInstanceID: UUID?
    /// Whether the current instance panel came from hover and a click should pin
    /// it before the next click closes it.
    var isInstancePanelPresentedByHover: Bool { popoverPresentedByHover }
    /// Frames and routes of the custom menu-bar instances that hover may open,
    /// resolved live by the instance runtime. Hover for both the classic item and
    /// instances runs through one global mouse-moved monitor; `NSTrackingArea`
    /// never fires on status-bar buttons.
    var menuBarInstanceHoverProvider: (() -> [MenuBarInstanceHoverTarget])?
    /// The reveal animation the current presentation actually uses, so the
    /// attached detail can fade for exactly as long as the summary.
    private var statusItemHoverTracking: PopoverHoverTracking?
    private var panelHoverTrackings: [PopoverHoverTracking] = []
    /// Event-driven hover detection across mirrored menu-bar items. The real
    /// status item only tracks the display that owns it; the global monitor
    /// covers the system-drawn clones on the other displays. Both are removed
    /// when the setting turns off.
    private var hoverMouseLocalMonitor: Any?
    private var hoverMouseGlobalMonitor: Any?
    /// Debounces enter/exit so duplicate tracking/monitor signals do not restart
    /// the dwell timer on every mouse move. The kind identifies which target
    /// (classic item or one instance) the pointer currently hovers.
    private var pointerHoverTargetKind: MenuBarHoverTargetKind?
    /// Boundary tracking for the whole hover group (icon, panels and bridge).
    private var hoverGroupTracker = PopoverHoverGroupTracker()
    private let openSettings: () -> Void
    /// Opens Status Trio's own Settings window on the Battery tab.
    private let openAppBatterySettings: () -> Void
    private let quitAction: () -> Void
    private var appearanceObservations: [NSKeyValueObservation] = []
    private var renderCache = StatusBarRenderCache()
    private let chargingFrameCache = StatusBarChargingFrameCache()
    private let animationLayerPresenter = StatusBarAnimationLayerPresenter()
    private let templateImagePresenter = StatusBarTemplateImagePresenter()
    #if DEBUG
    private let alignmentDiagnostics = StatusBarAlignmentDiagnostics()
    #endif
    private let renderCoalescer = IconRenderCoalescer()
    /// User interactions (settings changes, input-source switches) repaint
    /// immediately; this 20-fps coalescer keeps those frames smooth without
    /// making the data cadence floor delay them.
    private let preferenceRenderCoalescer = IconRenderCoalescer()
    private var iconImmediateCancellable: AnyCancellable?
    private var uiRefreshIntervalCancellable: AnyCancellable?
    /// The template base and button footprint, kept so a custom-raster fallback
    /// can restore the independent template presentation.
    private var staticBase: NSImage?
    private var staticButtonImage: NSImage?
    /// The key of a raster drawn while the button had no window yet, so
    /// a guessed backing scale is rasterized once instead of on every call.
    private var provisionalStaticKey: StatusBarRenderKey?
    /// The resting chromatic overlay for the current static key, rendered on
    /// demand instead of on every clock tick.
    private var staticOverlay: CGImage?
    private var staticOverlayIsPending = false
    private var baseIsCustomRaster = false
    /// Grouped main-icon ink. While the default group hosts the status item,
    /// the group runtime asks for this on every data and phase frame; caching
    /// the phase-free base and overlay (plus the pre-rendered steady frames)
    /// keeps that path on the same frame budget as the standalone icon.
    private var groupInkStaticKey: StatusBarRenderKey?
    private var groupInkBase: CGImage?
    private var groupInkStaticOverlay: CGImage?
    private var groupInkStaticOverlayIsPending = false
    private(set) var groupInkBaseRasterCount = 0
    private(set) var groupInkOverlayRasterCount = 0
    private(set) var renderCounters = RenderCounters()
    var cachedChargingFrameCount: Int { chargingFrameCache.frameCount }
    var hasLayerBackedAnimation: Bool { animationLayerPresenter.isInstalled }
    var presentedImageForTesting: NSImage? { statusItem.button?.image }
    var isDefaultGroupHostedForTesting: Bool { isDefaultGroupHosted }
    var defaultGroupStatusItemForTesting: NSStatusItem { statusItem }
    var animationLayerContentsUpdateCount: Int { animationLayerPresenter.contentsUpdateCount }
    var animationLayerGeometryUpdateCount: Int { animationLayerPresenter.geometryUpdateCount }
    var sublayerCountForTesting: Int { statusItem.button?.layer?.sublayers?.count ?? 0 }
    var cachedChargingFrameRebuildCount: Int { chargingFrameCache.rebuildCount }
    var rasterizedChargingFrameCount: Int { chargingFrameCache.rasterizedFrameCount }
    var popoverForTesting: AnchoredStatusPanel { popover }
    var popoverAnchorWindowForTesting: NSWindow? { popoverAnchorWindow }
    var panelForTesting: StatusPanelViewModel { panelViewModel }
    /// Invokes once when the controller clears a present
    /// `contentViewController`. This marks the end of popover content ownership;
    /// it does not mean the old hosting object has deallocated. Task 4 must
    /// treat it as a candidate boundary and still inspect visible owners.
    var onPopoverContentReleased: (@MainActor () -> Void)?
    var popoverContentReleaseTaskForTesting: Task<Void, Never>? {
        popoverContentReleaseTask
    }
    var didPresentStaticContent: (@MainActor () -> Void)?

    /// What the menu-bar path did, so a test can show that a steady 20-Hz tick
    /// neither re-rasterizes the static content nor reassigns
    /// `NSStatusBarButton.image`.
    struct RenderCounters: Equatable {
        /// Times the static base and its resting overlay were rebuilt.
        var staticPresentations = 0
        /// Times the template base renderer ran.
        var templateBaseRasters = 0
        /// Chromatic rasters the static and burst paths requested. The steady
        /// frames are counted by `StatusBarChargingFrameCache`.
        var overlayRasters = 0
        /// Frame or overlay images handed to the animation layer.
        var framesPresented = 0
        /// Assignments to `NSStatusBarButton.image`, including fallbacks.
        var buttonImageAssignments = 0
        /// Times the non-template fallback raster replaced the template base.
        var fallbackRasters = 0
    }
    private var isMainIconRequestedVisible: Bool
    private var isStatusItemVisible: Bool
    /// The main icon no longer owns a separate menu-bar item. While this flag
    /// is set, the controller's original `statusItem` is the default group's
    /// surface and `MenuBarInstancesRuntime` owns its visibility and image.
    private var isDefaultGroupHosted = false
    private var desiredDefaultGroupVisibility: Bool?
    private lazy var defaultGroupItemHandle = SystemStatusItemHandle(statusItem: statusItem)
    var defaultGroupItemForRuntime: MenuBarStatusItemHandle { defaultGroupItemHandle }
    var defaultGroupMainIconDidChange: (@MainActor () -> Void)?
    var mainIconVisibilityDidChange: (@MainActor () -> Void)?
    var defaultGroupMainIconNeedsPhase: Bool {
        isDefaultGroupHosted && isMainIconRequestedVisible && isMenuBarChargingEffectEnabled
            && (latestIconOutput.menuBarTestScene ?? latestIconOutput.scene).outerRing?.effect != nil
    }
    /// The status item is the charging animation's surface; whoever owns the
    /// placement decision is told when it changes so the clock can stop.
    var visibilityDidChange: (@MainActor () -> Void)?
    var isMenuBarVisible: Bool { isMainIconRequestedVisible }
    private var accessibilityKey: StatusBarAccessibilityKey?
    private var latestIconOutput: IconPresentationOutput
    /// While every display is asleep the status item is not visible; AppKit
    /// snapshots and icon rasterization would be pure idle work. Wake
    /// re-renders immediately, and a settings change during display sleep is
    /// picked up by that same wake render.
    private var isDisplayAsleep = false
    /// Whether the last display-sleep sample was actually asleep. The initial
    /// `false` from the store must not trigger a wake repair before AppKit has
    /// installed the status item.
    private var didObserveDisplaySleep = false
    /// Bounds how long a missed display-wake notification can freeze the icon:
    /// while asleep, at most one render per minute still runs.
    private var lastAsleepRenderAt: Date?
    private static let asleepRenderInterval: TimeInterval = 60
    private var displayAsleepCancellable: AnyCancellable?
    private var systemWakeCancellable: AnyCancellable?
    private var displayWakeCancellable: AnyCancellable?
    private lazy var wakeRepairScheduler = StatusItemWakeRepairScheduler(
        shouldRepair: { [weak self] in
            guard let self else { return false }
            return !self.isDisplayAsleep
        },
        repair: { [weak self] in
            guard let self else { return }
            self.repairStatusItemAfterWake()
            self.renderCoalescer.cancel()
            self.renderLatestScene()
        }
    )
    private var popoverDismissMonitor: Any?
    private var volumeScrollMonitor: Any?
    private var sliderSelectionDismissMonitor: Any?
    private var volumeScrollAdjustment = PopupVolumeScrollAdjustment()
    private var volumeScrollSession = PopupVolumeScrollSession()
    private var brightnessScrollSession = PopupLevelScrollSession()
    private var audioInputScrollSession = PopupLevelScrollSession()
    private let popoverScrollTargets = PopoverScrollTargets()
    private var popoverAnchorWindow: NSWindow?
    private var popoverToggleGate = PopoverToggleGate(
        lockout: StatusBarController.popoverToggleLockoutInterval
    )
    private var reopenSuppression = PopoverReopenSuppression(
        window: StatusBarController.popoverReopenSuppressionInterval
    )
    private var popoverContentReleaseTask: Task<Void, Never>?
    private var popoverContentGeneration: UInt64 = 0
    private var isPopoverClosing = false
    /// One-shot first-open warm-up. The panel's first SwiftUI layout costs
    /// about 80 ms in a release build; building it while the app is idle moves
    /// that work before the user's first click. The graph is released after the
    /// first presentation or after the retention window, so this is not a
    /// permanent hidden view hierarchy.
    static let coldOpenPrewarmDelay: Duration = .seconds(8)
    static let coldOpenPrewarmRetention: Duration = .seconds(15 * 60)
    private var didPrewarmFirstOpenContent = false
    private var hasPresentedPopover = false
    private var coldOpenPrewarmTask: Task<Void, Never>?
    private var coldOpenPrewarmExpiryTask: Task<Void, Never>?
    private var popoverWindowFocusCancellables: Set<AnyCancellable> = []
    private var applicationFocusCancellables: Set<AnyCancellable> = []
    /// Observes other app windows coming to the front so the panel closes when
    /// the user clicks a real window such as Settings (issue #267).
    private var appWindowFrontmostCancellables: Set<AnyCancellable> = []
    private let inputSourceController: InputSourceController
    /// How a presentation resolves the appearance it rasterizes in.
    ///
    /// Production reads the button's effective appearance. A test pins it: the
    /// status item's effective appearance only settles once AppKit installs the
    /// item into the menu bar, so a fixture that counts rasters would otherwise
    /// see an unrelated second presentation each time that install lands (#133).
    private let appearanceProvider: (@MainActor () -> NSAppearance)?

    init(
        store: SystemStatusStore,
        settings: SettingsStore,
        iconPresentation: IconPresentationViewModel,
        localization: Localization,
        isVisible: Bool = true,
        statusItemDefaults: UserDefaults = .standard,
        openSettings: @escaping () -> Void,
        openAppBatterySettings: @escaping () -> Void = {},
        quitAction: @escaping () -> Void,
        chargingEffectClock: ChargingEffectClock = ChargingEffectClock(),
        accessibilityValueDidChange: @escaping @MainActor (String) -> Void = { _ in },
        panelUpdateScheduler: (any PanelPresentationUpdateScheduling)? = nil,
        popoverContentReleaseSleeper: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        activatesApplicationForPopover: @escaping @MainActor () -> Void = {
            NSApp.activate(ignoringOtherApps: true)
        },
        isApplicationRegular: @escaping @MainActor () -> Bool = {
            NSApplication.shared.activationPolicy() == .regular
        },
        backgroundUITesting: BackgroundUITestingConfiguration = .disabled,
        renderMenuBarBase: @escaping MenuBarBaseRenderer = { scene, size, scale, appearance in
            StatusIconRenderer.menuBarTemplateBase(
                scene: scene,
                size: CGFloat(size),
                scale: scale,
                appearance: appearance,
                menuBarHeight: StatusIconRenderer.currentMenuBarHeight()
            )
        },
        renderMenuBarOverlay: @escaping MenuBarOverlayRenderer = { scene, size, scale, appearance, phase in
            StatusIconRenderer.menuBarChromaticImage(
                scene: scene,
                size: CGFloat(size),
                scale: scale,
                appearance: appearance,
                phase: phase,
                menuBarHeight: StatusIconRenderer.currentMenuBarHeight()
            )
        },
        inputSourceController: InputSourceController? = nil,
        chargeToFullNow: ChargeToFullNowController? = nil,
        legacyChargeLimit: LegacyChargeLimitController? = nil,
        appearanceProvider: (@MainActor () -> NSAppearance)? = nil,
        statusItemFactory: @escaping @MainActor () -> NSStatusItem = {
            NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        }
    ) {
        self.appearanceProvider = appearanceProvider
        self.store = store
        self.settings = settings
        self.chargeToFullNow = chargeToFullNow
        self.legacyChargeLimit = legacyChargeLimit
        let resolvedInputSourceController = inputSourceController ?? InputSourceController()
        self.inputSourceController = resolvedInputSourceController
        let panelActions = StatusPanelActions(
            store: store,
            settings: settings,
            inputSourceController: resolvedInputSourceController,
            chargeToFullNow: chargeToFullNow
        )
        self.panelActions = panelActions
        let resolvedPanelUpdateScheduler: any PanelPresentationUpdateScheduling
        if let panelUpdateScheduler {
            resolvedPanelUpdateScheduler = panelUpdateScheduler
        } else {
            resolvedPanelUpdateScheduler = StatusBarPanelUpdateScheduler()
        }
        self.panelViewModel = StatusPanelViewModel(
            store: store,
            settings: settings,
            localization: localization,
            actions: panelActions,
            updateScheduler: resolvedPanelUpdateScheduler,
            inputSourceController: resolvedInputSourceController,
            chargeToFullNow: chargeToFullNow
        )
        self.iconPresentation = iconPresentation
        self.localization = localization
        self.renderMenuBarBase = renderMenuBarBase
        self.renderMenuBarOverlay = renderMenuBarOverlay
        self.accessibilityValueDidChange = accessibilityValueDidChange
        self.popoverContentReleaseSleeper = popoverContentReleaseSleeper
        self.activatesApplicationForPopover = activatesApplicationForPopover
        self.isApplicationRegular = isApplicationRegular
        self.backgroundUITesting = backgroundUITesting
        self.chargingEffectClock = chargingEffectClock
        self.openSettings = openSettings
        self.openAppBatterySettings = openAppBatterySettings
        self.quitAction = quitAction
        self.isMainIconRequestedVisible = isVisible
        self.isStatusItemVisible = isVisible
        self.isMenuBarChargingEffectEnabled = settings.showsMenuBarChargingEffect
        self.latestIconOutput = iconPresentation.output
        self.statusItemDefaults = statusItemDefaults
        let mainStatusItemAutosaveName = StatusItemPlacement.prepareMainStatusItem(
            defaults: statusItemDefaults,
            maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
        )
        self.statusItem = statusItemFactory()
        super.init()

        if !isVisible {
            StatusItemPlacement.rememberCurrentPosition(
                defaults: statusItemDefaults,
                maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
            )
        }
        statusItem.isVisible = isVisible
        // macOS 26 has a known AppKit issue where setting autosaveName in the
        // same turn as creating the item can keep it from loading after login.
        // Defer the name by one main-queue turn; AppKit still applies the
        // preferred-position key written before creation.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.statusItem.autosaveName = mainStatusItemAutosaveName
            // Assigning the autosave name can restore AppKit's saved visibility
            // after the default group already hid the item. Re-apply whichever
            // owner currently controls this single status item.
            self.reconcileVisibilityAfterAutosave()
        }
        configureButton()
        #if DEBUG
        alignmentDiagnostics?.didChange = { [weak self] in
            self?.renderLatestScene()
        }
        #endif
        configurePopover()
        configureHoverPresentation()
        observeApplicationFocusChanges()
        observeAppWindowFrontmostChanges()
        observeAppearanceChanges()
        displayAsleepCancellable = store.$isDisplayAsleep
            .removeDuplicates()
            .sink { [weak self] isAsleep in
                guard let self else { return }
                self.isDisplayAsleep = isAsleep
                if isAsleep {
                    self.didObserveDisplaySleep = true
                    self.prepareForSystemSleep()
                } else if self.didObserveDisplaySleep {
                    self.didObserveDisplaySleep = false
                    renderCoalescer.cancel()
                    self.scheduleStatusItemRepairAfterWake()
                }
            }
        systemWakeCancellable = store.$systemWakeGeneration
            .dropFirst()
            .sink { [weak self] _ in
                self?.scheduleStatusItemRepairAfterWake()
            }
        // The system wake can clear `isDisplayAsleep` while an external display
        // is still dark, so the display flag may not change again when that
        // screen finally wakes. The generation does, and re-arms the final
        // repair check instead of leaving the only check at a moment when the
        // screen topology was not ready yet.
        displayWakeCancellable = store.$displayWakeGeneration
            .dropFirst()
            .sink { [weak self] _ in
                self?.scheduleStatusItemRepairAfterWake()
            }
        scheduleInitialRender()

        iconPresentationCancellable = iconPresentation.$output
            .removeDuplicates()
            .sink { [weak self] output in
                guard let self else { return }
                latestIconOutput = output
                renderCoalescer.submit { [weak self] in
                    self?.renderLatestScene()
                }
            }

        chargingEffectCancellable = chargingEffectClock.$phase
            .removeDuplicates()
            .sink { [weak self] phase in
                self?.renderAnimationPhase(phase)
            }

        chargingEffectPreferenceCancellable = settings.$showsMenuBarChargingEffect
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                guard let self else { return }
                isMenuBarChargingEffectEnabled = isEnabled
                applyIconRenderCadence()
                renderLatestScene()
            }

        uiRefreshIntervalCancellable = settings.$hardwareUIRefreshIntervalSeconds
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.applyIconRenderCadence()
            }

        iconImmediateCancellable = iconPresentation.immediateUpdates
            .sink { [weak self] in
                guard let self else { return }
                preferenceRenderCoalescer.submit { [weak self] in
                    guard let self else { return }
                    renderCoalescer.recordExternalRender()
                    renderLatestScene()
                }
            }
        applyIconRenderCadence()

        accessibilityCancellable = Publishers.CombineLatest(
            store.$snapshot,
            localization.$resolvedLanguage
        )
        .sink { [weak self] _, _ in
            self?.scheduleAccessibilityUpdate()
        }

        // #255: the effective cadence depends on the two per-power-source
        // settings and the deduplicated power source. Mapping the snapshot to a
        // single Bool first means an unrelated snapshot update (battery percent,
        // Wi-Fi, volume) never rebuilds the wait.
        refreshIntervalCancellable = Publishers.CombineLatest3(
            settings.$refreshIntervalOnBatterySeconds,
            settings.$refreshIntervalOnPowerSeconds,
            store.$snapshot
                .map { Self.effectivePluggedIn(battery: $0.battery) }
                .removeDuplicates()
        )
        .map { batterySeconds, powerSeconds, pluggedIn in
            pluggedIn
                ? Duration.seconds(Int(powerSeconds.rounded()))
                : Duration.seconds(Int(batterySeconds.rounded()))
        }
        .removeDuplicates()
        .sink { [weak self] interval in
            self?.store.setRefreshInterval(interval)
        }

        // The icon is the surface that keeps wanting watts while the panel is
        // closed. Its demand keeps the shared sampler at the idle cadence; the
        // panel and details page add their own faster demands.
        powerDemandCancellable = settings.$connectionCenterSource
            .removeDuplicates()
            .sink { [weak self] source in
                guard let self else { return }
                if source.needsPowerSampling {
                    self.store.powerSampling.begin(.icon)
                } else {
                    self.store.powerSampling.end(.icon)
                }
            }

        // The panel may already be open when the user changes the background
        // style; swap it in place rather than waiting for the next reopen.
        panelBackgroundCancellable = settings.$panelBackgroundStyle
            .removeDuplicates()
            .sink { [weak self] style in
                self?.popover.applyBackgroundStyle(style)
                self?.detailPanel.applyBackgroundStyle(style)
            }

        panelLiquidGlassCancellable = Publishers.CombineLatest3(
            settings.$panelLiquidGlassTranslucency,
            settings.$panelLiquidGlassUsesAccentTint,
            settings.$panelLiquidGlassLayout
        )
            .map { LiquidGlassAppearance(translucency: $0, usesAccentTint: $1, layout: $2) }
            .removeDuplicates()
            .sink { [weak self] appearance in
                self?.popover.applyLiquidGlassAppearance(appearance)
                self?.detailPanel.applyLiquidGlassAppearance(appearance)
            }

        systemColorsCancellable = NotificationCenter.default
            .publisher(for: NSColor.systemColorsDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.popover.refreshLiquidGlassAppearanceForSystemColors()
                self?.detailPanel.refreshLiquidGlassAppearanceForSystemColors()
            }

        // Issue #406: the status panel and its attached detail panel follow the
        // user's app appearance. Only `window.appearance` changes, so the status
        // item image keeps rendering from the real system appearance.
        appAppearance = AppWindowAppearance(settings: settings) { [weak self] in
            guard let self else { return [] }
            return [self.popover, self.detailPanel]
        }

        // Reduce Transparency changes neither the persisted style nor the panel's
        // own observers, so replay the background through the same effective-style
        // calculation the SwiftUI cards use. One event updates the window and the
        // content; no reopen required.
        reduceTransparencyCancellable = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.popover.refreshBackgroundForAccessibilityChange()
                self?.detailPanel.refreshBackgroundForAccessibilityChange()
            }

        // Drive the lid-sleep battery policy from Settings.
        store.sleepControl.allowsLidSleepOnBattery = settings.allowLidSleepOnBattery
        store.sleepControl.autoDisablesLidSleepOnLowBattery = settings.autoDisableLidSleepOnLowBattery
        store.sleepControl.turnsOffBuiltinDisplayOnLidClose =
            settings.turnsOffBuiltinDisplayOnLidClose
        settings.$allowLidSleepOnBattery
            .sink { [weak self] value in
                guard let self else { return }
                self.store.sleepControl.allowsLidSleepOnBattery = value
                self.store.sleepControl.applyLidPowerPolicy()
            }
            .store(in: &lidPolicyCancellables)
        settings.$autoDisableLidSleepOnLowBattery
            .sink { [weak self] value in
                guard let self else { return }
                self.store.sleepControl.autoDisablesLidSleepOnLowBattery = value
                self.store.sleepControl.applyLidPowerPolicy()
            }
            .store(in: &lidPolicyCancellables)
        settings.$turnsOffBuiltinDisplayOnLidClose
            .sink { [weak self] value in
                self?.store.sleepControl.turnsOffBuiltinDisplayOnLidClose = value
            }
            .store(in: &lidPolicyCancellables)

        screenParametersCancellable = NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.renderLatestScene()
        }
    }

    /// Whether the effective refresh cadence should use the wall-power value.
    ///
    /// #255: a Mac with no battery has no battery mode, so it is treated as
    /// plugged in. Charging state is deliberately ignored — an unplugged Mac
    /// that happens to report charging must still use the battery cadence.
    static func effectivePluggedIn(battery: BatteryStatus) -> Bool {
        !battery.isPresent || battery.isConnectedToPower
    }

    static func clickKind(eventType: NSEvent.EventType, modifiers: NSEvent.ModifierFlags) -> ClickKind? {
        if eventType == .rightMouseUp || modifiers.contains(.control) {
            return .right
        }
        if eventType == .leftMouseUp {
            return .left
        }
        return nil
    }

    /// Resolve the click for the event AppKit is currently dispatching.
    ///
    /// Accessibility activation (VoiceOver, `AXPress` from automation) calls the
    /// button action without an `NSApp.currentEvent`, and keyboard/programmatic
    /// activation can be event-less too. Both mean "open the panel", so an
    /// absent or unrecognized event falls back to a left click instead of
    /// silently doing nothing.
    static func resolvedClickKind(event: NSEvent?) -> ClickKind {
        guard let event else { return .left }
        return clickKind(eventType: event.type, modifiers: event.modifierFlags) ?? .left
    }

    func setVisible(_ isVisible: Bool) {
        guard isMainIconRequestedVisible != isVisible else { return }
        isMainIconRequestedVisible = isVisible
        if isDefaultGroupHosted {
            visibilityDidChange?()
            mainIconVisibilityDidChange?()
            defaultGroupMainIconDidChange?()
            return
        }
        applyStandaloneVisibility()
    }

    /// Hands the original main-icon status item to the default group. From
    /// this point the group runtime owns its image, width and visibility while
    /// this controller keeps using the same physical item for the panel,
    /// hover, menus and accessibility.
    func beginDefaultGroupHosting() {
        guard !isDefaultGroupHosted else { return }
        isDefaultGroupHosted = true
        desiredDefaultGroupVisibility = isStatusItemVisible
        resetStaticPresentation()
        clearAnimationPresentation()
        resetGroupInkCache()
    }

    func endDefaultGroupHosting() {
        guard isDefaultGroupHosted else { return }
        isDefaultGroupHosted = false
        desiredDefaultGroupVisibility = nil
        resetGroupInkCache()
        configureButton()
        applyStandaloneVisibility(force: true)
    }

    /// Runtime visibility follows the default group's composed content. The
    /// controller performs the AppKit write so hiding and showing this one item
    /// also preserves the original main-icon preferred position.
    func setDefaultGroupVisible(_ visible: Bool) {
        guard isDefaultGroupHosted else { return }
        desiredDefaultGroupVisibility = visible
        applyDefaultGroupVisibility(visible, force: false)
    }

    private func reconcileVisibilityAfterAutosave() {
        if isDefaultGroupHosted {
            let desired = desiredDefaultGroupVisibility ?? isStatusItemVisible
            applyDefaultGroupVisibility(desired, force: true)
        } else {
            applyStandaloneVisibility(force: true)
        }
    }

    private func applyDefaultGroupVisibility(_ visible: Bool, force: Bool) {
        guard isDefaultGroupHosted else { return }
        guard force || isStatusItemVisible != visible || statusItem.isVisible != visible else {
            return
        }
        if visible {
            StatusItemPlacement.restoreCachedPosition(
                defaults: statusItemDefaults,
                maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
            )
            StatusItemPlacement.prepareMainStatusItem(
                defaults: statusItemDefaults,
                maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
            )
            isStatusItemVisible = true
            statusItem.isVisible = true
            installStatusItemHoverTracking()
            if isHoverPresentationEnabled { installHoverMouseMonitors() }
        } else {
            StatusItemPlacement.rememberCurrentPosition(
                defaults: statusItemDefaults,
                maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
            )
            isStatusItemVisible = false
            statusItem.isVisible = false
            popover.performClose(nil)
            store.setPopoverVisible(false)
            panelViewModel.stop()
            if !popover.isShown {
                releasePopoverContentIfPresent()
            }
            removeStatusItemHoverTracking()
            cancelHoverTransition()
            removePanelHoverTracking()
            removeHoverMouseMonitors()
            hoverGroupTracker.reset()
        }
        visibilityDidChange?()
    }

    private func applyStandaloneVisibility(force: Bool = false) {
        let isVisible = isMainIconRequestedVisible
        guard force || isStatusItemVisible != isVisible else { return }
        isStatusItemVisible = isVisible

        if isVisible {
            // AppKit deletes the preferred-position key when the item is
            // hidden, so restore it before making the item visible again.
            StatusItemPlacement.restoreCachedPosition(
                defaults: statusItemDefaults,
                maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
            )
            StatusItemPlacement.prepareMainStatusItem(
                defaults: statusItemDefaults,
                maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
            )
            statusItem.isVisible = true
            resetStaticPresentation()
            renderLatestScene()
            installStatusItemHoverTracking()
            if isHoverPresentationEnabled { installHoverMouseMonitors() }
        } else {
            StatusItemPlacement.rememberCurrentPosition(
                defaults: statusItemDefaults,
                maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
            )
            clearAnimationPresentation()
            // The colored presentation's non-template footprint is transparent.
            // Keep a readable template behind it while hidden so a failed first
            // raster after re-showing cannot leave an invisible status item.
            if let staticBase,
               let button = statusItem.button,
               button.image === staticButtonImage,
               button.image !== staticBase {
                button.image = staticBase
                renderCounters.buttonImageAssignments += 1
            }
            templateImagePresenter.clear()
            popover.performClose(nil)
            store.setPopoverVisible(false)
            panelViewModel.stop()
            if !popover.isShown {
                releasePopoverContentIfPresent()
            }
            statusItem.isVisible = false
            removeStatusItemHoverTracking()
            cancelHoverTransition()
            removePanelHoverTracking()
            // A hidden icon has no hover to track; stop the global monitor too.
            removeHoverMouseMonitors()
            hoverGroupTracker.reset()
        }
        visibilityDidChange?()
    }

    func refreshCurrentPresentation() {
        renderLatestScene()
    }

    /// The main icon's current ink, split exactly like `presentMenuBar` splits
    /// it (template base + chromatic overlay), for a merged menu-bar group.
    ///
    /// A grouped main icon has no visible status item of its own, so the group
    /// composes it from the latest resolved scene. The default group reuses
    /// this item as its system surface, so the button reference also supplies
    /// the menu bar's live scale and appearance. Returns nil until the first
    /// scene exists; the group then simply leaves the slot out of that frame.
    private struct MenuBarGroupPresentation {
        var scene: IconSceneState
        var iconSize: CGFloat
        var scale: CGFloat
        var appearance: NSAppearance?
        var menuBarHeight: CGFloat
        var size: NSSize
        var staticKey: StatusBarRenderKey
    }

    private func menuBarGroupPresentation() -> MenuBarGroupPresentation? {
        let scene = (latestIconOutput.menuBarTestScene ?? latestIconOutput.scene)
            .withChargingEffectEnabled(isMenuBarChargingEffectEnabled)
        let iconSize = latestIconOutput.menuBarSize
        guard iconSize.isFinite, iconSize > 0 else { return nil }
        let scale = statusItem.button?.window?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor
            ?? 2
        let appearance = appearanceProvider?() ?? statusItem.button?.effectiveAppearance
        let menuBarHeight = StatusIconRenderer.currentMenuBarHeight()
        let size = StatusIconRenderer.menuBarPresentationSize(
            for: iconSize,
            menuBarHeight: menuBarHeight
        )
        let staticKey = StatusBarRenderKey(
            scene: scene,
            iconSize: iconSize,
            backingScale: scale,
            appearanceName: appearance?.name.rawValue ?? "",
            phase: nil
        )
        return MenuBarGroupPresentation(
            scene: scene,
            iconSize: iconSize,
            scale: scale,
            appearance: appearance,
            menuBarHeight: menuBarHeight,
            size: size,
            staticKey: staticKey
        )
    }

    func menuBarInkForGroup(
        phase: ChargingEffectPhase? = nil
    ) -> (system: CGImage?, custom: CGImage?, size: NSSize)? {
        guard let presentation = menuBarGroupPresentation() else { return nil }
        let scene = presentation.scene
        let iconSize = presentation.iconSize
        let scale = presentation.scale
        let appearance = presentation.appearance
        let menuBarHeight = presentation.menuBarHeight
        let size = presentation.size
        let staticKey = presentation.staticKey
        if groupInkStaticKey != staticKey {
            groupInkStaticKey = staticKey
            groupInkBase = nil
            groupInkStaticOverlay = nil
            groupInkStaticOverlayIsPending = true
            chargingFrameCache.reset()
        }

        if groupInkBase == nil {
            let base = StatusIconRenderer.menuBarTemplateBase(
                scene: scene,
                size: iconSize,
                scale: scale,
                appearance: appearance,
                menuBarHeight: menuBarHeight
            ) ?? (scene.chromaticRegions.isEmpty
                ? nil
                : StatusIconRenderer.transparentMenuBarImage(
                    size: iconSize,
                    scale: scale,
                    menuBarHeight: menuBarHeight
                ))
            guard let base,
                  let baseImage = base.cgImage(
                      forProposedRect: nil,
                      context: nil,
                      hints: nil
                  ) else { return nil }
            groupInkBase = baseImage
            groupInkBaseRasterCount += 1
        }

        let effectivePhase = isMenuBarChargingEffectEnabled && scene.outerRing?.effect != nil
            ? phase
            : nil
        if let effectivePhase, !scene.chromaticRegions.isEmpty {
            let animated: CGImage?
            switch effectivePhase.kind {
            case .steady:
                animated = chargingFrameCache.image(
                    for: effectivePhase,
                    key: staticKey,
                    backingScale: scale,
                    renderFrame: { framePhase in
                        StatusIconRenderer.menuBarChromaticImage(
                            scene: scene,
                            size: iconSize,
                            scale: scale,
                            appearance: appearance,
                            phase: framePhase,
                            menuBarHeight: menuBarHeight
                        )
                    }
                )
            case .burst:
                groupInkOverlayRasterCount += 1
                animated = StatusIconRenderer.menuBarChromaticImage(
                    scene: scene,
                    size: iconSize,
                    scale: scale,
                    appearance: appearance,
                    phase: effectivePhase,
                    menuBarHeight: menuBarHeight
                )
            }
            if animated != nil {
                return (groupInkBase, animated, size)
            }
        }

        guard !scene.chromaticRegions.isEmpty else {
            groupInkStaticOverlay = nil
            groupInkStaticOverlayIsPending = false
            return (groupInkBase, nil, size)
        }
        if groupInkStaticOverlayIsPending {
            groupInkOverlayRasterCount += 1
            groupInkStaticOverlay = StatusIconRenderer.menuBarChromaticImage(
                scene: scene,
                size: iconSize,
                scale: scale,
                appearance: appearance,
                phase: nil,
                menuBarHeight: menuBarHeight
            )
            groupInkStaticOverlayIsPending = groupInkStaticOverlay == nil
        }
        return (groupInkBase, groupInkStaticOverlay, size)
    }

    private func resetGroupInkCache() {
        groupInkStaticKey = nil
        groupInkBase = nil
        groupInkStaticOverlay = nil
        groupInkStaticOverlayIsPending = false
    }

    func flushPendingPresentationForTesting() {
        renderCoalescer.flushPending()
    }

    func resetPopoverToggleGateForTesting() {
        popoverToggleGate = PopoverToggleGate(
            lockout: Self.popoverToggleLockoutInterval
        )
    }

    /// A panel left visible while the display sleeps can return as an
    /// invisible window that swallows the first clicks. Close it before the
    /// display goes away, and reset transient hover/click state so the next
    /// click after wake is a clean first click.
    private func prepareForSystemSleep() {
        wakeRepairScheduler.cancel()
        if popover.isShown {
            closePopover()
        }
        if detailPanel.isShown {
            detailPanel.performClose(nil)
        }
        store.setPopoverVisible(false)
        isPopoverClosing = false
        popoverPresentedByHover = false
        cancelHoverTransition()
        popoverToggleGate = PopoverToggleGate(lockout: Self.popoverToggleLockoutInterval)
    }

    /// Waits for AppKit to finish the wake display topology update before
    /// deciding whether the status item lost its window. A repair this early
    /// can toggle an item that is merely mid-install.
    private func scheduleStatusItemRepairAfterWake() {
        wakeRepairScheduler.schedule()
    }

    /// macOS can leave a status item without its backing window after wake
    /// (the menu-bar item then draws but no longer receives clicks). Re-add the
    /// same item once; the status bar re-materializes its button and the next
    /// render restores the image.
    private func repairStatusItemAfterWake() {
        if isDefaultGroupHosted {
            guard desiredDefaultGroupVisibility == true,
                  statusItem.button?.window == nil else { return }
            statusBarLifecycleLogger.notice("default group status item was detached after wake; reinstalling")
            applyDefaultGroupVisibility(false, force: true)
            applyDefaultGroupVisibility(true, force: true)
            defaultGroupMainIconDidChange?()
            return
        }
        guard isStatusItemVisible, statusItem.button?.window == nil else { return }
        statusBarLifecycleLogger.notice("status item was detached after wake; reinstalling")
        StatusItemPlacement.rememberCurrentPosition(
            defaults: statusItemDefaults,
            maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
        )
        statusItem.isVisible = false
        StatusItemPlacement.restoreCachedPosition(
            defaults: statusItemDefaults,
            maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
        )
        StatusItemPlacement.prepareMainStatusItem(
            defaults: statusItemDefaults,
            maximumPosition: StatusItemPlacement.currentScreenMaximumPosition
        )
        statusItem.isVisible = true
        configureButton()
    }

    private func configureButton() {
        guard !isDefaultGroupHosted else { return }
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func observeAppearanceChanges() {
        guard let button = statusItem.button else { return }
        appearanceObservations.append(button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.renderLatestScene()
            }
        })
    }

    private func scheduleInitialRender() {
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.renderLatestScene()
        }
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        switch Self.resolvedClickKind(event: NSApp.currentEvent) {
        case .left:
            // Anchor this click to the button that was actually pressed and to
            // the click's own location, not to an older status-item geometry
            // that a display handoff may have left behind.
            togglePopover(anchorButton: sender, pointerLocation: NSEvent.mouseLocation)
        case .right:
            popover.performClose(nil)
            performRightClickAction()
        }
    }

    /// Resolve which custom quick action is possible right now. Each flag comes
    /// from the owning subsystem; the router falls back to the context menu for
    /// anything unavailable so the right-click never silently does nothing.
    var quickActionAvailability: MenuBarQuickActionAvailability {
        MenuBarQuickActionAvailability(
            lowPowerMode: settings.controlsLowPowerMode && PrivilegedHelperManager.shared.isReady,
            chargeToFullNow: chargeToFullNow?.isSettingAvailable ?? false,
            mute: store.liveVolume.canMute,
            wifi: store.snapshot.wifi.state != .unavailable
        )
    }

    /// Route a right-click to the configured quick action (#209). The default
    /// `.contextMenu` keeps the historical `showMenu()` path unchanged.
    private func performRightClickAction() {
        let outcome = MenuBarRightClickRouter.outcome(
            for: settings.menuBarRightClickAction,
            availability: quickActionAvailability
        )
        if !performRightClickOutcome(outcome) {
            showMenu()
        }
    }

    /// Runs one resolved right-click outcome.
    ///
    /// Returns `false` when the caller should show its own context menu: either
    /// the outcome is `.showContextMenu`, or the chosen quick action cannot run
    /// right now (charge-to-full on an unsupported Mac), which must never be a
    /// silent no-op. Custom menu-bar instances share this path so both surfaces
    /// behave the same.
    @discardableResult
    func performRightClickOutcome(_ outcome: MenuBarRightClickOutcome) -> Bool {
        switch outcome {
        case .showContextMenu:
            return false
        case .toggleLowPowerMode:
            store.lowPowerMode.setLowPowerMode(!store.lowPowerMode.isLowPowerMode)
        case .toggleChargeToFullNow:
            guard chargeToFullNow?.performQuickToggle(battery: store.snapshot.battery) == true else {
                return false
            }
        case .toggleMute:
            store.toggleMute()
        case .toggleWiFi:
            store.toggleWiFiPower()
        case .refreshStatus:
            store.refreshAll()
        case .openWiFiSettings:
            handleOpenWiFiSettings()
        case .openBluetoothSettings:
            handleOpenBluetoothSettings()
        case .openBatterySettings:
            handleOpenBatterySettings()
        case .openSoundSettings:
            handleOpenSoundSettings()
        }
        return true
    }

    private func configurePopover() {
        // The panel replaces NSPopover (issue #186); close teardown runs through
        // the panel's own callback instead of NSPopoverDelegate.
        popover.onClose = { [weak self] in
            self?.handlePanelDidClose()
        }
        // Issue #355: any click inside the panel adopts the normal click
        // presentation, so pointer movement no longer closes it.
        popover.onPointerDown = { [weak self] in
            self?.pinHoverPresentedPopover()
        }
        // Issue #224 follow-up: while the app is active (regular mode), the
        // panel's focus-loss observers would close it on the status-item
        // mouse-down and the item's mouse-up toggle would reopen it. Defer that
        // close when the pointer is pressing the item so the toggle owns the
        // click; a genuine focus loss (no button pressed) still dismisses.
        popover.shouldDeferDismissalOnFocusLoss = { [weak self] in
            guard let self else { return false }
            let policy = PopoverDismissalPolicy(
                statusItemFrame: self.statusItemButtonScreenFrame(),
                instanceFrames: (self.menuBarInstanceHoverProvider?() ?? []).map(\.frame),
                panelFrames: self.panelWindowFrames
            )
            return !policy.shouldDismissOnFocusLoss(
                at: NSEvent.mouseLocation,
                isMouseButtonDown: NSEvent.pressedMouseButtons != 0
            )
        }
        configureDetailPanel()
    }

    // MARK: - Hover presentation (issue #355)

    private func configureHoverPresentation() {
        hoverPreferenceCancellable = settings.$showsPanelOnHover
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.setHoverPresentationEnabled(enabled)
            }
    }

    private func setHoverPresentationEnabled(_ enabled: Bool) {
        guard enabled != isHoverPresentationEnabled else { return }
        isHoverPresentationEnabled = enabled
        if enabled {
            installStatusItemHoverTracking()
            installHoverMouseMonitors()
            refreshPanelHoverTracking()
        } else {
            removeStatusItemHoverTracking()
            removeHoverMouseMonitors()
            removePanelHoverTracking()
            cancelHoverTransition()
            hoverGroupTracker.reset()
        }
    }

    private func installStatusItemHoverTracking() {
        guard isHoverPresentationEnabled,
              statusItemHoverTracking == nil,
              isStatusItemVisible,
              let button = statusItem.button else { return }
        let tracking = PopoverHoverTracking(view: button)
        tracking.onEnter = { [weak self] in self?.refreshStatusItemHoverState() }
        tracking.onExit = { [weak self] in self?.refreshStatusItemHoverState() }
        statusItemHoverTracking = tracking
    }

    private func removeStatusItemHoverTracking() {
        statusItemHoverTracking?.invalidate()
        statusItemHoverTracking = nil
        pointerHoverTargetKind = nil
    }

    private func installHoverMouseMonitors() {
        guard hoverMouseLocalMonitor == nil, hoverMouseGlobalMonitor == nil else { return }
        // Local events cover our own windows (the real status item when this app
        // is active); global events cover the mirrored items on other displays.
        hoverMouseLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) {
            [weak self] event in
            MainActor.assumeIsolated {
                self?.refreshStatusItemHoverState()
            }
            return event
        }
        hoverMouseGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) {
            [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStatusItemHoverState()
            }
        }
    }

    private func removeHoverMouseMonitors() {
        if let hoverMouseLocalMonitor {
            NSEvent.removeMonitor(hoverMouseLocalMonitor)
            self.hoverMouseLocalMonitor = nil
        }
        if let hoverMouseGlobalMonitor {
            NSEvent.removeMonitor(hoverMouseGlobalMonitor)
            self.hoverMouseGlobalMonitor = nil
        }
        pointerHoverTargetKind = nil
    }

    private func refreshStatusItemHoverState() {
        guard isHoverPresentationEnabled else { return }
        let point = NSEvent.mouseLocation
        let regions = statusItemHoverRegions()
        let instanceTargets = menuBarInstanceHoverProvider?() ?? []
        let presentation = PopoverHoverPresentation(
            statusItemFrames: regions + instanceTargets.map(\.frame),
            panelFrames: panelWindowFrames)
        // Group state comes first so entering any hover target from outside
        // cancels a stale hide before the target path schedules a show.
        switch hoverGroupTracker.update(inside: presentation.isWithinHoverArea(point)) {
        case .cancelPending:
            cancelHoverTransition()
        case .scheduleHide:
            if popover.isShown, popoverPresentedByHover {
                scheduleHoverTransition(.hide)
            }
        case .none:
            break
        }
        let kind = MenuBarHoverTargetResolver.kind(
            at: point,
            mainRects: regions,
            instanceTargets: instanceTargets)
        setPointerHoverTarget(kind)
    }

    private func setPointerHoverTarget(_ kind: MenuBarHoverTargetKind?) {
        guard kind != pointerHoverTargetKind else { return }
        pointerHoverTargetKind = kind
        if let kind {
            statusItemHoverDidEnter(kind)
        } else {
            statusItemHoverDidExit()
        }
    }

    /// Hover entered the classic item or a custom instance's button. A pinned
    /// (click-owned) panel is never hijacked; a hover panel moves to the new
    /// owner instead of closing and reopening.
    private func statusItemHoverDidEnter(_ kind: MenuBarHoverTargetKind) {
        guard isHoverPresentationEnabled else { return }
        cancelHoverTransition()
        if popover.isShown, popoverPresentedByHover {
            if kind == currentPanelOwner { return }
            presentHoverTarget(kind)
            return
        }
        guard !popover.isShown else { return }
        scheduleHoverTransition(.show)
    }

    private func statusItemHoverDidExit() {
        guard isHoverPresentationEnabled else { return }
        guard popover.isShown else {
            // No panel is up: an in-flight dwell must not present one after
            // the pointer has left (`performHoverShow` re-resolves anyway).
            cancelHoverTransition()
            return
        }
        // A panel pinned by a click is the normal presentation now; leaving
        // the icon must not close it.
        guard popoverPresentedByHover else { return }
        scheduleHoverTransition(.hide)
    }

    /// Which hover target currently owns the visible hover panel.
    private var currentPanelOwner: MenuBarHoverTargetKind {
        if let presentedInstanceID { return .instance(presentedInstanceID) }
        return .mainItem
    }

    /// Presents (or switches to) the panel owned by a hover target. The show
    /// path re-resolves at fire time, so a dwell that crosses onto another
    /// instance opens that instance's panel, not the one first entered.
    private func presentHoverTarget(_ kind: MenuBarHoverTargetKind) {
        switch kind {
        case .mainItem:
            guard let button = statusItem.button else { return }
            presentPopover(
                relativeTo: button.bounds,
                of: button,
                preferredEdge: .minY,
                activatesApplication: false,
                revealStyle: .hoverDrop,
                presentedByHover: true
            )
        case .instance(let id):
            guard let target = (menuBarInstanceHoverProvider?() ?? [])
                .first(where: { $0.instanceID == id }) else { return }
            presentInstancePanel(
                instanceID: id,
                routeRaw: target.routeRaw,
                presentation: target.presentation,
                anchorButton: target.button,
                presentedByHover: true
            )
        }
    }

    /// The real status item's screen rectangle plus its equivalent on every other
    /// menu bar. The clones are laid out right-aligned like the real item, so the
    /// right inset and the menu-bar centring are shared.
    private func statusItemHoverRegions() -> [NSRect] {
        guard isStatusItemVisible,
              let real = statusItemButtonScreenFrame(),
              real.width > 0, real.height > 0 else { return [] }
        let screens = NSScreen.screens
        guard let home = screens.first(where: { $0.frame.intersects(real) }) else {
            return [real]
        }
        let rightInset = home.frame.maxX - real.maxX
        var regions = [real]
        for screen in screens where !screen.frame.equalTo(home.frame) {
            let menuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY
            guard menuBarHeight > 1 else { continue }
            let x = screen.frame.maxX - rightInset - real.width
            let y = screen.frame.maxY - menuBarHeight + (menuBarHeight - real.height) / 2
            let rect = NSRect(x: x, y: y, width: real.width, height: real.height)
            guard rect.width > 0, rect.height > 0 else { continue }
            regions.append(rect)
        }
        return regions
    }

    /// Every currently visible panel gets its own tracking area so moving from
    /// the summary into an alongside detail window never looks like leaving.
    private func refreshPanelHoverTracking() {
        guard isHoverPresentationEnabled else { return }
        if popover.isShown, let view = popover.contentView {
            installPanelHoverTracking(on: view)
        }
        if detailPanel.isShown, let view = detailPanel.contentView {
            installPanelHoverTracking(on: view)
        }
    }

    private func installPanelHoverTracking(on view: NSView) {
        guard !panelHoverTrackings.contains(where: { $0.view === view }) else { return }
        let tracking = PopoverHoverTracking(view: view)
        tracking.onEnter = { [weak self] in self?.panelHoverDidEnter() }
        tracking.onExit = { [weak self] in self?.panelHoverDidExit() }
        panelHoverTrackings.append(tracking)
    }

    private func removePanelHoverTracking() {
        panelHoverTrackings.forEach { $0.invalidate() }
        panelHoverTrackings.removeAll()
    }

    private func panelHoverDidEnter() {
        guard isHoverPresentationEnabled else { return }
        cancelHoverTransition()
        _ = hoverGroupTracker.update(inside: true)
    }

    private func panelHoverDidExit() {
        guard isHoverPresentationEnabled,
              popover.isShown,
              popoverPresentedByHover else { return }
        // Re-resolve against the full group: leaving the panel into the 8 pt
        // bridge is not leaving the hover area.
        refreshStatusItemHoverState()
    }

    private func scheduleHoverTransition(_ transition: PopoverHoverIntent.Transition) {
        hoverTask?.cancel()
        let token = hoverIntent.begin(transition)
        let delay = transition == .show
            ? PopoverHoverPresentation.showDelay
            : PopoverHoverPresentation.hideDelay
        hoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.hoverIntent.consume(token) else { return }
            switch transition {
            case .show: self.performHoverShow()
            case .hide: self.performHoverHide()
            }
        }
    }

    private func cancelHoverTransition() {
        hoverTask?.cancel()
        hoverTask = nil
        hoverIntent.cancel()
    }

    /// Promote a hover-opened panel to the ordinary click presentation: keep it
    /// on screen, and stop treating pointer movement as a close request.
    private func pinHoverPresentedPopover() {
        guard popoverPresentedByHover else { return }
        popoverPresentedByHover = false
        cancelHoverTransition()
    }

    /// Called by a custom instance's click handler when its hover-opened panel
    /// should survive as an ordinary click panel.
    func pinInstancePanelFromHover() {
        pinHoverPresentedPopover()
    }

    private func performHoverShow() {
        guard isHoverPresentationEnabled,
              !popover.isShown else { return }
        // The classic item may be hidden while custom instances still run, so
        // no top-level visibility guard here: the target/region checks below
        // decide whether there is anything to present from.
        let point = NSEvent.mouseLocation
        // The pointer may have moved during the dwell; only present from a live
        // hover over a target (an instance button, the real item or a mirrored
        // clone).
        let instanceTargets = menuBarInstanceHoverProvider?() ?? []
        if let target = instanceTargets.first(where: {
            PopoverHoverPresentation.containsInclusive($0.frame, point)
        }) {
            presentInstancePanel(
                instanceID: target.instanceID,
                routeRaw: target.routeRaw,
                presentation: target.presentation,
                anchorButton: target.button,
                presentedByHover: true
            )
            return
        }
        guard let region = statusItemHoverRegions().first(where: {
            PopoverHoverPresentation.containsInclusive($0, point)
        }) else { return }
        let realFrame = statusItemButtonScreenFrame()
        if let realFrame, region.equalTo(realFrame), let button = statusItem.button {
            presentPopover(
                relativeTo: button.bounds,
                of: button,
                preferredEdge: .minY,
                activatesApplication: false,
                revealStyle: .hoverDrop,
                presentedByHover: true
            )
        } else {
            // A mirrored item on another display has no real view; anchor an
            // invisible 1×1 helper window under that icon's bottom centre.
            let anchor = popoverAnchorView(at: NSPoint(x: region.midX, y: region.minY))
            presentPopover(
                relativeTo: anchor.bounds,
                of: anchor,
                preferredEdge: .minY,
                activatesApplication: false,
                revealStyle: .hoverDrop,
                presentedByHover: true
            )
        }
    }

    private func performHoverHide() {
        guard isHoverPresentationEnabled,
              popover.isShown,
              popoverPresentedByHover else { return }
        // Keep the panel open while a control is being dragged, or while a menu
        // (a separate window) owns the run loop; the pointer is temporarily
        // outside the panel but the user is still interacting with it.
        if NSEvent.pressedMouseButtons != 0 || RunLoop.current.currentMode == .eventTracking {
            scheduleHoverTransition(.hide)
            return
        }
        let presentation = PopoverHoverPresentation(
            statusItemFrames: statusItemHoverRegions(),
            panelFrames: panelWindowFrames
        )
        // Still inside the bridge: remember that, so moving beyond it schedules
        // a fresh hide instead of leaving the panel stuck on screen.
        guard !presentation.isWithinHoverArea(NSEvent.mouseLocation) else {
            _ = hoverGroupTracker.update(inside: true)
            return
        }
        closePopover()
    }

    /// Wires the attached detail window: its close path, the panel group's
    /// Escape order, and the observations that re-evaluate presentation.
    private func configureDetailPanel() {
        detailPanel.onPointerDown = { [weak self] in
            self?.pinHoverPresentedPopover()
        }
        detailPanel.onClose = { [weak self] in
            guard let self, !self.isDetailPanelClosing else { return }
            // Escape in the detail window ends the detail page, not the group,
            // and returns focus to the summary it came from.
            self.rememberDetailHeight()
            self.panelViewModel.showSummaryPage()
            self.releaseDetailContentIfPresent()
            if self.popover.isShown { self.popover.makeKey() }
        }
        popover.onUnhandledEscape = { [weak self] in
            guard let self, self.detailPanel.isShown else { return false }
            self.detailPanel.performClose(nil)
            return true
        }
        // A restored side detail fades in together with the summary so the
        // group reads as one surface instead of two windows taking turns.
        popover.onRevealBegin = { [weak self] animated in
            guard let self else { return }
            // Apply the detail's opacity inside the summary's reveal
            // transaction so both windows fade on the same frame.
            self.detailPanel.revealDetailInGroup(animated: animated)
        }

        settings.$showsPanelDetailsAlongside
            .dropFirst()
            // Combine publishes this in willSet: the stored property is still
            // the old value inside the sink. Hand the delivered value through
            // instead of re-reading it.
            .sink { [weak self] enabled in self?.syncDetailPresentation(enabled: enabled) }
            .store(in: &detailCancellables)
        Publishers.CombineLatest(
            settings.$popupPanelScrollWheelAdjustsSliders,
            settings.$popupPanelSliderScrollTrigger
        )
        .sink { [weak self] wheelAdjustsSliders, trigger in
            self?.popoverScrollTargets.sliderScrollTrigger =
                wheelAdjustsSliders ? trigger : .hover
        }
        .store(in: &detailCancellables)
        panelViewModel.routeDidChange = { [weak self] route in
            guard let self else { return }
            self.popoverScrollTargets.clearSelection()
            // Switching from one detail to another keeps the same side window.
            // Its content already observes the shared view model, so touching
            // the window here would only re-order it and make the group flicker.
            if self.detailPanel.isShown,
               route != .summary,
               self.settings.showsPanelDetailsAlongside {
                return
            }
            self.syncDetailPresentation()
        }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.syncDetailPresentation() }
            .store(in: &detailCancellables)
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.publisher(for: name, object: popover)
                .sink { [weak self] _ in self?.syncDetailPresentation() }
                .store(in: &detailCancellables)
        }
        // Keep the remembered height current while the side window settles, not
        // only at close: a page that filled in its asynchronous rows after the
        // last close must start at that taller height next time, not the short
        // first measurement it opened with.
        NotificationCenter.default.publisher(for: NSWindow.didResizeNotification, object: detailPanel)
            .sink { [weak self] _ in
                guard let self,
                      self.detailPanel.isShown,
                      let route = self.detailPresentedRoute,
                      route != .summary else { return }
                self.detailHeightMemory.record(route: route, height: self.detailPanel.frame.height)
            }
            .store(in: &detailCancellables)
    }

    /// The setting event carries the new value; the stored property may still
    /// hold the previous one because @Published publishes in willSet.
    static func detailAlongsidePreference(delivered: Bool?, stored: Bool) -> Bool {
        delivered ?? stored
    }

    /// Records the height the attached detail currently keeps, keyed by the
    /// route it belongs to. Reopening that route then starts at this height
    /// instead of growing from a short first measurement.
    private func rememberDetailHeight() {
        guard detailPanel.isShown,
              let route = detailPresentedRoute,
              route != .summary else { return }
        let height = detailPanel.frame.height
        guard height > 0 else { return }
        detailHeightMemory.record(route: route, height: height)
    }

    /// Places, moves or hides the attached detail window for the current route
    /// and geometry. The panel's summary stays visible in alongside mode.
    private func syncDetailPresentation(enabled delivered: Bool? = nil) {
        guard popover.isShown else {
            detailPresentedRoute = nil
            detailPanel.hideDetail()
            releaseDetailContentIfPresent()
            return
        }
        if panelViewModel.isInstanceDetailOnly {
            panelViewModel.setDetailPresentation(.inline)
            detailPresentedRoute = nil
            detailPanel.hideDetail()
            releaseDetailContentIfPresent()
            return
        }
        let alongside = panelViewModel.requiresAlongsideDetail
            || Self.detailAlongsidePreference(
                delivered: delivered,
                stored: settings.showsPanelDetailsAlongside
            )
        let decision = detailCoordinator.update(
            route: panelViewModel.route,
            enabled: alongside,
            summaryFrame: popover.frame,
            screens: NSScreen.screens.map { StatusPanelScreen($0) },
            dockInset: popover.currentDockInset,
            limitsToSummaryHeight: isDockPresented
        )
        switch decision {
        case .hidden, .inline:
            rememberDetailHeight()
            detailPresentedRoute = nil
            panelViewModel.setDetailPresentation(.inline)
            detailPanel.hideDetail()
            releaseDetailContentIfPresent()
        case let .alongside(placement):
            panelViewModel.setDetailPresentation(.alongside)
            // While the group is open, a sync caused by the summary's own
            // resize is the moment the side window has reached its real
            // height; keep that as the floor for the next open. A route switch
            // also reaches this branch, but the window still carries the
            // previous route's frame until its new content is measured.
            if detailPanel.isShown,
               let presented = detailPresentedRoute,
               presented == panelViewModel.route {
                detailHeightMemory.record(route: presented, height: detailPanel.frame.height)
            }
            installDetailContentIfNeeded()
            detailPanel.disablesDismissOnResignForTesting = popover.disablesDismissOnResignForTesting
            detailPanel.avoidsOrderFrontRegardlessForTesting = popover.avoidsOrderFrontRegardlessForTesting
            detailPanel.disablesKeyWindowForTesting = popover.disablesKeyWindowForTesting
            // Start the side window at the height this route kept last time, so
            // the summary and the detail settle together instead of the detail
            // growing beside a finished summary while its data arrives.
            detailPanel.detailHeightFloor = detailHeightMemory.floor(for: panelViewModel.route)
            detailPresentedRoute = panelViewModel.route
            detailPanel.showAsDetail(
                in: placement,
                revealingWithSummary: popover.alphaValue < 1
            )
            if popover.alphaValue >= 1 {
                detailPanel.revealDetail()
            }
        }
        refreshPanelHoverTracking()
    }

    private func installDetailContentIfNeeded() {
        guard detailPanel.contentViewController == nil else { return }
        let measurementID = UUID()
        let rootView = makeStatusPopoverRoot(host: .detail, measurementID: measurementID)
        let hostingController = StatusPanelHostingController(rootView: rootView)
        detailPanel.installContent(
            hostingController,
            backgroundStyle: settings.panelBackgroundStyle,
            liquidGlassAppearance: settings.panelLiquidGlassAppearance,
            measurementID: measurementID
        )
    }

    /// One root-view factory for both windows, so the summary and the attached
    /// detail share the same actions and localization.
    private func makeStatusPopoverRoot(
        host: StatusPopoverView.Host,
        measurementID: UUID
    ) -> LocalizedRootView<StatusPopoverView> {
        let metrics = host == .detail ? detailPanel.layoutMetrics : popover.layoutMetrics
        return LocalizedRootView(localization: localization) {
            StatusPopoverView(
                panel: panelViewModel,
                legacyChargeLimit: legacyChargeLimit,
                scrollTargets: popoverScrollTargets,
                layoutMetrics: metrics,
                requestWiFiNameAccess: { self.handleRequestWiFiNameAccess() },
                requestBluetoothAuthorization: { self.handleRequestBluetoothAuthorization() },
                openBatterySettings: { self.handleOpenBatterySettings() },
                openAppBatterySettings: { self.handleOpenAppBatterySettings() },
                openWiFiSettings: { self.handleOpenWiFiSettings() },
                openNetworkSettings: { self.handleOpenNetworkSettings() },
                openSharingSettings: { self.handleOpenSharingSettings() },
                openLocationSettings: { self.handleOpenLocationSettings() },
                openBluetoothSettings: { self.handleOpenBluetoothSettings() },
                openBluetoothPermissionSettings: { self.handleOpenBluetoothPermissionSettings() },
                openSettings: { self.handleOpenSettings() },
                openSoundSettings: { self.handleOpenSoundSettings() },
                openSoundInputSettings: { self.handleOpenSoundInputSettings() },
                openDisplaySettings: { self.handleOpenDisplaySettings() },
                openKeyboardSettings: { self.handleOpenKeyboardSettings() },
                quit: quitAction,
                dismissPanel: { [weak self] in self?.closePopover() },
                contentMeasurementID: measurementID,
                host: host
            )
        }
    }
    private func installPopoverContentIfNeeded() {
        guard popover.contentViewController == nil else { return }
        let measurementID = UUID()
        let rootView = makeStatusPopoverRoot(host: .primary, measurementID: measurementID)
        let hostingController = StatusPanelHostingController(rootView: rootView)
        // StatusPanelLayoutMetrics owns the panel height; preferred sizing here
        // would add a second owner and can reset the measured window frame.
        popover.installContent(hostingController,
                               backgroundStyle: settings.panelBackgroundStyle,
                               liquidGlassAppearance: settings.panelLiquidGlassAppearance,
                               measurementID: measurementID)
    }

    /// Schedules one first-open warm-up after launch. Production calls this
    /// once; tests can call `prewarmFirstOpenContent()` directly.
    func scheduleFirstOpenPrewarm() {
        guard !didPrewarmFirstOpenContent, !hasPresentedPopover else { return }
        coldOpenPrewarmTask?.cancel()
        coldOpenPrewarmTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: Self.coldOpenPrewarmDelay,
                                     tolerance: .seconds(2))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.prewarmFirstOpenContent()
        }
    }

    /// Builds and lays out the summary panel without showing it. The hosting
    /// view is kept until the first presentation (or the retention window),
    /// because the saved layout is what removes the cold first frame.
    func prewarmFirstOpenContent() {
        guard !didPrewarmFirstOpenContent,
              !hasPresentedPopover,
              popover.contentViewController == nil else { return }
        didPrewarmFirstOpenContent = true
        let startedAt = CFAbsoluteTimeGetCurrent()
        installPopoverContentIfNeeded()
        // This is the same layout pass the first `show` would run; doing it
        // now populates the AttributeGraph and typography caches.
        popover.contentViewController?.view.layoutSubtreeIfNeeded()
        popover.contentView?.layoutSubtreeIfNeeded()
        let elapsedMilliseconds = String(
            format: "%.1f",
            (CFAbsoluteTimeGetCurrent() - startedAt) * 1000
        )
        coldOpenLogger.debug("Prewarmed the summary panel in \(elapsedMilliseconds, privacy: .public) ms")
        schedulePrewarmExpiry()
    }

    private func schedulePrewarmExpiry() {
        coldOpenPrewarmExpiryTask?.cancel()
        coldOpenPrewarmExpiryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: Self.coldOpenPrewarmRetention,
                                     tolerance: .seconds(60))
            } catch {
                return
            }
            guard !Task.isCancelled, let self, !self.hasPresentedPopover else { return }
            // Never opened in the retention window: give the hidden SwiftUI
            // graph back instead of keeping it alive for the whole session.
            self.releasePopoverContentIfPresent()
        }
    }

    /// `anchorButton`/`pointerLocation` come from the click that opened the
    /// panel. Other entry points (instance "follow main icon", hover) keep the
    /// default main-item anchor.
    func togglePopover(anchorButton: NSStatusBarButton? = nil,
                       pointerLocation: NSPoint? = nil) {
        // Issue #224 follow-up 2: if this same click's mouse-down already closed
        // the panel (the outside-click monitor, or a focus-loss close while the
        // button was held), the click intended to close — never reopen on the
        // following mouse-up.
        if !popover.isShown, reopenSuppression.shouldSuppressReopen(at: Date()) {
            return
        }
        guard popoverToggleGate.shouldAccept(at: Date()) else { return }
        switch Self.statusItemClickAction(
            isShown: popover.isShown,
            presentedByHover: popoverPresentedByHover
        ) {
        case .close:
            closePopover()
        case .pin:
            // Issue #355: a click while the panel is merely hover-shown adopts
            // the normal click presentation instead of closing it.
            pinHoverPresentedPopover()
        case .present:
            // The panel is nonactivating and becomes key on its own. Forcing
            // activation here lets the next status-item press deactivate and
            // close it before mouse-up, which would reopen it (#224).
            // During a display handoff AppKit can briefly report an obsolete
            // menu-bar frame. Prefer this click's own button and coordinates;
            // fall back to the clicked screen only when that anchor is unusable
            // or belongs to another screen. The temporarily expanded menu bar
            // of a fullscreen space is still a valid anchor.
            presentPopoverFromShortcut(
                pointerLocation: pointerLocation ?? NSEvent.mouseLocation,
                activatesApplication: false,
                preferredButton: anchorButton,
                allowsTemporaryMenuBar: anchorButton != nil,
                requiresMenuBarOnPointerScreen: anchorButton != nil
            )
        }
    }

    /// The same toggle as `togglePopover()`, anchored to an arbitrary status
    /// button.
    ///
    /// A main icon merged into a menu-bar group has no visible item of its own,
    /// so its own button cannot anchor the panel; the group's button can.
    func togglePopover(anchoredTo button: NSStatusBarButton, groupedMainIcon: Bool = false) {
        let switchingFromInstance = groupedMainIcon && panelViewModel.instancePanelMode != nil
        if !switchingFromInstance, !popover.isShown, reopenSuppression.shouldSuppressReopen(at: Date()) {
            return
        }
        guard popoverToggleGate.shouldAccept(at: Date()) else { return }
        switch Self.statusItemClickAction(
            isShown: popover.isShown && !switchingFromInstance,
            presentedByHover: popoverPresentedByHover
        ) {
        case .close:
            closePopover()
        case .pin:
            pinHoverPresentedPopover()
        case .present:
            if groupedMainIcon {
                presentedInstanceID = nil
                lastPresentedInstanceID = nil
                panelViewModel.prepareForGroupedMainIcon()
            }
            presentPopover(
                relativeTo: button.bounds,
                of: button,
                preferredEdge: .minY,
                activatesApplication: false
            )
        }
    }

    /// Closes the shared status panel if visible.
    func dismissInstancePanel() { if popover.isShown { closePopover() } }

    /// Whether the shared status panel is currently visible.
    var isStatusPanelShown: Bool { popover.isShown }

    /// Opens the shared status panel anchored to a custom instance's button.
    func presentInstancePanel(instanceID: UUID? = nil,
                              routeRaw: String,
                              presentation: InstanceDetailPresentation = .detailOnly,
                              anchorButton: NSStatusBarButton,
                              presentedByHover: Bool) {
        // Clicking a custom status item while its panel is open closes the panel
        // on mouse-down through the outside-click monitor. Do not let the same
        // click's mouse-up reopen it (the main status item already suppresses
        // this); a different instance is still allowed to take over.
        if !presentedByHover, let instanceID,
           !popover.isShown,
           lastPresentedInstanceID == instanceID,
           reopenSuppression.shouldSuppressReopen(at: Date()) {
            return
        }
        let isDetailRoute = isInstanceDetailRoute(routeRaw)
        let mode: InstancePanelMode?
        if !isDetailRoute {
            mode = nil
        } else {
            mode = presentation == .withSummary ? .withSummary : .detailOnly
        }
        panelViewModel.setInstancePanelMode(mode)
        if mode == .detailOnly {
            panelViewModel.setDetailPresentation(.inline)
        }
        applyInstanceRoute(routeRaw)
        presentPopover(
            relativeTo: anchorButton.bounds,
            of: anchorButton,
            preferredEdge: .minY,
            activatesApplication: false,
            revealStyle: presentedByHover ? .hoverDrop : .fade,
            presentedByHover: presentedByHover,
            instancePanelMode: mode
        )
        // `presentPopover` restores the user's alongside preference while
        // laying out the summary. Re-apply the instance's mode afterwards;
        // otherwise the attached detail window survives a detail-only
        // presentation or a summary-only one drops the required side detail.
        // `presentPopover` runs `prepareForPresentation`, which may restore the
        // summary on open. Re-apply the instance's route after presentation so
        // a rapid close/reopen cannot leave the summary in front.
        applyInstanceRoute(routeRaw)
        if let mode {
            panelViewModel.setInstancePanelMode(mode)
            if mode == .detailOnly { panelViewModel.setDetailPresentation(.inline) }
            syncDetailPresentation()
        }
        presentedInstanceID = instanceID
        lastPresentedInstanceID = instanceID
    }

    private func isInstanceDetailRoute(_ raw: String) -> Bool {
        switch raw {
        case "battery", "wifi", "ethernet", "inputSource":
            return true
        default:
            return HardwareDetailKind(rawValue: raw) != nil
        }
    }

    private func applyInstanceRoute(_ raw: String) {
        switch raw {
        case "summary": panelViewModel.showSummaryPage()
        case "battery":
            panelViewModel.showBatteryPage(fromMenuBarInstance: true)
        case "wifi":
            panelViewModel.showWiFiPage(showsDetailsInitially: false,
                                        fromMenuBarInstance: true)
        case "ethernet":
            panelViewModel.showWiredPage(fromMenuBarInstance: true)
        case "inputSource":
            panelViewModel.showInputSourcePage(fromMenuBarInstance: true)
        default:
            if let kind = HardwareDetailKind(rawValue: raw) {
                panelViewModel.showHardwareDetail(kind, fromMenuBarInstance: true)
            } else {
                panelViewModel.showSummaryPage()
            }
        }
    }

    /// Shortcut activation uses the same open/close contract as the status item.
    func openPopoverFromShortcut() {
        switch StatusPanelShortcutPresentationPolicy.action(
            isPopoverShown: popover.isShown,
            isPopoverClosing: isPopoverClosing
        ) {
        case .close:
            closePopover()
        case .ignore:
            break
        case .open:
            presentPopoverFromShortcut()
        }
    }

    /// Shows the same popover for a Dock icon click, above the clicked icon.
    func togglePopover(anchoredAtScreenPoint point: NSPoint) {
        // Issue #341: a Dock tile click produces the same close-then-reopen pair
        // as the status item (#224). The outside-click monitor closes the panel
        // on mouse-down, then the app-reopen callback reaches this method with
        // `popover.isShown == false`. Honour the same-click suppression before
        // the toggle gate so the second click hides instead of reopening.
        if !popover.isShown, reopenSuppression.shouldSuppressReopen(at: Date()) {
            return
        }
        guard popoverToggleGate.shouldAccept(at: Date()) else { return }
        if popover.isShown {
            closePopover()
            return
        }

        let anchor = dockAnchor(at: point)
        presentPopover(
            relativeTo: anchor.view.bounds,
            of: anchor.view,
            preferredEdge: anchor.preferredEdge,
            // A real Dock tile click already activated this app before the
            // reopen callback. Re-activating can restore the existing Settings
            // window ahead of the transient popover.
            activatesApplication: false,
            dockInset: anchor.dockInset,
            presentedFromDock: true
        )
    }

    /// Presents the panel on the Debug background-testing route. The anchor is
    /// derived from the requested display instead of the pointer, the panel is
    /// not made key, and focus-loss dismissal stays disabled while it is open.
    func presentStatusPanelForBackgroundTesting() {
        guard backgroundUITesting.isEnabled, backgroundUITesting.opensStatusPanel else {
            return
        }
        presentPopoverFromShortcut(
            pointerLocation: backgroundTestingPointerLocation(),
            activatesApplication: false,
            makesKeyWindow: false,
            prefersMenuBarAnchor: false
        )
    }

    private func backgroundTestingPointerLocation() -> NSPoint {
        let screens = NSScreen.screens
        let mainDisplayID = CGMainDisplayID()
        let target: NSScreen?
        switch backgroundUITesting.display {
        case .secondary:
            target = screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                    as? NSNumber)?.uint32Value != mainDisplayID
            } ?? screens.first
        case .automatic:
            target = screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                    as? NSNumber)?.uint32Value == mainDisplayID
            } ?? screens.first
        }
        guard let target else { return NSEvent.mouseLocation }
        return NSPoint(x: target.frame.midX, y: target.frame.midY)
    }

    private func presentPopoverFromShortcut(
        pointerLocation: NSPoint = NSEvent.mouseLocation,
        activatesApplication: Bool = true,
        makesKeyWindow: Bool = true,
        prefersMenuBarAnchor: Bool = true,
        preferredButton: NSStatusBarButton? = nil,
        allowsTemporaryMenuBar: Bool = false,
        requiresMenuBarOnPointerScreen: Bool = false
    ) {
        let menuBarAnchor = prefersMenuBarAnchor
            ? visibleMenuBarAnchor(preferredButton: preferredButton)
            : nil
        let screens = NSScreen.screens.map {
            StatusPanelShortcutScreen(
                frame: $0.frame,
                visibleFrame: $0.visibleFrame
            )
        }
        let anchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: menuBarAnchor?.screenRect,
            isMenuBarVisible: menuBarAnchor != nil,
            pointerLocation: pointerLocation,
            screens: screens,
            allowsTemporaryMenuBar: allowsTemporaryMenuBar,
            requiresMenuBarOnPointerScreen: requiresMenuBarOnPointerScreen
        )

        if case .menuBar = anchor, let menuBarAnchor {
            presentPopover(
                relativeTo: menuBarAnchor.button.bounds,
                of: menuBarAnchor.button,
                preferredEdge: .minY,
                activatesApplication: activatesApplication,
                makesKeyWindow: makesKeyWindow
            )
            return
        }
        guard case let .fallback(origin, preferredEdge) = anchor else { return }
        let anchorView = popoverAnchorView(at: origin)
        presentPopover(
            relativeTo: anchorView.bounds,
            of: anchorView,
            preferredEdge: preferredEdge,
            activatesApplication: activatesApplication,
            makesKeyWindow: makesKeyWindow
        )
    }

    private func visibleMenuBarAnchor(
        preferredButton: NSStatusBarButton? = nil
    ) -> (
        button: NSStatusBarButton,
        screenRect: NSRect
    )? {
        guard isStatusItemVisible,
              let button = preferredButton ?? statusItem.button,
              let window = button.window else {
            return nil
        }
        let windowRect = button.convert(button.bounds, to: nil)
        return (button, window.convertToScreen(windowRect))
    }

    private func presentPopover(
        relativeTo rect: NSRect,
        of view: NSView,
        preferredEdge: NSRectEdge,
        activatesApplication: Bool = true,
        makesKeyWindow: Bool = true,
        dockInset: NSEdgeInsets = DockReveal.noInset,
        revealStyle: AnchoredStatusPanel.RevealStyle = .fade,
        presentedByHover: Bool = false,
        presentedFromDock: Bool = false,
        instancePanelMode: InstancePanelMode? = nil
    ) {
        hasPresentedPopover = true
        coldOpenPrewarmTask?.cancel()
        coldOpenPrewarmTask = nil
        coldOpenPrewarmExpiryTask?.cancel()
        coldOpenPrewarmExpiryTask = nil
        popoverPresentedByHover = presentedByHover
        isDockPresented = presentedFromDock
        cancelPopoverContentRelease()
        panelViewModel.setInstancePanelMode(instancePanelMode)
        if instancePanelMode == .detailOnly {
            panelViewModel.setDetailPresentation(.inline)
        }
        // A fresh presentation is not the tail of a mouse-down dismissal.
        reopenSuppression.reset()
        store.setPopoverVisible(true)
        // A new group presentation: the attached detail may choose its starting
        // alpha again, once, when it is placed below.
        detailPanel.beginDetailPresentation()
        // A retained route is lightweight. Re-enter its detail source before
        // installing or laying out content so the first frame uses fresh data.
        panelViewModel.start()
        panelViewModel.prepareForPresentation()
        installPopoverContentIfNeeded()
        // One bounded refresh per open covers a lost distributed notification
        // without any polling while the popover is closed.
        refreshInputSourceIfNeeded()
        // Only force-activate when the app is not already regular. A regular
        // app owns a Dock tile and real windows on a desktop Space (the Settings
        // or first-run window). Activating such an app from another app's
        // full-screen Space makes macOS restore that window, which switches away
        // from the full-screen Space; the app resigns active right after the
        // panel is presented and the panel dismisses itself (#183). The panel is
        // a non-activating NSPanel, so it still shows over the full-screen Space
        // and becomes key without activating the app. The Dock click path skips
        // activation for the same reason.
        let forcesApplicationActivation =
            activatesApplication && !isApplicationRegular()
        if forcesApplicationActivation {
            // A transient popover shown while the app is still inactive can be
            // dismissed again straight away. Status-item clicks come from the
            // system menu bar process, so the modern activate() can be ignored
            // by the user-activation policy.
            activatesApplicationForPopover()
        }
        // The background route must also survive the panel's own focus-loss
        // observers before the window is ordered in.
        let isBackgroundStatusPanel =
            backgroundUITesting.isEnabled && backgroundUITesting.opensStatusPanel
        popover.disablesDismissOnResignForTesting = isBackgroundStatusPanel || settings.keepsPanelOpenWhenOpeningSettings
        popover.disablesKeyWindowForTesting = isBackgroundStatusPanel
        popover.avoidsOrderFrontRegardlessForTesting = isBackgroundStatusPanel
        if isBackgroundStatusPanel {
            // Borderless, status-level NSPanels are skipped by some CU window
            // enumerators. Give the Debug test instance a standard AX window
            // identity and a normal window level so its existing controls stay
            // addressable. Release and normal presentation keep their defaults.
            popover.setAccessibilitySubrole(.standardWindow)
            popover.setAccessibilityTitle("Status Panel")
            popover.level = .normal
            popover.isFloatingPanel = false
            popover.collectionBehavior = [.ignoresCycle]
        }
        // Render the summary on the first frame when a restored detail will be
        // hosted beside it; a geometry fallback corrects this right after show.
        panelViewModel.setDetailPresentation(
            panelViewModel.isInstanceDetailOnly
                ? .inline
                : ((panelViewModel.requiresAlongsideDetail || settings.showsPanelDetailsAlongside)
                    ? .alongside : .inline)
        )
        // With the side detail visible, a summary frame animation would make
        // the detail chase it through layout notifications; use one shared fade
        // so the two windows stay in step (#355).
        let effectiveRevealStyle = Self.resolvedRevealStyle(
            revealStyle,
            sideDetailsEnabled: settings.showsPanelDetailsAlongside
                || panelViewModel.requiresAlongsideDetail,
            animation: settings.panelOpenAnimation
        )
        popover.show(
            relativeTo: rect,
            of: view,
            preferredEdge: preferredEdge,
            dockInset: dockInset,
            revealStyle: effectiveRevealStyle
        )
        // The popover's backing window only exists once it has been shown, and
        // without a Spaces behavior it stays on this app's desktop Space while
        // another app is full-screen.
        let popoverWindow = popover.contentViewController?.view.window
        popoverWindow?.enableDisplayOnFullScreenSpaces()
        installPopoverWindowFocusObservers(popoverWindow)
        syncDetailPresentation()
        refreshPanelHoverTracking()
        if makesKeyWindow {
            popoverWindow?.makeKey()
            // Do not focus the first row on open. With keyboard navigation enabled,
            // AppKit's initial key view drew a blue focus ring on the battery row
            // before the user touched the keyboard. Clearing the first responder
            // keeps Tab working: the window still hands the first Tab to the key
            // view loop, so the panel stays fully keyboard operable.
            popoverWindow?.makeFirstResponder(nil)
        }
        dockActivationLogger.notice(
            """
            Popover presented shown=\(self.popover.isShown) \
            key=\(popoverWindow?.isKeyWindow ?? false) \
            applicationActivation=\(forcesApplicationActivation ? "forced" : (activatesApplication ? "withheld-regular" : "skipped"), privacy: .public) \
            \(dockActivationFocusSnapshot(window: popoverWindow), privacy: .public)
            """
        )
        // A background test instance must not close on the user's global clicks
        // or consume their scroll wheel.
        if !(backgroundUITesting.isEnabled && backgroundUITesting.opensStatusPanel) {
            installPopoverDismissMonitor()
            installVolumeScrollMonitor()
        }
    }

    private func observeApplicationFocusChanges() {
        let center = NotificationCenter.default
        center.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                dockActivationLogger.notice(
                    """
                    Application became active popoverShown=\(self.popover.isShown) \
                    \(dockActivationFocusSnapshot(window: self.popover.contentViewController?.view.window), privacy: .public)
                    """
                )
            }
            .store(in: &applicationFocusCancellables)

        center.publisher(for: NSApplication.didResignActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                dockActivationLogger.notice(
                    """
                    Application resigned active popoverShown=\(self.popover.isShown) \
                    \(dockActivationFocusSnapshot(window: self.popover.contentViewController?.view.window), privacy: .public)
                    """
                )
            }
            .store(in: &applicationFocusCancellables)
    }

    /// The panel is a non-activating borderless `NSPanel`, so clicking another of
    /// this app's windows (the Settings window that was already key before the
    /// panel opened) never reaches `addGlobalMonitorForEvents`, which only sees
    /// events outside the app. Without this, the panel stays on top of Settings
    /// (issue #267). An `NSPopover` would close by itself here because it tracks
    /// its own window; a custom panel must react to the key/main handoff.
    private func observeAppWindowFrontmostChanges() {
        let center = NotificationCenter.default
        let policy = PanelFocusDismissPolicy()
        // AppKit posts these window notifications synchronously on the main
        // thread. Handle them synchronously so a run-loop hop cannot deliver a
        // stale key change after the panel has re-keyed itself and close it
        // spuriously (e.g. when app activation keys Settings just before the
        // panel is ordered in).
        let handle: (Notification) -> Void = { [weak self] notification in
            MainActor.assumeIsolated {
                self?.dismissPanelIfExternalWindowCameForward(notification, policy: policy)
            }
        }
        center.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink(receiveValue: handle)
            .store(in: &appWindowFrontmostCancellables)
        center.publisher(for: NSWindow.didBecomeMainNotification)
            .sink(receiveValue: handle)
            .store(in: &appWindowFrontmostCancellables)
    }

    /// Closes the panel when a real, independent window (Settings) is brought to
    /// the front. This mirrors the app's existing close paths so focus falls on
    /// the clicked window without activating the app or stealing focus.
    private func dismissPanelIfExternalWindowCameForward(
        _ notification: Notification,
        policy: PanelFocusDismissPolicy
    ) {
        guard popover.isShown, !isPopoverClosing,
              // The Debug background-testing route intentionally keeps the panel
              // up while the user works; it must not be closed by a focus change.
              !popover.disablesDismissOnResignForTesting,
              let candidateWindow = notification.object as? NSWindow else { return }
        let panelWindow = popover.contentViewController?.view.window
        let candidate = PanelFocusDismissPolicy.FocusedWindow(
            isPanel: candidateWindow === panelWindow || candidateWindow === detailPanel,
            isVisible: candidateWindow.isVisible,
            level: candidateWindow.level,
            hasSheetParent: candidateWindow.sheetParent != nil,
            hasParent: candidateWindow.parent != nil
        )
        guard policy.shouldDismiss(for: candidate) else { return }
        popover.performClose(nil)
    }

    private func installPopoverWindowFocusObservers(_ window: NSWindow?) {
        popoverWindowFocusCancellables.removeAll()
        guard let window else { return }
        let center = NotificationCenter.default

        center.publisher(for: NSWindow.didBecomeKeyNotification, object: window)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                dockActivationLogger.notice(
                    """
                    Popover window became key popoverVisible=\(self.store.isPopoverVisible) \
                    \(dockActivationFocusSnapshot(window: window), privacy: .public)
                    """
                )
            }
            .store(in: &popoverWindowFocusCancellables)

        center.publisher(for: NSWindow.didResignKeyNotification, object: window)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                dockActivationLogger.notice(
                    """
                    Popover window resigned key popoverVisible=\(self.store.isPopoverVisible) \
                    \(dockActivationFocusSnapshot(window: window), privacy: .public)
                    """
                )
            }
            .store(in: &popoverWindowFocusCancellables)
    }

    private func closePopover() {
        guard !isPopoverClosing else { return }
        isPopoverClosing = true
        PersonalActions.shared.stopKeyboardCleaning()
        presentedInstanceID = nil
        // Whole-group close keeps the route so the reopen preference can restore
        // it; the detail window must go first so focus never lands on it.
        if detailPanel.isShown {
            rememberDetailHeight()
            isDetailPanelClosing = true
            detailPanel.performClose(nil)
            isDetailPanelClosing = false
        }
        popover.performClose(nil)
        // The panel's close is synchronous. If it was already off screen the
        // panel intentionally posts no close callback, so never leave the gate
        // stuck closed for the next shortcut/toggle.
        if !popover.isShown {
            isPopoverClosing = false
        }
    }

    /// The Dock icon has no public frame, but the click happens on the icon, so
    /// a tiny invisible window at the click point anchors the popover there.
    private func dockAnchor(at point: NSPoint) -> (
        view: NSView,
        preferredEdge: NSRectEdge,
        dockInset: NSEdgeInsets
    ) {
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        // A collapsed Dock no longer shrinks visibleFrame, so resolve() cannot
        // tell its orientation; fall back to the pointer's nearest edge first.
        let placement = screen.map {
            DockReveal.collapsedPlacement(
                screenFrame: $0.frame,
                visibleFrame: $0.visibleFrame,
                pointer: point
            ) ?? DockPlacement.resolve(screenFrame: $0.frame, visibleFrame: $0.visibleFrame)
        } ?? .bottom
        let anchor = DockPopoverAnchor.make(
            clickPoint: point,
            tileSize: NSApplication.shared.dockTile.size,
            placement: placement
        )
        // Leave room for the revealed Dock so the panel cannot overlap it when
        // the Dock is set to auto-hide (#229). A visible Dock needs no inset.
        let dockInset = screen.map {
            DockReveal.inset(
                screenFrame: $0.frame,
                visibleFrame: $0.visibleFrame,
                pointer: point
            )
        } ?? DockReveal.noInset
        // Attach the panel to the Dock's inner edge rather than to the click
        // point plus half a tile. The tile-based raise made the gap grow with
        // where on the icon the click landed and with the tile size, leaving the
        // panel noticeably far from the Dock (#229 follow-up).
        var origin = anchor.origin
        if let screen {
            let edge = DockReveal.dockEdge(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame,
                placement: placement
            )
            switch placement {
            case .bottom:
                origin.y = edge
            case .left, .right:
                origin.x = edge
            }
        }
        return (
            popoverAnchorView(at: origin),
            anchor.preferredEdge,
            dockInset
        )
    }

    private func popoverAnchorView(at origin: NSPoint) -> NSView {
        let window: NSWindow
        if let popoverAnchorWindow {
            window = popoverAnchorWindow
        } else {
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
            popoverAnchorWindow = window
        }

        window.setFrameOrigin(origin)
        window.orderFront(nil)
        return window.contentView ?? window.contentViewController?.view ?? NSView()
    }

    private func releasePopoverAnchorWindow() {
        guard let popoverAnchorWindow else { return }
        popoverAnchorWindow.orderOut(nil)
        popoverAnchorWindow.close()
        self.popoverAnchorWindow = nil
    }

    private func installPopoverDismissMonitor() {
        removePopoverDismissMonitor()
        popoverDismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            // Read the pointer synchronously: the event is non-Sendable and the
            // pointer may move before the main-actor hop runs.
            let clickLocation = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                guard let self else { return }
                let policy = PopoverDismissalPolicy(
                    statusItemFrame: self.statusItemButtonScreenFrame(),
                    instanceFrames: (self.menuBarInstanceHoverProvider?() ?? []).map(\.frame),
                    panelFrames: self.panelWindowFrames
                )
                // A click on the status item is the item's own toggle, not an
                // outside click. Dismissing here would close on mouse-down and
                // the item's mouse-up toggle would reopen it (issue #224).
                guard policy.shouldDismiss(at: clickLocation) else { return }
                // Even when the geometry check cannot recognise the item (some
                // multi-display / OS setups), remember that this mouse-down
                // closed the panel so the same click's mouse-up will not reopen
                // it (issue #224 follow-up 2).
                self.reopenSuppression.recordClose(at: Date(), mouseButtonDown: true)
                self.popover.performClose(nil)
            }
        }
    }

    /// Every visible panel of the group, in screen coordinates. A click inside
    /// any of them belongs to the group rather than to an outside app.
    private var panelWindowFrames: [NSRect] {
        var frames: [NSRect] = []
        if popover.isShown { frames.append(popover.frame) }
        if detailPanel.isShown { frames.append(detailPanel.frame) }
        return frames
    }

    /// The status item button's rectangle in screen coordinates, when the item
    /// is visible. Used to tell a click on the item (its own toggle) from an
    /// outside click that should dismiss the panel (issue #224).
    private func statusItemButtonScreenFrame() -> NSRect? {
        guard isStatusItemVisible,
              let button = statusItem.button,
              let window = button.window else {
            return nil
        }
        let rectInWindow = button.convert(button.bounds, to: nil)
        return window.convertToScreen(rectInWindow)
    }

    private func removePopoverDismissMonitor() {
        guard let popoverDismissMonitor else { return }
        NSEvent.removeMonitor(popoverDismissMonitor)
        self.popoverDismissMonitor = nil
    }

    private func installVolumeScrollMonitor() {
        removeVolumeScrollMonitor()
        volumeScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // Local event monitors run on the main thread. Keep the non-Sendable
            // event inside this synchronous callback while hopping isolation.
            let boxedEvent = UncheckedSendableNSEvent(event: event)
            let shouldConsume = MainActor.assumeIsolated {
                self?.shouldConsumeVolumeScrollWheel(boxedEvent.event) ?? false
            }
            return shouldConsume ? nil : event
        }
        sliderSelectionDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            let boxedEvent = UncheckedSendableNSEvent(event: event)
            MainActor.assumeIsolated {
                self?.handleSliderSelectionDismissEvent(boxedEvent.event)
            }
            return event
        }
    }

    private func removeVolumeScrollMonitor() {
        if let volumeScrollMonitor {
            NSEvent.removeMonitor(volumeScrollMonitor)
            self.volumeScrollMonitor = nil
        }
        if let sliderSelectionDismissMonitor {
            NSEvent.removeMonitor(sliderSelectionDismissMonitor)
            self.sliderSelectionDismissMonitor = nil
        }
        popoverScrollTargets.clearSelection()
        resetVolumeScrollSession()
    }

    private func handleSliderSelectionDismissEvent(_ event: NSEvent) {
        guard let selected = popoverScrollTargets.selectedTarget else { return }
        if event.type == .keyDown {
            if event.keyCode == 53 { // Escape
                popoverScrollTargets.clearSelection()
            }
            return
        }
        let panelWindow = popover.contentViewController?.view.window
        guard event.window === panelWindow else {
            popoverScrollTargets.clearSelection()
            return
        }
        let clickedTarget = popoverScrollTargets.target(at: event.locationInWindow, in: panelWindow)
        if clickedTarget != selected {
            popoverScrollTargets.clearSelection()
        }
    }

    private func shouldConsumeVolumeScrollWheel(_ event: NSEvent) -> Bool {
        let panelWindow = popover.contentViewController?.view.window
        let isPanelWindow = event.window === panelWindow
        let point = event.locationInWindow
        let target = isPanelWindow
            ? popoverScrollTargets.target(at: point, in: event.window)
            : nil
        let hit = isPanelWindow ? event.window?.contentView?.hitTest(point) : nil
        let overScrollView = isPanelWindow && isPointerOverScrollableScrollView(event)
        let pageOverflows = isPanelWindow && panelPageOverflows()

        let consumed = decideVolumeWheel(
            event,
            isPanelWindow: isPanelWindow,
            target: target,
            hit: hit,
            overScrollView: overScrollView,
            pageOverflows: pageOverflows
        )
        return consumed
    }

    private func decideVolumeWheel(
        _ event: NSEvent,
        isPanelWindow: Bool,
        target: PanelLevelScrollTarget?,
        hit: NSView?,
        overScrollView: Bool,
        pageOverflows: Bool
    ) -> Bool {
        guard isPanelWindow else { return false }

        // 1. The registered slider directly under the pointer owns the wheel,
        //    before any scroll view or the panel-wide fallback (issue #256).
        //    With wheel slider adjustment off, the event stays with the panel's
        //    scroll view instead (issue #417).
        if settings.popupPanelSliderScrollTrigger.requiresClickToSelect,
           let selected = popoverScrollTargets.selectedTarget,
           target != selected {
            popoverScrollTargets.clearSelection()
        }
        switch PanelScrollSliderRouting.decision(
            target: target,
            wheelAdjustsSliders: settings.popupPanelScrollWheelAdjustsSliders,
            trigger: settings.popupPanelSliderScrollTrigger,
            selectedTarget: popoverScrollTargets.selectedTarget
        ) {
        case .adjust(let target):
            return consumeScroll(target: target, event: event)
        case .scrollPanel:
            return false
        case .notOverSlider:
            break
        }

        // 1b. A control that handles the wheel itself (e.g. the compact Adaptive
        //     strength bar) keeps the event, so the panel-wide volume fallback
        //     never turns its scroll into a volume change.
        if let hit, hit.handlesScrollWheelItself {
            return false
        }

        // 2. A page that overflows owns the wheel everywhere over the panel, not
        //    only under the pointer. Between rows the pointer can miss the
        //    scroll view in hit testing, and consuming the gesture as a volume
        //    step left the page visibly unscrollable.
        if pageOverflows { return false }

        // 3. A scrollable scroll view under the pointer owns the wheel.
        if overScrollView { return false }

        // 3. Opt-in summary-page fallback to the output volume. Sliders were
        //    handled above; detail pages never change volume (issue #324).
        guard PanelScrollVolumeFallback.allows(
            panelScrollEnabled: settings.popupPanelScrollAdjustsVolume,
            route: panelViewModel.route,
            isVolumeControlAvailable: store.isVolumeControlAvailable,
            canAdjustVolume: panelViewModel.volume.canAdjust
        ) else {
            return false
        }
        return consumeVolume(event: event, allowsHorizontal: false)
    }

    /// Routes a wheel event to the slider directly under the pointer.
    private func consumeScroll(
        target: PanelLevelScrollTarget,
        event: NSEvent
    ) -> Bool {
        switch target {
        case .volume:
            guard store.isVolumeControlAvailable, panelViewModel.volume.canAdjust else {
                return true // consume so the wheel does not scroll underneath
            }
            return consumeVolume(event: event, allowsHorizontal: true)
        case .brightness(let displayID):
            // Sliders own the wheel wherever they are; the scope setting only
            // decides whether empty panel areas also adjust the output volume.
            return consumeBrightness(displayID: displayID, event: event)
        case .audioInput:
            return consumeAudioInput(event: event)
        }
    }

    private func consumeAudioInput(event: NSEvent) -> Bool {
        let inputState = panelViewModel.audioInput
        guard inputState.canAdjust, let fallback = inputState.scalar else {
            return true // registered but not adjustable: consume, do not change volume
        }
        guard event.momentumPhase.isEmpty else { return true }

        guard let currentScalar = audioInputScrollSession.scalar(
            at: event.timestamp,
            displayID: "audio-input",
            fallback: fallback
        ) else { return false }
        let delta = volumeScrollAdjustment.levelDelta(
            deltaX: Double(event.scrollingDeltaX),
            deltaY: Double(event.scrollingDeltaY),
            isPrecise: event.hasPreciseScrollingDeltas,
            isDirectionInverted: event.isDirectionInvertedFromDevice,
            timestamp: event.timestamp,
            target: .audioInput,
            settings: settings
        )
        guard let delta else { return true }

        let nextScalar = audioInputScrollSession.applying(delta: delta, to: currentScalar)
        store.setInputScalar(nextScalar)
        return true
    }

    private func consumeBrightness(displayID: String, event: NSEvent) -> Bool {
        guard let row = panelViewModel.brightness.rows.first(where: { $0.id == displayID }),
              row.canAdjust,
              let fallback = row.scalar else {
            return true // registered but not adjustable: consume, do not change volume
        }
        guard event.momentumPhase.isEmpty else { return true }

        guard let currentScalar = brightnessScrollSession.scalar(
            at: event.timestamp,
            displayID: displayID,
            fallback: fallback
        ) else { return false }
        let delta = volumeScrollAdjustment.levelDelta(
            deltaX: Double(event.scrollingDeltaX),
            deltaY: Double(event.scrollingDeltaY),
            isPrecise: event.hasPreciseScrollingDeltas,
            isDirectionInverted: event.isDirectionInvertedFromDevice,
            timestamp: event.timestamp,
            target: .brightness(displayID: displayID),
            settings: settings
        )
        guard let delta else { return true }

        let nextScalar = brightnessScrollSession.applying(delta: delta, to: currentScalar)
        store.setBrightness(nextScalar, forDisplayID: displayID)
        return true
    }

    private func consumeVolume(event: NSEvent, allowsHorizontal: Bool) -> Bool {
        let volumeState = panelViewModel.volume
        guard event.window === popover.contentViewController?.view.window,
              store.isVolumeControlAvailable,
              volumeState.canAdjust else {
            return false
        }
        // The panel-wide fallback only owns vertical scrolling; a horizontal
        // gesture outside a slider must pass through instead of being swallowed.
        if !allowsHorizontal,
           abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            return false
        }
        guard event.momentumPhase.isEmpty else { return true }

        guard let currentScalar = volumeScrollSession.scalar(
            at: event.timestamp,
            identity: volumeState.interactionIdentity,
            fallback: volumeState.scalar
        ) else {
            return false
        }
        let delta = volumeScrollAdjustment.levelDelta(
            deltaX: allowsHorizontal ? Double(event.scrollingDeltaX) : 0,
            deltaY: Double(event.scrollingDeltaY),
            isPrecise: event.hasPreciseScrollingDeltas,
            isDirectionInverted: event.isDirectionInvertedFromDevice,
            timestamp: event.timestamp,
            target: .volume,
            settings: settings
        )
        guard let delta else { return true }

        let nextScalar = volumeScrollSession.applying(
            delta: delta,
            to: currentScalar
        )
        // Publish this wheel step on the current runloop instead of waiting for
        // the drag coalescer, so the row tracks the wheel without a visible lag.
        panelViewModel.beginWheelVolumeAdjustment()
        if volumeScrollSession.shouldUnmute(
            in: volumeState,
            isIncreasing: delta > 0
        ) {
            store.toggleMute()
        }
        store.setVolume(nextScalar)
        panelViewModel.endWheelVolumeAdjustment()
        return true
    }

    /// Whether the pointer sits over a scroll view that can actually scroll
    /// right now.
    ///
    /// The panel's own outer scroll view (#237) is always present, but a
    /// scroll view with nothing to scroll must not
    /// swallow the wheel: on a short panel the wheel still adjusts the volume
    /// (issue #22), exactly as it did before the panel could scroll.
    private func isPointerOverScrollableScrollView(_ event: NSEvent) -> Bool {
        guard let rootView = popover.contentViewController?.view else { return false }
        return PanelScrollHitTesting.pointerIsOverScrollableScrollView(
            at: rootView.convert(event.locationInWindow, from: nil),
            in: rootView
        )
    }

    /// Whether the panel's one scroll surface has content below the fold,
    /// independent of where the pointer is.
    private func panelPageOverflows() -> Bool {
        guard let rootView = popover.contentViewController?.view else { return false }
        return PanelScrollHitTesting.panelHasOverflowingScrollView(in: rootView)
    }

    private func resetVolumeScrollSession() {
        volumeScrollSession.reset()
        brightnessScrollSession.reset()
        audioInputScrollSession.reset()
    }

    private func handlePanelDidClose() {
        PersonalActions.shared.stopKeyboardCleaning()
        // Any path that closes the summary also takes the attached detail with
        // it, without letting the detail close clear the remembered route.
        if detailPanel.isShown {
            rememberDetailHeight()
            isDetailPanelClosing = true
            detailPanel.performClose(nil)
            isDetailPanelClosing = false
        }
        // A close while a mouse button is held is a mouse-down dismissal (the
        // outside-click monitor or a focus-loss close during the press). The
        // same click's mouse-up must not reopen the panel (issue #224 follow-up
        // 2). The item's own toggle closes on mouse-up, so it is not recorded.
        reopenSuppression.recordClose(
            at: Date(),
            mouseButtonDown: NSEvent.pressedMouseButtons != 0
        )
        let popoverWindow = popover.contentViewController?.view.window
        dockActivationLogger.notice(
            """
            Popover closed appActive=\(NSApp.isActive) \
            \(dockActivationFocusSnapshot(window: popoverWindow), privacy: .public)
            """
        )
        popoverWindowFocusCancellables.removeAll()
        isPopoverClosing = false
        popoverPresentedByHover = false
        cancelHoverTransition()
        removePanelHoverTracking()
        removePopoverDismissMonitor()
        removeVolumeScrollMonitor()
        if backgroundUITesting.isEnabled && backgroundUITesting.opensStatusPanel {
            popover.level = .statusBar
            popover.isFloatingPanel = true
            popover.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        }
        releasePopoverAnchorWindow()
        // The route survives as a few bytes, but detail views and collectors do
        // not. Sample both owners before closing deactivates the collectors.
        let hadOpenDetails = panelViewModel.isShowingDetailPage
            || store.hasOpenPopoverPanel
        store.setPopoverVisible(false)
        store.closePopoverDetails()
        // Listening to store publishers is not free and none of their values can
        // be drawn while the popover is closed. Stop here rather than waiting for
        // the five-second hosting retention window.
        panelViewModel.stop()
        if hadOpenDetails {
            invalidatePopoverContentReleaseTask()
            releasePopoverContentIfPresent()
        } else {
            schedulePopoverContentRelease()
        }
    }

    /// Keeping the built content for a while makes rapid reopen cheap; releasing
    /// it later keeps idle memory low.
    private func schedulePopoverContentRelease() {
        cancelPopoverContentRelease()
        let delay = Self.popoverContentReleaseDelay
        popoverContentGeneration &+= 1
        let generation = popoverContentGeneration
        let sleeper = popoverContentReleaseSleeper
        popoverContentReleaseTask = Task { @MainActor [weak self] in
            do {
                try await sleeper(.seconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let self,
                  popoverContentGeneration == generation,
                  !popover.isShown else {
                return
            }
            popoverContentReleaseTask = nil
            releasePopoverContentIfPresent()
        }
    }

    func trimForMemoryPressure() {
        chargingFrameCache.trimForMemoryPressure()
        resetGroupInkCache()
        guard !popover.isShown else { return }
        releasePopoverAnchorWindow()
        releasePopoverContentIfPresent()
    }

    private func cancelPopoverContentRelease() {
        invalidatePopoverContentReleaseTask()
    }

    private func invalidatePopoverContentReleaseTask() {
        popoverContentGeneration &+= 1
        popoverContentReleaseTask?.cancel()
        popoverContentReleaseTask = nil
    }

    /// The only teardown entry point. Releasing Task 2's inactive presentation
    /// state is idempotent and runs even when another owner already cleared
    /// `contentViewController`; only that presence transition ends content
    /// ownership and invokes the callback.
    private func releasePopoverContentIfPresent() {
        invalidatePopoverContentReleaseTask()
        let endedContentOwnership = popover.contentViewController != nil
        if endedContentOwnership {
            popover.contentViewController = nil
        }
        panelViewModel.stop()
        panelViewModel.releaseInactivePresentationState()
        releaseDetailContentIfPresent()
        if endedContentOwnership {
            onPopoverContentReleased?()
        }
    }

    /// Releases the attached detail window's SwiftUI root while it is hidden.
    ///
    /// The detail window is built lazily and shares `panelViewModel`, so leaving
    /// its hosting view installed keeps a second SwiftUI hierarchy observing
    /// every hardware and status update — a hidden view graph that costs both
    /// memory and idle CPU. Reopening rebuilds it through
    /// `installDetailContentIfNeeded`.
    private func releaseDetailContentIfPresent() {
        guard !detailPanel.isShown, detailPanel.contentViewController != nil else { return }
        detailPanel.contentViewController = nil
    }

    /// The backing scale a menu-bar raster should be drawn at, plus whether
    /// that scale is the real one.
    struct BackingScaleResolution: Equatable {
        let scale: CGFloat
        let isFinal: Bool
    }

    /// Resolves the raster scale from the window the button actually lives in.
    ///
    /// `NSStatusBarButton` has no window until AppKit places the item on a menu
    /// bar, so the first presentation of a freshly shown item can only guess.
    /// The guess is the main screen's scale, which is wrong on a secondary
    /// display; `isFinal == false` tells the caller not to cache it, so the next
    /// presentation re-rasterizes at the window's own scale. No timer and no
    /// screen observer: correction rides on whichever presentation comes next.
    static func resolveBackingScale(
        windowScale: CGFloat?,
        mainScreenScale: CGFloat?
    ) -> BackingScaleResolution {
        if let windowScale, windowScale > 0, windowScale.isFinite {
            return BackingScaleResolution(scale: windowScale, isFinal: true)
        }
        if let mainScreenScale, mainScreenScale > 0, mainScreenScale.isFinite {
            return BackingScaleResolution(scale: mainScreenScale, isFinal: false)
        }
        return BackingScaleResolution(scale: 1, isFinal: false)
    }

    /// Everything one menu-bar presentation needs. The static key deliberately
    /// carries no animation phase, so a 20-Hz tick can never invalidate the
    /// template base.
    private struct PresentationContext {
        let button: NSStatusBarButton
        let scene: IconSceneState
        let iconSize: CGFloat
        let backingScale: CGFloat
        let appearance: NSAppearance
        let staticKey: StatusBarRenderKey
    }

    /// The one presentation entry point, for both a scene change and a clock
    /// tick. The static half runs only when the phase-free key changed; the
    /// overlay half runs per call and is a no-op for a repeated frame.
    private func presentMenuBar(phase: ChargingEffectPhase?) {
        guard !isDefaultGroupHosted,
              isMainIconRequestedVisible,
              let button = statusItem.button else { return }

        var scene = (latestIconOutput.menuBarTestScene ?? latestIconOutput.scene)
            .withChargingEffectEnabled(isMenuBarChargingEffectEnabled)
        var iconSize = latestIconOutput.menuBarSize
        var effectivePhase = isMenuBarChargingEffectEnabled ? phase : nil
        var forcesSplitPresentation = false
        #if DEBUG
        if let request = alignmentDiagnostics?.request {
            scene = request.scene
            iconSize = request.size
            effectivePhase = request.animated ? ChargingEffectPhase(step: request.phaseStep, stepsPerCycle: 40, kind: .steady) : nil
            forcesSplitPresentation = true
        }
        #endif
        guard iconSize.isFinite, iconSize > 0 else { return }

        let scaleResolution = Self.resolveBackingScale(
            windowScale: button.window?.backingScaleFactor,
            mainScreenScale: NSScreen.main?.backingScaleFactor
        )
        let backingScale = scaleResolution.scale
        let appearance = appearanceProvider?() ?? button.effectiveAppearance
        #if DEBUG
        if let diagnostics = alignmentDiagnostics {
            // One deferred observation per explicit fixture request/presentation;
            // wait for AppKit's image-driven button resize, without polling.
            DispatchQueue.main.async { [weak self, weak button] in
                guard let self, let button else { return }
                diagnostics.write(button: button, scale: backingScale, size: iconSize,
                                  overlayFrame: self.animationLayerPresenter.frameForDiagnostics,
                                  statusItemLength: self.statusItem.length,
                                  overlayContentsScale: self.animationLayerPresenter.contentsScaleForDiagnostics)
            }
        }
        #endif
        let staticKey = StatusBarRenderKey(
            scene: scene,
            iconSize: iconSize,
            backingScale: backingScale,
            appearanceName: appearance.name.rawValue,
            phase: nil
        )

        if renderCache.needsRender(staticKey), provisionalStaticKey != staticKey {
            guard let base = staticBaseImage(
                scene: scene,
                iconSize: iconSize,
                backingScale: backingScale,
                appearance: appearance
            ) else {
                // Keep the icon that is already on screen; the next scene or
                // tick retries the same key because the cache stays invalid.
                return
            }
            let buttonImage: NSImage
            if scene.chromaticRegions.isEmpty && !forcesSplitPresentation {
                buttonImage = base
            } else {
                guard let placeholder = StatusIconRenderer.transparentMenuBarImage(
                    size: CGFloat(iconSize),
                    scale: backingScale,
                    menuBarHeight: StatusIconRenderer.currentMenuBarHeight()
                ) else { return }
                buttonImage = placeholder
            }
            presentBase(base, buttonImage: buttonImage, in: button)
            staticBase = base
            staticButtonImage = buttonImage
            staticOverlay = nil
            staticOverlayIsPending = true
            baseIsCustomRaster = false
            if scaleResolution.isFinal {
                renderCache.recordSuccessfulRender(staticKey)
                provisionalStaticKey = nil
            } else {
                // Drawn from a main-screen guess. Remember it so this key is not
                // rasterized twice, but keep it out of the cache: the next
                // presentation with a real window scale builds a different key
                // and therefore draws again, at the scale the button really has.
                provisionalStaticKey = staticKey
            }
            renderCounters.staticPresentations += 1
            didPresentStaticContent?()
        }

        let context = PresentationContext(
            button: button,
            scene: scene,
            iconSize: CGFloat(iconSize),
            backingScale: backingScale,
            appearance: appearance,
            staticKey: staticKey
        )

        guard let effectivePhase else {
            presentStaticOverlay(in: context)
            return
        }
        presentAnimationPhase(effectivePhase, in: context)
    }

    /// The template base. `nil` means the whole static presentation is left as
    /// it is, so a transient rasterization failure cannot blank the icon.
    private func staticBaseImage(
        scene: IconSceneState,
        iconSize: Double,
        backingScale: CGFloat,
        appearance: NSAppearance
    ) -> NSImage? {
        renderCounters.templateBaseRasters += 1
        // `nil` keeps the icon that is already on screen: a later state change
        // retries the same key because the render cache stays invalid.
        return renderMenuBarBase(scene, iconSize, backingScale, appearance)
    }

    private func presentBase(
        _ base: NSImage,
        buttonImage: NSImage,
        in button: NSStatusBarButton
    ) {
        button.image = buttonImage
        renderCounters.buttonImageAssignments += 1
        if buttonImage === base {
            templateImagePresenter.clear()
        } else {
            // A non-template footprint lets the colored layer inherit inactive
            // display styling. The separate template still re-tints live (#112).
            templateImagePresenter.display(base, in: button, contentSize: buttonImage.size)
        }
    }

    /// The resting overlay: the scene's status colours at their idle values.
    /// Rendered on demand so an animating 20-Hz tick never rasterizes it, and
    /// kept for as long as the static key is on screen.
    private func presentStaticOverlay(in context: PresentationContext) {
        if staticOverlayIsPending {
            staticOverlay = renderMenuBarOverlay(
                context.scene,
                Double(context.iconSize),
                context.backingScale,
                context.appearance,
                nil
            )
            renderCounters.overlayRasters += 1
            // A failed raster stays pending so the next presentation retries it
            // instead of leaving the icon on the custom fallback forever.
            staticOverlayIsPending = staticOverlay == nil
        }

        if let staticOverlay {
            presentOverlayFrame(staticOverlay, in: context)
            // Steady frames belong to a phase that is no longer playing.
            chargingFrameCache.reset()
            return
        }

        guard !context.scene.chromaticRegions.isEmpty else {
            // A monochrome scene draws entirely in the template base.
            clearAnimationPresentation()
            return
        }
        installFallbackRaster(phase: nil, in: context)
    }

    /// A burst draws one overlay per tick; a steady tick reuses the frame set the
    /// cache built once for this icon state.
    private func presentAnimationPhase(
        _ phase: ChargingEffectPhase,
        in context: PresentationContext
    ) {
        guard !context.scene.chromaticRegions.isEmpty else {
            // Nothing in this scene can animate — the template base is the whole
            // icon — so there is no frame worth producing.
            clearAnimationPresentation()
            return
        }
        switch phase.kind {
        case .steady:
            let frame = chargingFrameCache.image(
                for: phase,
                key: context.staticKey,
                backingScale: context.backingScale,
                renderFrame: { framePhase in
                    renderMenuBarOverlay(
                        context.scene,
                        Double(context.iconSize),
                        context.backingScale,
                        context.appearance,
                        framePhase
                    )
                }
            )
            guard let frame else {
                installFallbackRaster(phase: phase, in: context)
                return
            }
            presentOverlayFrame(frame, in: context)
        case .burst:
            guard let overlay = renderMenuBarOverlay(
                context.scene,
                Double(context.iconSize),
                context.backingScale,
                context.appearance,
                phase
            ) else {
                installFallbackRaster(phase: phase, in: context)
                return
            }
            renderCounters.overlayRasters += 1
            presentOverlayFrame(overlay, in: context)
        }
    }

    private func clearAnimationPresentation() {
        chargingFrameCache.reset()
        animationLayerPresenter.clear()
    }

    private func resetStaticPresentation() {
        renderCache = StatusBarRenderCache()
        templateImagePresenter.clear()
        staticBase = nil
        staticButtonImage = nil
        provisionalStaticKey = nil
        staticOverlay = nil
        staticOverlayIsPending = false
        baseIsCustomRaster = false
    }

    /// Draws the chromatic overlay above the independent template primitives.
    private func presentOverlayFrame(
        _ image: CGImage,
        in context: PresentationContext
    ) {
        guard animationLayerPresenter.display(
            image,
            in: context.button,
            // Match the padded menu-bar raster both halves share: the base
            // and the chromatic overlay are nudged up together, and neither
            // is re-sampled or clipped.
            contentSize: StatusIconRenderer.menuBarPresentationSize(
                for: context.iconSize,
                menuBarHeight: StatusIconRenderer.currentMenuBarHeight()
            ),
            backingScale: context.backingScale
        ) != nil else {
            animationLayerPresenter.clear()
            return
        }
        // Restore the independent template and button footprint only after a
        // usable overlay exists. Persistent raster failures stay on the single
        // fallback raster instead of recreating this view on every tick.
        if baseIsCustomRaster, let staticBase, let staticButtonImage {
            presentBase(staticBase, buttonImage: staticButtonImage, in: context.button)
            baseIsCustomRaster = false
        }
        renderCounters.framesPresented += 1
    }

    /// No overlay frame could be produced at all. One custom raster keeps the
    /// status colours visible even though the system can no longer re-tint it;
    /// the next successful tick restores the template base.
    private func installFallbackRaster(
        phase: ChargingEffectPhase?,
        in context: PresentationContext
    ) {
        animationLayerPresenter.clear()
        guard let image = StatusIconRenderer.menuBarImage(
            scene: context.scene,
            size: context.iconSize,
            scale: context.backingScale,
            appearance: context.appearance,
            phase: phase,
            menuBarHeight: StatusIconRenderer.currentMenuBarHeight()
        ) else {
            return
        }
        templateImagePresenter.clear()
        context.button.image = image
        baseIsCustomRaster = true
        renderCounters.buttonImageAssignments += 1
        renderCounters.fallbackRasters += 1
    }

    /// Clock-driven frames bypass the status/setting coalescer; the menu-bar key
    /// includes every phase so the 20-fps stream cannot be deduplicated as static.
    private func renderAnimationPhase(_ phase: ChargingEffectPhase?) {
        currentChargingEffectPhase = phase
        applyIconRenderCadence()
        presentMenuBar(phase: phase)
    }

    /// Keeps the static icon on the user's UI refresh interval while the
    /// charging effect is not presenting frames. An active animation keeps the
    /// 20-fps floor so the effect never slows to the data cadence.
    private func applyIconRenderCadence() {
        let animating = isMenuBarChargingEffectEnabled && currentChargingEffectPhase != nil
        let floor = animating
            ? IconRenderCoalescer.defaultMinimumInterval
            : max(IconRenderCoalescer.defaultMinimumInterval,
                  TimeInterval(settings.hardwareUIRefreshIntervalSeconds))
        renderCoalescer.setMinimumInterval(floor)
    }

    /// The status, the appearance, and the window's effective appearance all feed
    /// one cached render, so the newest state wins over a redraw that is still
    /// waiting out the coalescing interval.
    private func renderLatestScene() {
        if isDisplayAsleep {
            let now = Date()
            if let lastAsleepRenderAt,
               now.timeIntervalSince(lastAsleepRenderAt) < Self.asleepRenderInterval {
                return
            }
            lastAsleepRenderAt = now
        } else {
            lastAsleepRenderAt = nil
        }
        if isDefaultGroupHosted {
            if isMainIconRequestedVisible {
                defaultGroupMainIconDidChange?()
            }
            return
        }
        presentMenuBar(phase: currentChargingEffectPhase)
    }

    /// Applies the newest status to the button's accessibility element.
    ///
    /// Both upstreams can emit several values in one turn. One in-flight task
    /// that reads the state when it runs keeps the element in step with the
    /// newest truth; queueing a task per emission instead would let each one
    /// apply the snapshot it captured, and the last to run would be the
    /// authority regardless of which value was newest.
    private func scheduleAccessibilityUpdate() {
        guard accessibilityUpdateTask == nil else { return }
        accessibilityUpdateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            accessibilityUpdateTask = nil
            updateAccessibility(
                snapshot: store.snapshot,
                language: localization.resolvedLanguage
            )
        }
    }

    private func updateAccessibility(snapshot: StatusSnapshot, language: AppLanguage) {
        let key = StatusBarAccessibilityKey(snapshot: snapshot, language: language)
        guard key != accessibilityKey else { return }
        accessibilityKey = key
        guard let button = statusItem.button else { return }
        button.setAccessibilityLabel(AccessibilityPresentation.statusItemLabel)
        let value = AccessibilityPresentation.statusItemValue(snapshot, localization: localization)
        button.setAccessibilityValue(value)
        accessibilityValueDidChange(value)
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    @objc private func handleOpenSettings() {
        if settings.keepsPanelOpenWhenOpeningSettings {
            // Keep the panel alive across the key/main handoff to Settings.
            popover.disablesDismissOnResignForTesting = true
        } else {
            popover.performClose(nil)
        }
        openSettings()
    }

    @objc private func handleCheckForUpdates() {
        popover.performClose(nil)
        UpdaterManager.shared.checkForUpdates()
    }

    @objc private func handleRequestWiFiNameAccess() {
        popover.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
        if store.requestWiFiNameAccess() == .openLocationSettings {
            Self.openSystemSettings(Self.locationSettingsURLs)
        }
    }

    @objc private func handleRequestBluetoothAuthorization() {
        NSApp.activate(ignoringOtherApps: true)
        store.requestBluetoothAuthorization()
    }

    @objc private func handleOpenBatterySettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.batterySettingsURLs)
    }

    @objc private func handleOpenAppBatterySettings() {
        popover.performClose(nil)
        openAppBatterySettings()
    }

    @objc private func handleOpenWiFiSettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.wifiSettingsURLs)
    }

    /// Where the wired row's gear goes. The Network pane lists every service and
    /// is where a cable's own settings live; sending a wired user to the Wi-Fi
    /// pane would show them a radio that is not carrying the connection.
    @objc private func handleOpenNetworkSettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.networkSettingsURLs)
    }

    @objc private func handleOpenLocationSettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.locationSettingsURLs)
    }

    /// Where the wired row's Internet Sharing action goes. Status Trio does not
    /// toggle Internet Sharing itself — that needs an undocumented write to
    /// `com.apple.nat.plist` and the NetworkSharing daemon — so it opens the
    /// Sharing pane, where the switch lives.
    @objc private func handleOpenSharingSettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.sharingSettingsURLs)
    }

    @objc private func handleOpenSoundSettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.soundOutputSettingsURLs)
    }

    private func handleOpenSoundInputSettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.soundInputSettingsURLs)
    }

    private func handleOpenKeyboardSettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.keyboardSettingsURLs)
    }

    private func refreshInputSourceIfNeeded() {
        guard settings.connectionCenterSource == .inputSource
            || settings.enabledPopupSections.contains(.inputSource) else { return }
        inputSourceController.refresh()
    }

    private func handleOpenBluetoothSettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.bluetoothSettingsURLs)
    }

    private func handleOpenDisplaySettings() {
        popover.performClose(nil)
        Self.openSystemSettings(Self.displaySettingsURLs)
    }

    /// Where a refused Bluetooth grant is given back. This is not the pane the
    /// gear opens: that one turns the radio on and off, while a refusal lives in
    /// Privacy & Security. The store owns the route so Settings and the popover
    /// share one destination.
    private func handleOpenBluetoothPermissionSettings() {
        popover.performClose(nil)
        store.openBluetoothPermissionSettings()
    }

    static let batterySettingsURLs = [
        "x-apple.systempreferences:com.apple.Battery-Settings.extension",
        "x-apple.systempreferences:com.apple.preference.battery"
    ]
    .compactMap(URL.init(string:))

    /// The Wi-Fi pane is what this button promises, and it has its own Settings
    /// extension on every macOS version the app supports. Routing through the
    /// Network pane instead lands on the wrong list: that pane shows services
    /// (Wi-Fi, Ethernet, VPNs) rather than networks, and its `?Wi-Fi` anchor
    /// does not select the Wi-Fi section on macOS 15.
    ///
    /// Do not reintroduce an OS-version branch here. A `majorVersion >= 27`
    /// guard shipped in 1.2.0 and 1.3.0 and sent macOS 15 through 26 to the
    /// Network pane; the pane identifier is not version-specific, because the
    /// extension bundle that declares it dates from macOS 14
    /// (`BuildMachineOSBuild 23A344017` in `Wi-Fi.appex`).
    ///
    /// The first route decides the destination. System Settings launches even
    /// for an unknown pane identifier and `open` reports success — verified on
    /// macOS 27 with a nonexistent identifier — so the later entries only cover
    /// the URL scheme itself failing to open, not a missing pane.
    static let wifiSettingsURLs = [
        "x-apple.systempreferences:com.apple.wifi-settings-extension",
        "x-apple.systempreferences:com.apple.Network-Settings.extension?Wi-Fi",
        "x-apple.systempreferences:com.apple.preference.network?Wi-Fi"
    ]
    .compactMap(URL.init(string:))

    static let networkSettingsURLs = [
        "x-apple.systempreferences:com.apple.Network-Settings.extension",
        "x-apple.systempreferences:com.apple.preference.network"
    ]
    .compactMap(URL.init(string:))

    /// The Sharing pane is where Internet Sharing lives. Its own Settings
    /// extension declares `com.apple.Sharing-Settings.extension` (legacy bundle
    /// id `com.apple.preferences.sharing`), so the first route goes straight
    /// there rather than through General or Network.
    static let sharingSettingsURLs = [
        "x-apple.systempreferences:com.apple.Sharing-Settings.extension",
        "x-apple.systempreferences:com.apple.preferences.sharing"
    ]
    .compactMap(URL.init(string:))

    /// The Displays pane owns brightness for built-in and external monitors.
    /// Keep the legacy identifier as a fallback for older System Settings
    /// builds; the extension route decides the destination.
    static let displaySettingsURLs = [
        "x-apple.systempreferences:com.apple.Displays-Settings.extension",
        "x-apple.systempreferences:com.apple.preference.displays"
    ]
    .compactMap(URL.init(string:))

    static let bluetoothSettingsURLs = [
        "x-apple.systempreferences:com.apple.BluetoothSettings",
        "x-apple.systempreferences:com.apple.preference.bluetooth"
    ]
    .compactMap(URL.init(string:))

    /// The Keyboard pane owns the input-source list this section manages, so
    /// its own Settings extension identifier comes first. Verified by the pane
    /// the URL actually loads (`pgrep -fl ExtensionKit/Extensions`), not by
    /// `open`'s exit status.
    static let keyboardSettingsURLs = [
        "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
        "x-apple.systempreferences:com.apple.preference.keyboard"
    ]
    .compactMap(URL.init(string:))

    static let locationSettingsURLs = SystemStatusStore.locationSettingsURLs

    static let soundOutputSettingsURLs = [
        "x-apple.systempreferences:com.apple.Sound-Settings.extension?output",
        "x-apple.systempreferences:com.apple.preference.sound?output"
    ]
    .compactMap(URL.init(string:))

    static let soundInputSettingsURLs = [
        "x-apple.systempreferences:com.apple.Sound-Settings.extension?input",
        "x-apple.systempreferences:com.apple.preference.sound?input"
    ]
    .compactMap(URL.init(string:))

    private static func openSystemSettings(_ urls: [URL]) {
        for url in urls where NSWorkspace.shared.open(url) {
            return
        }
    }

    /// Pops the right-click context menu below the status item (#302).
    ///
    /// The anchor is the button's local bounds, but those bounds can be briefly
    /// wrong during status-item/menu-bar lifecycle churn, which is what pushed
    /// the menu away from the icon every so often. Validate the same screen rect
    /// the panel path uses and, when it is unusable, retry on the next run-loop
    /// turn instead of popping at the stale position.
    private func showMenu(attempt: Int = 0) {
        let screens = NSScreen.screens.map {
            StatusPanelShortcutScreen(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        let anchor = visibleMenuBarAnchor()
        let decision = StatusMenuPresentationPolicy.decision(
            menuBarRect: anchor?.screenRect,
            isStatusItemVisible: isStatusItemVisible,
            screens: screens,
            attempt: attempt
        )
        guard decision == .present else {
            DispatchQueue.main.async { [weak self] in
                self?.showMenu(attempt: attempt + 1)
            }
            return
        }

        let menu = StatusMenuBuilder.makeMenu(
            version: Self.appVersion,
            settingsTarget: self,
            settingsAction: #selector(handleOpenSettings),
            localization: localization,
            updateTarget: self,
            updateAction: #selector(handleCheckForUpdates)
        )
        guard let anchor else { return }
        // Anchor the menu just below the status item in screen coordinates,
        // clamped to the menu bar's lower edge. The previous
        // `button.bounds.maxY + 4` in the button's own coordinates did not
        // account for the status item being centred inside the menu bar: on
        // macOS 15 the menu's top edge started inside the 38pt (notched) bar,
        // so its first row (the version line) was clipped and AppKit turned the
        // menu into a scrollable one with a chevron. Screen coordinates plus the
        // clamp are independent of the button's orientation and bar height; the
        // policy also compensates for AppKit drawing the macOS 26+ menu above
        // the popUp point.
        guard let point = StatusMenuPresentationPolicy.anchorPoint(
            for: anchor.screenRect,
            screens: screens
        ) else {
            return
        }
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    /// Pops the same right-click menu anchored to an arbitrary status button.
    ///
    /// A merged menu-bar group (issue #454) owns its own status item, so its
    /// right-click must open below that item; reusing `showMenu()` would place
    /// it under the main icon instead.
    func showContextMenu(anchoredTo button: NSStatusBarButton) {
        let screens = NSScreen.screens.map {
            StatusPanelShortcutScreen(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        guard let window = button.window else {
            // No window means the item is being re-materialised; the main-icon
            // path already retries on the next run-loop turn.
            showMenu()
            return
        }
        let windowRect = button.convert(button.bounds, to: nil)
        let screenRect = window.convertToScreen(windowRect)
        guard let point = StatusMenuPresentationPolicy.anchorPoint(
            for: screenRect,
            screens: screens
        ) else {
            return
        }
        let menu = StatusMenuBuilder.makeMenu(
            version: Self.appVersion,
            settingsTarget: self,
            settingsAction: #selector(handleOpenSettings),
            localization: localization,
            updateTarget: self,
            updateAction: #selector(handleCheckForUpdates)
        )
        menu.popUp(positioning: nil, at: point, in: nil)
    }
}

@MainActor
private final class StatusBarPanelUpdateScheduler: PanelPresentationUpdateScheduling {
    func schedule(_ update: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            await Task.yield()
            update()
        }
    }
}
