import AppKit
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
    private var localization: Localization!
    private var statusBarController: StatusBarController!
    private var runtime: MenuBarInstancesRuntime!
    private var bar: RingRuntimeFakeBar!
    private var purged: [UUID] = []

    override func setUp() async throws {
        suiteName = "StatusTrioCoreTests.RingIconInstancesRuntime.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        settings = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        store = SystemStatusStore(
            batteryMonitor: RingRuntimeBatteryMonitor(),
            wifiMonitor: RingRuntimeWiFiMonitor(),
            volumeMonitor: RingRuntimeVolumeMonitor(),
            hardwareMetrics: HardwareMetricsService(
                automaticScheduling: false,
                reader: { _, _ in .empty }
            )
        )
        localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let iconPresentation = makeTestIconPresentation(store: store, settings: settings)
        statusBarController = StatusBarController(
            store: store,
            settings: settings,
            iconPresentation: iconPresentation,
            localization: localization,
            isVisible: false,
            openSettings: {},
            quitAction: {},
            renderMenuBarBase: { _, _, _, _ in nil }
        )
        InstallFixture.install(live: Self.liveInputs(now: now))
    }

    override func tearDown() async throws {
        runtime?.stop()
        runtime = nil
        IconInstanceSceneBuilder.installedEnvironment = .builtin
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        settings = nil
        store = nil
        localization = nil
        statusBarController = nil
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

    private func makeRuntime() {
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
            sceneNow: { [unowned self] in self.sceneClock }
        )
    }

    private func startRuntime(
        instances: [MenuBarInstance],
        appearance: NSAppearance = NSAppearance(named: .aqua)!
    ) {
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: instances)
        bar = RingRuntimeFakeBar(appearance: appearance)
        makeRuntimeIfNeeded()
        runtime.start(statusBar: bar, seedPresets: false)
    }

    private func makeRuntimeIfNeeded() {
        if runtime == nil {
            makeRuntime()
        }
    }

    private func ringInstance(
        fields: IconLayerFields = .classic,
        enabled: Bool = true,
        name: String = "Ring"
    ) -> MenuBarInstance {
        MenuBarInstance(name: name, isEnabled: enabled, content: .ring(fields))
    }

    // MARK: - Runtime dispatch

    func testRingInstanceGetsImage() throws {
        let instance = ringInstance()
        startRuntime(instances: [instance])

        let handle = try XCTUnwrap(bar.made.first)
        XCTAssertTrue(handle.isVisible)
        XCTAssertGreaterThan(handle.length, 0)
        XCTAssertEqual(handle.length, CGFloat(settings.iconSize), accuracy: 0.5)

        let image = try XCTUnwrap(handle.image)
        let pixels = try pixels(of: image)
        XCTAssertTrue(pixels.bytes.contains { $0 > 0 }, "the status item carries real ink")
    }

    func testDisableOnlyHidesThatInstance() throws {
        let a = ringInstance(name: "A")
        let b = ringInstance(name: "B")
        startRuntime(instances: [a, b])

        let handleA = try XCTUnwrap(bar.made.first)
        let handleB = try XCTUnwrap(bar.made.last)
        let bImage = try XCTUnwrap(handleB.image)
        let bWidth = handleB.length
        XCTAssertGreaterThan(bWidth, 0)

        var disabledA = a
        disabledA.isEnabled = false
        settings.menuBarInstances = MenuBarInstancesConfiguration(instances: [disabledA, b])

        XCTAssertFalse(handleA.isVisible)
        XCTAssertTrue(handleB.isVisible)
        XCTAssertEqual(handleB.length, bWidth)
        let bImageAfter = try XCTUnwrap(handleB.image)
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
        XCTAssertEqual(handle.imageAssignmentCount, 1)

        runtime.renderAll()
        runtime.renderAll()

        XCTAssertEqual(
            handle.imageAssignmentCount,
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
        XCTAssertEqual(handle.imageAssignmentCount, 1)

        sceneClock = sceneClock.addingTimeInterval(1)
        runtime.renderAll()

        XCTAssertEqual(
            handle.imageAssignmentCount,
            1,
            "a later clock with unchanged samples must not invalidate the cache"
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

    /// The status-item button's own appearance decides the ink. The icon-style
    /// preference is irrelevant here, and a dark bar must burn white ink rather
    /// than the black a light fallback would leave.
    func testDarkAppearanceRendersLightInk() throws {
        let instance = ringInstance()
        startRuntime(instances: [instance], appearance: NSAppearance(named: .aqua)!)

        let handle = try XCTUnwrap(bar.made.first)
        let lightPixels = try pixels(of: XCTUnwrap(handle.image))
        XCTAssertEqual(brightPixelCount(lightPixels), 0)

        handle.button?.appearance = NSAppearance(named: .darkAqua)
        runtime.renderAll()

        let darkPixels = try pixels(of: XCTUnwrap(handle.image))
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

    // MARK: - Demand

    /// `setInstances` has no production caller (the runtime merges demand into
    /// one `.menuBarCenter` owner); this pins the mapping contract it exists to
    /// verify: one union per instance, released on disable.
    func testPerInstanceMappingContractIsUnionAndReleased() {
        final class Recorder {
            var registered: [String: Set<HardwareMetricID>] = [:]
            var unregistered: [String] = []
        }
        let recorder = Recorder()
        let coordinator = MenuBarInstanceDemandCoordinator(
            register: { id, metrics in recorder.registered[id] = metrics },
            unregister: { id in
                recorder.unregistered.append(id)
                recorder.registered[id] = nil
            }
        )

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
        coordinator.setInstances([a, b])

        let ownerA = MenuBarInstanceDemandCoordinator.ownerID(for: a.id)
        let ownerB = MenuBarInstanceDemandCoordinator.ownerID(for: b.id)
        XCTAssertEqual(recorder.registered[ownerA], [.cpuUsage])
        XCTAssertEqual(recorder.registered[ownerB], [.gpuUsage])
        XCTAssertEqual(coordinator.mergedMetrics, [.cpuUsage, .gpuUsage])

        var disabledA = a
        disabledA.isEnabled = false
        coordinator.setInstances([disabledA, b])

        XCTAssertEqual(recorder.unregistered, [ownerA])
        XCTAssertNil(coordinator.registeredOwners[ownerA])
        XCTAssertEqual(coordinator.mergedMetrics, [.gpuUsage])
    }

    func testHardwareRingSlotsDemandTheirArcMetrics() {
        let coordinator = makeCoordinator()
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuUsage,
            secondaryMetric: .fan
        )
        XCTAssertEqual(
            coordinator.metricSet(for: ringInstance(fields: fields)),
            [.cpuUsage, .fanRPM(index: 0)]
        )

        fields.hardwareRingConfiguration.layout = .single
        XCTAssertEqual(
            coordinator.metricSet(for: ringInstance(fields: fields)),
            [.cpuUsage],
            "a single ring must not demand its unused secondary slot"
        )

        fields.outerRingContent = .systemBattery
        XCTAssertTrue(
            coordinator.metricSet(for: ringInstance(fields: fields)).isEmpty,
            "battery rings read the snapshot, not the hardware sampler"
        )
    }

    func testBottomIndicatorMetricDemandsItsSample() {
        let coordinator = makeCoordinator()
        var fields = IconLayerFields.classic
        fields.bottomIndicatorSource = .metric
        fields.bottomIndicatorMetric = .gpuTemperature
        XCTAssertEqual(
            coordinator.metricSet(for: ringInstance(fields: fields)),
            [.gpuTemperature]
        )

        fields.bottomIndicatorSource = .hidden
        XCTAssertTrue(coordinator.metricSet(for: ringInstance(fields: fields)).isEmpty)
    }

    func testTopMarkerMetricDemandsItsSample() {
        let coordinator = makeCoordinator()
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .value(.cpuTemperature)
        )
        XCTAssertEqual(
            coordinator.metricSet(for: ringInstance(fields: fields)),
            [.cpuUsage, .cpuTemperature]
        )

        fields.hardwareRingConfiguration.topContent = .value(.batteryLevel)
        XCTAssertEqual(
            coordinator.metricSet(for: ringInstance(fields: fields)),
            [.cpuUsage],
            "the battery top marker reads the snapshot"
        )
    }

    func testTopMemoryPressureDemandsThePressureSample() {
        let coordinator = makeCoordinator()
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .memoryPressure
        )
        XCTAssertEqual(
            coordinator.metricSet(for: ringInstance(fields: fields)),
            [.cpuUsage, .memoryPressure],
            "the top pressure percentage must never fall back to a static value"
        )
    }

    func testDualFallsBackToAnotherMetricWhenSecondaryIsUnset() {
        let coordinator = makeCoordinator()
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuUsage,
            secondaryMetric: nil
        )
        XCTAssertEqual(
            coordinator.metricSet(for: ringInstance(fields: fields)),
            [.cpuUsage, .gpuUsage],
            "the fallback arc the renderer draws still needs its sample"
        )
    }

    func testDualFallsBackWhenSecondaryRepeatsPrimary() {
        let coordinator = makeCoordinator()
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuUsage,
            secondaryMetric: .cpuUsage
        )
        XCTAssertEqual(
            coordinator.metricSet(for: ringInstance(fields: fields)),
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

    // MARK: - Fixtures

    private func makeCoordinator() -> MenuBarInstanceDemandCoordinator {
        MenuBarInstanceDemandCoordinator(register: { _, _ in }, unregister: { _ in })
    }

    private static func liveInputs(now: Date) -> IconInstanceLiveInputs {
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
                battery: BatteryStatus(
                    rawPercentage: 68,
                    isPresent: true,
                    isCharging: false,
                    isLowPowerMode: false,
                    isConnectedToPower: false
                ),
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

    private func pixels(of image: NSImage) throws -> PixelBuffer {
        let cgImage = try XCTUnwrap(
            image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        )
        return try PixelBuffer(image: cgImage)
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

@MainActor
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
