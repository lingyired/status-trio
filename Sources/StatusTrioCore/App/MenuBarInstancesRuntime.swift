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
    private var latestHardware = HardwareMetricsSnapshot()
    private var latestStatus: StatusSnapshot = .placeholder
    /// Avoid re-rendering an item when a status/hardware notification carries
    /// exactly the inputs that produced its current image. Panel opens fire an
    /// immediate status refresh, which often lands on top of a scheduled menu
    /// bar refresh with unchanged readings.
    private var renderedFingerprints: [UUID: RenderFingerprint] = [:]
    /// One threshold tracker per ring instance, owned for as long as the
    /// instance renders. A fresh tracker per frame would keep every hardware
    /// ring at `.normal`, because escalation needs consecutive samples from the
    /// same tracker.
    private(set) var ringTrackers: [UUID: HardwareRingStatusTracker] = [:]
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
            var batteryLevel: Double?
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
    private var templatePresenters: [UUID: StatusBarTemplateImagePresenter] = [:]
    private var overlayPresenters: [UUID: StatusBarAnimationLayerPresenter] = [:]
    /// System ink for text-only instances is written to a CALayer instead of an
    /// NSImageView. A layer content update does not make AppKit rebuild the
    /// status item's menu-bar replicant snapshot, which is the dominant idle
    /// cost when several instances refresh every couple of seconds.
    private var systemLayerPresenters: [UUID: StatusBarAnimationLayerPresenter] = [:]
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
    /// The menu-bar charging-effect preference, mirrored from its publisher.
    ///
    /// `@Published` emits inside `willSet`, so reading the store from inside the
    /// sink would still see the old value; the sink's payload is the only
    /// correct source. Every scene decision below reads this mirror instead, so
    /// one write updates the scene, the claim and the raster on the same turn.
    private var menuBarChargingEffectEnabled: Bool
    /// One resolved scene per ring instance. A scene depends on the instance
    /// fields, the live inputs, the settings and the hardware tracker's sample
    /// history — never on the charging phase — so a data frame resolves it once
    /// and the 20 Hz phase frames reuse it instead of re-running the mapper and
    /// resolver on every frame.
    private var ringSceneCache: [UUID: RingSceneCacheEntry] = [:]
    /// The inputs the cached scenes were resolved from. A data frame with the
    /// same key resolves the same scenes, so it reuses the cache instead of
    /// rebuilding every ring (a panel open or a settings-driven repaint must not
    /// cost one mapper + resolver pass per ring).
    private var ringSceneDataKey: RingSceneDataKey?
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
    /// Bumped on every settings write. A cached scene older than this revision
    /// is rebuilt even on a phase frame, so the cache can never outlive the
    /// settings it was derived from.
    private var ringSceneInputsVersion = 0
    /// Test-visible: how many ring scenes this runtime has resolved. Phase
    /// frames must not increment it (see `testPhaseFramesReuseTheDataScene`).
    private(set) var ringSceneBuilds = 0
    /// Observes the system Reduce Motion change. Removed by `stop`.
    private var reduceMotionObserver: NSObjectProtocol?
    /// Center the Reduce Motion change is observed on; injected so tests can
    /// post a change without touching the machine's accessibility preferences.
    private let reduceMotionNotificationCenter: NotificationCenter

    private struct RingSceneCacheEntry {
        var scene: IconSceneState
        var inputsVersion: Int
    }

    /// Everything a ring scene's resolution depends on besides the phase.
    private struct RingSceneDataKey: Equatable {
        var configuration: MenuBarInstancesConfiguration
        var liveInputs: IconInstanceLiveInputs
        var settingsVersion: Int
    }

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
        super.init()
    }

    /// `statusBar` and `seedPresets` are injected only so runtime tests can use
    /// an in-memory bar and skip the built-in presets; the app passes nothing.
    func start(
        statusBar: MenuBarStatusBarProviding = SystemStatusBar(),
        seedPresets: Bool = true
    ) {
        items = MenuBarInstancesController(
            statusBar: statusBar,
            onUserRemoved: { [weak self] id in
                self?.userRemoved(id)
            },
            purgeAutosaveState: purgeAutosaveState
        )
        // Hover for instances shares the controller's global mouse-moved
        // monitor: `NSTrackingArea` never delivers enter/exit on status-bar
        // buttons, so the controller resolves pointer frames against the
        // targets resolved here.
        statusBarController.menuBarInstanceHoverProvider = { [weak self] in
            self?.instanceHoverTargets() ?? []
        }
        if seedPresets {
            MenuBarInstancePresetSeeder.ensureBuiltIns(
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

        settings.$menuBarInstances
            .removeDuplicates()
            .sink { [weak self] config in self?.apply(config) }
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
        // "Dock Only" hides the whole surface and "Both"/"Menu Bar" bring it
        // back. Re-sync so items keep their saved positions while hidden.
        lastMenuBarVisibleState = settings.appIconPlacement.showsMenuBarInstances
        latestAppIconPlacement = settings.appIconPlacement
        settings.$appIconPlacement
            .removeDuplicates()
            .sink { [weak self] placement in
                guard let self else { return }
                let visible = placement.showsMenuBarInstances
                // The first delivery is the current value; only a real change
                // may re-sync (and repaint) the surface.
                guard visible != self.lastMenuBarVisibleState else { return }
                self.lastMenuBarVisibleState = visible
                // The payload is the new value: `@Published` emits from
                // `willSet`, so the store still reports the old placement here.
                self.latestAppIconPlacement = placement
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
                self.ringSceneInputsVersion &+= 1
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

        store.$isDisplayAsleep
            .removeDuplicates()
            .sink { [weak self] isAsleep in
                guard let self else { return }
                isDisplayAsleep = isAsleep
                if isAsleep {
                    lastAsleepRenderAt = Date()
                } else {
                    lastAsleepRenderAt = nil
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

    private func apply(_ config: MenuBarInstancesConfiguration) {
        configuration = config
        items.sync(config, menuBarVisible: menuBarItemsVisible)
        renderedFingerprints.removeAll()
        let currentIDs = Set(items.itemIDs)
        // Buttons of removed instances are not reused (ids are UUIDs); drop
        // them so long editing sessions cannot accumulate stale references.
        buttonByInstance = buttonByInstance.filter { currentIDs.contains($0.key) }
        appearanceObservations = appearanceObservations.filter { currentIDs.contains($0.key) }
        for id in templatePresenters.keys where !currentIDs.contains(id) {
            templatePresenters[id]?.clear()
        }
        templatePresenters = templatePresenters.filter { currentIDs.contains($0.key) }
        for id in overlayPresenters.keys where !currentIDs.contains(id) {
            overlayPresenters[id]?.clear()
        }
        overlayPresenters = overlayPresenters.filter { currentIDs.contains($0.key) }
        for id in systemLayerPresenters.keys where !currentIDs.contains(id) {
            systemLayerPresenters[id]?.clear()
        }
        systemLayerPresenters = systemLayerPresenters.filter { currentIDs.contains($0.key) }
        ringTrackers = ringTrackers.filter { currentIDs.contains($0.key) }
        ringSceneCache = ringSceneCache.filter { currentIDs.contains($0.key) }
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
                Task { @MainActor in self?.scheduleRender() }
            }
        }
        updateDemand(config)
        renderAll()
    }

    private func updateDemand(_ config: MenuBarInstancesConfiguration) {
        // "Dock Only" hides the whole surface: nothing samples for items that
        // draw no status bar.
        let displayable = menuBarItemsVisible
            ? config.instances.filter { $0.isEnabled && $0.hasVisibleContent }
            : []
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
        // A hidden menu bar still owns its instances, but nothing samples or
        // animates for them. `apply` restores the surface and calls back in.
        guard menuBarItemsVisible else {
            chargingRingInstanceIDs = []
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
        // Resolve every ring scene once for this data frame, then render. The
        // charging claim is decided from the complete set instead of from a
        // half-updated one, so a frame never animates one instance and drops
        // its sibling for being over the budget.
        prepareRingScenes(now: frameNow)
        // A data tick that lands mid-animation must keep the live phase, or the
        // item drops back to the static frame until the next tick.
        let livePhase = chargingEffectClock.phase
        for instance in configuration.instances where instance.hasVisibleContent && instance.isEnabled {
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
            let fingerprint = RenderFingerprint.lines(.init(
                instance: instance,
                readingText: readings.mapValues(\.text),
                batteryLevel: readings[.batteryLevel]?.value,
                colors: settings.hardwareMonitorMetricColors,
                appearance: appearance.name.rawValue,
                scale: 2
            ))
            if renderedFingerprints[instance.id] == fingerprint { continue }
            let input = MenuBarRenderInput(
                instance: instance,
                readings: readings,
                colorOverrides: settings.hardwareMonitorMetricColors
            )
            let measurement = MenuBarInstanceRenderer.measure(input, appearance: appearance)
            let layers = MenuBarInstanceRenderer.renderLayers(
                input,
                appearance: appearance,
                scale: 2,
                measurement: measurement
            )
            let footprint: NSImage?
            if layers.system != nil || layers.custom != nil {
                footprint = footprintImage(size: layers.size)
            } else {
                footprint = nil
            }
            items.update(
                id: instance.id,
                renderState: MenuBarRenderState(image: footprint, width: CGFloat(measurement.totalWidth))
            )
            presentLayerImages(layers, in: item.button, id: instance.id)
            renderedFingerprints[instance.id] = fingerprint
        }
        refreshChargingClockClaim()
    }

    // MARK: - Ring scenes

    /// Resolves every visible ring instance's scene for this data frame and
    /// records which of them draw the charging effect.
    ///
    /// A ring scene is phase-independent, but it does depend on the live
    /// inputs, the settings, the instance fields and the hardware tracker's
    /// sample history — all of which can change between data frames. Resolving
    /// once here lets the 20 Hz phase frames reuse the result: the animation
    /// pays for one composite raster per frame, not for a mapper + resolver +
    /// scene build per frame.
    private func prepareRingScenes(now: Date) {
        let dataKey = RingSceneDataKey(
            configuration: configuration,
            liveInputs: sceneLiveInputs(),
            settingsVersion: ringSceneInputsVersion
        )
        // Same data and same settings: the cached scenes are already the answer,
        // so a repaint that was triggered by something else (a panel open, an
        // appearance change) pays no resolver pass at all.
        let reusesCache = dataKey == ringSceneDataKey
        ringSceneDataKey = dataKey
        var liveIDs: Set<UUID> = []
        for instance in configuration.instances
        where instance.isEnabled && instance.hasVisibleContent {
            guard case .ring(let fields) = instance.content,
                  items.item(for: instance.id) != nil else { continue }
            let scene: IconSceneState
            if reusesCache, let cached = ringSceneCache[instance.id] {
                scene = cached.scene
            } else {
                scene = buildRingScene(for: instance.id, fields: fields, now: now)
            }
            if scene.outerRing?.effect != nil {
                liveIDs.insert(instance.id)
            }
        }
        // Parity with the main icon: the menu-bar preference decides whether
        // this surface draws the effect at all. Dropping it here is also what
        // keeps the runtime from claiming the clock while the main icon is
        // static.
        chargingRingInstanceIDs = menuBarChargingEffectEnabled ? liveIDs : []
    }

    /// The live inputs this runtime resolves ring scenes from.
    ///
    /// The installed environment reads the controllers directly, which is wrong
    /// for a `@Published` `willSet` sink: the state has not moved yet. The two
    /// payload mirrors overwrite those fields, so one input-source/HP write
    /// renders the new value on the same turn.
    ///
    /// `systemPower` is kept only while an enabled, visible ring centre reads
    /// it. Leaving the shared watts rail in the key would rebuild every ring
    /// scene on each power sample even when no instance draws it.
    /// Whether the menu bar may show custom instances. "Dock Only" is the one
    /// placement that empties the bar, including the instances.
    /// Mirrors the last applied placement so a redundant publisher delivery
    /// cannot trigger a second render pass.
    /// Whether the hidden-surface demand has already been released.
    private var demandIsSuppressed = false

    private var lastMenuBarVisibleState = true
    /// Mirrors the placement delivered by the publisher, because the sink runs
    /// inside `willSet` where the store still holds the old value.
    private var latestAppIconPlacement: AppIconPlacement?

    private var menuBarItemsVisible: Bool {
        (latestAppIconPlacement ?? settings.appIconPlacement).showsMenuBarInstances
    }

    private func sceneLiveInputs() -> IconInstanceLiveInputs {
        var live = IconInstanceSceneBuilder.installedEnvironment.liveInputs()
        live.inputSourceState = latestInputSourceState
        live.isHighPowerMode = latestHighPowerMode
        if !usesSystemPowerSample {
            live.systemPower = nil
        }
        return live
    }

    /// Whether any enabled, visible ring instance's centre shows whole-machine
    /// watts. Only then does the shared power sample belong in the scene key.
    private var usesSystemPowerSample: Bool {
        configuration.instances.contains { instance in
            guard instance.isEnabled, instance.hasVisibleContent,
                  case .ring(let fields) = instance.content else { return false }
            return fields.connectionCenterSource.needsPowerSampling
        }
    }

    /// The cached scene for one ring instance, resolved by the last data frame.
    /// Internal for runtime tests: it lets them assert the actual centre/colour
    /// a repaint produced instead of only counting image assignments.
    func cachedRingScene(for id: UUID) -> IconSceneState? {
        ringSceneCache[id]?.scene
    }

    /// The cached scene for one ring instance, rebuilt when the settings moved
    /// on since it was resolved. Phase frames reach the cache; data frames
    /// replace it through `prepareRingScenes`.
    private func ringScene(
        for instance: MenuBarInstance,
        fields: IconLayerFields,
        now: Date
    ) -> IconSceneState {
        if let cached = ringSceneCache[instance.id],
           cached.inputsVersion == ringSceneInputsVersion {
            return cached.scene
        }
        return buildRingScene(for: instance.id, fields: fields, now: now)
    }

    /// Owns the tracker of one instance for as long as it renders, then stores
    /// the resolved scene and counts the build.
    private func buildRingScene(
        for id: UUID,
        fields: IconLayerFields,
        now: Date
    ) -> IconSceneState {
        let tracker = ringTrackers[id] ?? {
            let tracker = HardwareRingStatusTracker()
            ringTrackers[id] = tracker
            return tracker
        }()
        let scene = IconInstanceSceneBuilder.scene(
            fields: fields,
            store: settings,
            now: now,
            environment: IconInstanceSceneBuilder.installedEnvironment
                .withLiveInputs(sceneLiveInputs()),
            tracker: tracker
        )
        ringSceneCache[id] = RingSceneCacheEntry(
            scene: scene,
            inputsVersion: ringSceneInputsVersion
        )
        ringSceneBuilds += 1
        return scene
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
        let scene = ringScene(for: instance, fields: fields, now: now)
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
        // The status-item image carries all ring ink; drop the text path's
        // layer presenters when an instance changes content type.
        clearLayerPresenters(id: instance.id)
        guard let render = RingIconInstanceRenderer.render(
            scene: scene,
            size: size,
            scale: 2,
            appearance: theme,
            phase: effectivePhase
        ) else {
            // Do not cache a failed raster: the next pass retries. The
            // controller hides a zero-image state instead of leaving a blank
            // zero-width slot.
            renderedFingerprints[instance.id] = nil
            logRingRenderFailure(id: instance.id)
            items.update(
                id: instance.id,
                renderState: MenuBarRenderState(image: nil, width: 0)
            )
            return
        }
        items.update(
            id: instance.id,
            renderState: MenuBarRenderState(image: render.image, width: render.width)
        )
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
        // for a scene build.
        let ids = animatedChargingInstanceIDs
        guard !ids.isEmpty else { return }
        let frameNow = sceneNow()
        for instance in configuration.instances where ids.contains(instance.id) {
            guard case .ring(let fields) = instance.content,
                  let item = items.item(for: instance.id) else { continue }
            renderRingInstance(
                instance,
                fields: fields,
                appearance: item.button?.effectiveAppearance ?? NSApp.effectiveAppearance,
                now: frameNow,
                phase: phase
            )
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
        var ids: Set<UUID> = []
        for instance in configuration.instances
        where instance.isEnabled && instance.hasVisibleContent {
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

    private func clearLayerPresenters(id: UUID) {
        templatePresenters.removeValue(forKey: id)?.clear()
        overlayPresenters.removeValue(forKey: id)?.clear()
        systemLayerPresenters.removeValue(forKey: id)?.clear()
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
        if let reduceMotionObserver {
            reduceMotionNotificationCenter.removeObserver(reduceMotionObserver)
            self.reduceMotionObserver = nil
        }
        releaseChargingClockClaim()
        chargingRingInstanceIDs.removeAll()
        ringSceneCache.removeAll()
        ringSceneDataKey = nil
        trailingRenderTask?.cancel()
        trailingRenderTask = nil
        cancelableRemoveAll()
        footprintCache.removeAll(keepingCapacity: false)
        for presenter in systemLayerPresenters.values { presenter.clear() }
        systemLayerPresenters.removeAll()
        ringTrackers.removeAll()
        ringRenderFailureLoggedAt.removeAll()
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
        guard let idString = sender.identifier?.rawValue,
              let id = UUID(uuidString: idString),
              let instance = configuration.instances.first(where: { $0.id == id }) else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showRightClickMenu(instance: instance, button: sender)
            return
        }
        switch MenuBarInstanceActivationResolver.resolve(instance.clickAction, forHover: false) {
        case .noop:
            break
        case .followMainIcon:
            statusBarController.togglePopover()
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
                    anchorButton: sender,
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

    private func showRightClickMenu(instance: MenuBarInstance, button: NSStatusBarButton) {
        // The instance's own right-click choice: a concrete quick action or the
        // main icon's current setting. Anything that cannot run right now (or
        // that asks for a menu) falls through to the context menu below, so a
        // right-click never silently does nothing.
        let action = MenuBarInstanceRightClickResolver.action(
            for: instance.rightClick,
            mainAction: settings.menuBarRightClickAction
        )
        let outcome = MenuBarRightClickRouter.outcome(
            for: action,
            availability: statusBarController.quickActionAvailability
        )
        if outcome != .showContextMenu, statusBarController.performRightClickOutcome(outcome) {
            return
        }

        let menu = NSMenu()

        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !version.isEmpty {
            let versionItem = NSMenuItem(title: "Status Trio v\(version)", action: nil, keyEquivalent: "")
            versionItem.isEnabled = false
            menu.addItem(versionItem)
            menu.addItem(.separator())
        }

        let settings = NSMenuItem(
            title: localization.string(.menuSettings),
            action: #selector(openAppSettingsFromMenu(_:)),
            keyEquivalent: ""
        )
        settings.target = self
        menu.addItem(settings)

        let editStyle = NSMenuItem(
            title: localization.string(.menuBarInstanceEditStyle),
            action: #selector(editInstanceStyle(_:)),
            keyEquivalent: ""
        )
        editStyle.target = self
        editStyle.representedObject = instance.id.uuidString
        menu.addItem(editStyle)
        menu.addItem(.separator())

        let disable = NSMenuItem(
            title: localization.string(.menuBarInstanceDisable),
            action: #selector(disableInstance(_:)),
            keyEquivalent: ""
        )
        disable.target = self
        disable.representedObject = instance.id.uuidString
        menu.addItem(disable)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func openAppSettingsFromMenu(_ sender: NSMenuItem) {
        openSettings()
    }

    @objc private func editInstanceStyle(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String,
              let id = UUID(uuidString: idString) else { return }
        openMenuBarInstanceSettings(id)
    }

    @objc private func disableInstance(_ sender: NSMenuItem) {
        guard let idString = sender.representedObject as? String, let id = UUID(uuidString: idString),
              var instance = settings.menuBarInstances.instances.first(where: { $0.id == id }) else { return }
        instance.isEnabled = false
        settings.updateMenuBarInstance(instance)
    }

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
    private func presentLayerImages(
        _ layers: MenuBarRenderedLayers,
        in button: NSStatusBarButton?,
        id: UUID
    ) {
        guard let button else { return }
        if let system = layers.system, layers.custom == nil {
            // Text-only instances: write the already-coloured system ink to a
            // layer. Updating an NSImageView (or the status item image) makes
            // AppKit rebuild its replicant snapshot every tick; a layer content
            // update does not.
            templatePresenters[id]?.clear()
            overlayPresenters[id]?.clear()
            if let cgImage = system.cgImage(
                forProposedRect: nil,
                context: nil,
                hints: nil
            ) {
                let presenter = systemLayerPresenters[id] ?? StatusBarAnimationLayerPresenter()
                systemLayerPresenters[id] = presenter
                _ = presenter.display(
                    cgImage,
                    in: button,
                    contentSize: system.size,
                    backingScale: 2
                )
            }
        } else {
            systemLayerPresenters[id]?.clear()
            if let system = layers.system {
                let template = templatePresenters[id] ?? StatusBarTemplateImagePresenter()
                templatePresenters[id] = template
                template.display(system, in: button, contentSize: system.size)
            } else {
                templatePresenters[id]?.clear()
            }
            if let custom = layers.custom,
               let cgImage = custom.cgImage(
                   forProposedRect: nil,
                   context: nil,
                   hints: nil
               ) {
                let overlay = overlayPresenters[id] ?? StatusBarAnimationLayerPresenter()
                overlayPresenters[id] = overlay
                _ = overlay.display(
                    cgImage,
                    in: button,
                    contentSize: custom.size,
                    backingScale: 2
                )
            } else {
                overlayPresenters[id]?.clear()
            }
        }
    }

    /// A clear image that only reserves the status item's footprint. The actual
    /// ink is drawn by the template image view and the overlay layer, so this
    /// image never needs to change when a reading does.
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
