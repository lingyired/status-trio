import AppKit
import Combine
import OSLog

private let menuBarInstancesRuntimeLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "menu-bar-instances"
)

/// Bridges persisted menu-bar instances to real `NSStatusItem`s: creates/updates
/// items, renders their two lines from live snapshots, registers sampling demand
/// and routes clicks. The dashboard settings UI edits the same store this reads.
@MainActor
final class MenuBarInstancesRuntime: NSObject {
    private let store: SystemStatusStore
    private let settings: SettingsStore
    private let statusBarController: StatusBarController
    private let contextMenu: MenuBarInstanceContextMenuController
    private let localization: Localization
    private let diskCapacityCache: DiskCapacityCacheStore
    private let openSettings: () -> Void
    private let openMenuBarInstanceSettings: (UUID) -> Void

    private var items: MenuBarInstancesController!
    private let provider: MenuBarMetricValueProvider
    /// The main icon's input-source publisher. The instance scene reads the
    /// controller's current state through `IconInstanceLiveInputs`, so this is
    /// only the repaint trigger; without it an IME switch would wait for an
    /// unrelated status/hardware change.
    private let inputSourceChanges: AnyPublisher<InputSourceState, Never>
    private var cancellables = Set<AnyCancellable>()
    private var configuration = MenuBarInstancesConfiguration.empty
    /// Merged items (issue #454). A grouped instance draws inside its group's
    /// status item instead of owning one, so the renderer resolves members and
    /// composes them instead of presenting them one item at a time.
    private var menuBarGroups = MenuBarGroupsConfiguration.empty
    /// Last composed layout per group: the two ink layers plus the click map.
    private var groupCompositions: [UUID: MenuBarGroupComposition] = [:]
    /// Last rendered input and composited layers per group. A data frame with
    /// the same inputs reuses both layers instead of rasterizing every member
    /// and composing the item again; a phase-only change repaints just the
    /// layer whose member bitmap changed.
    private struct CachedGroupRender {
        var layout: MenuBarGroupLayout
        var layers: MenuBarCompositedLayers
    }
    private var groupRenderCache: [UUID: CachedGroupRender] = [:]
    /// Per-member bitmaps for grouped members, keyed by the same fingerprint
    /// the standalone paths use. A charging main icon changes its overlay on
    /// every 20-Hz phase frame; the text and ring siblings around it keep their
    /// already-rasterized bitmaps.
    private struct CachedGroupTextInk {
        var fingerprint: RenderFingerprint
        var system: CGImage?
        var custom: CGImage?
        var size: NSSize
    }
    private struct CachedGroupRingInk {
        var fingerprint: RenderFingerprint
        var custom: CGImage
        var size: NSSize
    }
    private struct RingRaster {
        var image: CGImage
        var size: NSSize
    }
    private var groupTextInks: [UUID: CachedGroupTextInk] = [:]
    private var groupRingInks: [UUID: CachedGroupRingInk] = [:]
    /// Pre-rendered steady frames for the one animated ring instance. The
    /// cache is keyed by the same static state as the main icon, bounded by
    /// `StatusBarChargingFrameCache.maximumVariants`, and dropped as soon as
    /// the instance stops animating or the runtime stops.
    private var ringFrameCaches: [UUID: StatusBarChargingFrameCache] = [:]
    private var ringFrameSizes: [UUID: NSSize] = [:]
    private var ringFrameKeys: [UUID: StatusBarRenderKey] = [:]
    /// Group buttons by group id, so a right-click or a gap click can be routed
    /// without a scan over every status item.
    private var groupButtons: [UUID: NSStatusBarButton] = [:]
    private var latestHardware = HardwareMetricsSnapshot()
    private var latestStatus: StatusSnapshot = .placeholder
    /// Avoid re-rendering an item when a status/hardware notification carries
    /// exactly the inputs that produced its current image. Panel opens fire an
    /// immediate status refresh, which often lands on top of a scheduled menu
    /// bar refresh with unchanged readings.
    private var renderedFingerprints: [UUID: RenderFingerprint] = [:]
    /// Test-visible: the per-instance threshold trackers the scene cache owns.
    var ringTrackers: [UUID: HardwareRingStatusTracker] { scenes.trackersForTesting }
    /// Last diagnostic line per ring instance. A raster that keeps failing is
    /// retried on every UI tick; logging each attempt would flood the console,
    /// so a persistent failure is reported once per interval. Owned here and
    /// pruned with the instance set (see `apply`/`stop`).
    private var ringRenderFailureLoggedAt: [UUID: Date] = [:]
    private static let ringRenderFailureLogInterval: TimeInterval = 60
    private enum RenderFingerprint: Equatable {
        struct Lines: Equatable {
            var instance: MenuBarInstance
            /// Only rendered text matters for invalidation. Raw values can change
            /// more often than the formatted text and would otherwise rasterize an
            /// identical image.
            var readingText: [MenuBarMetricID: String]
            var batteryContext: MenuBarBatteryContext
            var colors: [HardwareMonitorMetric: IconRGBA]
            var appearance: String
            var scale: CGFloat
        }
        struct Ring: Equatable {
            var scene: IconSceneState
            var size: CGFloat
            var theme: SystemIconAppearanceTheme
            /// The shared charging clock's frame; `nil` is the static frame.
            var phase: ChargingEffectPhase?
        }
        case lines(Lines)
        case ring(Ring)
    }
    private var renderScheduled = false
    /// The status button keeps a stable transparent footprint; all visible ink
    /// lives in subviews. Reassigning `NSStatusItem.image` on every tick makes
    /// AppKit redraw its menu-bar replicant snapshot, which costs far more than
    /// drawing the two small text layers. Cached per size so an unchanged
    /// width never touches the status item image again.
    private struct FootprintKey: Hashable {
        var width: CGFloat
        var height: CGFloat
    }
    private var footprintCache: [FootprintKey: NSImage] = [:]
    /// Rendering a menu-bar item while every display is asleep only creates
    /// AppKit snapshots nobody can see. Skip those renders but keep a bounded
    /// safety refresh in case a display-wake notification is missed.
    private var isDisplayAsleep = false
    private var lastAsleepRenderAt: Date?
    private static let asleepRenderInterval: TimeInterval = 60
    /// Floor for data-driven menu-bar redraws. The user's "界面刷新间隔" already
    /// throttles hardware values; this extends the same promise to every source
    /// (status snapshot, power samples, settings) so a panel open cannot repaint
    /// the whole bar ahead of that cadence. One trailing render keeps the last
    /// value visible even when a burst is deferred.
    private var lastRenderAt: Date?
    private var trailingRenderTask: Task<Void, Never>?
    private var buttonByInstance: [UUID: NSStatusBarButton] = [:]
    private var appearanceObservations: [UUID: NSKeyValueObservation] = [:]

    /// Text instances draw their ink live through this view, the way Stats does.
    ///
    /// A cached layer or image keeps the colour it was rasterized with, so a
    /// Space swipe left the ink stale until the swipe had already ended. A view
    /// that draws in `draw(_:)` re-resolves the ink against the appearance that
    /// is current when the bar redraws, and the ink is rasterized once into the
    /// button's own backing store instead of being composited from a bitmap.
    private var textViews: [UUID: MenuBarInstanceTextView] = [:]
    /// Merged items draw their two ink layers through these presenters, the
    /// same split the standalone text path used before it moved to a live view.
    /// Standalone text instances keep using `textViews`; these maps are keyed
    /// by group id.
    private var overlayPresenters: [UUID: StatusBarAnimationLayerPresenter] = [:]
    private var systemLayerPresenters: [UUID: StatusBarAnimationLayerPresenter] = [:]
    /// Ring instances use the same stable transparent footprint as text
    /// instances, with the whole ring raster written to one CALayer. Replacing
    /// `NSStatusItem.image` on every data or charging phase tick is what made
    /// AppKit rebuild that item's menu-bar replicant snapshot.
    private var ringLayerPresenters: [UUID: StatusBarAnimationLayerPresenter] = [:]
    private let purgeAutosaveState: (UUID) -> Void
    /// Wall clock for ring scenes. One closure for the whole runtime keeps two
    /// instances in a frame on the same instant. The charging phase comes from
    /// the injected clock below, never from this timestamp.
    private let sceneNow: () -> Date
    /// The shared 20 Hz charging clock (R4: injected, defaulting to the clock
    /// the running environment already animates the main icon from, so ring
    /// instances add no tick source of their own).
    private let chargingEffectClock: ChargingEffectClock
    /// The system Reduce Motion setting, read on demand. Injected so tests can
    /// decide it without touching the machine's accessibility preferences.
    private let readReduceMotion: () -> Bool
    /// How many ring instances may play the live charging phase at once.
    ///
    /// The design's phase-frame budget (design doc §7, performance notes): the
    /// main icon has its own surface and its own measured cost and is not
    /// counted, so one ring instance may animate alongside it. Beyond the
    /// budget every ring instance keeps its static frame and none claims the
    /// clock — a deterministic degradation: with the default of 1, two charging
    /// rings stay still instead of doubling the raster work of every 50 ms
    /// frame. The real CPU number belongs to T12, measured with
    /// `scripts/measure-menu-bar-charging-cpu.sh` on the final tree, not guessed
    /// here.
    private let maxAnimatedInstances: Int
    /// The one consumer token this runtime holds while a visible ring instance
    /// resolves to the charging effect. Presence is the claim.
    private var chargingClockToken: AnyHashable?
    private var chargingPhaseCancellable: AnyCancellable?
    /// Ring instances whose rendered scene carries the charging effect. The
    /// menu-bar preference is applied when the scene is presented, exactly like
    /// `StatusBarController.presentMenuBar` applies it to the main icon, so a
    /// menu-bar-off / Dock-on setup leaves instances without the effect too.
    /// Only these repaint for a phase frame.
    private(set) var chargingRingInstanceIDs: Set<UUID> = []
    /// Test-visible: steady frame sets rasterized for animated ring instances.
    var ringFrameRebuildCount: Int {
        ringFrameCaches.values.reduce(0) { $0 + $1.rebuildCount }
    }
    var ringFrameRasterizedCount: Int {
        ringFrameCaches.values.reduce(0) { $0 + $1.rasterizedFrameCount }
    }
    /// The menu-bar charging-effect preference, mirrored from its publisher.
    ///
    /// `@Published` emits inside `willSet`, so reading the store from inside the
    /// sink would still see the old value; the sink's payload is the only
    /// correct source. Every scene decision below reads this mirror instead, so
    /// one write updates the scene, the claim and the raster on the same turn.
    private var menuBarChargingEffectEnabled: Bool
    /// The input-source state mirrored from its publisher payload.
    ///
    /// `@Published` emits inside `willSet`, so a sink that re-resolved from
    /// `InputSourceController.state` would still read the previous selection.
    /// The payload is the only correct source; `prepareRingScenes` overrides the
    /// environment's live inputs with this mirror before resolving.
    private var latestInputSourceState: InputSourceState?
    /// The High Power Mode state mirrored from its publisher payload, for the
    /// same `willSet` reason. Without it an HP switch would recompute the data
    /// key from the old value and take the cached-scene early return.
    private var latestHighPowerMode = false
    /// Owns the resolved ring scenes, their per-instance trackers and the
    /// invalidation rules shared with the phase frames.
    private let scenes: MenuBarInstancesSceneCache
    /// Test-visible: how many ring scenes were resolved. Phase frames must not
    /// increment it (see `testPhaseFramesReuseTheDataScene`).
    var ringSceneBuilds: Int { scenes.sceneBuilds }
    /// Test-visible: how many times a ring's layer actually received new
    /// pixels. A repeated data frame must not advance this counter.
    func ringLayerContentsUpdateCount(for id: UUID) -> Int {
        ringLayerPresenters[id]?.contentsUpdateCount ?? 0
    }
    func ringLayerImageForDiagnostics(for id: UUID) -> CGImage? {
        ringLayerPresenters[id]?.presentedImageForDiagnostics
    }
    /// Test-visible: how many times a merged item's ink layers received new
    /// pixels.
    func groupLayerContentsUpdateCount(for id: UUID) -> Int {
        (systemLayerPresenters[id]?.contentsUpdateCount ?? 0)
            + (overlayPresenters[id]?.contentsUpdateCount ?? 0)
    }
    func groupLayerImageForDiagnostics(for id: UUID) -> CGImage? {
        overlayPresenters[id]?.presentedImageForDiagnostics
            ?? systemLayerPresenters[id]?.presentedImageForDiagnostics
    }
    func groupCompositionMembersForTesting(for id: UUID) -> [MenuBarGroupMember]? {
        groupCompositions[id]?.memberRanges.map(\.member)
    }
    /// Test-visible: how many times a text instance's live ink was drawn.
    func textLayerContentsUpdateCount(for id: UUID) -> Int {
        textViews[id]?.drawCount ?? 0
    }
    /// Test-visible: the appearance the instance's ink was last drawn with.
    func textInkAppearanceName(for id: UUID) -> String? {
        textViews[id]?.lastDrawnAppearanceName
    }
    /// Test-visible: how many times the instance's live ink was marked stale.
    func textInkInvalidationCount(for id: UUID) -> Int {
        textViews[id]?.invalidationCount ?? 0
    }
    /// Test-visible: the live ink view, so a test can force one draw.
    func textInkView(for id: UUID) -> NSView? {
        textViews[id]
    }
    /// Observes a Space switch. The addressed raster carries the ink colour it
    /// was drawn with, so the item needs one repaint as soon as the bar has a
    /// new backdrop — the appearance observation covers the change itself, this
    /// is the guaranteed follow-up if it landed late. Removed by `stop`.
    private var spaceChangeObserver: NSObjectProtocol?
    /// Observes the system Reduce Motion change. Removed by `stop`.
    private var reduceMotionObserver: NSObjectProtocol?
    /// Center the Reduce Motion change is observed on; injected so tests can
    /// post a change without touching the machine's accessibility preferences.
    private let reduceMotionNotificationCenter: NotificationCenter


