import Combine
import XCTest
@testable import StatusTrioCore

/// A ring instance must render exactly the scene the main icon renders for the
/// same three layers. These drive the production main-icon pipeline
/// (`IconPresentationViewModel` over the real `iconPresentationPublisher`) and
/// compare it with `IconInstanceSceneBuilder` fed the same live inputs, so a
/// second, drifting assembly shows up as a red test.
@MainActor
final class IconInstanceSceneBuilderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let airPodsAddress = "AA:BB:CC:DD:EE:FF"

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: SettingsStore!

    override func setUp() async throws {
        suiteName = "StatusTrioCoreTests.IconInstanceSceneBuilder.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        store = SettingsStore(defaults: defaults)
        install(live: Self.liveFixture(now: now))
    }

    override func tearDown() async throws {
        IconInstanceSceneBuilder.installedEnvironment = .builtin
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        store = nil
    }

    // MARK: - Parity with the main icon

    func testClassicParityWithMainIcon() throws {
        let fields = IconLayerFields.classic

        let instanceScene = IconInstanceSceneBuilder.scene(fields: fields, store: store, now: now)
        let mainScene = try mainIconScene()

        XCTAssertEqual(instanceScene, mainScene)
        // A real comparison needs a real scene: all three surfaces are drawn.
        XCTAssertNotNil(instanceScene.outerRing)
        XCTAssertNotNil(instanceScene.center)
        XCTAssertNotNil(instanceScene.footer)
        XCTAssertEqual(instanceScene.bottomIndicatorSource, .volume)
    }

    func testHardwareRingParity() throws {
        var configuration = IconLayerFields.classic.hardwareRingConfiguration
        configuration.layout = .dual
        configuration.primaryMetric = .cpuUsage
        configuration.secondaryMetric = .memoryUsage
        store.outerRingContent = .hardwareMonitor
        store.hardwareRingConfiguration = configuration
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = store.hardwareRingConfiguration

        let instanceScene = IconInstanceSceneBuilder.scene(fields: fields, store: store, now: now)
        let mainScene = try mainIconScene()

        XCTAssertEqual(instanceScene, mainScene)
        XCTAssertEqual(instanceScene.outerRing?.segments.count, 2)
    }

    func testAirPodsRingParity() throws {
        let airPods = BluetoothDevice(
            id: airPodsAddress,
            name: "AirPods Pro",
            kind: .audio,
            isConnected: true,
            airPodsModel: .airPodsPro
        )
        var live = Self.liveFixture(now: now)
        live.bluetoothDevices = [airPods]
        live.batteryLevels = [
            BluetoothBatteryReader.normalizedAddress(airPodsAddress): BluetoothBatteryLevel(
                deviceAddress: airPodsAddress,
                main: 82,
                left: 81,
                right: 83,
                caseLevel: 90
            )
        ]
        live.batteryLevelsUpdatedAt = now
        install(live: live)
        store.outerRingContent = .airPodsBattery

        var fields = IconLayerFields.classic
        fields.outerRingContent = .airPodsBattery

        let instanceScene = IconInstanceSceneBuilder.scene(fields: fields, store: store, now: now)
        let mainScene = try mainIconScene()

        XCTAssertEqual(instanceScene, mainScene)
        XCTAssertEqual(instanceScene.outerRing?.segments.count, 2)
    }

    // MARK: - Layer isolation

    func testLayerIsolation() {
        var wifiFooter = IconLayerFields.classic
        wifiFooter.bottomIndicatorSource = .wifi

        let classic = IconInstanceSceneBuilder.scene(
            fields: .classic, store: store, now: now
        )
        let isolated = IconInstanceSceneBuilder.scene(
            fields: wifiFooter, store: store, now: now
        )

        XCTAssertEqual(isolated.outerRing, classic.outerRing)
        XCTAssertEqual(isolated.center, classic.center)
        XCTAssertNotEqual(isolated.footer, classic.footer)
        XCTAssertEqual(isolated.bottomIndicatorSource, .wifi)
        XCTAssertEqual(isolated.statusColors, classic.statusColors)
        XCTAssertEqual(isolated.bluetoothIconColor, classic.bluetoothIconColor)
    }

    // MARK: - Main-icon harness

    /// Drives the production pipeline the app uses: the real settings publisher
    /// seeds the snapshot, and the scene is resolved through the same
    /// `IconCompositionResolver` call `AppEnvironment.mapScene` makes. The
    /// fixed `now` keeps the two resolutions deterministic.
    private func mainIconScene() throws -> IconSceneState {
        let store = try XCTUnwrap(self.store)
        let now = self.now
        var seed: IconPresentationSettings?
        let cancellable = store.iconPresentationPublisher.first().sink { seed = $0 }
        cancellable.cancel()
        let settings = try XCTUnwrap(seed)
        let live = IconInstanceSceneBuilder.installedEnvironment.liveInputs()
        let snapshot = live.snapshot
        let main = IconPresentationViewModel(
            snapshot: snapshot,
            settings: settings,
            snapshots: CurrentValueSubject(snapshot).eraseToAnyPublisher(),
            preferences: store.iconPresentationPublisher,
            resolveInputs: { snapshot in
                IconPresentationResourceResolver.menuBarInputs(
                    snapshot: snapshot,
                    settings: store,
                    bluetoothDevices: live.bluetoothDevices,
                    batteryLevels: live.batteryLevels,
                    batteryLevelsUpdatedAt: live.batteryLevelsUpdatedAt,
                    hardwareSnapshot: live.hardwareSnapshot,
                    hardwareRingConfiguration: store.hardwareRingConfiguration,
                    holdsAirPodsBattery: store.outerRingContent == .airPodsBattery,
                    hardwareRingTracker: HardwareRingStatusTracker(),
                    runtimeOptions: store.iconRuntimePresentationOptions,
                    now: now
                ).system
            },
            mapScene: { inputs, _, configuration, bindings in
                IconSceneMapping(scene: IconCompositionResolver.resolve(
                    inputs: IconResolutionInputs(system: inputs, sources: inputs.sources),
                    configuration: configuration,
                    now: now,
                    bindings: bindings
                ).scene)
            },
            snapshotScheduler: ManualIconPresentationScheduler()
        )
        return main.output.scene
    }

    // MARK: - Fixtures

    private func install(live: IconInstanceLiveInputs) {
        IconInstanceSceneBuilder.installedEnvironment = IconInstanceSceneEnvironment(
            liveInputs: { live },
            registry: { BuiltinIconPlugins.makeRegistry() }
        )
    }

    private static func liveFixture(now: Date) -> IconInstanceLiveInputs {
        var hardware = HardwareMetricsSnapshot()
        hardware.samples = [
            .cpuUsage: HardwareMetricSample(
                value: 42,
                unit: .percent,
                sampledAt: now,
                source: .mach,
                availability: .measured
            ),
            .memoryUsage: HardwareMetricSample(
                value: 58,
                unit: .percent,
                sampledAt: now,
                source: .mach,
                availability: .measured
            )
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
                wifi: WiFiStatus(state: .connected, rssi: -52),
                connection: .wifi,
                volume: VolumeStatus(scalar: 0.51, isMuted: false, deviceName: "Output")
            ),
            bluetoothDevices: [],
            batteryLevels: [:],
            batteryLevelsUpdatedAt: nil,
            hardwareSnapshot: hardware
        )
    }
}
