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

    private func removingNestedContent(from data: Data) throws -> Data {
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        var root = object
        var instances = try XCTUnwrap(root["instances"] as? [[String: Any]])
        for index in instances.indices {
            instances[index].removeValue(forKey: "content")
        }
        root["instances"] = instances
        return try JSONSerialization.data(withJSONObject: root)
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

    func testCompactPowerRowsSurviveSettingsTransferAndReload() throws {
        let source = SettingsStore(defaults: scratchDefaults())
        let power = MenuBarInstance(
            top: MenuBarLine(segments: [.metric(.inputPower)]),
            bottom: MenuBarLine(segments: [.metric(.systemPower)]),
            lineSpacing: -2
        )
        source.updateMenuBarInstance(try MenuBarInstanceTransfer.decode(MenuBarInstanceTransfer.encode(power)))
        let defaults = scratchDefaults()
        let target = SettingsStore(defaults: defaults)
        SettingsPreferenceCatalog.apply(SettingsPreferenceCatalog.snapshot(source), to: target)
        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.first?.content.lines?.lineSpacing, -2)
    }

    func testCorruptImportFallsBack() {
        let prepared = SettingsPreferenceCatalog.prepare(["menuBarInstances": .string("not json")])
        XCTAssertFalse(prepared.warnings.isEmpty)
    }

    func testNewBackupCarriesReadableProjectionForMixedInstances() throws {
        let source = SettingsStore(defaults: scratchDefaults())
        let textID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let ringID = UUID(uuidString: "99999999-9999-9999-9999-999999999999")!
        let textElementID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
        let text = MenuBarInstance(
            id: textID,
            name: "Text",
            layoutMode: .singleLine,
            top: MenuBarLine(elements: [
                MenuBarElement(
                    id: textElementID,
                    content: .text("CPU "),
                    fontSize: 16,
                    isBold: true
                ),
                MenuBarElement(content: .metric(.cpuUsage)),
            ]),
            clickAction: .openActivityMonitor,
            rightClick: .quickAction("refresh")
        )
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration.primaryMetric = .gpuUsage
        ringFields.centerMetric = .memoryUsage
        let ring = MenuBarInstance(
            id: ringID,
            name: "Battery Ring",
            content: .ring(ringFields),
            clickAction: .panel("battery"),
            hoverAction: .sameAsMainIcon,
            detailPresentation: .withSummary
        )
        source.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [text, ring]
        )

        let snapshot = SettingsPreferenceCatalog.snapshot(source)
        let payload = try XCTUnwrap(snapshot["menuBarInstances"])
        guard case .string(let json) = payload else {
            return XCTFail("menuBarInstances must export as JSON text")
        }
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        let instances = try XCTUnwrap(object["instances"] as? [[String: Any]])
        XCTAssertEqual(instances.count, 2)
        for instance in instances {
            XCTAssertNotNil(instance["layoutMode"], "v1.12.0 needs the top-level layout")
            XCTAssertNotNil(instance["content"], "the current build needs the full payload")
        }
        let ringTop = try XCTUnwrap(instances[1]["top"] as? [String: Any])
        let ringElements = try XCTUnwrap(ringTop["elements"] as? [[String: Any]])
        let ringText = try XCTUnwrap(
            ringElements[0]["content"] as? [String: Any]
        )
        XCTAssertEqual(ringText["text"] as? String, "Battery Ring")

        let target = SettingsStore(defaults: scratchDefaults())
        SettingsPreferenceCatalog.apply(snapshot, to: target)
        XCTAssertEqual(target.menuBarInstances.instances.map(\.id), [textID, ringID])
        let restoredText = try XCTUnwrap(target.menuBarInstances.instances.first)
        XCTAssertEqual(restoredText.clickAction, .openActivityMonitor)
        XCTAssertEqual(restoredText.rightClick, .quickAction("refresh"))
        XCTAssertEqual(
            restoredText.content.lines?.top?.elements.first?.fontSize,
            16
        )
        let restoredRing = try XCTUnwrap(target.menuBarInstances.instances.last)
        XCTAssertEqual(restoredRing.content.ring, ringFields)
        XCTAssertEqual(restoredRing.clickAction, .panel("battery"))
        XCTAssertEqual(restoredRing.hoverAction, .sameAsMainIcon)
        XCTAssertEqual(restoredRing.detailPresentation, .withSummary)
    }

    func testLegacyFlatBackupStillImportsTextRows() throws {
        let textID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let elementID = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!
        let text = MenuBarInstance(
            id: textID,
            name: "Legacy",
            layoutMode: .singleLine,
            top: MenuBarLine(elements: [
                MenuBarElement(id: elementID, content: .text("OLD ")),
                MenuBarElement(content: .metric(.memoryUsage)),
            ]),
            clickAction: .openAppSettings,
            hoverAction: .panel("memory"),
            rightClick: .sameAsMainIcon
        )
        let modernPayload = try JSONEncoder().encode(
            MenuBarInstancesConfiguration(instances: [text]).legacyProjection
        )
        let flatPayload = try removingNestedContent(from: modernPayload)
        let payload = String(decoding: flatPayload, as: UTF8.self)

        let prepared = SettingsPreferenceCatalog.prepare([
            "menuBarInstances": .string(payload)
        ])
        XCTAssertTrue(prepared.warnings.isEmpty)
        let target = SettingsStore(defaults: scratchDefaults())
        SettingsPreferenceCatalog.apply(prepared.values, to: target)

        let imported = try XCTUnwrap(target.menuBarInstances.instances.first)
        XCTAssertEqual(imported.id, textID)
        XCTAssertEqual(imported.clickAction, .openAppSettings)
        XCTAssertEqual(imported.hoverAction, .panel("memory"))
        XCTAssertEqual(imported.rightClick, .sameAsMainIcon)
        XCTAssertEqual(
            imported.content.lines?.top?.elements.map(\.content),
            [.text("OLD "), .metric(.memoryUsage)]
        )
    }

    func testDowngradedBackupDoesNotImportLegacyWriteStamp() throws {
        let defaults = scratchDefaults()
        let source = SettingsStore(defaults: defaults)
        let instance = MenuBarInstance.default()
        source.updateMenuBarInstance(instance)
        let storedProjection = try XCTUnwrap(
            defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey)
        )
        let legacyData = try removingNestedContent(from: storedProjection)
        let legacyConfig = try JSONDecoder().decode(
            MenuBarInstancesConfiguration.self,
            from: legacyData
        )
        XCTAssertNotEqual(legacyConfig.schemaVersion, source.menuBarInstances.schemaVersion)

        let target = SettingsStore(defaults: scratchDefaults())
        SettingsPreferenceCatalog.apply(
            ["menuBarInstances": .string(String(decoding: legacyData, as: UTF8.self))],
            to: target
        )

        XCTAssertEqual(target.menuBarInstances.schemaVersion, source.menuBarInstances.schemaVersion)
        XCTAssertEqual(target.menuBarInstances.instances.map(\.id), [instance.id])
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