    init(
        store: SystemStatusStore,
        settings: SettingsStore,
        statusBarController: StatusBarController,
        localization: Localization,
        openSettings: @escaping () -> Void,
        openMenuBarInstanceSettings: @escaping (UUID) -> Void,
        diskCapacityCache: DiskCapacityCacheStore = .standard,
        purgeAutosaveState: ((UUID) -> Void)? = nil,
        sceneNow: @escaping () -> Date = Date.init,
        chargingEffectClock: ChargingEffectClock? = nil,
        readReduceMotion: @escaping () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        },
        reduceMotionNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        inputSourceChanges: AnyPublisher<InputSourceState, Never> =
            Empty<InputSourceState, Never>().eraseToAnyPublisher(),
        maxAnimatedInstances: Int = 1
    ) {
        self.store = store
        self.settings = settings
        self.statusBarController = statusBarController
        self.localization = localization
        self.diskCapacityCache = diskCapacityCache
        self.openSettings = openSettings
        self.openMenuBarInstanceSettings = openMenuBarInstanceSettings
        self.purgeAutosaveState = purgeAutosaveState ?? { id in
            MenuBarInstanceAutosaveCleaner.purge(
                instanceID: id,
                defaults: UserDefaults.standard
            )
        }
        self.sceneNow = sceneNow
        self.chargingEffectClock = chargingEffectClock ?? statusBarController.chargingEffectClock
        self.readReduceMotion = readReduceMotion
        self.reduceMotionNotificationCenter = reduceMotionNotificationCenter
        self.scenes = MenuBarInstancesSceneCache(settings: settings)
        self.inputSourceChanges = inputSourceChanges
        self.maxAnimatedInstances = max(0, maxAnimatedInstances)
        self.menuBarChargingEffectEnabled = settings.showsMenuBarChargingEffect
        self.provider = MenuBarMetricValueProvider(
            localize: { localization.string($0) },
            externalVolumePaths: { settings.hardwareSSDExternalVolumePaths },
            cachedDiskCapacity: { diskCapacityCache.isFresh ? diskCapacityCache.cache : nil },
            systemPower: { store.powerSampling.systemPower },
            inputPower: { store.powerSampling.inputPower },
            batteryPower: { store.powerSampling.batteryPower },
            speedUnitStyle: { settings.hardwareSpeedUnitStyle },
            temperatureStyle: { settings.hardwareRingConfiguration.temperatureUnitStyle }
        )
        self.contextMenu = MenuBarInstanceContextMenuController(
            settings: settings,
            statusBarController: statusBarController,
            localization: localization,
            openSettings: openSettings,
            openInstanceSettings: openMenuBarInstanceSettings
        )
        super.init()
    }

    /// `statusBar` and `seedPresets` are injected only so runtime tests can use
    /// an in-memory bar and skip the built-in presets; the app passes nothing.
    func start(
        statusBar: MenuBarStatusBarProviding = SystemStatusBar(),
        seedPresets: Bool = true
    ) {
        // The default group uses the original main-icon status item. There is
        // no second standalone main item to hide or race with AppKit autosave.
        statusBarController.beginDefaultGroupHosting()
        items = MenuBarInstancesController(
            statusBar: statusBar,
            onUserRemoved: { [weak self] id in
                self?.userRemoved(id)
            },
            purgeAutosaveState: purgeAutosaveState,
            defaultGroupItem: statusBarController.defaultGroupItemForRuntime,
            setDefaultGroupVisible: { [weak self] visible in
                self?.statusBarController.setDefaultGroupVisible(visible)
            }
        )
        // Hover for instances shares the controller's global mouse-moved
        // monitor: `NSTrackingArea` never delivers enter/exit on status-bar
        // buttons, so the controller resolves pointer frames against the
        // targets resolved here.
        statusBarController.menuBarInstanceHoverProvider = { [weak self] in
            self?.instanceHoverTargets() ?? []
        }
        // The default group hosts the main icon on its own native item. The
        // controller forwards scene changes for composition and visibility
        // changes so the group can appear, disappear or omit the main ink.
        statusBarController.defaultGroupMainIconDidChange = { [weak self] in
            self?.scheduleRender()
        }
        statusBarController.mainIconVisibilityDidChange = { [weak self] in
            guard let self else { return }
            self.apply(self.configuration)
        }
        if seedPresets {
            MenuBarInstancePresetSeeder.ensureBuiltIns(
                store: settings,
                localization: localization
            )
            IconInstancePresetSeeder.ensureBuiltIns(
                store: settings,
                localization: localization
            )
        }
        latestHardware = store.hardwareMetrics.observable.snapshot
        latestStatus = store.snapshot
        // The mirrors start from whatever the installed environment can read
        // now, so the first data frame resolves the same answer as the main icon
        // instead of overwriting a live selection with a default.
        let initialLiveInputs = IconInstanceSceneBuilder.installedEnvironment.liveInputs()
        latestInputSourceState = initialLiveInputs.inputSourceState
        latestHighPowerMode = initialLiveInputs.isHighPowerMode

        // One combined subscription: subscribing to the two publishers
        // separately delivered both initial values and applied the same
        // configuration twice on the first render pass.
        Publishers.CombineLatest(
            settings.$menuBarInstances.removeDuplicates(),
            settings.$menuBarGroups.removeDuplicates()
        )
            .sink { [weak self] config, groups in
                self?.apply(config, groups: groups)
            }
            .store(in: &cancellables)

        // One phase frame repaints only the instances that resolved the
        // charging effect; a stopped clock (nil phase) is also how Reduce
        // Motion and an unplugged battery reach this runtime, so the claim is
        // re-checked after each frame.
        chargingPhaseCancellable = chargingEffectClock.$phase
            .removeDuplicates()
            .sink { [weak self] phase in self?.handleChargingPhase(phase) }

        // Reduce Motion reaches the process as a notification, not as a
        // published setting. Waiting for the next 1–5 s data frame would leave
        // a ring animating after the user already switched it off, so the claim
        // is re-evaluated and the items repainted at once.
        spaceChangeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for view in self.textViews.values { view.invalidateInk() }
                self.scheduleRender()
            }
        }

        reduceMotionObserver = reduceMotionNotificationCenter.addObserver(
            forName: ChargingEffectMotionMonitor.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshChargingClockClaim()
                self.renderAll()
            }
        }

        // Parity with the main icon and no throttle: the switch decides whether
        // this surface draws the effect at all, so both menu-bar rendering
        // paths flip on the same run-loop turn instead of the instance waiting
        // out the trailing data-frame floor.
        // Re-sync whenever either menu-bar switch changes so items keep their
        // saved positions while hidden. A Dock-only change cannot alter the
        // menu bar and must not rebuild its items.
        latestAppIconVisibility = settings.appIconVisibility
        settings.$appIconVisibility
            .removeDuplicates()
            .sink { [weak self] visibility in
                guard let self else { return }
                let previous = self.latestAppIconVisibility
                // The payload is the new value: `@Published` emits from
                // `willSet`, so the store still reports the old value here.
                self.latestAppIconVisibility = visibility
                guard let previous else { return }
                let menuBarChanged =
                    previous.showsMenuBarIcons != visibility.showsMenuBarIcons
                    || previous.showsMenuBarTextInstances
                        != visibility.showsMenuBarTextInstances
                guard menuBarChanged else { return }
                self.apply(self.configuration)
            }
            .store(in: &cancellables)

        settings.$showsMenuBarChargingEffect
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                // The payload is the new value: `@Published` emits from
                // `willSet`, so the store still reports the old one here.
                self.menuBarChargingEffectEnabled = enabled
                self.refreshChargingClockClaim()
                self.renderAll()
            }
            .store(in: &cancellables)

        // Ring scenes resolve from the icon-presentation settings. Only those
        // can change a scene: a write that touches, say, panel behaviour or a
        // shortcut must not rebuild N scenes. The revision still guards the
        // ordering — a phase frame that lands before the next data frame cannot
        // redraw from a scene derived from older icon settings.
        settings.iconPresentationPublisher
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.scenes.invalidateSettings()
                // Repaint through the coalescer instead of waiting for the next
                // status/hardware frame: an icon setting should land promptly,
                // and a burst of slider writes still renders once.
                self.scheduleRender()
            }
            .store(in: &cancellables)

        // External-volume paths are not part of the presentation publisher but
        // they change which disk metrics exist; refresh the merged demand.
        settings.$hardwareSSDExternalVolumePaths
            .dropFirst()
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)

        // Read every sample and gate the redraw here instead of on the hardware
        // display throttle: stacking both would double the configured interval.
        store.hardwareMetrics.observable.snapshotPublisher
            .sink { [weak self] hardware in
                self?.diskCapacityCache.record(hardware)
                self?.latestHardware = hardware
                self?.scheduleRender()
            }
            .store(in: &cancellables)

        store.$snapshot
            .sink { [weak self] status in
                self?.latestStatus = status
                self?.scheduleRender()
            }
            .store(in: &cancellables)

        // The battery data-source colour follows the same status palette as the
        // icon ring. Repaint when the power mode or that palette changes, even
        // if the instance's own configuration and readings did not.
        store.highPowerMode.$isHighPowerMode
            .removeDuplicates()
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)
        settings.$usesBatteryStatusColors
            .removeDuplicates()
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)
        settings.$monochromeChargingRing
            .removeDuplicates()
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)
        settings.$batteryStatusColors
            .removeDuplicates()
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)
        settings.$batteryCriticalThreshold
            .removeDuplicates()
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)

        store.$isDisplayAsleep
            .removeDuplicates()
            .sink { [weak self] isAsleep in
                guard let self else { return }
                isDisplayAsleep = isAsleep
                if isAsleep {
                    lastAsleepRenderAt = Date()
                } else {
                    lastAsleepRenderAt = nil
                    items?.repairDetachedItems()
                    scheduleRender()
                }
            }
            .store(in: &cancellables)

        store.powerSampling.$systemPower
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)
        // High Power Mode changes the battery ring colour; repaint the
        // instances with the main icon instead of waiting for the next data
        // frame. The payload is written to the mirror before rendering:
        // `@Published` emits in `willSet`, so re-resolving from the store here
        // would still see the old mode and hit the cached-scene early return.
        store.highPowerMode.$isHighPowerMode
            .removeDuplicates()
            .sink { [weak self] isHighPowerMode in
                guard let self, isHighPowerMode != latestHighPowerMode else { return }
                latestHighPowerMode = isHighPowerMode
                renderAll()
            }
            .store(in: &cancellables)
        // Input-source switches are user actions: repaint on the same run-loop
        // turn like the main icon. The payload is mirrored for the same
        // `willSet` reason — reading `InputSourceController.state` inside the
        // sink would still return the previous selection.
        inputSourceChanges
            .removeDuplicates()
            .sink { [weak self] state in
                guard let self, state != latestInputSourceState else { return }
                latestInputSourceState = state
                renderAll()
            }
            .store(in: &cancellables)
        store.powerSampling.$inputPower
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)
        store.powerSampling.$batteryPower
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)

        // Combined disk metrics only demand external-volume reads when the
        // user has selected external volumes. Re-evaluate that demand when
        // the selection changes instead of waiting for an instance edit.
        settings.$hardwareSSDExternalVolumePaths
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateDemand(self.configuration)
                self.scheduleRender()
            }
            .store(in: &cancellables)

        // The unit style is read at format time, so a change only needs a
        // re-render; the instance configuration is untouched.
        settings.$hardwareSpeedUnitStyle
            .dropFirst()
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)

        // Like the speed-unit style, the temperature unit is applied at format
        // time; the ring configuration publishes it, so a change only needs a
        // re-render of text elements.
        settings.$hardwareRingConfiguration
            .dropFirst()
            .sink { [weak self] _ in self?.scheduleRender() }
            .store(in: &cancellables)
    }

    // MARK: - Configuration

    private func apply(
        _ config: MenuBarInstancesConfiguration,
        groups: MenuBarGroupsConfiguration? = nil
    ) {
        configuration = config
        if let groups {
            menuBarGroups = groups
        }
        // Membership and enabled state change with configuration, never on a phase tick.
        let drawable = Set(config.instances.lazy.filter {
            $0.isEnabled && $0.hasVisibleContent && self.instanceIsVisibleByKind($0)
        }.map(\.id))
        renderableGroupIDs = Set(menuBarGroups.groups.compactMap { group in
            guard group.isEnabled else { return nil }
            if group.isDefaultGroup, mainIconShowsInMenuBar {
                return group.id
            }
            guard group.members.contains(where: { member in
                guard let id = member.instanceID else { return false }
                return drawable.contains(id)
            }) else { return nil }
            return group.id
        })
        clearInactiveGroupPresentations()
        items.sync(
            config,
            groups: statusBarGroups(from: menuBarGroups),
            visibility: currentAppIconVisibility
        )
        renderedFingerprints.removeAll()
        groupRenderCache.removeAll()
        groupTextInks.removeAll()
        groupRingInks.removeAll()
        let currentIDs = Set(items.itemIDs)
        // Buttons of removed instances are not reused (ids are UUIDs); drop
        // them so long editing sessions cannot accumulate stale references.
        buttonByInstance = buttonByInstance.filter { currentIDs.contains($0.key) }
        appearanceObservations = appearanceObservations.filter { currentIDs.contains($0.key) }
        for id in textViews.keys where !currentIDs.contains(id) {
            textViews[id]?.removeFromSuperview()
        }
        textViews = textViews.filter { currentIDs.contains($0.key) }
        for id in ringLayerPresenters.keys where !currentIDs.contains(id) {
            ringLayerPresenters[id]?.clear()
        }
        ringLayerPresenters = ringLayerPresenters.filter { currentIDs.contains($0.key) }
        scenes.prune(keeping: currentIDs)
        ringRenderFailureLoggedAt = ringRenderFailureLoggedAt.filter {
            currentIDs.contains($0.key)
        }
        chargingRingInstanceIDs.formIntersection(currentIDs)
        for id in items.itemIDs {
            guard let button = items.item(for: id)?.button else { continue }
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
            if let instance = config.instances.first(where: { $0.id == id }) {
                // The button image is only a clear footprint now; keep a stable
                // spoken name for the status item.
                button.setAccessibilityLabel(
                    MenuBarInstanceNaming.displayName(for: instance, localization: localization)
                )
            }
            buttonByInstance[id] = button
            appearanceObservations[id]?.invalidate()
            appearanceObservations[id] = button.observe(\.effectiveAppearance, options: [.new]) {
                [weak self] _, _ in
                // The live text view resolves its ink from the appearance it is
                // drawn with, so a change only has to make it redraw; the data
                // pass that follows brings ring rasters (which are baked) up to
                // date. Rendering synchronously here fed AppKit's menu-bar
                // replicant rebuild straight back into this observation.
                Task { @MainActor in
                    guard let self else { return }
                    // Deliberately no `invalidateInk()` here: the menu-bar
                    // replicant redraws this item when the appearance changes, and
                    // marking the view dirty from inside that observation made the
                    // redraw and the observation feed each other.
                    self.scheduleRender()
                }
            }
        }
        bindGroupButtons()
        updateDemand(config)
        renderAll()
    }

    private var renderableGroupIDs: Set<UUID> = []

    private func groupDisplaysStatusItem(_ group: MenuBarGroup) -> Bool {
        renderableGroupIDs.contains(group.id)
    }

    /// Keeps hidden instance-bearing groups in the controller so their members
    /// do not fall back to standalone items, while omitting groups that would
    /// otherwise create a status item without any drawable content.
    private func statusBarGroups(from groups: MenuBarGroupsConfiguration) -> MenuBarGroupsConfiguration {
        var result = groups
        result.groups = groups.groups.compactMap { group in
            let displays = groupDisplaysStatusItem(group)
            let hasInstanceMember = group.members.contains { $0.instanceID != nil }
            guard group.isDefaultGroup || displays || hasInstanceMember else { return nil }
            var effective = group
            effective.isEnabled = displays
            return effective
        }
        return result
    }

    private func clearInactiveGroupPresentations() {
        let activeGroupIDs = renderableGroupIDs
        for id in groupCompositions.keys where !activeGroupIDs.contains(id) {
            groupCompositions[id] = nil
        }
        for id in groupRenderCache.keys where !activeGroupIDs.contains(id) {
            groupRenderCache[id] = nil
        }
        for id in overlayPresenters.keys where !activeGroupIDs.contains(id) {
            overlayPresenters.removeValue(forKey: id)?.clear()
        }
        for id in systemLayerPresenters.keys where !activeGroupIDs.contains(id) {
            systemLayerPresenters.removeValue(forKey: id)?.clear()
        }
    }

    /// Gives every merged item the same click plumbing a single instance has.
    /// The identifier carries a `group:` prefix so `handleClick` can tell the
    /// two kinds of status item apart.
    private func bindGroupButtons() {
        let liveIDs = Set(items.groupItemIDs)
        for id in groupButtons.keys where !liveIDs.contains(id) {
            groupButtons[id] = nil
            overlayPresenters.removeValue(forKey: id)?.clear()
            systemLayerPresenters.removeValue(forKey: id)?.clear()
            groupCompositions[id] = nil
            groupRenderCache[id] = nil
        }
        for id in liveIDs {
            guard let button = items.groupItem(for: id)?.button else { continue }
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.identifier = NSUserInterfaceItemIdentifier(Self.groupIdentifierPrefix + id.uuidString)
            if let group = menuBarGroups.group(id: id) {
                let name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
                button.setAccessibilityLabel(name.isEmpty ? "Status Trio" : name)
            }
            groupButtons[id] = button
        }
    }

    private func updateDemand(_ config: MenuBarInstancesConfiguration) {
        // Hidden kinds do not sample: an icon-only or text-only surface
        // releases the demand of the other kind.
        let hiddenGroupMembers = hiddenGroupMemberIDs
        let displayable = config.instances.filter {
            $0.isEnabled && $0.hasVisibleContent
                && !hiddenGroupMembers.contains($0.id)
                && instanceIsVisibleByKind($0)
        }
        let metrics = displayable.flatMap { $0.demandedMetrics }
        let externalPaths = settings.hardwareSSDExternalVolumePaths
        // Ring instances add their arc/top/footer samples through the
        // coordinator, which owns the single mapping from settings-facing
        // metrics to sampler IDs.
        let ids = Set(displayable.flatMap {
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(
                for: $0,
                externalVolumePaths: externalPaths
            )
        })
        if ids.isEmpty {
            store.hardwareMetrics.end(.menuBarCenter)
        } else {
            store.hardwareMetrics.begin(.menuBarCenter, metrics: ids)
        }

        // A ring instance's centre can show whole-machine watts without any
        // menu-bar line metric: `.power` is part of `IconLayerFields`, not of
        // `demandedMetrics` (which only describes the `.lines` content). Without
        // this the instance scene would resolve while the sampler stayed off and
        // silently fall back to the battery percentage.
        let wantsRingPower = displayable.contains { instance in
            guard case let .ring(fields) = instance.content else { return false }
            return fields.connectionCenterSource.needsPowerSampling
        }
        let wantsPower = wantsRingPower
            || metrics.contains { $0 == .systemPower || $0 == .inputPower || $0 == .batteryPower }
        if wantsPower {
            store.powerSampling.begin(.menuBarInstance)
        } else {
            store.powerSampling.end(.menuBarInstance)
        }
    }

    // MARK: - Rendering

    /// Coalesce bursts from the hardware, status and power publishers into one
    /// render pass per run loop, then hold every pass to the user's UI refresh
    /// interval. A trailing pass makes sure the newest sample is never dropped.
    private func scheduleRender() {
        if isDisplayAsleep {
            let now = Date()
            if let lastAsleepRenderAt,
               now.timeIntervalSince(lastAsleepRenderAt) < Self.asleepRenderInterval {
                return
            }
            lastAsleepRenderAt = now
        }
        guard !renderScheduled else { return }
        let interval = TimeInterval(settings.hardwareUIRefreshIntervalSeconds)
        let elapsed = lastRenderAt.map { Date().timeIntervalSince($0) } ?? .greatestFiniteMagnitude
        guard elapsed >= interval else {
            scheduleTrailingRender(after: interval - elapsed)
            return
        }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderScheduled = false
            self.renderAll()
        }
    }

    /// Keeps the latest data visible even when a burst lands inside the floor.
    /// Re-entering `scheduleRender` re-checks the asleep cap and the interval.
    private func scheduleTrailingRender(after delay: TimeInterval) {
        guard trailingRenderTask == nil else { return }
        trailingRenderTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0, delay)))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.trailingRenderTask = nil
            self.scheduleRender()
        }
    }

    /// Internal rather than private so runtime tests can prove the fingerprint
    /// cache skips an unchanged frame without waiting for a data tick.
    func renderAll() {
        guard items != nil else { return }
        lastRenderAt = Date()
        // A menu bar with both instance kinds hidden still owns its instances,
        // but nothing samples or animates for them. `apply` restores the
        // surface and calls back in.
        guard anyMenuBarInstanceVisible || mainIconShowsInMenuBar else {
            chargingRingInstanceIDs = []
            pruneRingFrameCaches(keeping: [])
            refreshChargingClockClaim()
            // Release the demand once, not on every repaint that reaches this
            // path while the surface stays hidden.
            if !demandIsSuppressed {
                demandIsSuppressed = true
                updateDemand(MenuBarInstancesConfiguration(instances: []))
            }
            return
        }
        demandIsSuppressed = false
        let frameNow = sceneNow()
        // Grouped instances have no status item of their own, so they are not in
        // `items.itemIDs`; their ring scenes still have to be resolved for the
        // group to compose them.
        let groupedIDs = menuBarGroups.groupedInstanceIDs
        let enabledGroupMemberIDs = Set(
            menuBarGroups.groups
                .filter { groupDisplaysStatusItem($0) }
                .flatMap { group in
                    group.members.compactMap { member -> UUID? in
                        guard let id = member.instanceID,
                              let instance = configuration.instances.first(where: { $0.id == id }),
                              instance.isEnabled,
                              instance.hasVisibleContent,
                              instanceIsVisibleByKind(instance) else { return nil }
                        return id
                    }
                }
        )
        let visibleStandaloneIDs = Set(
            items.itemIDs.filter { id in
                guard let instance = configuration.instances.first(where: { $0.id == id }) else {
                    return false
                }
                return instance.isEnabled && instance.hasVisibleContent
                    && instanceIsVisibleByKind(instance)
            }
        )
        // Resolve every ring scene once for this data frame, then render. The
        // charging claim is decided from the complete set instead of from a
        // half-updated one, so a frame never animates one instance and drops
        // its sibling for being over the budget.
        let frameLiveInputs = sceneLiveInputs()
        let effectIDs = scenes.prepare(
            configuration: configuration,
            enabledIDs: visibleStandaloneIDs.union(enabledGroupMemberIDs),
            liveInputs: frameLiveInputs,
            environment: IconInstanceSceneBuilder.installedEnvironment,
            now: frameNow
        )
        chargingRingInstanceIDs = menuBarChargingEffectEnabled ? effectIDs : []
        // Only instances that may paint a live phase keep pre-rendered steady
        // frames. Disabling, hiding, removing, Reduce Motion, a switch-off or
        // going over the animation budget drops the instance's cache as soon
        // as the data frame establishes that state.
        pruneRingFrameCaches(keeping: animatedChargingInstanceIDs)
        // A data tick that lands mid-animation must keep the live phase, or the
        // item drops back to the static frame until the next tick.
        let livePhase = chargingEffectClock.phase
        for instance in configuration.instances
        where instance.hasVisibleContent && instance.isEnabled
            && instanceIsVisibleByKind(instance)
            && !groupedIDs.contains(instance.id) {
            guard let item = items.item(for: instance.id) else { continue }
            // The menu bar's own appearance can differ from the app's (a
            // transparent dark bar in light mode). Resolve label colours with
            // the status-item button so system-default text contrasts with the
            // bar instead of the app window.
            let appearance = item.button?.effectiveAppearance ?? NSApp.effectiveAppearance
            if case .ring(let fields) = instance.content {
                renderRingInstance(
                    instance,
                    fields: fields,
                    liveInputs: frameLiveInputs,
                    appearance: appearance,
                    now: frameNow,
                    phase: livePhase
                )
                continue
            }
            let readings = provider.readings(
                for: instance.allMetrics,
                hardware: latestHardware,
                status: latestStatus
            )
            let batteryContext = MenuBarBatteryContext(
                battery: latestStatus.battery,
                isHighPowerMode: store.highPowerMode.isHighPowerMode,
                options: settings.batteryIconOptions
            )
            // The raster must match the display the item actually sits on:
            // a 2x bitmap stretched onto a 1x menu bar is resampled, and a 1x
            // bitmap on a Retina bar loses every sub-pixel edge. The fallback
            // covers the first pass of a freshly shown item, whose button has
            // no window yet.
            let backingScale = item.button?.window?.backingScaleFactor
                ?? NSScreen.main?.backingScaleFactor
                ?? MenuBarInstanceRenderer.rasterScale
            let fingerprint = RenderFingerprint.lines(.init(
                instance: instance,
                readingText: readings.mapValues(\.text),
                batteryContext: batteryContext,
                colors: settings.hardwareMonitorMetricColors,
                appearance: appearance.name.rawValue,
                scale: backingScale
            ))
            if renderedFingerprints[instance.id] == fingerprint { continue }
            let input = MenuBarRenderInput(
                instance: instance,
                readings: readings,
                colorOverrides: settings.hardwareMonitorMetricColors,
                batteryContext: batteryContext
            )
            let measurement = MenuBarInstanceRenderer.measure(
                input,
                appearance: appearance,
                scale: backingScale
            )
            let footprint = footprintImage(size: NSSize(
                width: CGFloat(measurement.totalWidth),
                height: CGFloat(measurement.totalHeight)
            ))
            items.update(
                id: instance.id,
                renderState: MenuBarRenderState(image: footprint, width: CGFloat(measurement.totalWidth))
            )
            presentLiveInk(input, measurement: measurement, in: item.button, scale: backingScale, id: instance.id)
            renderedFingerprints[instance.id] = fingerprint
        }
        for group in menuBarGroups.groups where groupDisplaysStatusItem(group) {
            renderGroup(group, liveInputs: frameLiveInputs, now: frameNow, phase: livePhase)
        }
        refreshChargingClockClaim()
    }

    // MARK: - Ring scenes

    /// Composes one merged item.
    ///
    /// Every member is rendered exactly like a standalone instance — same
    /// measurement, same appearance-aware colour resolution, same ring raster —
    /// and only then laid out side by side with the group's own gap. Nothing
    /// here invents a second rendering path, so a member cannot look different
    /// depending on whether it is grouped.
    private func renderGroup(
        _ group: MenuBarGroup,
        liveInputs: IconInstanceLiveInputs,
        now: Date,
        phase: ChargingEffectPhase?
    ) {
        guard let handle = items.groupItem(for: group.id),
              let button = handle.button else { return }
        // The menu bar's own appearance decides the default ink colour, exactly
        // like a standalone instance reading its own button.
        let appearance = button.effectiveAppearance
        let scale = button.window?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor
            ?? MenuBarInstanceRenderer.rasterScale
        let batteryContext = MenuBarBatteryContext(
            battery: latestStatus.battery,
            isHighPowerMode: store.highPowerMode.isHighPowerMode,
            options: settings.batteryIconOptions
        )
        let inks = groupMemberInks(
            for: group,
            liveInputs: liveInputs,
            now: now,
            appearance: appearance,
            batteryContext: batteryContext,
            phase: phase
        )
        guard let layout = MenuBarGroupRenderer.layout(inks, gap: CGFloat(group.gap)) else {
            // No member draws anything right now (all disabled, empty or a
            // failed raster): keep the slot at zero width rather than showing a
            // blank, unclickable item, and drop any ink left by the last frame.
            clearGroupPresentation(id: group.id)
            return
        }
        // A data frame with the same member bitmaps, layout and gap cannot
        // produce different pixels. Returning here leaves both layers and the
        // item footprint untouched.
        if let cached = groupRenderCache[group.id], Self.sameGroupLayout(cached.layout, layout) {
            return
        }

        let cached = groupRenderCache[group.id]
        let system: CGImage?
        if let cached, Self.sameGroupLayerInputs(cached.layout, layout, system: true) {
            system = cached.layers.system
        } else {
            system = MenuBarGroupRenderer.composeLayer(layout, scale: scale) { ink in
                ink.system
            }
        }
        let custom: CGImage?
        if let cached, Self.sameGroupLayerInputs(cached.layout, layout, system: false) {
            custom = cached.layers.custom
        } else {
            custom = MenuBarGroupRenderer.composeLayer(layout, scale: scale) { ink in
                ink.custom
            }
        }
        guard system != nil || custom != nil else {
            clearGroupPresentation(id: group.id)
            return
        }

        let systemChanged = cached?.layers.system !== system
        let customChanged = cached?.layers.custom !== custom
        let geometryChanged = cached.map { !Self.sameGroupGeometry($0.layout, layout) } ?? true
        let layers = MenuBarCompositedLayers(system: system, custom: custom, size: layout.size)
        let composition = MenuBarGroupComposition(
            layers: layers,
            memberRanges: layout.memberRanges,
            size: layout.size
        )
        groupRenderCache[group.id] = CachedGroupRender(layout: layout, layers: layers)
        groupCompositions[group.id] = composition
        if geometryChanged {
            items.updateGroup(
                id: group.id,
                renderState: MenuBarRenderState(
                    image: footprintImage(size: composition.size),
                    width: composition.size.width
                )
            )
        }
        presentLayerImages(
            system: system,
            custom: custom,
            systemChanged: systemChanged,
            customChanged: customChanged,
            size: layout.size,
            scale: scale,
            in: button,
            id: group.id
        )
    }

    private func groupMemberInks(
        for group: MenuBarGroup,
        liveInputs: IconInstanceLiveInputs,
        now: Date,
        appearance: NSAppearance,
        batteryContext: MenuBarBatteryContext,
        phase: ChargingEffectPhase?
    ) -> [MenuBarGroupMemberInk] {
        var inks: [MenuBarGroupMemberInk] = []
        for member in group.members {
            if case .mainIcon = member {
                // The main icon has no instance record: compose it from the
                // controller's latest scene, the same two layers its own status
                // item would show. Placement still decides whether the main
                // icon belongs in the menu bar at all ("Dock" keeps it out).
                guard mainIconShowsInMenuBar,
                      let ink = statusBarController.menuBarInkForGroup(phase: phase) else { continue }
                inks.append(MenuBarGroupMemberInk(
                    member: .mainIcon,
                    system: ink.system,
                    custom: ink.custom,
                    size: ink.size
                ))
                continue
            }
            guard let instanceID = member.instanceID,
                  let instance = configuration.instances.first(where: { $0.id == instanceID }),
                  instance.isEnabled,
                  instance.hasVisibleContent,
                  instanceIsVisibleByKind(instance) else { continue }
            if case let .ring(fields) = instance.content {
                if let ink = ringInk(
                    for: instance,
                    fields: fields,
                    liveInputs: liveInputs,
                    appearance: appearance,
                    now: now,
                    phase: phase
                ) {
                    inks.append(ink)
                }
                continue
            }
            if let ink = textInk(
                for: instance,
                appearance: appearance,
                batteryContext: batteryContext
            ) {
                inks.append(ink)
            }
        }
        return inks
    }

    private func clearGroupPresentation(id: UUID) {
        groupRenderCache[id] = nil
        groupCompositions[id] = nil
        items.updateGroup(id: id, renderState: MenuBarRenderState(image: nil, width: 0))
        overlayPresenters.removeValue(forKey: id)?.clear()
        systemLayerPresenters.removeValue(forKey: id)?.clear()
    }

    /// True when every placement, member bitmap and the composed size match.
    /// `CGImage` is a reference type, so identity proves the pixels are the
    /// same object the caller already rasterized.
    private static func sameGroupLayout(
        _ lhs: MenuBarGroupLayout,
        _ rhs: MenuBarGroupLayout
    ) -> Bool {
        guard lhs.size == rhs.size, lhs.placements.count == rhs.placements.count else {
            return false
        }
        for (left, right) in zip(lhs.placements, rhs.placements) {
            guard left.x == right.x,
                  left.ink.member == right.ink.member,
                  left.ink.size == right.ink.size,
                  left.ink.system === right.ink.system,
                  left.ink.custom === right.ink.custom else { return false }
        }
        return true
    }

    /// True when the status item's footprint and every member's click range are
    /// unchanged. A charging frame only changes ink, so it can skip updating
    /// the status item while still presenting the new layer pixels.
    private static func sameGroupGeometry(
        _ lhs: MenuBarGroupLayout,
        _ rhs: MenuBarGroupLayout
    ) -> Bool {
        guard lhs.size == rhs.size, lhs.memberRanges.count == rhs.memberRanges.count else {
            return false
        }
        for (left, right) in zip(lhs.memberRanges, rhs.memberRanges) {
            guard left.member == right.member,
                  left.range.lowerBound == right.range.lowerBound,
                  left.range.upperBound == right.range.upperBound else { return false }
        }
        return true
    }

    /// Compares everything one composed layer depends on. The other layer may
    /// change (a charging phase only replaces the custom overlay), leaving this
    /// layer's composed bitmap reusable.
    private static func sameGroupLayerInputs(
        _ lhs: MenuBarGroupLayout,
        _ rhs: MenuBarGroupLayout,
        system: Bool
    ) -> Bool {
        guard lhs.size == rhs.size, lhs.placements.count == rhs.placements.count else {
            return false
        }
        for (left, right) in zip(lhs.placements, rhs.placements) {
            let sameImage = system
                ? left.ink.system === right.ink.system
                : left.ink.custom === right.ink.custom
            guard left.x == right.x, left.ink.size == right.ink.size, sameImage else {
                return false
            }
        }
        return true
    }

    /// Renders one text member to its two ink layers without touching a status
    /// item. Mirrors the standalone text path in `renderAll`, including the
    /// input fingerprint that lets an unchanged member reuse its bitmaps.
    private func textInk(
        for instance: MenuBarInstance,
        appearance: NSAppearance,
        batteryContext: MenuBarBatteryContext
    ) -> MenuBarGroupMemberInk? {
        let readings = provider.readings(
            for: instance.allMetrics,
            hardware: latestHardware,
            status: latestStatus
        )
        let input = MenuBarRenderInput(
            instance: instance,
            readings: readings,
            colorOverrides: settings.hardwareMonitorMetricColors,
            batteryContext: batteryContext
        )
        let scale = MenuBarInstanceRenderer.rasterScale
        let fingerprint = RenderFingerprint.lines(.init(
            instance: instance,
            readingText: readings.mapValues(\.text),
            batteryContext: batteryContext,
            colors: settings.hardwareMonitorMetricColors,
            appearance: appearance.name.rawValue,
            scale: scale
        ))
        if let cached = groupTextInks[instance.id], cached.fingerprint == fingerprint {
            return MenuBarGroupMemberInk(
                member: .instance(instance.id),
                system: cached.system,
                custom: cached.custom,
                size: cached.size
            )
        }
        let measurement = MenuBarInstanceRenderer.measure(input, appearance: appearance)
        guard measurement.totalWidth > 0, measurement.totalHeight > 0 else {
            groupTextInks[instance.id] = nil
            return nil
        }
        let layers = MenuBarInstanceRenderer.renderLayerCGImages(
            input,
            appearance: appearance,
            scale: scale,
            measurement: measurement
        )
        let size = NSSize(
            width: CGFloat(measurement.totalWidth),
            height: CGFloat(measurement.totalHeight)
        )
        groupTextInks[instance.id] = CachedGroupTextInk(
            fingerprint: fingerprint,
            system: layers.system,
            custom: layers.custom,
            size: size
        )
        return MenuBarGroupMemberInk(
            member: .instance(instance.id),
            system: layers.system,
            custom: layers.custom,
            size: size
        )
    }

    /// Renders one ring member to a single coloured raster. A ring's ink is
    /// always explicit colour, so it joins the group's custom layer. Its
    /// fingerprint matches the standalone ring path.
    private func ringInk(
        for instance: MenuBarInstance,
        fields: IconLayerFields,
        liveInputs: IconInstanceLiveInputs,
        appearance: NSAppearance,
        now: Date,
        phase: ChargingEffectPhase?
    ) -> MenuBarGroupMemberInk? {
        let theme = Self.menuBarInkTheme(for: appearance)
        let size = CGFloat(fields.appearance?.iconSize ?? settings.iconSize)
        let scene = scenes.scene(
            for: instance,
            fields: fields,
            liveInputs: liveInputs,
            environment: IconInstanceSceneBuilder.installedEnvironment,
            now: now
        )
        .withChargingEffectEnabled(menuBarChargingEffectEnabled)
        let animatesCharging = scene.outerRing?.effect != nil
        let effectivePhase = animatesCharging && animatedChargingInstanceIDs.contains(instance.id)
            ? phase
            : nil
        let fingerprint = RenderFingerprint.ring(.init(
            scene: scene,
            size: size,
            theme: theme,
            phase: effectivePhase
        ))
        if let cached = groupRingInks[instance.id], cached.fingerprint == fingerprint {
            return MenuBarGroupMemberInk(
                member: .instance(instance.id),
                system: nil,
                custom: cached.custom,
                size: cached.size
            )
        }
        guard let raster = ringRaster(
            for: instance,
            scene: scene,
            size: size,
            theme: theme,
            phase: effectivePhase
        ) else {
            logRingRenderFailure(id: instance.id)
            groupRingInks[instance.id] = nil
            return nil
        }
        groupRingInks[instance.id] = CachedGroupRingInk(
            fingerprint: fingerprint,
            custom: raster.image,
            size: raster.size
        )
        return MenuBarGroupMemberInk(
            member: .instance(instance.id),
            system: nil,
            custom: raster.image,
            size: raster.size
        )
    }

    /// Renders one ring instance's raster, reusing pre-rendered steady charging
    /// frames while the instance is allowed to animate. The cache is keyed by
    /// the phase-free scene/theme so a static change drops the old frame set
    /// instead of letting 36-bitmap sets accumulate; burst phases stay direct.
    private func ringRaster(
        for instance: MenuBarInstance,
        scene: IconSceneState,
        size: CGFloat,
        theme: SystemIconAppearanceTheme,
        phase: ChargingEffectPhase?
    ) -> RingRaster? {
        let scale: CGFloat = 2
        let menuBarHeight = StatusIconRenderer.currentMenuBarHeight()
        let staticKey = StatusBarRenderKey(
            scene: scene,
            iconSize: Double(size),
            backingScale: Double(scale),
            appearanceName: Self.menuBarAppearanceName(for: theme),
            phase: nil
        )
        if let cache = ringFrameCaches[instance.id],
           ringFrameKeys[instance.id] != staticKey {
            cache.reset()
            ringFrameSizes[instance.id] = nil
            ringFrameKeys[instance.id] = staticKey
        }
        if let phase, phase.kind == .steady {
            let cache: StatusBarChargingFrameCache
            if let existing = ringFrameCaches[instance.id] {
                cache = existing
            } else {
                cache = StatusBarChargingFrameCache()
                ringFrameCaches[instance.id] = cache
                ringFrameKeys[instance.id] = staticKey
            }
            var builtSize: NSSize?
            let image = cache.image(
                for: phase,
                key: staticKey,
                backingScale: scale
            ) { framePhase in
                guard let rendered = RingIconInstanceRenderer.render(
                    scene: scene,
                    size: size,
                    scale: scale,
                    appearance: theme,
                    phase: framePhase,
                    menuBarHeight: menuBarHeight
                ), let cgImage = rendered.image.cgImage(
                    forProposedRect: nil,
                    context: nil,
                    hints: nil
                ) else { return nil }
                builtSize = rendered.image.size
                return cgImage
            }
            guard let image else { return nil }
            if let builtSize {
                ringFrameSizes[instance.id] = builtSize
            }
            guard let rasterSize = builtSize ?? ringFrameSizes[instance.id] else {
                return nil
            }
            return RingRaster(image: image, size: rasterSize)
        }
        guard let rendered = RingIconInstanceRenderer.render(
            scene: scene,
            size: size,
            scale: scale,
            appearance: theme,
            phase: phase,
            menuBarHeight: menuBarHeight
        ), let image = rendered.image.cgImage(
            forProposedRect: nil,
            context: nil,
            hints: nil
        ) else { return nil }
        if ringFrameCaches[instance.id] != nil {
            ringFrameKeys[instance.id] = staticKey
        }
        return RingRaster(image: image, size: rendered.image.size)
    }

    private static func menuBarAppearanceName(
        for theme: SystemIconAppearanceTheme
    ) -> String {
        switch theme.appearance {
        case .light: return NSAppearance.Name.aqua.rawValue
        case .dark: return NSAppearance.Name.darkAqua.rawValue
        case .automatic: return ""
        }
    }

    /// Resolves every visible ring instance's scene for this data frame and
    /// records which of them draw the charging effect.
    ///
    /// A ring scene is phase-independent, but it does depend on the live
    /// inputs, the settings, the instance fields and the hardware tracker's
    /// sample history — all of which can change between data frames. Resolving
    /// once here lets the 20 Hz phase frames reuse the result: the animation
    /// pays for one composite raster per frame, not for a mapper + resolver +
    /// scene build per frame.
    /// Mirrors the visibility delivered by the publisher, because the sink
    /// runs inside `willSet` where the store still holds the old value.
    private var latestAppIconVisibility: AppIconVisibility?
    /// Whether the hidden-surface demand has already been released.
    private var demandIsSuppressed = false

    private var currentAppIconVisibility: AppIconVisibility {
        latestAppIconVisibility ?? settings.appIconVisibility
    }

    /// Whether ring (icon) instances may draw in the menu bar.
    private var iconInstancesVisible: Bool {
        currentAppIconVisibility.showsMenuBarIcons
    }

    /// Whether text instances may draw in the menu bar.
    private var textInstancesVisible: Bool {
        currentAppIconVisibility.showsMenuBarTextInstances
    }

    private var anyMenuBarInstanceVisible: Bool {
        iconInstancesVisible || textInstancesVisible
    }

    private func instanceIsVisibleByKind(_ instance: MenuBarInstance) -> Bool {
        instance.content.isRing ? iconInstancesVisible : textInstancesVisible
    }

    /// Whether the main icon may draw in the menu bar. The controller receives
    /// AppIconController's final decision, including its activation fallback,
    /// so the group does not keep a second copy of that policy.
    private var mainIconShowsInMenuBar: Bool {
        statusBarController.isMenuBarVisible
    }

    /// Instances that belong to a disabled group. Their group item is hidden,
    /// so they must not keep sampling demand, claim the charging clock, or
    /// consume the animation budget.
    private var hiddenGroupMemberIDs: Set<UUID> {
        Set(
            menuBarGroups.groups
                .filter { !$0.isEnabled }
                .flatMap { $0.members.compactMap(\.instanceID) }
        )
    }

    /// The live inputs this runtime resolves ring scenes from.
    ///
    /// The installed environment reads the controllers directly, which is wrong
    /// for a `@Published` `willSet` sink: the state has not moved yet. The two
    /// payload mirrors overwrite those fields, so one input-source/HP write
    /// renders the new value on the same turn.
    ///
    /// `systemPower` is kept only while an enabled, visible ring centre reads
    /// it — otherwise every power sample would rebuild a scene that cannot use
    /// the value.
    private func sceneLiveInputs() -> IconInstanceLiveInputs {
        var live = IconInstanceSceneBuilder.installedEnvironment.liveInputs()
        live.inputSourceState = latestInputSourceState
        live.isHighPowerMode = latestHighPowerMode
        if !usesSystemPowerSample {
            live.systemPower = nil
        }
        return live
    }

    /// Whether any enabled, hosted ring instance's centre shows whole-machine
    /// watts. Only then does the shared power sample belong in the scene key.
    private var usesSystemPowerSample: Bool {
        let hiddenGroupMembers = hiddenGroupMemberIDs
        return configuration.instances.contains { instance in
            guard instance.isEnabled, instance.hasVisibleContent,
                  instanceIsVisibleByKind(instance),
                  !hiddenGroupMembers.contains(instance.id),
                  case .ring(let fields) = instance.content else { return false }
            return fields.connectionCenterSource.needsPowerSampling
        }
    }

    /// Test-visible: the scene the cache would draw for this instance.
    func cachedRingScene(for id: UUID) -> IconSceneState? {
        scenes.cachedScene(for: id)
    }

    /// Draws one ring instance into its status item.
    ///
    /// The instance is a single, self-coloured composite bitmap
    /// (`regions: .all`), not the main icon's split template/chromatic layers.
    /// Its arcs carry metric and status colours, so the whole raster must stay
    /// chromatic. Label-coloured primitives are resolved against the status
    /// button's `effectiveAppearance` when the raster is made, and the button's
    /// appearance observation re-runs this path when the bar switches light/
    /// dark, so contrast stays right. A scene with no chromatic regions at all
    /// is still marked template by the shared renderer and the system tints it
    /// as usual. The one deliberate difference from the main icon: AppKit's
    /// template re-tint (Space/selection emphasis) does not reach label ink
    /// baked into a mixed chromatic raster. See
    /// `RingIconInstancesRuntimeTests.testDarkAppearanceRendersLightInk`.
    ///
    /// `phase` is the shared clock's current frame. Only an instance whose
    /// scene carries the charging effect draws it, and only while this surface
    /// may animate: the builder always returns the shared data scene, so the
    /// menu-bar preference, Reduce Motion and the animation budget are applied
    /// here. The phase joins the fingerprint, so an animation frame changes
    /// neither size nor theme.
    private func renderRingInstance(
        _ instance: MenuBarInstance,
        fields: IconLayerFields,
        liveInputs: IconInstanceLiveInputs,
        appearance: NSAppearance,
        now: Date,
        phase: ChargingEffectPhase?
    ) {
        let theme = Self.menuBarInkTheme(for: appearance)
        let size = CGFloat(fields.appearance?.iconSize ?? settings.iconSize)
        // The data scene is phase-independent and cached by `renderAll`; the
        // menu-bar preference is applied on top of it exactly like
        // `StatusBarController.presentMenuBar` applies it to the main icon, so
        // "menu bar off, Dock on" leaves instances without the effect too.
        let scene = scenes.scene(
            for: instance,
            fields: fields,
            liveInputs: liveInputs,
            environment: IconInstanceSceneBuilder.installedEnvironment,
            now: now
        )
        .withChargingEffectEnabled(menuBarChargingEffectEnabled)
        // The scene's own effect is the same signal the renderer uses, so a
        // text instance, a hardware/AirPods ring, or any instance while the
        // menu-bar effect is off never draws (or claims) a live frame.
        let animatesCharging = scene.outerRing?.effect != nil
        let effectivePhase = animatesCharging && animatedChargingInstanceIDs.contains(instance.id)
            ? phase
            : nil
        let fingerprint = RenderFingerprint.ring(.init(
            scene: scene,
            size: size,
            theme: theme,
            phase: effectivePhase
        ))
        guard renderedFingerprints[instance.id] != fingerprint else { return }
        // The status-item image is only a stable transparent footprint now;
        // drop the text path's presenters when an instance changes content
        // type, but keep this instance's ring layer across data frames.
        clearTextLayerPresenters(id: instance.id)
        guard let raster = ringRaster(
            for: instance,
            scene: scene,
            size: size,
            theme: theme,
            phase: effectivePhase
        ) else {
            // Do not cache a failed raster: the next pass retries. The
            // controller hides a zero-image state instead of leaving a blank
            // zero-width slot.
            renderedFingerprints[instance.id] = nil
            logRingRenderFailure(id: instance.id)
            ringLayerPresenters.removeValue(forKey: instance.id)?.clear()
            items.update(
                id: instance.id,
                renderState: MenuBarRenderState(image: nil, width: 0)
            )
            return
        }
        // Do not hand the changing raster to the status item. That assignment
        // is what schedules AppKit's `_updateReplicantsUnlessMenuIsTracking:`
        // work; a CALayer contents update paints the same pixels without it.
        let footprint = footprintImage(size: raster.size)
        items.update(
            id: instance.id,
            renderState: MenuBarRenderState(image: footprint, width: raster.size.width)
        )
        var layerInstalled = false
        if let button = buttonByInstance[instance.id] {
            let presenter = ringLayerPresenters[instance.id] ?? StatusBarAnimationLayerPresenter()
            if presenter.display(
                raster.image,
                in: button,
                contentSize: raster.size,
                backingScale: 2
            ) != nil {
                ringLayerPresenters[instance.id] = presenter
                layerInstalled = true
            }
        }
        if !layerInstalled {
            // No layer host (or no CGImage): keep the previous raster path so
            // a failed layer install can never leave an empty menu-bar slot.
            ringLayerPresenters.removeValue(forKey: instance.id)?.clear()
            items.update(
                id: instance.id,
                renderState: MenuBarRenderState(
                    image: NSImage(cgImage: raster.image, size: raster.size),
                    width: raster.size.width
                )
            )
        }
        renderedFingerprints[instance.id] = fingerprint
    }

    // MARK: - Charging effect

    /// One frame from the shared clock. Only instances whose last resolved
    /// scene draws the charging effect are re-resolved, so an idle text item or
    /// a hardware/AirPods ring never rasterizes for a phase it cannot use.
    private func handleChargingPhase(_ phase: ChargingEffectPhase?) {
        guard items != nil else { return }
        defer { refreshChargingClockClaim() }
        // A surface that may not animate never draws a live frame; its static
        // frame is already current. The stop frame (`nil`) still runs, so an
        // item that was mid-animation repaints once when the clock stops.
        guard phase == nil || isChargingAnimationAllowed else { return }
        // Nothing on screen can show the frame while every display is asleep.
        guard !isDisplayAsleep else { return }
        // Only instances this surface is actually animating are repainted; the
        // scene comes from the data-frame cache, so a phase frame never pays
        // for a scene build. The main icon's clock is owned by AppEnvironment,
        // but a grouped main icon still has to ride the same frames.
        let ids = animatedChargingInstanceIDs
        let mainIconNeedsPhase = statusBarController.defaultGroupMainIconNeedsPhase
        guard !ids.isEmpty || mainIconNeedsPhase else { return }
        let frameNow = sceneNow()
        let frameLiveInputs = sceneLiveInputs()
        var groupIDsToRender: Set<UUID> = []
        for instance in configuration.instances where ids.contains(instance.id) {
            guard case .ring(let fields) = instance.content else { continue }
            if let group = menuBarGroups.group(containingInstance: instance.id) {
                if groupDisplaysStatusItem(group) {
                    groupIDsToRender.insert(group.id)
                }
                continue
            }
            guard let item = items.item(for: instance.id) else { continue }
            renderRingInstance(
                instance,
                fields: fields,
                liveInputs: frameLiveInputs,
                appearance: item.button?.effectiveAppearance ?? NSApp.effectiveAppearance,
                now: frameNow,
                phase: phase
            )
        }
        if mainIconNeedsPhase {
            for group in menuBarGroups.groups
            where group.members.contains(.mainIcon) && groupDisplaysStatusItem(group) {
                groupIDsToRender.insert(group.id)
            }
        }
        for group in menuBarGroups.groups where groupIDsToRender.contains(group.id) {
            renderGroup(group, liveInputs: frameLiveInputs, now: frameNow, phase: phase)
        }
    }

    /// Owns this runtime's single consumer claim: present exactly while a
    /// visible ring instance resolves the charging effect and this surface may
    /// animate. Removing the last charging instance, disabling or hiding it,
    /// switching the menu-bar effect off, turning Reduce Motion on or going over
    /// the animation budget releases the claim, so the shared clock stops when
    /// nothing is left to drive. Idempotent: a repeated refresh never adds a
    /// second claim.
    ///
    /// This is the only pairing with `endAnimationPreview`: every path that
    /// stops drawing (including `stop()`) must come through here, or the clock
    /// keeps a 20 Hz task alive for a surface that no longer exists.
    private func refreshChargingClockClaim() {
        let shouldClaim = !animatedChargingInstanceIDs.isEmpty
        guard shouldClaim != (chargingClockToken != nil) else { return }
        if shouldClaim {
            let token = UUID()
            chargingClockToken = token
            chargingEffectClock.beginAnimationPreview(token)
        } else if let token = chargingClockToken {
            // Clear first: releasing the last surface stops the clock, whose
            // `phase = nil` re-enters this runtime through the phase sink.
            chargingClockToken = nil
            chargingEffectClock.endAnimationPreview(token)
        }
    }

    /// Whether ring instances may draw live phase frames at all. The shared
    /// clock gates its own input on Reduce Motion and display sleep; checking
    /// the surface here keeps the claim honest and lets a switched-off surface
    /// draw static frames without a needless 20 Hz loop.
    private var isChargingAnimationAllowed: Bool {
        menuBarChargingEffectEnabled && !readReduceMotion()
    }

    /// Enabled, visible ring instances whose rendered scene carries the
    /// charging effect. Text instances and non-battery rings never match.
    private var visibleChargingRingInstanceIDs: Set<UUID> {
        let hiddenGroupMembers = hiddenGroupMemberIDs
        var ids: Set<UUID> = []
        for instance in configuration.instances
        where instance.isEnabled && instance.hasVisibleContent
            && instanceIsVisibleByKind(instance)
            && !hiddenGroupMembers.contains(instance.id) {
            guard case .ring = instance.content else { continue }
            if chargingRingInstanceIDs.contains(instance.id) {
                ids.insert(instance.id)
            }
        }
        return ids
    }

    /// The instances that may paint a live phase right now.
    ///
    /// The animation budget is a criterion, not an invisible switch: with the
    /// default of 1, a single charging ring animates alongside the main icon,
    /// and two or more ring instances fall back to their static frames so the
    /// per-frame raster cost stays bounded. The main icon is unaffected — it
    /// owns its own surface and its own claim (see the design doc §7).
    private var animatedChargingInstanceIDs: Set<UUID> {
        guard isChargingAnimationAllowed else { return [] }
        let candidates = visibleChargingRingInstanceIDs
        guard candidates.count <= maxAnimatedInstances else { return [] }
        return candidates
    }

    /// Reports a persistent ring raster failure at most once per minute per
    /// instance. The runtime keeps retrying (and keeps the item hidden), so the
    /// log is the only way to tell "no data yet" apart from a broken renderer.
    private func logRingRenderFailure(id: UUID) {
        let failureNow = Date()
        if let last = ringRenderFailureLoggedAt[id],
           failureNow.timeIntervalSince(last) < Self.ringRenderFailureLogInterval {
            return
        }
        ringRenderFailureLoggedAt[id] = failureNow
        menuBarInstancesRuntimeLogger.error(
            "Ring instance raster failed; staying hidden and retrying. id=\(id.uuidString, privacy: .public)"
        )
    }

    /// Light/dark half of the icon theme taken from the menu bar's own
    /// appearance, never from the system icon-style preference. The style half
    /// belongs to the Dock icon background and is irrelevant for menu-bar ink,
    /// so `.defaultStyle` is honest here.
    private static func menuBarInkTheme(for appearance: NSAppearance) -> SystemIconAppearanceTheme {
        // `bestMatch` always resolves one of the two base appearances for a
        // status-bar button (vibrant variants match their base), so there is no
        // nil fallback to handle; a wrong guess here would show black ink on a
        // dark bar, which the appearance observation re-renders on.
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return SystemIconAppearanceTheme(
            style: .defaultStyle,
            appearance: isDark ? .dark : .light
        )
    }

    private func clearTextLayerPresenters(id: UUID) {
        textViews.removeValue(forKey: id)?.removeFromSuperview()
    }

    // MARK: - Clicks

    // MARK: - Hover

    /// Hover targets resolved live for the shared global mouse-moved monitor.
    /// No hover-setting gate here: the consumers decide. The hover machinery
    /// only runs while the setting is on, and the outside-click policy needs
    /// the frames regardless so instance clicks are toggles, not dismissals.
    private func instanceHoverTargets() -> [MenuBarInstanceHoverTarget] {
        var targets: [MenuBarInstanceHoverTarget] = []
        for instance in configuration.instances
        where instance.isEnabled && instance.hasVisibleContent {
            guard case .showPanel(let raw) = MenuBarInstanceActivationResolver.resolve(
                instance.clickAction, forHover: true),
                let button = buttonByInstance[instance.id],
                let window = button.window else { continue }
            let frame = window.convertToScreen(
                button.convert(button.bounds, to: nil))
            guard frame.width > 1, frame.height > 1 else { continue }
            targets.append(MenuBarInstanceHoverTarget(
                instanceID: instance.id,
                routeRaw: raw,
                presentation: instance.detailPresentation,
                frame: frame,
                button: button
            ))
        }
        return targets
    }

    /// Tears the runtime down.
    ///
    /// Callers **must** call this: it is the only path that releases the
    /// charging-clock token and the Reduce Motion observer. A runtime dropped
    /// without `stop()` would leave the shared 20 Hz clock believing it still
    /// has a surface to paint, and would keep receiving system notifications.
    /// Tests assert the released state in their teardown.
    func stop() {
        // Drop the phase sink before releasing the claim: stopping the last
        // surface also stops the clock, and a stopped clock must not paint one
        // more frame into a runtime that is going away.
        chargingPhaseCancellable = nil
        statusBarController.defaultGroupMainIconDidChange = nil
        statusBarController.mainIconVisibilityDidChange = nil
        if let spaceChangeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceChangeObserver)
            self.spaceChangeObserver = nil
        }
        if let reduceMotionObserver {
            reduceMotionNotificationCenter.removeObserver(reduceMotionObserver)
            self.reduceMotionObserver = nil
        }
        releaseChargingClockClaim()
        chargingRingInstanceIDs.removeAll()
        scenes.removeAll()
        trailingRenderTask?.cancel()
        trailingRenderTask = nil
        cancelableRemoveAll()
        footprintCache.removeAll(keepingCapacity: false)
        for view in textViews.values { view.removeFromSuperview() }
        textViews.removeAll()
        for presenter in overlayPresenters.values { presenter.clear() }
        overlayPresenters.removeAll()
        for presenter in systemLayerPresenters.values { presenter.clear() }
        systemLayerPresenters.removeAll()
        for presenter in ringLayerPresenters.values { presenter.clear() }
        ringLayerPresenters.removeAll()
        ringFrameCaches.removeAll()
        ringFrameSizes.removeAll()
        ringFrameKeys.removeAll()
        statusBarController.endDefaultGroupHosting()
        groupCompositions.removeAll()
        groupRenderCache.removeAll()
        groupTextInks.removeAll()
        groupRingInks.removeAll()

        ringRenderFailureLoggedAt.removeAll()
    }

    func trimForMemoryPressure() {
        for cache in ringFrameCaches.values {
            cache.trimForMemoryPressure()
        }
    }

    private func pruneRingFrameCaches(keeping ids: Set<UUID>) {
        let staleIDs = ringFrameCaches.keys.filter { !ids.contains($0) }
        for id in staleIDs {
            ringFrameCaches.removeValue(forKey: id)?.reset()
        }
        ringFrameSizes = ringFrameSizes.filter { ids.contains($0.key) }
        ringFrameKeys = ringFrameKeys.filter { ids.contains($0.key) }
    }

    /// Drops this runtime's claim without evaluating whether another one is
    /// warranted; `stop` is teardown, not a state change.
    private func releaseChargingClockClaim() {
        guard let token = chargingClockToken else { return }
        chargingClockToken = nil
        chargingEffectClock.endAnimationPreview(token)
    }

    private func cancelableRemoveAll() {
        statusBarController.menuBarInstanceHoverProvider = nil
        buttonByInstance.removeAll()
        groupButtons.removeAll()
        groupCompositions.removeAll()
        appearanceObservations.values.forEach { $0.invalidate() }
        appearanceObservations.removeAll()
        cancellables.removeAll()
        items?.removeAll()
        store.hardwareMetrics.end(.menuBarCenter)
        // Mirror `updateDemand`: a stopped runtime must not keep power sampling
        // alive after its last instance showed a power metric.
        store.powerSampling.end(.menuBarInstance)
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
        // A merged item shares one button, so the pointer's x decides whether
        // the click belongs to a member or to the group itself.
        if let raw = sender.identifier?.rawValue, raw.hasPrefix(Self.groupIdentifierPrefix) {
            let idString = String(raw.dropFirst(Self.groupIdentifierPrefix.count))
            guard let id = UUID(uuidString: idString),
                  let group = menuBarGroups.group(id: id) else { return }
            if isRightClick {
                showRightClickMenu(group: group, button: sender)
                return
            }
            // The status bar hands the button an event whose location is the
            // button's own centre, so the event cannot say which member was
            // hit. The pointer's real position can.
            let point = groupClickPoint(sender: sender, event: event)
            let frame = overlayPresenters[id]?.currentContentFrame
                ?? systemLayerPresenters[id]?.currentContentFrame
            guard let member = groupCompositions[id]?.clickTarget(
                buttonX: point.x, bounds: sender.bounds, layerFrame: frame
            ) else { return }
            switch member {
            case .mainIcon:
                statusBarController.togglePopover(anchoredTo: sender, groupedMainIcon: true)
            case .instance(let instanceID):
                if let instance = configuration.instances.first(where: { $0.id == instanceID }) {
                    performClick(instance: instance, button: sender)
                }
            }
            return
        }
        guard let idString = sender.identifier?.rawValue,
              let id = UUID(uuidString: idString),
              let instance = configuration.instances.first(where: { $0.id == id }) else { return }
        if isRightClick {
            showRightClickMenu(instance: instance, button: sender)
            return
        }
        performClick(instance: instance, button: sender)
    }

    /// Runs one instance's left-click action. Shared by a standalone item and a
    /// member inside a merged item, so grouping never changes what a click does.
    private func performClick(instance: MenuBarInstance, button: NSStatusBarButton) {
        let id = instance.id
        switch MenuBarInstanceActivationResolver.resolve(instance.clickAction, forHover: false) {
        case .noop:
            break
        case .followMainIcon:
            statusBarController.togglePopover(anchoredTo: button)
        case .showPanel(let raw):
            if statusBarController.isStatusPanelShown,
               statusBarController.presentedInstanceID == id {
                if statusBarController.isInstancePanelPresentedByHover {
                    statusBarController.pinInstancePanelFromHover()
                } else {
                    statusBarController.dismissInstancePanel()
                }
            } else {
                statusBarController.presentInstancePanel(
                    instanceID: id,
                    routeRaw: raw,
                    presentation: instance.detailPresentation,
                    anchorButton: button,
                    presentedByHover: false
                )
            }
        case .openAppSettings:
            openSettings()
        case .openActivityMonitor:
            openActivityMonitor()
        case .openSystemSettings(let pane):
            openSystemSettings(pane)
        }
    }

    /// A merged item's right-click always belongs to the group: one region must
    /// not host two different context menus depending on where inside it the
    /// pointer happened to land.
    private func showRightClickMenu(group: MenuBarGroup, button: NSStatusBarButton) {
        let action = MenuBarInstanceRightClickResolver.action(
            for: group.rightClick,
            mainAction: settings.menuBarRightClickAction
        )
        let outcome = MenuBarRightClickRouter.outcome(
            for: action,
            availability: statusBarController.quickActionAvailability
        )
        if outcome != .showContextMenu, statusBarController.performRightClickOutcome(outcome) {
            return
        }
        statusBarController.showContextMenu(anchoredTo: button)
    }

    /// Where inside the button the pointer actually is.
    ///
    /// `NSStatusBarButton` delivers a click whose `locationInWindow` is the
    /// button's centre regardless of where the pointer is (verified through the
    /// group click log), so the live pointer position is converted instead and
    /// only falls back to the event when the button has no window yet.
    private func groupClickPoint(sender: NSStatusBarButton, event: NSEvent?) -> CGPoint {
        if let window = sender.window {
            let pointer = window.convertPoint(fromScreen: NSEvent.mouseLocation)
            return sender.convert(pointer, from: nil)
        }
        return sender.convert(event?.locationInWindow ?? .zero, from: nil)
    }

    private func showRightClickMenu(instance: MenuBarInstance, button: NSStatusBarButton) {
        contextMenu.show(for: instance, button: button)
    }

    /// Identifier prefix that marks a status-item button as a merged group
    /// rather than one instance's own item.
    static let groupIdentifierPrefix = "group:"


    private func userRemoved(_ id: UUID) {
        guard var instance = settings.menuBarInstances.instances.first(where: { $0.id == id }) else { return }
        instance.isEnabled = false
        settings.updateMenuBarInstance(instance)
    }

    private func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func openSystemSettings(_ pane: SystemSettingsPane) {
        let identifier: String
        switch pane {
        case .wifi: identifier = "x-apple.systempreferences:com.apple.wifi-settings-extension"
        case .bluetooth: identifier = "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension"
        case .battery: identifier = "x-apple.systempreferences:com.apple.Battery-Settings.extension"
        case .sound: identifier = "x-apple.systempreferences:com.apple.Sound-Settings.extension"
        case .network: identifier = "x-apple.systempreferences:com.apple.Network-Settings.extension"
        }
        if let url = URL(string: identifier) {
            NSWorkspace.shared.open(url)
        }
    }
    /// Installs or updates the live-drawing ink view for one text instance.
    ///
    /// The view draws in `draw(_:)`, so the ink re-resolves against the menu bar
    /// appearance whenever the bar redraws (a Space swipe included) instead of
    /// keeping the colour it was rasterized with. It is centred like the image
    /// the status item used to carry, and snapped to the device pixel grid.
    private func presentLiveInk(
        _ input: MenuBarRenderInput,
        measurement: MenuBarInstanceMeasurement,
        in button: NSStatusBarButton?,
        scale: CGFloat,
        id: UUID
    ) {
        // Switching an instance to a ring drops its text ink first.
        ringLayerPresenters.removeValue(forKey: id)?.clear()
        guard let button else { return }
        let view = textViews[id] ?? MenuBarInstanceTextView(input: input, measurement: measurement)
        if view.superview !== button {
            view.removeFromSuperview()
            button.addSubview(view)
        }
        textViews[id] = view
        view.update(input: input, measurement: measurement)
        let frame = StatusIconGeometry.contentFrame(
            in: button.bounds,
            contentSize: NSSize(
                width: CGFloat(measurement.totalWidth),
                height: CGFloat(measurement.totalHeight)
            ),
            snappingTo: scale
        )
        if !Self.sizesMatch(view.frame, frame) {
            view.frame = frame
        }
        view.needsDisplay = true
    }

    /// Presents a merged item's two ink layers, the same split the standalone
    /// text path used before it moved to a live view. The system layer sits
    /// below the explicit-colour overlay; a missing layer clears its presenter
    /// so stale ink from the previous frame cannot remain.
    private func presentLayerImages(
        system: CGImage?,
        custom: CGImage?,
        systemChanged: Bool,
        customChanged: Bool,
        size: NSSize,
        scale: CGFloat,
        in button: NSStatusBarButton?,
        id: UUID
    ) {
        guard let button else { return }
        // Ring ink lives in its own overlaid layer. Switching a group member
        // back to text must remove it before the layer presenters draw.
        ringLayerPresenters.removeValue(forKey: id)?.clear()
        if systemChanged {
            if let system {
                let presenter = systemLayerPresenters[id] ?? StatusBarAnimationLayerPresenter()
                systemLayerPresenters[id] = presenter
                _ = presenter.display(
                    system,
                    in: button,
                    contentSize: size,
                    backingScale: scale,
                    zPosition: 0
                )
            } else {
                systemLayerPresenters[id]?.clear()
            }
        }
        if customChanged {
            if let custom {
                let overlay = overlayPresenters[id] ?? StatusBarAnimationLayerPresenter()
                overlayPresenters[id] = overlay
                _ = overlay.display(
                    custom,
                    in: button,
                    contentSize: size,
                    backingScale: scale
                )
            } else {
                overlayPresenters[id]?.clear()
            }
        }
    }

    private static func sizesMatch(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 0.01 && abs(lhs.minY - rhs.minY) <= 0.01
            && abs(lhs.width - rhs.width) <= 0.01 && abs(lhs.height - rhs.height) <= 0.01
    }

    /// A clear image that only reserves the status item's footprint. The actual
    /// ink is drawn by the ink layers, so this image never needs to change when
    /// a reading does.
    private func footprintImage(size: NSSize) -> NSImage {
        let key = FootprintKey(width: size.width, height: size.height)
        if let cached = footprintCache[key] { return cached }
        if footprintCache.count >= 32 { footprintCache.removeAll(keepingCapacity: true) }
        let image = Self.transparentImage(size: size)
        footprintCache[key] = image
        return image
    }

    private static func transparentImage(size: NSSize) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

}
