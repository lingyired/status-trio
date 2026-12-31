import AppKit
import Combine
import XCTest
@testable import StatusTrioCore

/// A ring instance has to reach a real status item, keep its own image while a
/// sibling is disabled, hide instead of leaving a blank slot before its first
/// successful raster, and demand exactly the hardware samples its three layers
/// read. These drive `MenuBarInstancesRuntime` with a fake status bar so no
/// native menu-bar item is presented.
@MainActor
final class RingIconInstancesRuntimeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    /// The runtime reads this once per frame. Tests move it forward to prove
    /// the render fingerprint does not include the wall clock.
    private var sceneClock = Date(timeIntervalSince1970: 1_790_000_000)

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var settings: SettingsStore!
    private var store: SystemStatusStore!
    /// High Power Mode is driven through its real controller/publisher; this
    /// fake keeps the helper off the machine.
    private var highPowerClient: RingRuntimeHighPowerClient!
    private var localization: Localization!
    private var statusBarController: StatusBarController!
    private var mainStatusItem: RingRuntimeStatusItem!
    private var runtime: MenuBarInstancesRuntime!
    private var bar: RingRuntimeFakeBar!
    private var purged: [UUID] = []
    /// The clock a test handed to the runtime. Kept so teardown can prove
    /// `stop()` released the claim instead of leaving the 20 Hz loop behind.
    private var testClock: ChargingEffectClock?

    override func setUp() async throws {
        suiteName = "StatusTrioCoreTests.RingIconInstancesRuntime.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        settings = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        highPowerClient = RingRuntimeHighPowerClient()
        store = SystemStatusStore(
            batteryMonitor: RingRuntimeBatteryMonitor(),
            wifiMonitor: RingRuntimeWiFiMonitor(),
            volumeMonitor: RingRuntimeVolumeMonitor(),
            powerSampling: PowerSamplingService(reader: { _ in .empty }),
            hardwareMetrics: HardwareMetricsService(
                automaticScheduling: false,
                reader: { _, _ in .empty }
            ),
            highPowerMode: HighPowerModeController(
                client: highPowerClient,
                platformSupported: true
            )
        )
        localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        configureStatusBarController()
        InstallFixture.install(live: Self.liveInputs(now: now))
    }

    private func configureStatusBarController() {
        let iconPresentation = makeTestIconPresentation(store: store, settings: settings)
        let mainStatusItem = RingRuntimeStatusItem()
        self.mainStatusItem = mainStatusItem
        statusBarController = StatusBarController(
            store: store,
            settings: settings,
            iconPresentation: iconPresentation,
            localization: localization,
            isVisible: false,
            statusItemDefaults: defaults,
            openSettings: {},
            quitAction: {},
            renderMenuBarBase: { _, _, _, _ in nil },
            statusItemFactory: { mainStatusItem }
        )
    }

    override func tearDown() async throws {
        runtime?.stop()
        // `stop()` is the only path that releases the runtime's clock token and
        // its Reduce Motion observer. A leaked token would keep the shared
        // 20 Hz loop alive with nothing left to draw it.
        if let testClock {
            XCTAssertEqual(
                testClock.animationClaimCount,
                0,
                "stop() must release the runtime's animation claim"
            )
            XCTAssertFalse(
                testClock.hasAnimationSurface,
                "no animation surface may outlive the runtime"
            )
            XCTAssertFalse(testClock.isRunning, "the shared clock must not keep ticking")
        }
        testClock = nil
        runtime = nil
        // Cancel a probe a High Power Mode test may have left running; stopping
        // the controller also drops its helper state.
        store?.highPowerMode.setEnabled(false)
        IconInstanceSceneBuilder.installedEnvironment = .builtin
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        settings = nil
        store = nil
        highPowerClient = nil
        localization = nil
        statusBarController = nil
        mainStatusItem = nil
        bar = nil
        purged = []
    }

    private enum InstallFixture {
        @MainActor
        static func install(live: IconInstanceLiveInputs) {
            IconInstanceSceneBuilder.installedEnvironment = .installed(
                liveInputs: { live },
                registry: { BuiltinIconPlugins.makeRegistry() }
            )
        }
    }

    private func makeRuntime(
        chargingClock: ChargingEffectClock? = nil,
        readReduceMotion: @escaping () -> Bool = { false },
        reduceMotionNotificationCenter: NotificationCenter = NotificationCenter(),
        inputSourceChanges: AnyPublisher<InputSourceState, Never> =
            Empty<InputSourceState, Never>().eraseToAnyPublisher(),
        maxAnimatedInstances: Int = 1
    ) {
        purged = []
        runtime = MenuBarInstancesRuntime(
            store: store,
            settings: settings,
            statusBarController: statusBarController,
            localization: localization,
            openSettings: {},
            openMenuBarInstanceSettings: { _ in },
            diskCapacityCache: DiskCapacityCacheStore(
                defaults: defaults,
                key: "ringRuntime.diskCapacity"
            ),
            purgeAutosaveState: { [weak self] id in self?.purged.append(id) },
            sceneNow: { [unowned self] in self.sceneClock },
            chargingEffectClock: chargingClock,
            readReduceMotion: readReduceMotion,
            reduceMotionNotificationCenter: reduceMotionNotificationCenter,
            inputSourceChanges: inputSourceChanges,
            maxAnimatedInstances: maxAnimatedInstances
        )
    }

    private func startRuntime(
        instances: [MenuBarInstance],
        appearance: NSAppearance = NSAppearance(named: .aqua)!,
        chargingClock: ChargingEffectClock? = nil,
        readReduceMotion: @escaping () -> Bool = { false },
        reduceMotionNotificationCenter: NotificationCenter = NotificationCenter(),
        inputSourceChanges: AnyPublisher<InputSourceState, Never> =
            Empty<InputSourceState, Never>().eraseToAnyPublisher(),
        maxAnimatedInstances: Int = 1
    ) {
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: instances)
        bar = RingRuntimeFakeBar(appearance: appearance)
        makeRuntimeIfNeeded(
            chargingClock: chargingClock,
            readReduceMotion: readReduceMotion,
            reduceMotionNotificationCenter: reduceMotionNotificationCenter,
            inputSourceChanges: inputSourceChanges,
            maxAnimatedInstances: maxAnimatedInstances
        )
        runtime.start(statusBar: bar, seedPresets: false)
    }

    private func makeRuntimeIfNeeded(
        chargingClock: ChargingEffectClock? = nil,
        readReduceMotion: @escaping () -> Bool = { false },
        reduceMotionNotificationCenter: NotificationCenter = NotificationCenter(),
        inputSourceChanges: AnyPublisher<InputSourceState, Never> =
            Empty<InputSourceState, Never>().eraseToAnyPublisher(),
        maxAnimatedInstances: Int = 1
    ) {
        if runtime == nil {
            makeRuntime(
                chargingClock: chargingClock,
                readReduceMotion: readReduceMotion,
                reduceMotionNotificationCenter: reduceMotionNotificationCenter,
                inputSourceChanges: inputSourceChanges,
                maxAnimatedInstances: maxAnimatedInstances
            )
        }
    }

    private func ringInstance(
        fields: IconLayerFields = .classic,
        enabled: Bool = true,
        name: String = "Ring"
    ) -> MenuBarInstance {
        MenuBarInstance(name: name, isEnabled: enabled, content: .ring(fields))
    }

    private func textInstance(
        enabled: Bool = true,
        name: String = "Text"
    ) -> MenuBarInstance {
        MenuBarInstance(
            name: name,
            isEnabled: enabled,
            top: MenuBarLine(segments: [.metric(.cpuUsage)])
        )
    }


    /// Each ring instance owns its middle icon; the second instance must not
    /// inherit the first one's (or the main icon's) centre source.
    func testEachRingInstanceResolvesItsOwnCentreSource() throws {
        var percentageFields = IconLayerFields.classic
        percentageFields.connectionCenterSource = .batteryPercentage
        var networkFields = IconLayerFields.classic
        networkFields.connectionCenterSource = .network

        let percentage = ringInstance(fields: percentageFields, name: "First")
        let network = ringInstance(fields: networkFields, name: "Second")
        startRuntime(instances: [percentage, network])

        guard case let .text(text)? = try XCTUnwrap(runtime.cachedRingScene(for: percentage.id)).center else {
            return XCTFail("the battery-percentage instance must draw text, not the network glyph")
        }
        XCTAssertEqual(text.text, "68")
        guard case .symbol? = try XCTUnwrap(runtime.cachedRingScene(for: network.id)).center else {
            return XCTFail("the network instance keeps its glyph")
        }
    }

    /// Editing one instance's middle icon after the runtime started must
    /// repaint that instance only.
    func testEditingARingInstancesCentreRepaintsIt() throws {
        var fields = IconLayerFields.classic
        fields.connectionCenterSource = .network
        let instance = ringInstance(fields: fields, name: "Second")
        startRuntime(instances: [instance])

        guard case .symbol? = try XCTUnwrap(runtime.cachedRingScene(for: instance.id)).center else {
            return XCTFail("starts on the network glyph")
        }

        var edited = instance
        var updatedFields = fields
        updatedFields.connectionCenterSource = .batteryPercentage
        edited.content = .ring(updatedFields)
        settings.updateMenuBarInstance(edited)

        guard case let .text(text)? = try XCTUnwrap(runtime.cachedRingScene(for: instance.id)).center else {
            return XCTFail("the edited centre must repaint as text")
        }
        XCTAssertEqual(text.text, "68")
    }


    /// Each ring instance renders at its own size.
    func testEachRingInstanceRendersAtItsOwnSize() throws {
        var large = IconLayerFields.classic
        large.appearance = IconAppearanceFields(
            iconSize: 32,
            ringStrokeStyle: .regular,
            batterySymbolScale: 1,
            wifiSymbolScale: 1.6
        )
        var small = IconLayerFields.classic
        small.appearance = IconAppearanceFields(
            iconSize: 20,
            ringStrokeStyle: .regular,
            batterySymbolScale: 1,
            wifiSymbolScale: 1.6
        )

        let first = ringInstance(fields: large, name: "Large")
        let second = ringInstance(fields: small, name: "Small")
        startRuntime(instances: [first, second])

        let firstHandle = try XCTUnwrap(bar.made.first)
        let secondHandle = try XCTUnwrap(bar.made.dropFirst().first)
        XCTAssertEqual(firstHandle.length, 32, accuracy: 0.5)
        XCTAssertEqual(secondHandle.length, 20, accuracy: 0.5)
    }


    /// "Dock Only" empties the menu bar: every custom instance is hidden and
    /// its sampling stops, without deleting anything. Leaving it restores both.
    func testDockOnlyPlacementHidesInstancesAndReleasesDemand() throws {
        var fields = IconLayerFields.classic
        fields.connectionCenterSource = .power
        let instance = ringInstance(fields: fields)
        startRuntime(instances: [instance])

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertTrue(handle.isVisible)
        XCTAssertTrue(store.powerSampling.demands.contains(.menuBarInstance))

        settings.appIconPlacement = .dockOnly
        XCTAssertFalse(handle.isVisible, "Dock Only hides the instance's status item")
        XCTAssertFalse(
            store.powerSampling.demands.contains(.menuBarInstance),
            "a hidden surface must not keep sampling power"
        )

        settings.appIconPlacement = .both
        XCTAssertTrue(handle.isVisible, "leaving Dock Only restores the saved status item")
        XCTAssertTrue(store.powerSampling.demands.contains(.menuBarInstance))
    }

    func testLegacyDockMigration() throws {
        defaults.set(
            AppIconPlacement.dock.rawValue,
            forKey: SettingsStore.appIconPlacementDefaultsKey
        )
        settings = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        configureStatusBarController()
        let ring = ringInstance(name: "Ring")
        let text = textInstance(name: "Text")

        startRuntime(instances: [ring, text])

        let ringHandle = try XCTUnwrap(bar.made.first)
        let textHandle = try XCTUnwrap(bar.made.dropFirst().first)
        XCTAssertFalse(ringHandle.isVisible)
        XCTAssertTrue(textHandle.isVisible)
        XCTAssertEqual(settings.appIconPlacement, .dock)
    }

    func testIconAndTextSwitchesHideOnlyTheirKindAndReleaseDemand() throws {
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage
        )
        let ring = ringInstance(fields: ringFields, name: "Ring")
        let text = MenuBarInstance(
            name: "Text",
            top: MenuBarLine(segments: [.metric(.gpuUsage)])
        )
        statusBarController.setVisible(true)
        startRuntime(instances: [ring, text])

        let ringHandle = try XCTUnwrap(bar.made.first)
        let textHandle = try XCTUnwrap(bar.made.dropFirst().first)
        XCTAssertTrue(ringHandle.isVisible)
        XCTAssertTrue(textHandle.isVisible)
        XCTAssertEqual(
            store.hardwareMetrics.demands[.menuBarCenter],
            [.cpuUsage, .gpuUsage]
        )

        settings.showsMenuBarIcons = false
        statusBarController.setVisible(false)
        XCTAssertFalse(ringHandle.isVisible, "the icon switch hides ring instances")
        XCTAssertTrue(textHandle.isVisible, "the text switch keeps text instances visible")
        XCTAssertEqual(
            store.hardwareMetrics.demands[.menuBarCenter],
            [.gpuUsage],
            "a hidden icon instance must not keep its hardware demand"
        )

        settings.showsMenuBarIcons = true
        statusBarController.setVisible(true)
        settings.showsMenuBarTextInstances = false
        XCTAssertTrue(ringHandle.isVisible)
        XCTAssertFalse(textHandle.isVisible)
        XCTAssertEqual(
            store.hardwareMetrics.demands[.menuBarCenter],
            [.cpuUsage],
            "a hidden text instance must not keep its hardware demand"
        )

        settings.showsMenuBarIcons = false
        statusBarController.setVisible(false)
        XCTAssertFalse(ringHandle.isVisible)
        XCTAssertFalse(textHandle.isVisible)
        XCTAssertNil(
            store.hardwareMetrics.demands[.menuBarCenter],
            "hiding both instance kinds releases the shared menu-bar demand"
        )
    }

    func testGroupedIconInstanceFollowsIconSwitchAndGroupEnabledState() throws {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage
        )
        let ring = ringInstance(fields: fields, name: "Ring")
        statusBarController.setVisible(true)
        startRuntime(instances: [ring])
        XCTAssertEqual(store.hardwareMetrics.demands[.menuBarCenter], [.cpuUsage])

        var group = MenuBarGroup(name: "Group", members: [.instance(ring.id)])
        settings.updateMenuBarGroup(group)
        let groupHandle = try XCTUnwrap(bar.made.last)
        XCTAssertTrue(groupHandle.isVisible)
        XCTAssertEqual(store.hardwareMetrics.demands[.menuBarCenter], [.cpuUsage])

        group.isEnabled = false
        settings.updateMenuBarGroup(group)
        XCTAssertFalse(groupHandle.isVisible)
        XCTAssertNil(store.hardwareMetrics.demands[.menuBarCenter])

        group.isEnabled = true
        settings.updateMenuBarGroup(group)
        XCTAssertTrue(groupHandle.isVisible)
        XCTAssertEqual(store.hardwareMetrics.demands[.menuBarCenter], [.cpuUsage])

        settings.showsMenuBarIcons = false
        XCTAssertFalse(groupHandle.isVisible)
        XCTAssertNil(store.hardwareMetrics.demands[.menuBarCenter])

        settings.showsMenuBarIcons = true
        XCTAssertTrue(groupHandle.isVisible)
        XCTAssertEqual(store.hardwareMetrics.demands[.menuBarCenter], [.cpuUsage])
    }

    func testDefaultGroupComposesOnlyVisibleKindsAndMainIconFallback() throws {
        let ring = ringInstance(name: "Ring")
        let text = textInstance(name: "Text")
        let defaultGroup = MenuBarGroup(
            id: MenuBarGroup.defaultID,
            name: "Default",
            members: [.mainIcon, .instance(ring.id), .instance(text.id)]
        )
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [ring, text])
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [defaultGroup])
        statusBarController.setVisible(true)
        bar = RingRuntimeFakeBar(appearance: NSAppearance(named: .aqua)!)
        makeRuntime()
        runtime.start(statusBar: bar, seedPresets: false)

        XCTAssertEqual(
            runtime.groupCompositionMembersForTesting(for: MenuBarGroup.defaultID),
            [.mainIcon, .instance(ring.id), .instance(text.id)]
        )

        settings.showsMenuBarIcons = false
        statusBarController.setVisible(false)
        XCTAssertEqual(
            runtime.groupCompositionMembersForTesting(for: MenuBarGroup.defaultID),
            [.instance(text.id)]
        )
        XCTAssertTrue(mainStatusItem.isVisible)

        settings.showsMenuBarTextInstances = false
        XCTAssertNil(runtime.groupCompositionMembersForTesting(for: MenuBarGroup.defaultID))
        XCTAssertFalse(mainStatusItem.isVisible)

        settings.showsMenuBarIcons = true
        statusBarController.setVisible(true)
        XCTAssertEqual(
            runtime.groupCompositionMembersForTesting(for: MenuBarGroup.defaultID),
            [.mainIcon, .instance(ring.id)]
        )
        XCTAssertTrue(mainStatusItem.isVisible)
    }


    /// Only icon-presentation settings may invalidate the cached ring scenes.
    /// A panel/shortcut write used to bump the revision for every store change,
    /// rebuilding every instance for settings that cannot change an icon.
    func testUnrelatedSettingsWriteDoesNotRebuildRingScenes() throws {
        let instance = ringInstance()
        startRuntime(instances: [instance])
        let builds = runtime.ringSceneBuilds

        settings.returnsToSummaryOnOpen.toggle()
        runtime.renderAll()
        XCTAssertEqual(
            runtime.ringSceneBuilds,
            builds,
            "a non-icon setting must not rebuild scenes"
        )

        settings.iconSize = 30
        runtime.renderAll()
        XCTAssertGreaterThan(
            runtime.ringSceneBuilds,
            builds,
            "an icon setting still invalidates the cached scene"
        )
    }

    // MARK: - Runtime dispatch

    func testRingInstanceGetsImage() throws {
        let instance = ringInstance()
        startRuntime(instances: [instance])

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertTrue(handle.isVisible)
        XCTAssertGreaterThan(handle.length, 0)
        XCTAssertEqual(handle.length, CGFloat(settings.iconSize), accuracy: 0.5)

        let pixels = try pixels(of: try ringLayerImage(handle))
        XCTAssertTrue(pixels.bytes.contains { $0 > 0 }, "the ring layer carries real ink")
    }

    func testDisableOnlyHidesThatInstance() throws {
        let a = ringInstance(name: "A")
        let b = ringInstance(name: "B")
        startRuntime(instances: [a, b])

        let handleA = try XCTUnwrap(bar.made.first)
        let handleB = try XCTUnwrap(bar.made.last)
        let bImage = try ringLayerImage(handleB)
        let bWidth = handleB.length
        XCTAssertGreaterThan(bWidth, 0)

        var disabledA = a
        disabledA.isEnabled = false
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [disabledA, b])

        XCTAssertFalse(handleA.isVisible)
        XCTAssertTrue(handleB.isVisible)
        XCTAssertEqual(handleB.length, bWidth)
        let bImageAfter = try ringLayerImage(handleB)
        XCTAssertEqual(try pixels(of: bImageAfter).bytes, try pixels(of: bImage).bytes)
    }

    func testDeletePurgesAutosave() {
        let a = ringInstance(name: "A")
        let b = ringInstance(name: "B")
        startRuntime(instances: [a, b])
        XCTAssertTrue(purged.isEmpty)

        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [b])

        XCTAssertEqual(purged, [a.id])
    }

    func testUnchangedInstanceNotRerendered() throws {
        let instance = ringInstance()
        startRuntime(instances: [instance])

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertEqual(layerUpdates(handle), 1)

        runtime.renderAll()
        runtime.renderAll()

        XCTAssertEqual(
            layerUpdates(handle),
            1,
            "the same scene, size and theme must not rasterize again"
        )
    }

    func testUnchangedDataWithLaterClockStillNotRerendered() throws {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage
        )
        let instance = ringInstance(fields: fields)
        startRuntime(instances: [instance])

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertEqual(layerUpdates(handle), 1)

        sceneClock = sceneClock.addingTimeInterval(1)
        runtime.renderAll()

        XCTAssertEqual(
            layerUpdates(handle),
            1,
            "a later clock with unchanged samples must not invalidate the cache"
        )
    }

    /// A merged item is composed every data frame unless its inputs are
    /// fingerprinted like standalone instances. Re-rendering identical text
    /// rasterizes fonts and rewrites the item's layer at the refresh cadence.
    func testUnchangedGroupWithTextDoesNotRerasterizeOnRepeatRender() throws {
        let text = textInstance(name: "Text")
        let group = MenuBarGroup(name: "Merged", members: [.instance(text.id)])
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [text])
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [group])
        bar = RingRuntimeFakeBar(appearance: NSAppearance(named: .aqua)!)
        makeRuntime()
        runtime.start(statusBar: bar, seedPresets: false)

        let updates = runtime.groupLayerContentsUpdateCount(for: group.id)
        XCTAssertGreaterThan(updates, 0, "the first frame must still draw the group")

        runtime.renderAll()
        runtime.renderAll()

        XCTAssertEqual(
            runtime.groupLayerContentsUpdateCount(for: group.id),
            updates,
            "an unchanged group must not recompose or rewrite its ink layers"
        )
    }

    /// Caching must still notice a real reading change: the composed pixels
    /// follow the new sample instead of freezing the first frame.
    func testGroupTextRepaintsWhenReadingChanges() throws {
        let text = textInstance(name: "Text")
        let group = MenuBarGroup(name: "Merged", members: [.instance(text.id)])
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [text])
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [group])
        bar = RingRuntimeFakeBar(appearance: NSAppearance(named: .aqua)!)
        makeRuntime()
        runtime.start(statusBar: bar, seedPresets: false)

        let updates = runtime.groupLayerContentsUpdateCount(for: group.id)
        let before = try pixels(
            of: try XCTUnwrap(runtime.groupLayerImageForDiagnostics(for: group.id))
        ).bytes

        var hardware = HardwareMetricsSnapshot.empty
        hardware.samples[.cpuUsage] = HardwareMetricSample(
            value: 42,
            unit: .percent,
            sampledAt: now,
            source: .mach,
            availability: .measured
        )
        store.hardwareMetrics.observable.update(hardware, now: now)
        runtime.renderAll()

        XCTAssertGreaterThan(
            runtime.groupLayerContentsUpdateCount(for: group.id),
            updates,
            "a changed reading must repaint the merged item"
        )
        let after = try pixels(
            of: try XCTUnwrap(runtime.groupLayerImageForDiagnostics(for: group.id))
        ).bytes
        XCTAssertNotEqual(before, after, "the composed pixels must follow the new reading")
    }

    func testDefaultGroupKeepsMainIconTintablePerDisplay() throws {
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [
            MenuBarGroup(id: MenuBarGroup.defaultID, name: "", members: [.mainIcon])
        ])
        statusBarController.setVisible(true)
        startRuntime(instances: [])

        let button = try XCTUnwrap(mainStatusItem.button)
        let templates = button.subviews.compactMap { ($0 as? NSImageView)?.image }
            .filter { $0.isTemplate }
        XCTAssertEqual(templates.count, 1, "AppKit needs a template to tint the main icon on each display")
        XCTAssertEqual(templates.first?.size, button.image?.size)
    }

    /// The default group hosts the main icon. Repeating a frame with the same
    /// scene must reuse the composed layers instead of rasterizing the main
    /// icon again on every data tick.
    func testUnchangedDefaultGroupWithMainIconDoesNotRerasterizeOnRepeatRender() throws {
        let group = MenuBarGroup(
            id: MenuBarGroup.defaultID,
            name: "",
            members: [.mainIcon]
        )
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [group])
        statusBarController.setVisible(true)
        bar = RingRuntimeFakeBar(appearance: NSAppearance(named: .aqua)!)
        makeRuntime()
        runtime.start(statusBar: bar, seedPresets: false)

        let updates = runtime.groupLayerContentsUpdateCount(for: MenuBarGroup.defaultID)
        XCTAssertGreaterThan(updates, 0, "the first frame must still draw the main icon")
        let baseRasters = statusBarController.groupInkBaseRasterCount
        let overlayRasters = statusBarController.groupInkOverlayRasterCount
        XCTAssertEqual(baseRasters, 1, "the first frame rasterizes the template base once")

        runtime.renderAll()
        runtime.renderAll()

        XCTAssertEqual(
            runtime.groupLayerContentsUpdateCount(for: MenuBarGroup.defaultID),
            updates,
            "an unchanged default group must reuse its composed main-icon layers"
        )
        XCTAssertEqual(
            statusBarController.groupInkBaseRasterCount,
            baseRasters,
            "a grouped main icon must not rasterize its base again on unchanged frames"
        )
        XCTAssertEqual(
            statusBarController.groupInkOverlayRasterCount,
            overlayRasters,
            "a grouped main icon must not rasterize its overlay again on unchanged frames"
        )
    }

    func testLinesInstanceStillRendersImageAndWidth() throws {
        let instance = MenuBarInstance(
            top: MenuBarLine(segments: [.metric(.cpuUsage)])
        )
        startRuntime(instances: [instance])

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertTrue(handle.isVisible)
        XCTAssertGreaterThan(handle.length, 0)
        let image = try XCTUnwrap(handle.image, "the text path still writes a footprint image")
        XCTAssertGreaterThan(image.size.width, 0)
    }

    /// Text ink is a live view, the Stats model: no cached raster and no layer,
    /// so the ink is resolved again whenever the bar redraws.
    func testMixedColourLinesInstanceDrawsThroughTheLiveView() throws {
        let line = MenuBarLine(
            elements: [MenuBarElement(content: .metric(.cpuUsage))],
            leadingIcon: MenuBarIconSpec(source: .character("↑"), tint: true),
            leadingIconColor: ColorValue(red: 1, green: 0, blue: 0),
            fontSize: 12
        )
        startRuntime(instances: [MenuBarInstance(top: line)])

        let handle = try XCTUnwrap(bar.made.first)
        let button = try XCTUnwrap(handle.button)
        XCTAssertTrue(
            button.subviews.contains { $0 is MenuBarInstanceTextView },
            "the instance draws its ink live instead of caching a bitmap"
        )
        XCTAssertFalse(
            button.subviews.contains { $0 is NSImageView },
            "a template image view would hand the ink to the menu bar's 85% tint"
        )
        XCTAssertTrue(
            button.layer?.sublayers?.contains { $0.contents != nil } != true,
            "no baked ink layer: the view is the only ink source"
        )
    }

    /// The ink is drawn with the appearance that is current at draw time, which
    /// is what lets a Space swipe re-resolve it instead of keeping the old ink.
    func testLiveInkRedrawsForANewAppearance() throws {
        let instance = MenuBarInstance(top: MenuBarLine(segments: [.metric(.cpuUsage)]))
        startRuntime(instances: [instance], appearance: NSAppearance(named: .aqua)!)
        let handle = try XCTUnwrap(bar.made.first)
        let button = try XCTUnwrap(handle.button)
        let id = try XCTUnwrap(UUID(uuidString: String(try XCTUnwrap(button.identifier?.rawValue))))
        let view = try XCTUnwrap(runtime.textInkView(for: id))

        try draw(view)
        XCTAssertEqual(runtime.textInkAppearanceName(for: id), NSAppearance.Name.aqua.rawValue)
        let firstDraws = runtime.textLayerContentsUpdateCount(for: id)

        handle.button?.appearance = NSAppearance(named: .darkAqua)
        try draw(view)
        XCTAssertEqual(runtime.textInkAppearanceName(for: id), NSAppearance.Name.darkAqua.rawValue)
        XCTAssertGreaterThan(runtime.textLayerContentsUpdateCount(for: id), firstDraws)
    }

    /// The appearance observation must not mark the ink dirty itself.
    ///
    /// AppKit redraws a status item's menu-bar replicant when the bar's
    /// appearance changes, and that redraw is what draws the live ink with the
    /// new appearance. Invalidating from inside the observation fed the redraw
    /// straight back into the observation: measured 88% CPU and a replicant
    /// rebuild on every pass until the hook was removed.
    func testAppearanceObservationDoesNotInvalidateTheInkItself() async throws {
        let instance = MenuBarInstance(top: MenuBarLine(segments: [.metric(.cpuUsage)]))
        // Keep the throttled data pass out of this check. The observation's
        // own immediate invalidation is what the test guards; a trailing render
        // legitimately updates the view once the refresh interval elapses, and
        // on a loaded runner that can happen inside a fixed test sleep.
        settings.hardwareUIRefreshIntervalSeconds = 5
        startRuntime(instances: [instance], appearance: NSAppearance(named: .aqua)!)
        let handle = try XCTUnwrap(bar.made.first)
        let button = try XCTUnwrap(handle.button)
        let id = try XCTUnwrap(UUID(uuidString: String(try XCTUnwrap(button.identifier?.rawValue))))
        let baseline = runtime.textInkInvalidationCount(for: id)

        handle.button?.appearance = NSAppearance(named: .darkAqua)
        for _ in 0..<3 {
            await Task.yield()
        }
        XCTAssertEqual(
            runtime.textInkInvalidationCount(for: id),
            baseline,
            "the replicant redraw owns the appearance change; the observation must not dirty the view"
        )
    }

    /// The status-item button's own appearance decides the ink. The icon-style
    /// preference is irrelevant here, and a dark bar must burn white ink rather
    /// than the black a light fallback would leave.
    func testDarkAppearanceRendersLightInk() throws {
        let instance = ringInstance()
        startRuntime(instances: [instance], appearance: NSAppearance(named: .aqua)!)

        let handle = try XCTUnwrap(bar.made.first)
        let lightPixels = try pixels(of: try ringLayerImage(handle))
        XCTAssertEqual(brightPixelCount(lightPixels), 0)

        handle.button?.appearance = NSAppearance(named: .darkAqua)
        runtime.renderAll()

        let darkPixels = try pixels(of: try ringLayerImage(handle))
        XCTAssertNotEqual(lightPixels.bytes, darkPixels.bytes)
        XCTAssertGreaterThan(
            brightPixelCount(darkPixels),
            0,
            "dark menu bar ink must be light; a light-fallback theme would leave black ink"
        )
    }

    func testRingTrackerIsHeldPerInstance() throws {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage
        )
        let instance = ringInstance(fields: fields)
        startRuntime(instances: [instance])

        let tracker = try XCTUnwrap(runtime.ringTrackers[instance.id])
        runtime.renderAll()
        XCTAssertTrue(
            runtime.ringTrackers[instance.id] === tracker,
            "threshold history must survive across frames"
        )

        settings.menuBarInstances = .empty
        XCTAssertNil(runtime.ringTrackers[instance.id])
    }

    /// Switching input source is a user action that the main icon repaints
    /// immediately. The instance reads the same controller state through its
    /// live inputs, so it must repaint on that event too instead of waiting for
    /// an unrelated status/hardware change.
    ///
    /// The trigger is the production `InputSourceController.$state` publisher,
    /// not a fixture value written before `send`: `@Published` emits in
    /// `willSet`, so the live inputs still read the old selection inside the
    /// sink. The assertion is the resolved centre (the IME character), not an
    /// image-assignment count, so a repaint that reused the cached scene fails.
    func testInputSourceChangeRepaintsTheInstanceScene() throws {
        let reader = RingRuntimeInputSourceReader()
        let controller = InputSourceController(reader: reader)
        let fixture = Self.liveInputs(now: now)
        IconInstanceSceneBuilder.installedEnvironment = .installed(
            liveInputs: { [weak controller] in
                var live = fixture
                live.inputSourceState = controller?.state
                return live
            },
            registry: { BuiltinIconPlugins.makeRegistry() }
        )
        var fields = IconLayerFields.classic
        fields.connectionCenterSource = .inputSource
        let instance = ringInstance(fields: fields)
        startRuntime(
            instances: [instance],
            inputSourceChanges: controller.$state
                .removeDuplicates()
                .eraseToAnyPublisher()
        )

        let baselineScene = try XCTUnwrap(runtime.cachedRingScene(for: instance.id))
        guard case .symbol = baselineScene.center else {
            return XCTFail("with no selected input source the centre falls back to the network glyph")
        }

        reader.select("com.apple.inputmethod.scim.itabc")
        controller.refresh()

        let repainted = try XCTUnwrap(runtime.cachedRingScene(for: instance.id))
        guard case let .text(text)? = repainted.center else {
            return XCTFail("the input-source centre must draw the source's marker text")
        }
        XCTAssertEqual(text.text, "简", "the centre shows the selected IME, not the old scene")
    }

    /// High Power Mode reaches the instance through the same `@Published`
    /// `willSet` path as the input source. This drives the real controller
    /// (fake helper client) and asserts the resolved ring colour, so a repaint
    /// that kept the cached scene cannot pass.
    func testHighPowerModeChangeRepaintsRingSceneColor() async throws {
        store.highPowerMode.setEnabled(true)
        await waitUntil {
            store.highPowerMode.hasProbed && store.highPowerMode.isSupported
        }

        // Same live-input shape as production: the environment reads the
        // controller, so the repaint only sees the new mode through the
        // publisher payload mirror.
        let fixture = Self.liveInputs(now: now)
        let statusStore = store!
        IconInstanceSceneBuilder.installedEnvironment = .installed(
            liveInputs: {
                var live = fixture
                live.isHighPowerMode = statusStore.highPowerMode.isHighPowerMode
                return live
            },
            registry: { BuiltinIconPlugins.makeRegistry() }
        )
        let instance = ringInstance(fields: .classic)
        startRuntime(instances: [instance])

        let baseline = try XCTUnwrap(runtime.cachedRingScene(for: instance.id))
        let baselineSegment = try XCTUnwrap(baseline.outerRing?.segments.first)
        XCTAssertNotEqual(
            baselineSegment.color,
            .highPower,
            "the fixture starts on battery, not in High Power Mode"
        )

        store.highPowerMode.setHighPowerMode(true)

        let repainted = try XCTUnwrap(runtime.cachedRingScene(for: instance.id))
        let repaintedSegment = try XCTUnwrap(repainted.outerRing?.segments.first)
        XCTAssertEqual(
            repaintedSegment.color,
            .highPower,
            "High Power Mode recolours the battery ring on the repaint"
        )
    }

    /// Polls a condition across main-actor turns. The High Power probe and write
    /// settle on their own tasks; bounded iterations turn a stuck one into a
    /// failed assertion instead of a hang.
    private func waitUntil(
        iterations: Int = 400,
        _ condition: () -> Bool
    ) async {
        for _ in 0..<iterations {
            if condition() { return }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("condition did not become true within \(iterations) turns")
    }

    // MARK: - Demand

    /// The production seam: the runtime recomputes one merged
    /// `.menuBarCenter` demand from the enabled instances. Two instances →
    /// disable one → the union shrinks → delete the last → the demand ends.
    /// This drives the same store the runtime writes, not a coordinator-only
    /// contract with no production caller.
    func testEnabledInstancesMergeIntoOneDemandAndReleaseIt() {
        var cpuFields = IconLayerFields.classic
        cpuFields.outerRingContent = .hardwareMonitor
        cpuFields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage
        )
        var gpuFields = IconLayerFields.classic
        gpuFields.outerRingContent = .hardwareMonitor
        gpuFields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .gpuUsage
        )
        let a = ringInstance(fields: cpuFields, name: "A")
        let b = ringInstance(fields: gpuFields, name: "B")
        startRuntime(instances: [a, b])

        XCTAssertEqual(
            store.hardwareMetrics.demands[.menuBarCenter],
            [.cpuUsage, .gpuUsage],
            "two enabled instances share one merged demand"
        )

        var disabledA = a
        disabledA.isEnabled = false
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [disabledA, b])
        XCTAssertEqual(
            store.hardwareMetrics.demands[.menuBarCenter],
            [.gpuUsage],
            "disabling one instance must drop only its samples"
        )

        settings.menuBarInstances = .empty
        XCTAssertNil(
            store.hardwareMetrics.demands[.menuBarCenter],
            "deleting the last instance must end the merged demand"
        )
    }

    /// The `.power` centre is part of `IconLayerFields`, not of
    /// `demandedMetrics`; the runtime must still register the shared power
    /// sampler for it and release it when the instance goes away.
    func testPowerCentreRegistersAndReleasesPowerSamplingDemand() {
        var fields = IconLayerFields.classic
        fields.connectionCenterSource = .power
        let instance = ringInstance(fields: fields)
        startRuntime(instances: [instance])

        XCTAssertTrue(
            store.powerSampling.demands.contains(.menuBarInstance),
            "an instance showing watts must keep the shared power sampler alive"
        )

        settings.menuBarInstances = .empty
        XCTAssertFalse(
            store.powerSampling.demands.contains(.menuBarInstance),
            "deleting the last power instance must release the sampler"
        )
    }

    /// The menu-bar instances are a menu-bar-only decision. Adding, disabling
    /// and deleting them must not touch the main icon's resolved scene or the
    /// Dock render input (that scene plus the cache key that carries it).
    ///
    /// The before/after scene comes from the same `IconPresentationViewModel`
    /// the Dock consumes, so this compares the main icon's real scene — settings
    /// plus live snapshot — instead of only re-deriving appearance fields.
    func testRingInstanceLifecycleLeavesTheDockSourceUntouched() {
        let sceneBefore = mainIconScene()
        let keyBefore = dockRenderKey(scene: sceneBefore)

        let a = ringInstance(fields: .classic, name: "A")
        startRuntime(instances: [a])

        let b = ringInstance(fields: .classic, name: "B")
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [a, b])

        var disabledB = b
        disabledB.isEnabled = false
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [a, disabledB])

        settings.menuBarInstances = .empty

        let sceneAfter = mainIconScene()
        XCTAssertEqual(
            sceneAfter,
            sceneBefore,
            "instance lifecycle must not alter the main icon's scene"
        )
        XCTAssertEqual(
            dockRenderKey(scene: sceneAfter),
            keyBefore,
            "the Dock renders the main icon scene only"
        )
    }

    /// The main icon scene the Dock path consumes: the same presentation view
    /// model and settings→input mapping `AppEnvironment` uses.
    private func mainIconScene() -> IconSceneState {
        makeTestIconPresentation(store: store, settings: settings).output.scene
    }

    private func dockRenderKey(scene: IconSceneState) -> DockIconRenderKey {
        DockIconRenderKey(
            scene: scene,
            backgroundStyle: .dark,
            pixelLength: DockIconRenderer.pixelSize
        )
    }

    func testHardwareRingSlotsDemandTheirArcMetrics() {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuUsage,
            secondaryMetric: .fan
        )
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)),
            [.cpuUsage, .fanRPM(index: 0)]
        )

        fields.hardwareRingConfiguration.layout = .single
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)),
            [.cpuUsage],
            "a single ring must not demand its unused secondary slot"
        )

        fields.outerRingContent = .systemBattery
        XCTAssertTrue(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)).isEmpty,
            "battery rings read the snapshot, not the hardware sampler"
        )
    }

    func testBottomIndicatorMetricDemandsItsSample() {
        var fields = IconLayerFields.classic
        fields.bottomIndicatorSource = .metric
        fields.bottomIndicatorMetric = .gpuTemperature
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)),
            [.gpuTemperature]
        )

        fields.bottomIndicatorSource = .hidden
        XCTAssertTrue(MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)).isEmpty)
    }

    func testCenterHardwareMetricDemandsItsSample() {
        var fields = IconLayerFields.classic
        fields.connectionCenterSource = .hardwareMetric
        fields.centerMetric = .cpuFrequency
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)),
            [.cpuFrequency],
            "a hardware-metric centre must demand its sample; otherwise a CPU-frequency centre can only draw --"
        )

        // Status-snapshot readings draw from the general snapshot, not the sampler.
        fields.centerMetric = .volume
        XCTAssertTrue(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)).isEmpty,
            "a status-snapshot centre must not register a hardware sampler demand"
        )

        // A non-hardware centre ignores a stale metric field.
        fields.connectionCenterSource = .network
        fields.centerMetric = .cpuFrequency
        XCTAssertTrue(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)).isEmpty,
            "only the `.hardwareMetric` centre reads `centerMetric`"
        )
    }

    func testTopMarkerMetricDemandsItsSample() {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .value(.cpuTemperature)
        )
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)),
            [.cpuUsage, .cpuTemperature]
        )

        fields.hardwareRingConfiguration.topContent = .value(.batteryLevel)
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)),
            [.cpuUsage],
            "the battery top marker reads the snapshot"
        )
    }

    func testTopMemoryPressureDemandsThePressureSample() {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .memoryPressure
        )
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)),
            [.cpuUsage, .memoryPressure],
            "the top pressure percentage must never fall back to a static value"
        )
    }

    func testDualFallsBackToAnotherMetricWhenSecondaryIsUnset() {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuUsage,
            secondaryMetric: nil
        )
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)),
            [.cpuUsage, .gpuUsage],
            "the fallback arc the renderer draws still needs its sample"
        )
    }

    func testDualFallsBackWhenSecondaryRepeatsPrimary() {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuUsage,
            secondaryMetric: .cpuUsage
        )
        XCTAssertEqual(
            MenuBarInstanceDemandCoordinator.hardwareMetricSet(for: ringInstance(fields: fields)),
            [.cpuUsage, .gpuUsage],
            "a repeated secondary is normalised to the fallback before drawing"
        )
    }

    // MARK: - Pre-first-frame state

    func testRingInstanceStaysHiddenUntilFirstSuccessfulRender() throws {
        let bar = RingRuntimeFakeBar(appearance: NSAppearance(named: .aqua)!)
        let controller = MenuBarInstancesController(
            statusBar: bar,
            onUserRemoved: { _ in }
        )
        let instance = ringInstance()
        controller.sync(MenuBarInstancesConfiguration(instances: [instance]))

        let handle = try XCTUnwrap(controller.item(for: instance.id) as? RingRuntimeFakeHandle)
        XCTAssertFalse(handle.isVisible, "a ring must not occupy a zero-width blank slot")
        XCTAssertEqual(handle.length, 0)
        XCTAssertNil(handle.image)

        let image = NSImage(size: NSSize(width: 24, height: 24))
        controller.update(
            id: instance.id,
            renderState: MenuBarRenderState(image: image, width: 24)
        )
        XCTAssertTrue(handle.isVisible)
        XCTAssertEqual(handle.length, 24)
        XCTAssertNotNil(handle.image)

        controller.update(
            id: instance.id,
            renderState: MenuBarRenderState(image: nil, width: 0)
        )
        XCTAssertFalse(handle.isVisible, "a failed raster hides instead of leaving a blank slot")
    }

    /// A ring's first frame writes hide-then-show in one pass. The live handle
    /// reports KVO changes asynchronously, so the hide arrives after the show.
    /// It is our own echo, not a drag-out, and must not disable the instance.
    func testDelayedFirstFrameHideReportIsNotAUserRemoval() throws {
        let bar = RingRuntimeFakeBar(appearance: NSAppearance(named: .aqua)!)
        var removed: [UUID] = []
        let controller = MenuBarInstancesController(
            statusBar: bar,
            onUserRemoved: { removed.append($0) }
        )
        let instance = ringInstance()
        controller.sync(MenuBarInstancesConfiguration(instances: [instance]))

        let handle = try XCTUnwrap(controller.item(for: instance.id) as? RingRuntimeFakeHandle)
        XCTAssertFalse(handle.isVisible)
        XCTAssertEqual(handle.pendingVisibilityReports, [false])

        let image = NSImage(size: NSSize(width: 24, height: 24))
        controller.update(
            id: instance.id,
            renderState: MenuBarRenderState(image: image, width: 24)
        )
        XCTAssertTrue(handle.isVisible)
        XCTAssertEqual(handle.pendingVisibilityReports, [false, true])

        handle.deliverPendingVisibilityReports()

        XCTAssertTrue(removed.isEmpty, "the delayed false belongs to our own first-frame hide")
        XCTAssertTrue(handle.isVisible, "the instance keeps its slot after the delayed report")
    }

    func testTextInstanceStillShowsWithoutWaitingForRaster() throws {
        let bar = RingRuntimeFakeBar(appearance: NSAppearance(named: .aqua)!)
        let controller = MenuBarInstancesController(
            statusBar: bar,
            onUserRemoved: { _ in }
        )
        let instance = MenuBarInstance(
            top: MenuBarLine(segments: [.metric(.cpuUsage)])
        )
        controller.sync(MenuBarInstancesConfiguration(instances: [instance]))

        let handle = try XCTUnwrap(controller.item(for: instance.id) as? RingRuntimeFakeHandle)
        XCTAssertTrue(handle.isVisible, "the text path keeps its existing visibility behaviour")
    }

    // MARK: - Charging effect clock

    /// Two charging instances must share the one injected clock: a single
    /// claim, a single 20 Hz loop, and one repaint per instance per frame. The
    /// animation budget is raised for this test; the default budget of 1 is
    /// covered by `testDefaultBudgetKeepsTwoChargingInstancesStatic`.
    func testClockStartsOnceForTwoChargingInstances() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        let a = ringInstance(name: "A")
        let b = ringInstance(name: "B")
        startRuntime(instances: [a, b], chargingClock: clock, maxAnimatedInstances: 2)

        XCTAssertTrue(clock.isRunning, "a visible charging ring claims the shared clock")
        XCTAssertTrue(clock.hasAnimationSurface, "one claim, not one per instance")
        await settleClockTask { ticker.sleepCallCount >= 1 }
        XCTAssertEqual(ticker.sleepCallCount, 1, "two instances must not add a second tick loop")

        let handleA = try XCTUnwrap(bar.made.first)
        let handleB = try XCTUnwrap(bar.made.last)
        let baselineA = layerUpdates(handleA)
        let baselineB = layerUpdates(handleB)
        XCTAssertGreaterThanOrEqual(baselineA, 1)
        XCTAssertGreaterThanOrEqual(baselineB, 1)

        clockDate.value = now.addingTimeInterval(0.1)
        ticker.releaseNextTick()
        await settleClockTask {
            layerUpdates(handleA) >= baselineA + 1 && ticker.sleepCallCount >= 2
        }

        XCTAssertEqual(layerUpdates(handleA), baselineA + 1, "one phase frame per item")
        XCTAssertEqual(layerUpdates(handleB), baselineB + 1, "both items ride the same tick")
        XCTAssertEqual(
            handleA.imageAssignmentCount,
            1,
            "phase frames replace the layer raster, not the status-item footprint"
        )
        XCTAssertEqual(ticker.sleepCallCount, 2)
    }

    /// Removing the last charging instance releases the claim and stops the
    /// shared clock; a still-charging sibling keeps it alive.
    func testClockStopsWhenLastChargingInstanceRemoved() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        let a = ringInstance(name: "A")
        let b = ringInstance(name: "B")
        startRuntime(instances: [a, b], chargingClock: clock, maxAnimatedInstances: 2)
        await settleClockTask { ticker.sleepCallCount >= 1 }
        XCTAssertTrue(clock.isRunning)

        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [b])
        XCTAssertTrue(clock.isRunning, "the charging sibling keeps the one shared claim")
        XCTAssertTrue(clock.hasAnimationSurface)

        let sleepsWhileRunning = ticker.sleepCallCount
        settings.menuBarInstances = .empty
        XCTAssertFalse(clock.hasAnimationSurface, "the last instance releases the claim")
        XCTAssertEqual(clock.animationClaimCount, 0, "the token is released, not just stopped")
        XCTAssertFalse(clock.isRunning, "nothing left to drive the 20 Hz loop")

        await settleClockTask(yields: 20)
        XCTAssertEqual(
            ticker.sleepCallCount,
            sleepsWhileRunning,
            "the cancelled loop stops sleeping"
        )
    }

    /// Reduce Motion keeps ring instances on the static charging frame: the
    /// runtime never claims the clock, and once the setting clears it draws
    /// phase frames again.
    func testReduceMotionSkipsClock() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)
        let reduceMotion = RingRuntimeFlag(true)

        startRuntime(
            instances: [ringInstance()],
            chargingClock: clock,
            readReduceMotion: { reduceMotion.value }
        )
        await settleClockTask(yields: 20)

        XCTAssertFalse(clock.hasAnimationSurface, "Reduce Motion must not claim the clock")
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(ticker.sleepCallCount, 0)

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertEqual(layerUpdates(handle), 1, "the static charging frame is still drawn")
        XCTAssertNotNil(try ringLayerImage(handle))

        reduceMotion.value = false
        runtime.renderAll()
        await settleClockTask { layerUpdates(handle) >= 2 }

        XCTAssertTrue(clock.isRunning, "clearing Reduce Motion re-claims the clock")
        XCTAssertEqual(layerUpdates(handle), 2, "the first phase frame follows the re-claim")
    }

    func testGroupedChargingRingRepaintsAndDisablingGroupReleasesClock() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)
        let ring = ringInstance()
        let text = textInstance(name: "Merged Text")
        var group = MenuBarGroup(
            name: "Power",
            members: [.instance(ring.id), .instance(text.id)]
        )
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [ring, text])
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [group])
        startRuntime(instances: [ring, text], chargingClock: clock)
        await settleClockTask { ticker.sleepCallCount >= 1 }
        XCTAssertEqual(runtime.ringFrameRebuildCount, 1)
        XCTAssertEqual(runtime.ringFrameRasterizedCount, 36)
        XCTAssertEqual(bar.made.count, 1)
        XCTAssertEqual(bar.made.first?.autosaveName, "statusTrio.menuBarGroup.\(group.id.uuidString)")
        let updates = runtime.groupLayerContentsUpdateCount(for: group.id)
        let image = try XCTUnwrap(runtime.groupLayerImageForDiagnostics(for: group.id))
        clockDate.value = now.addingTimeInterval(0.1)
        ticker.releaseNextTick()
        await settleClockTask { ticker.sleepCallCount >= 2 }
        XCTAssertGreaterThan(runtime.groupLayerContentsUpdateCount(for: group.id), updates)
        let next = try XCTUnwrap(runtime.groupLayerImageForDiagnostics(for: group.id))
        XCTAssertNotEqual(try pixels(of: image).bytes, try pixels(of: next).bytes)
        XCTAssertEqual(runtime.ringFrameRebuildCount, 1)
        XCTAssertEqual(runtime.ringFrameRasterizedCount, 36)
        group.isEnabled = false
        settings.updateMenuBarGroup(group)
        XCTAssertFalse(clock.hasAnimationSurface)
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(bar.made.first?.isVisible, false)
        XCTAssertEqual(runtime.ringFrameRebuildCount, 0)
        XCTAssertEqual(runtime.ringFrameRasterizedCount, 0)
    }

    func testDefaultGroupOnlyMainIconUsesOriginalMainStatusItem() async throws {
        let empty = MenuBarGroup(name: "Empty")
        let defaultGroup = MenuBarGroup(
            id: MenuBarGroup.defaultID,
            name: "Default",
            members: [.mainIcon]
        )
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [empty, defaultGroup])
        settings.appIconPlacement = .both
        statusBarController.setVisible(true)
        startRuntime(instances: [])

        XCTAssertTrue(statusBarController.isDefaultGroupHostedForTesting)
        XCTAssertTrue(
            bar.made.isEmpty,
            "the default group must reuse the main item, and the empty group must stay unplaced"
        )
        XCTAssertEqual(
            runtime.groupCompositionMembersForTesting(for: MenuBarGroup.defaultID),
            [.mainIcon]
        )
        XCTAssertTrue(mainStatusItem.isVisible)
        XCTAssertGreaterThan(mainStatusItem.length, 0)

        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(
            mainStatusItem.autosaveName,
            StatusItemPlacement.mainStatusItemAutosaveName,
            "the default group inherits the main icon's menu-bar identity and saved position"
        )
    }

    func testDefaultGroupBindsAndRestoresOriginalMainButtonAction() throws {
        let defaultGroup = MenuBarGroup(
            id: MenuBarGroup.defaultID,
            name: "Default",
            members: [.mainIcon]
        )
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [defaultGroup])
        settings.appIconPlacement = .both
        statusBarController.setVisible(true)
        startRuntime(instances: [])

        let button = try XCTUnwrap(mainStatusItem.button)
        XCTAssertTrue(button.target === runtime)

        runtime.stop()
        runtime = nil

        XCTAssertFalse(statusBarController.isDefaultGroupHostedForTesting)
        XCTAssertTrue(mainStatusItem.isVisible)
        XCTAssertTrue(button.target === statusBarController)
    }

    func testDefaultGroupAlwaysShowsMainIconAndAddsEnabledMembers() throws {
        var instance = textInstance(enabled: false)
        let group = MenuBarGroup(
            id: MenuBarGroup.defaultID,
            name: "Default",
            members: [.mainIcon, .instance(instance.id)]
        )
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [instance])
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [group])
        settings.appIconPlacement = .both
        statusBarController.setVisible(true)
        startRuntime(instances: [instance])

        XCTAssertTrue(statusBarController.isDefaultGroupHostedForTesting)
        XCTAssertTrue(mainStatusItem.isVisible)
        XCTAssertGreaterThan(mainStatusItem.length, 0)
        XCTAssertEqual(
            runtime.groupCompositionMembersForTesting(for: group.id),
            [.mainIcon]
        )
        XCTAssertTrue(bar.made.isEmpty)

        instance.isEnabled = true
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [instance])

        XCTAssertTrue(mainStatusItem.isVisible)
        XCTAssertGreaterThan(mainStatusItem.length, 0)
        XCTAssertEqual(
            runtime.groupCompositionMembersForTesting(for: group.id),
            [.mainIcon, .instance(instance.id)]
        )

        instance.isEnabled = false
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [instance])

        XCTAssertTrue(mainStatusItem.isVisible)
        XCTAssertEqual(
            runtime.groupCompositionMembersForTesting(for: group.id),
            [.mainIcon]
        )
    }

    func testHiddenMainIconLeavesOnlyVisibleMembersInDefaultGroup() throws {
        let instance = textInstance()
        let group = MenuBarGroup(
            id: MenuBarGroup.defaultID,
            name: "Default",
            members: [.mainIcon, .instance(instance.id)]
        )
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [instance])
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [group])
        settings.appIconPlacement = .dock
        statusBarController.setVisible(false)
        startRuntime(instances: [instance])

        XCTAssertTrue(mainStatusItem.isVisible)
        XCTAssertGreaterThan(mainStatusItem.length, 0)
        XCTAssertEqual(
            runtime.groupCompositionMembersForTesting(for: group.id),
            [.instance(instance.id)]
        )
        XCTAssertTrue(bar.made.isEmpty)
        XCTAssertTrue(statusBarController.isDefaultGroupHostedForTesting)

        settings.appIconPlacement = .both
        statusBarController.setVisible(true)

        XCTAssertEqual(
            runtime.groupCompositionMembersForTesting(for: group.id),
            [.mainIcon, .instance(instance.id)]
        )
        XCTAssertTrue(mainStatusItem.isVisible)
    }

    func testHiddenMainIconWithNoVisibleMemberLeavesNoGroupSlot() {
        let group = MenuBarGroup(
            id: MenuBarGroup.defaultID,
            name: "Default",
            members: [.mainIcon]
        )
        settings.menuBarGroups = MenuBarGroupsConfiguration(groups: [group])
        settings.appIconPlacement = .dock
        statusBarController.setVisible(false)
        startRuntime(instances: [])

        XCTAssertTrue(statusBarController.isDefaultGroupHostedForTesting)
        XCTAssertFalse(mainStatusItem.isVisible)
        XCTAssertNil(runtime.groupCompositionMembersForTesting(for: group.id))
        XCTAssertTrue(bar.made.isEmpty)
    }

    /// A phase frame only re-resolves the instance that can draw it. The
    /// hardware-ring sibling keeps its raster untouched.
    func testNonChargingInstanceDoesNotRepaintOnPhaseFrames() async throws {
        installChargingFixture()
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage
        )
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        startRuntime(
            instances: [
                ringInstance(name: "Charging"),
                ringInstance(fields: fields, name: "Hardware"),
            ],
            chargingClock: clock
        )
        await settleClockTask { ticker.sleepCallCount >= 1 }

        let chargingHandle = try XCTUnwrap(bar.made.first)
        let hardwareHandle = try XCTUnwrap(bar.made.last)
        let chargingBaseline = layerUpdates(chargingHandle)
        let hardwareBaseline = layerUpdates(hardwareHandle)
        let hardwarePixels = try pixels(of: try ringLayerImage(hardwareHandle))

        clockDate.value = now.addingTimeInterval(0.1)
        ticker.releaseNextTick()
        await settleClockTask { ticker.sleepCallCount >= 2 }

        XCTAssertEqual(
            layerUpdates(chargingHandle),
            chargingBaseline + 1,
            "the charging ring draws the phase frame"
        )
        XCTAssertEqual(
            layerUpdates(hardwareHandle),
            hardwareBaseline,
            "the hardware ring is not charging and must not repaint"
        )
        XCTAssertEqual(
            try pixels(of: try ringLayerImage(hardwareHandle)).bytes,
            hardwarePixels.bytes
        )
    }

    /// The phase-frame budget is a criterion, not an invisible switch. Its
    /// default is 1: a single charging ring animates next to the main icon,
    /// while two or more ring instances draw their static frame and no clock
    /// claim is made, so the per-frame raster cost stays bounded.
    func testDefaultBudgetKeepsTwoChargingInstancesStatic() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        startRuntime(
            instances: [ringInstance(name: "A"), ringInstance(name: "B")],
            chargingClock: clock
        )
        await settleClockTask(yields: 20)

        XCTAssertFalse(clock.hasAnimationSurface, "over the budget nothing claims the clock")
        XCTAssertEqual(clock.animationClaimCount, 0)
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(ticker.sleepCallCount, 0, "no 20 Hz loop for a static surface")

        for handle in bar.made {
            XCTAssertEqual(layerUpdates(handle), 1, "the static charging frame is drawn")
            XCTAssertNotNil(try ringLayerImage(handle))
        }
        XCTAssertEqual(
            runtime.chargingRingInstanceIDs.count,
            2,
            "both instances still resolve the effect"
        )
    }

    /// A budget of 0 is the explicit "never animate instances" configuration:
    /// even a single charging ring keeps its static frame.
    func testZeroAnimationBudgetDrawsStaticFrame() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        startRuntime(
            instances: [ringInstance()],
            chargingClock: clock,
            maxAnimatedInstances: 0
        )
        await settleClockTask(yields: 20)

        XCTAssertFalse(clock.hasAnimationSurface, "a zero budget must not claim the clock")
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(ticker.sleepCallCount, 0)

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertEqual(layerUpdates(handle), 1, "the static charging frame is drawn")
        XCTAssertNotNil(try ringLayerImage(handle))
    }

    /// Parity with the main icon: with the menu-bar effect off and the Dock
    /// effect still on, the main icon draws no effect, so the instance scene
    /// must drop it too and never claim the clock. Switching the menu-bar
    /// effect back on restores both the effect and the claim.
    func testMenuBarChargingOffKeepsInstanceStaticWhileDockEffectStaysOn() async throws {
        installChargingFixture()
        settings.showsDockChargingEffect = true
        settings.showsMenuBarChargingEffect = false
        XCTAssertTrue(settings.showsDockChargingEffect, "the Dock surface still animates")

        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)
        let instance = ringInstance()

        startRuntime(instances: [instance], chargingClock: clock)
        await settleClockTask(yields: 20)

        XCTAssertTrue(
            runtime.chargingRingInstanceIDs.isEmpty,
            "the instance scene drops the effect when the menu-bar effect is off"
        )
        XCTAssertFalse(clock.hasAnimationSurface, "no claim while the menu bar is static")
        XCTAssertEqual(clock.animationClaimCount, 0)
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(ticker.sleepCallCount, 0)

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertEqual(layerUpdates(handle), 1, "one static frame, no animation")

        settings.showsMenuBarChargingEffect = true
        XCTAssertEqual(
            runtime.chargingRingInstanceIDs,
            [instance.id],
            "turning the menu-bar effect on restores the scene's effect"
        )
        XCTAssertTrue(clock.hasAnimationSurface, "and re-claims the shared clock")
        XCTAssertGreaterThan(layerUpdates(handle), 1, "the instance repaints at once")
    }

    /// A phase frame is pure animation: the scene it draws is phase-independent
    /// and cached by the last data frame, so three ticks under unchanged data
    /// must not resolve a single new scene while still painting three frames.
    func testPhaseFramesReuseTheDataScene() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        startRuntime(instances: [ringInstance()], chargingClock: clock)
        await settleClockTask { ticker.sleepCallCount >= 1 }

        let handle = try XCTUnwrap(bar.made.first)
        let baselineImages = layerUpdates(handle)
        let buildsAfterDataFrame = runtime.ringSceneBuilds
        XCTAssertEqual(buildsAfterDataFrame, 1, "one ring scene per data frame")

        for frame in 1...3 {
            clockDate.value = now.addingTimeInterval(Double(frame) * 0.1)
            ticker.releaseNextTick()
            await settleClockTask {
                layerUpdates(handle) >= baselineImages + frame
                    && ticker.sleepCallCount >= frame + 1
            }
        }

        XCTAssertEqual(
            layerUpdates(handle),
            baselineImages + 3,
            "each tick still paints its frame"
        )
        XCTAssertEqual(
            runtime.ringSceneBuilds,
            buildsAfterDataFrame,
            "three phase frames must not rebuild the data scene"
        )
    }

    /// The 20 Hz charging loop must present different pixels without
    /// rasterizing the ring again: the first steady frame builds the 36-frame
    /// set once, subsequent ticks reuse it, and a scene or lifecycle change
    /// drops the old set instead of retaining it for the instance's lifetime.
    func testSteadyChargingFramesAreCachedAndReleasedWithTheInstance() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        let instance = ringInstance()
        startRuntime(instances: [instance], chargingClock: clock)
        await settleClockTask {
            runtime.ringFrameRasterizedCount == 36 && ticker.sleepCallCount >= 1
        }

        XCTAssertEqual(runtime.ringFrameRebuildCount, 1)
        XCTAssertEqual(runtime.ringFrameRasterizedCount, 36)
        let handle = try XCTUnwrap(bar.made.first)
        let firstImage = try ringLayerImage(handle)
        let firstPixels = try pixels(of: firstImage)
        let baselineUpdates = layerUpdates(handle)

        clockDate.value = now.addingTimeInterval(0.1)
        ticker.releaseNextTick()
        await settleClockTask {
            layerUpdates(handle) >= baselineUpdates + 1
                && ticker.sleepCallCount >= 2
        }

        XCTAssertEqual(layerUpdates(handle), baselineUpdates + 1)
        XCTAssertEqual(runtime.ringFrameRebuildCount, 1)
        XCTAssertEqual(runtime.ringFrameRasterizedCount, 36)
        let nextImage = try ringLayerImage(handle)
        XCTAssertNotEqual(
            try pixels(of: nextImage).bytes,
            firstPixels.bytes,
            "a cached tick still presents the next phase frame"
        )

        var resized = instance
        guard case .ring(var fields) = resized.content else {
            return XCTFail("the fixture must stay a ring instance")
        }
        fields.appearance = IconAppearanceFields(
            iconSize: 28,
            ringStrokeStyle: .regular,
            batterySymbolScale: 1,
            wifiSymbolScale: 1.6
        )
        resized.content = .ring(fields)
        settings.updateMenuBarInstance(resized)

        XCTAssertEqual(
            runtime.ringFrameRebuildCount,
            2,
            "a new scene size builds a new frame set instead of reusing stale frames"
        )
        XCTAssertEqual(runtime.ringFrameRasterizedCount, 72)

        var disabled = resized
        disabled.isEnabled = false
        settings.updateMenuBarInstance(disabled)

        XCTAssertEqual(
            runtime.ringFrameRebuildCount,
            0,
            "disabling the instance drops its cached steady frame set"
        )
        XCTAssertEqual(runtime.ringFrameRasterizedCount, 0)
        XCTAssertFalse(clock.hasAnimationSurface)
        XCTAssertFalse(clock.isRunning)
    }

    /// Reduce Motion is a system notification, not a data sample. The runtime
    /// re-claims the clock and repaints at once instead of waiting out the
    /// 1–5 s data-frame floor.
    func testReduceMotionNotificationReclainsTheClock() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)
        let reduceMotion = RingRuntimeFlag(true)
        let notifications = NotificationCenter()

        startRuntime(
            instances: [ringInstance()],
            chargingClock: clock,
            readReduceMotion: { reduceMotion.value },
            reduceMotionNotificationCenter: notifications
        )
        await settleClockTask(yields: 20)

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertFalse(clock.hasAnimationSurface, "Reduce Motion must not claim the clock")
        let staticImages = layerUpdates(handle)

        reduceMotion.value = false
        notifications.post(
            name: ChargingEffectMotionMonitor.didChangeNotification,
            object: nil
        )

        XCTAssertTrue(clock.hasAnimationSurface, "the notification re-claims the clock at once")
        XCTAssertEqual(clock.animationClaimCount, 1)
        XCTAssertGreaterThan(
            layerUpdates(handle),
            staticImages,
            "the instance repaints immediately instead of waiting for the next data frame"
        )
    }

    /// The menu-bar effect switch is a parity decision, so flipping it repaints
    /// the instances on the same run-loop turn and releases the claim.
    func testTurningTheMenuBarEffectOffRepaintsAndReleasesTheClock() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        startRuntime(instances: [ringInstance()], chargingClock: clock)
        await settleClockTask { ticker.sleepCallCount >= 1 }
        XCTAssertEqual(clock.animationClaimCount, 1)

        let handle = try XCTUnwrap(bar.made.first)
        let animatedImages = layerUpdates(handle)

        settings.showsMenuBarChargingEffect = false

        XCTAssertEqual(clock.animationClaimCount, 0, "the setting releases the token")
        XCTAssertFalse(clock.hasAnimationSurface)
        XCTAssertFalse(clock.isRunning, "the shared clock stops as soon as the surface is static")
        XCTAssertTrue(runtime.chargingRingInstanceIDs.isEmpty)
        XCTAssertGreaterThan(
            layerUpdates(handle),
            animatedImages,
            "the switch repaints immediately, not after the trailing throttle"
        )
    }

    /// Disabling the last charging instance releases its token.
    func testDisablingTheChargingInstanceReleasesTheClock() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        var instance = ringInstance()
        startRuntime(instances: [instance], chargingClock: clock)
        await settleClockTask { ticker.sleepCallCount >= 1 }
        XCTAssertEqual(clock.animationClaimCount, 1)

        instance.isEnabled = false
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [instance])

        XCTAssertEqual(clock.animationClaimCount, 0, "a disabled instance releases the token")
        XCTAssertFalse(clock.hasAnimationSurface)
        XCTAssertFalse(clock.isRunning)
        XCTAssertTrue(runtime.chargingRingInstanceIDs.isEmpty)
    }

    /// Hiding the charging surface (a payload with no visible content) releases
    /// the token even though the instance itself still exists.
    func testHidingTheChargingInstanceReleasesTheClock() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        let instance = ringInstance()
        startRuntime(instances: [instance], chargingClock: clock)
        await settleClockTask { ticker.sleepCallCount >= 1 }
        XCTAssertEqual(clock.animationClaimCount, 1)

        let hidden = MenuBarInstance(
            id: instance.id,
            name: instance.name,
            isEnabled: true,
            top: nil,
            bottom: nil
        )
        XCTAssertFalse(hidden.hasVisibleContent, "the payload has nothing to draw")
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [hidden])

        XCTAssertEqual(
            clock.animationClaimCount,
            0,
            "an instance with no visible content releases the token"
        )
        XCTAssertFalse(clock.hasAnimationSurface)
        XCTAssertFalse(clock.isRunning)
        XCTAssertTrue(runtime.chargingRingInstanceIDs.isEmpty)
    }

    /// `stop()` is teardown, not a state change: it must drop the token without
    /// waiting for a data frame.
    func testStoppingTheRuntimeReleasesTheClock() async throws {
        installChargingFixture()
        let ticker = RingRuntimeClockTicker()
        let clockDate = RingRuntimeDateBox(now)
        let clock = makeClock(ticker: ticker, date: clockDate)
        primeChargingClock(clock)

        startRuntime(instances: [ringInstance()], chargingClock: clock)
        await settleClockTask { ticker.sleepCallCount >= 1 }
        XCTAssertEqual(clock.animationClaimCount, 1)
        let buildsBeforeStop = runtime.ringSceneBuilds

        runtime.stop()

        XCTAssertEqual(clock.animationClaimCount, 0, "stop() must release the token")
        XCTAssertFalse(clock.hasAnimationSurface)
        XCTAssertFalse(clock.isRunning)
        XCTAssertTrue(runtime.chargingRingInstanceIDs.isEmpty)
        XCTAssertEqual(
            runtime.ringSceneBuilds,
            buildsBeforeStop,
            "stop() does not resolve another scene"
        )
    }

    // MARK: - Charging effect fixtures

    private func makeClock(
        ticker: RingRuntimeClockTicker,
        date: RingRuntimeDateBox
    ) -> ChargingEffectClock {
        let clock = ChargingEffectClock(
            now: { date.value },
            sleep: { try await ticker.sleep($0) }
        )
        testClock = clock
        return clock
    }

    /// The app feeds the shared clock from the live battery. The test does the
    /// same but hides the main bar, so `isRunning` proves the runtime's claim
    /// instead of the main icon's own surface.
    private func primeChargingClock(_ clock: ChargingEffectClock) {
        clock.update(
            battery: ringRuntimeCharging,
            enabled: true,
            reduceMotion: false,
            displayAsleep: false,
            menuBarVisible: false
        )
    }

    /// Lets the clock's tick task reach its next sleep without real time
    /// passing. Bounded so a stuck clock fails the next assertion instead of
    /// hanging the run.
    private func settleClockTask(
        yields: Int = 200,
        until condition: () -> Bool = { false }
    ) async {
        for _ in 0..<yields {
            if condition() { return }
            await Task.yield()
        }
    }

    // MARK: - Fixtures

    private static func liveInputs(
        now: Date,
        battery: BatteryStatus = ringRuntimeOnBattery
    ) -> IconInstanceLiveInputs {
        var hardware = HardwareMetricsSnapshot()
        hardware.samples = [
            .cpuUsage: HardwareMetricSample(
                value: 42,
                unit: .percent,
                sampledAt: now,
                source: .mach,
                availability: .measured
            ),
            .gpuUsage: HardwareMetricSample(
                value: 31,
                unit: .percent,
                sampledAt: now,
                source: .mach,
                availability: .measured
            ),
        ]
        return IconInstanceLiveInputs(
            snapshot: StatusSnapshot(
                battery: battery,
                wifi: WiFiStatus(state: .connected, rssi: -56),
                connection: .wifi,
                volume: VolumeStatus(scalar: 0.6, isMuted: false, deviceName: nil)
            ),
            bluetoothDevices: [],
            batteryLevels: [:],
            batteryLevelsUpdatedAt: nil,
            hardwareSnapshot: hardware
        )
    }

    /// Swaps the installed live fixture for one whose battery is charging.
    private func installChargingFixture() {
        InstallFixture.install(live: Self.liveInputs(now: now, battery: ringRuntimeCharging))
    }

    private func pixels(of image: NSImage) throws -> PixelBuffer {
        let cgImage = try XCTUnwrap(
            image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        )
        return try PixelBuffer(image: cgImage)
    }

    private func pixels(of image: CGImage) throws -> PixelBuffer {
        try PixelBuffer(image: image)
    }

    /// Ring ink lives in the instance's CALayer now; the status-item `image`
    /// is only the transparent footprint. Resolve the layer raster by the
    /// status button's instance identifier.
    private func ringLayerImage(_ handle: RingRuntimeFakeHandle) throws -> CGImage {
        let raw = try XCTUnwrap(handle.button?.identifier?.rawValue)
        let id = try XCTUnwrap(UUID(uuidString: raw))
        return try XCTUnwrap(runtime.ringLayerImageForDiagnostics(for: id))
    }

    /// Number of content writes to the ring layer. This replaces the old
    /// `imageAssignmentCount`: a frame counts when the pixels were presented,
    /// not when the status item was reassigned.
    /// Renders the live view into an offscreen bitmap. The view has no window in
    /// a test, so `display()` alone would never reach `draw(_:)`.
    private func draw(_ view: NSView) throws {
        let size = view.bounds.size
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(size.width * 2)),
            pixelsHigh: max(1, Int(size.height * 2)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func layerUpdates(_ handle: RingRuntimeFakeHandle) -> Int {
        guard let raw = handle.button?.identifier?.rawValue,
              let id = UUID(uuidString: raw) else {
            XCTFail("status button has no instance identifier")
            return -1
        }
        return runtime.ringLayerContentsUpdateCount(for: id)
    }

    private func brightPixelCount(_ pixels: PixelBuffer) -> Int {
        stride(from: 0, to: pixels.bytes.count - 3, by: 4).reduce(into: 0) { count, index in
            let alpha = Double(pixels.bytes[index + 3]) / 255
            guard alpha >= 0.8 else { return }
            let red = Double(pixels.bytes[index]) / 255
            let green = Double(pixels.bytes[index + 1]) / 255
            let blue = Double(pixels.bytes[index + 2]) / 255
            let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            if luminance >= 0.9 { count += 1 }
        }
    }
}

