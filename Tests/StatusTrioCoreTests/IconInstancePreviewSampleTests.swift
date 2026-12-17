import XCTest
@testable import StatusTrioCore

/// The App Icon page previews a design, not collected telemetry. These pin the
/// deterministic sample's completeness and prove a preview still resolves when
/// the installed environment has no live status at all.
@MainActor
final class IconInstancePreviewSampleTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: SettingsStore!

    override func setUp() async throws {
        suiteName = "StatusTrioCoreTests.IconInstancePreviewSample.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        store = SettingsStore(defaults: defaults)
    }

    override func tearDown() async throws {
        IconInstanceSceneBuilder.installedEnvironment = .builtin
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        store = nil
    }

    // MARK: - Sample data

    func testSampleHasAMeasuredFreshValueForEveryHardwareMetric() throws {
        let now = IconInstancePreviewSample.referenceDate
        let sample = IconInstancePreviewSample.liveInputs(for: store, now: now)
        let hardware = sample.hardwareSnapshot

        for metric in HardwareMonitorMetric.allCases {
            if metric == .memoryPressure {
                let reading = try XCTUnwrap(hardware.memoryPressure, "memory pressure has a reading")
                XCTAssertEqual(reading.level, .normal)
                XCTAssertNotNil(reading.percent)
                XCTAssertTrue(reading.isFresh(at: now))
                continue
            }
            let value = HardwareRingMapper.sample(for: metric, in: hardware)
            XCTAssertEqual(value.availability, .measured, "\(metric) must be measured")
            XCTAssertNotNil(value.value, "\(metric) must carry a test value")
            XCTAssertTrue(value.isFresh(at: now), "\(metric) must be fresh at the preview instant")
        }
    }

    func testSampleFillsEveryCollectedStatusSlot() throws {
        let now = IconInstancePreviewSample.referenceDate
        let sample = IconInstancePreviewSample.liveInputs(for: store, now: now)

        XCTAssertEqual(sample.snapshot.battery.rawPercentage, 82)
        XCTAssertTrue(sample.snapshot.battery.isPresent)
        XCTAssertEqual(sample.snapshot.wifi.state, .connected)
        XCTAssertEqual(sample.snapshot.wifi.rssi, -52)
        XCTAssertEqual(sample.snapshot.connection, .wifi)
        XCTAssertEqual(sample.snapshot.volume.scalar, 0.65)
        XCTAssertEqual(sample.snapshot.volume.currentDevice?.isBluetoothAudio, true)
        XCTAssertEqual(sample.inputSourceState?.selectedDescriptor?.shortLabel, "A")

        let power = try XCTUnwrap(sample.systemPower)
        XCTAssertEqual(power.watts, 12.4, accuracy: 0.001)
        XCTAssertTrue(power.isFresh(at: now), "the power centre must show the sample watts")

        let devices = sample.bluetoothDevices
        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices.first?.airPodsModel, .airPodsPro)
        XCTAssertEqual(devices.first?.isConnected, true)
        XCTAssertEqual(sample.batteryLevelsUpdatedAt, now)
        let level = try XCTUnwrap(
            sample.batteryLevels[BluetoothBatteryReader.normalizedAddress(IconInstancePreviewSample.airPodsAddress)]
        )
        XCTAssertEqual(level.main, 82)
        XCTAssertEqual(level.left, 78)
        XCTAssertEqual(level.right, 79)
        XCTAssertEqual(level.caseLevel, 64)
    }

    func testSampleFollowsDeviceSelectionsInSettings() throws {
        let airPodsAddress = "11:22:33:44:55:66"
        let connectedAddress = "77:88:99:AA:BB:CC"
        store.airPodsIconDeviceAddress = airPodsAddress
        store.bluetoothNetworkIconDeviceAddress = connectedAddress
        let sample = IconInstancePreviewSample.liveInputs(for: store)

        let ids = sample.bluetoothDevices.map(\.id)
        XCTAssertEqual(ids, [airPodsAddress, connectedAddress])
        XCTAssertEqual(sample.bluetoothDevices.first?.airPodsModel, .airPodsPro)
        XCTAssertNotNil(
            sample.batteryLevels[BluetoothBatteryReader.normalizedAddress(airPodsAddress)],
            "the AirPods sample is keyed by the selected device address"
        )
    }

    func testSampleIsStableAcrossEvaluations() throws {
        let first = IconInstancePreviewSample.liveInputs(for: store)
        let second = IconInstancePreviewSample.liveInputs(for: store)
        XCTAssertEqual(first, second, "the preview sample must keep the scene cache key stable")
    }

    // MARK: - Preview resolution

    func testSamplePreviewSceneResolvesHardwareMetricsWithEmptyLiveStatus() throws {
        let now = IconInstancePreviewSample.referenceDate
        installEmptyLiveEnvironment()
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .value(.cpuUsage)
        )

        let live = IconInstanceSceneBuilder.previewScene(fields: fields, store: store, now: now)
        let preview = IconInstanceSceneBuilder.samplePreviewScene(fields: fields, store: store, now: now)

        guard case let .text(text)? = preview.outerRing?.accessory else {
            return XCTFail("the sample CPU reading must draw a text marker")
        }
        XCTAssertEqual(text.text, "42", "the preview shows the sample CPU usage, not a dash")
        XCTAssertEqual(preview.outerRing?.segments.count, 1)
        XCTAssertEqual(
            try XCTUnwrap(preview.outerRing?.segments.first?.progress),
            0.42,
            accuracy: 0.0001
        )
        XCTAssertNotEqual(
            preview.outerRing?.accessory,
            live.outerRing?.accessory,
            "the sample preview must not read the empty live status"
        )
    }

    /// The built-in CPU preset is the one design a fresh install sees first: a
    /// dual hardware ring with a CPU-frequency centre. Its thumbnail must draw
    /// filled arcs and a real centre in the list, not the empty "--" plate a
    /// disabled, never-sampled install would otherwise show.
    func testCPUPresetPreviewDrawsSampleArcsAndCentreWithEmptyLiveStatus() throws {
        installEmptyLiveEnvironment()
        let fields = try XCTUnwrap(IconInstancePreset.cpu.makeInstance().content.ring)

        let live = IconInstanceSceneBuilder.previewScene(
            fields: fields,
            store: store,
            now: IconInstancePreviewSample.referenceDate
        )
        let preview = IconInstanceSceneBuilder.samplePreviewScene(fields: fields, store: store)

        let segments = preview.outerRing?.segments ?? []
        XCTAssertEqual(segments.count, 2, "the dual CPU preset draws usage and temperature")
        XCTAssertEqual(
            try XCTUnwrap(segments.first?.progress), 0.42, accuracy: 0.0001,
            "the CPU arc is filled from the sample usage"
        )
        XCTAssertNotNil(preview.center, "the sample CPU frequency fills the centre")
        guard case let .text(centre)? = preview.center else {
            return XCTFail("the CPU-frequency centre must draw text, got \(String(describing: preview.center))")
        }
        XCTAssertNotEqual(centre.text, "--", "a 3.5 GHz sample must not fall back to the dash")
        XCTAssertEqual(centre.text, "3.5G")
        if case let .text(liveCentre)? = live.center {
            XCTAssertEqual(liveCentre.text, "--", "the empty live status is what the sample replaces")
        }
    }

    func testSamplePreviewSceneFillsClassicBatteryRingWithEmptyLiveStatus() throws {
        installEmptyLiveEnvironment()
        let preview = IconInstanceSceneBuilder.samplePreviewScene(
            fields: .classic,
            store: store
        )

        XCTAssertNotNil(preview.outerRing, "the classic ring is drawn from the sample battery")
        XCTAssertFalse((preview.outerRing?.segments ?? []).isEmpty, "the battery ring is filled")
        if case let .text(text)? = preview.outerRing?.accessory {
            XCTAssertNotEqual(text.text, "--")
        } else {
            XCTFail("the sample battery should show its percentage marker")
        }
        XCTAssertNotNil(preview.center, "the sample Wi-Fi status fills the classic centre")
        XCTAssertNotNil(preview.footer, "the sample volume fills the classic footer")
    }

    private func installEmptyLiveEnvironment() {
        IconInstanceSceneBuilder.installedEnvironment = .installed(
            liveInputs: { .empty },
            registry: { BuiltinIconPlugins.makeRegistry() }
        )
    }
}
