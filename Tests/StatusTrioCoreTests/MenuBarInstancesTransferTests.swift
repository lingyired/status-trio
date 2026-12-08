import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarInstancesTransferTests: XCTestCase {
    private func scratchDefaults() -> UserDefaults {
        let suite = "menubar.transfer.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func jsonString(_ config: MenuBarInstancesConfiguration) -> String {
        let data = try! JSONEncoder().encode(config)
        return String(decoding: data, as: UTF8.self)
    }

    func testSnapshotContainsMenuBarInstances() {
        let store = SettingsStore(defaults: scratchDefaults())
        let snapshot = SettingsPreferenceCatalog.snapshot(store)
        XCTAssertNotNil(snapshot["menuBarInstances"])
    }

    func testRoundTripOneInstance() {
        let source = SettingsStore(defaults: scratchDefaults())
        let instance = MenuBarInstance.default()
        source.updateMenuBarInstance(instance)

        let snapshot = SettingsPreferenceCatalog.snapshot(source)
        let target = SettingsStore(defaults: scratchDefaults())
        SettingsPreferenceCatalog.apply(snapshot, to: target)

        XCTAssertEqual(target.menuBarInstances.instances.count, 1)
        XCTAssertEqual(target.menuBarInstances.instances.first?.id, instance.id)
    }

    func testImportOver20Rejected() {
        let instances = (0..<21).map { _ in MenuBarInstance.default() }
        let payload = jsonString(MenuBarInstancesConfiguration(instances: instances))
        let prepared = SettingsPreferenceCatalog.prepare(["menuBarInstances": .string(payload)])
        XCTAssertFalse(prepared.warnings.isEmpty)
    }

    func testCorruptImportFallsBack() {
        let prepared = SettingsPreferenceCatalog.prepare(["menuBarInstances": .string("not json")])
        XCTAssertFalse(prepared.warnings.isEmpty)
    }

    // MARK: - Ring instances

    private static let now = Date(timeIntervalSince1970: 1_790_000_000)

    private static var liveFixture: IconInstanceLiveInputs {
        IconInstanceLiveInputs(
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
            hardwareSnapshot: .empty
        )
    }

    /// A ring instance needs no new `SettingsPreferenceCatalog` entry: it rides
    /// the existing `menuBarInstances` blob. This pins both halves of that
    /// decision — the three layers (outer arc, middle, footer) and the hardware
    /// ring configuration survive validation and import, and the main icon's
    /// flat `outerRingContent` / `bottomIndicatorSource` stay put while an
    /// instance that differs from them is edited and imported.
    func testRingInstanceRoundTripKeepsFieldsAndRenders() throws {
        let source = SettingsStore(defaults: scratchDefaults())
        let mainRingBefore = source.outerRingContent
        let mainFooterBefore = source.bottomIndicatorSource

        var fields = IconLayerFields(settings: source)
        fields.outerRingContent = .systemBattery
        fields.connectionCenterSource = .inputSource
        fields.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuUsage,
            secondaryMetric: .gpuUsage,
            topContent: .value(.cpuUsage)
        )
        fields.bottomIndicatorSource = .wifi
        fields.wifiBottomIndicatorStyle = .dots
        let instance = MenuBarInstance(name: "Ring", content: .ring(fields))
        source.updateMenuBarInstance(instance)

        XCTAssertEqual(source.outerRingContent, mainRingBefore)
        XCTAssertEqual(source.bottomIndicatorSource, mainFooterBefore)

        let snapshot = SettingsPreferenceCatalog.snapshot(source)
        let target = SettingsStore(defaults: scratchDefaults())
        SettingsPreferenceCatalog.apply(snapshot, to: target)

        let imported = try XCTUnwrap(target.menuBarInstances.instances.first)
        XCTAssertEqual(imported.id, instance.id)
        let importedRing = try XCTUnwrap(
            imported.content.ring,
            "the ring payload must survive validation and the export/import round trip"
        )
        XCTAssertEqual(
            importedRing,
            fields,
            "every ring field must survive validation and the export/import round trip"
        )
        XCTAssertEqual(
            importedRing.connectionCenterSource,
            .inputSource,
            "the imported instance must keep its middle-layer source"
        )
        XCTAssertEqual(
            importedRing.hardwareRingConfiguration,
            fields.hardwareRingConfiguration,
            "the imported instance must keep its hardware ring configuration"
        )
        XCTAssertEqual(target.outerRingContent, mainRingBefore)
        XCTAssertEqual(target.bottomIndicatorSource, mainFooterBefore)

        let environment = IconInstanceSceneEnvironment.installed(
            liveInputs: { Self.liveFixture },
            registry: { BuiltinIconPlugins.makeRegistry() }
        )
        let scene = IconInstanceSceneBuilder.scene(
            fields: importedRing,
            store: target,
            now: Self.now,
            environment: environment,
            tracker: HardwareRingStatusTracker()
        )
        XCTAssertNotNil(scene.outerRing, "the imported instance must keep a drawable ring")
        XCTAssertNotNil(scene.center, "the imported instance must keep a drawable middle layer")
        XCTAssertNotNil(scene.footer, "the imported instance must keep a drawable footer")

        let render = try XCTUnwrap(
            RingIconInstanceRenderer.render(
                scene: scene,
                size: 18,
                scale: 2,
                appearance: .default,
                phase: nil
            )
        )
        XCTAssertGreaterThan(render.width, 0)
    }
}