/// In-memory `NSStatusItem` for the controller-owned default-group surface.
/// `StatusBarController` expects the concrete AppKit type, while runtime tests
/// must not present a native menu-bar item.
@MainActor
private final class RingRuntimeStatusItem: NSStatusItem {
    nonisolated(unsafe) private var storedLength: CGFloat = 0
    nonisolated(unsafe) private var storedVisibility = false
    nonisolated(unsafe) private var storedAutosaveName: String?
    nonisolated(unsafe) private var storedBehavior: NSStatusItem.Behavior = []
    private let statusButton = NSStatusBarButton()

    override var length: CGFloat {
        get { storedLength }
        set { storedLength = newValue }
    }

    override var isVisible: Bool {
        get { storedVisibility }
        set { storedVisibility = newValue }
    }

    override var autosaveName: String? {
        get { storedAutosaveName }
        set { storedAutosaveName = newValue }
    }

    override var behavior: NSStatusItem.Behavior {
        get { storedBehavior }
        set { storedBehavior = newValue }
    }

    override var button: NSStatusBarButton? { statusButton }
}

private final class RingRuntimeFakeHandle: MenuBarStatusItemHandle {
    let button: NSStatusBarButton?
    var length: CGFloat = 0
    /// Models the live handle's KVO bridge: the write happens synchronously,
    /// the report hops to the main actor before it is delivered. A programmatic
    /// hide-then-show leaves a delayed `false` behind, exactly like the real
    /// status item on a ring's first frame.
    var isVisible = true {
        didSet {
            guard oldValue != isVisible else { return }
            pendingVisibilityReports.append(isVisible)
        }
    }
    private(set) var pendingVisibilityReports: [Bool] = []
    var autosaveName: String?
    var hasRemovalBehavior = false
    var image: NSImage? {
        didSet {
            if image !== oldValue { imageAssignmentCount += 1 }
        }
    }
    private(set) var imageAssignmentCount = 0
    var onVisibilityChange: ((Bool) -> Void)?

    init(appearance: NSAppearance?) {
        let button = NSStatusBarButton()
        button.appearance = appearance
        self.button = button
    }

    /// Replays the queued reports in write order, like the main actor draining
    /// the KVO bridge's tasks.
    func deliverPendingVisibilityReports() {
        let reports = pendingVisibilityReports
        pendingVisibilityReports.removeAll()
        for visible in reports {
            onVisibilityChange?(visible)
        }
    }
}

@MainActor
private final class RingRuntimeFakeBar: MenuBarStatusBarProviding {
    let appearance: NSAppearance?
    private(set) var made: [RingRuntimeFakeHandle] = []

    init(appearance: NSAppearance?) {
        self.appearance = appearance
    }

    func makeItem() -> MenuBarStatusItemHandle {
        let handle = RingRuntimeFakeHandle(appearance: appearance)
        made.append(handle)
        return handle
    }
}

private final class RingRuntimeBatteryMonitor: BatteryMonitoring {
    let updates = AsyncStream<BatteryStatus> { $0.finish() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}

private final class RingRuntimeWiFiMonitor: WiFiMonitoring {
    let updates = AsyncStream<WiFiStatus> { $0.finish() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func requestNameAccess() -> WiFiNameAccessRequestResult { .notNeeded }
}

private final class RingRuntimeVolumeMonitor: VolumeMonitoring {
    let updates = AsyncStream<VolumeStatus> { $0.finish() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}

/// Mutable input-source reader so a test can drive the real
/// `InputSourceController.$state` publisher without touching the system's
/// selected source.
private final class RingRuntimeInputSourceReader: InputSourceReading {
    private(set) var selectedID: String?
    let sources: [RawInputSource] = [
        RawInputSource(
            id: "com.apple.inputmethod.scim.itabc",
            localizedName: "简体拼音",
            languages: ["zh-Hans"],
            iconImageURL: nil,
            isEnabled: true,
            isSelectCapable: true
        )
    ]

    func select(_ id: String?) {
        selectedID = id
    }

    func currentKeyboardInputSourceID() -> String? { selectedID }
    func keyboardInputSources() -> [RawInputSource] { sources }
}

/// Keeps the privileged helper off the machine while still exercising the real
/// `HighPowerModeController` publisher.
private final class RingRuntimeHighPowerClient: HighPowerModeClienting, @unchecked Sendable {
    var reads = false

    func protocolVersion() async throws -> Int { 2 }
    func highPowerModeSupported() async throws -> Bool { true }
    func readHighPowerMode() async throws -> Bool { reads }
    func setHighPowerMode(_ enabled: Bool) async throws -> Bool { enabled }
    func canReadLowPowerMode() async -> Bool { true }
}

/// Deterministic stand-in for the clock's 20 Hz sleep: every tick suspends
/// until the test releases it, so start/stop can be asserted without waiting on
/// real time. Cancellation resumes its own continuation so a stopped clock's
/// task exits instead of leaking a suspended tick.
private final class RingRuntimeClockTicker: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var cancelled: Set<UUID> = []
    private var sleeps = 0

    var sleepCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return sleeps
    }

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        noteSleep()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if register(continuation, id: id) {
                    continuation.resume()
                }
            }
        } onCancel: {
            cancelSleep(id)
        }
        try Task.checkCancellation()
    }

    /// Resumes the clock's one suspended tick.
    func releaseNextTick() {
        lock.lock()
        let key = pending.keys.first
        let continuation = key.flatMap { pending.removeValue(forKey: $0) }
        lock.unlock()
        continuation?.resume()
    }

    private func noteSleep() {
        lock.lock()
        sleeps += 1
        lock.unlock()
    }

    /// `true` when the task was already cancelled, so the caller resumes the
    /// continuation immediately instead of leaving it suspended.
    private func register(_ continuation: CheckedContinuation<Void, Never>, id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelled.remove(id) != nil { return true }
        pending[id] = continuation
        return false
    }

    private func cancelSleep(_ id: UUID) {
        lock.lock()
        let continuation = pending.removeValue(forKey: id)
        if continuation == nil {
            cancelled.insert(id)
        }
        lock.unlock()
        continuation?.resume()
    }
}

/// Time box for the injected clock; only touched on the main actor.
private final class RingRuntimeDateBox {
    var value: Date

    init(_ value: Date) {
        self.value = value
    }
}

/// A mutable read used by the injected Reduce Motion closure.
private final class RingRuntimeFlag {
    var value: Bool

    init(_ value: Bool) {
        self.value = value
    }
}

private let ringRuntimeOnBattery = BatteryStatus(
    rawPercentage: 68,
    isPresent: true,
    isCharging: false,
    isLowPowerMode: false,
    isConnectedToPower: false
)

private let ringRuntimeCharging = BatteryStatus(
    rawPercentage: 68,
    isPresent: true,
    isCharging: true,
    isLowPowerMode: false,
    isConnectedToPower: true
)
