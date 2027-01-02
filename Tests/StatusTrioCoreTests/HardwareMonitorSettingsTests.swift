import XCTest
@testable import StatusTrioCore

@MainActor
final class HardwareMonitorSettingsTests: XCTestCase {
    private func makeSuite() -> (UserDefaults, String) {
        let name = "StatusTrioCoreTests.HardwareMonitorSettings.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    func testDefaultsShowAllMetricsInCanonicalOrder() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.hardwareMonitorMetricOrder, HardwareMonitorMetric.allCases)
        XCTAssertEqual(store.enabledHardwareMonitorMetrics, SettingsStore.defaultEnabledHardwareMonitorMetrics)
        XCTAssertEqual(store.visibleHardwareMetrics,
                       HardwareMonitorMetric.allCases.filter { store.enabledHardwareMonitorMetrics.contains($0) })
    }

    func testDisablingAndReorderingPersistAndFilterVisibleMetrics() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        store.setHardwareMonitorMetric(.gpuUsage, enabled: false)
        let fanIndex = store.hardwareMonitorMetricOrder.firstIndex(of: .fan)!
        store.moveHardwareMonitorMetrics(fromOffsets: IndexSet(integer: fanIndex), toOffset: 0) // fan to front
        XCTAssertEqual(store.hardwareMonitorMetricOrder.first, .fan)
        XCTAssertFalse(store.enabledHardwareMonitorMetrics.contains(.gpuUsage))
        XCTAssertFalse(store.visibleHardwareMetrics.contains(.gpuUsage))

        let reopened = SettingsStore(defaults: defaults)
        XCTAssertEqual(reopened.hardwareMonitorMetricOrder.first, .fan)
        XCTAssertEqual(reopened.enabledHardwareMonitorMetrics,
                       SettingsStore.defaultEnabledHardwareMonitorMetrics.subtracting([.gpuUsage]))
        XCTAssertEqual(reopened.visibleHardwareMetrics,
                       reopened.hardwareMonitorMetricOrder.filter { reopened.enabledHardwareMonitorMetrics.contains($0) })
    }

    func testLastEnabledMetricCannotBeDisabled() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        for metric in HardwareMonitorMetric.allCases.dropLast() {
            store.setHardwareMonitorMetric(metric, enabled: false)
        }
        XCTAssertEqual(store.enabledHardwareMonitorMetrics.count, 1)
        guard let remaining = store.enabledHardwareMonitorMetrics.first else {
            return XCTFail("expected one enabled metric")
        }
        store.setHardwareMonitorMetric(remaining, enabled: false)
        XCTAssertEqual(store.enabledHardwareMonitorMetrics, [remaining],
                       "the last enabled tile must stay on")
    }

    func testStoredUnknownAndDuplicateValuesAreSanitized() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["fan", "bogus", "fan", "cpuUsage"],
                     forKey: SettingsStore.hardwareMonitorMetricOrderDefaultsKey)
        defaults.set(["fan", "bogus"],
                     forKey: SettingsStore.enabledHardwareMonitorMetricsDefaultsKey)
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(Array(store.hardwareMonitorMetricOrder.prefix(2)), [.fan, .cpuUsage])
        XCTAssertEqual(Set(store.hardwareMonitorMetricOrder), Set(HardwareMonitorMetric.allCases),
                       "missing known metrics are appended without duplication")
        XCTAssertEqual(store.enabledHardwareMonitorMetrics, [.fan])
    }

    func testEmptyStoredEnabledSetFallsBackToDefaults() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set([String](), forKey: SettingsStore.enabledHardwareMonitorMetricsDefaultsKey)
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.enabledHardwareMonitorMetrics,
                       SettingsStore.defaultEnabledHardwareMonitorMetrics,
                       "an empty/corrupt set must not leave the card with no metric")
    }

    func testShowInPanelToggleUsesPopupSection() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertFalse(store.enabledPopupSections.contains(.hardwareMonitor))
        store.setPopupSection(.hardwareMonitor, enabled: true)
        XCTAssertTrue(store.enabledPopupSections.contains(.hardwareMonitor))
    }

    // MARK: - Status-panel per-item visibility

    func testPanelKeepsOriginalDefaultsWithANEOptIn() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.enabledHardwareRingSlots, Set(HardwareRingSlot.allCases))
        XCTAssertEqual(store.enabledHardwareSummaryMetrics, [.download, .upload, .fan, .disk])
    }

    func testDisablingOneRingKeepsTheRestAndPersists() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        store.setHardwareRingSlot(.gpu, enabled: false)
        XCTAssertEqual(store.enabledHardwareRingSlots, [.cpu, .ram, .ssd])

        let reopened = SettingsStore(defaults: defaults)
        XCTAssertEqual(reopened.enabledHardwareRingSlots, [.cpu, .ram, .ssd],
                       "the hidden ring must survive a relaunch")
        reopened.setHardwareRingSlot(.gpu, enabled: true)
        XCTAssertEqual(reopened.enabledHardwareRingSlots, Set(HardwareRingSlot.allCases))
    }

    func testLastRingAndLastInfoItemCannotBeTurnedOff() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        for slot in HardwareRingSlot.allCases.dropLast() {
            store.setHardwareRingSlot(slot, enabled: false)
        }
        XCTAssertEqual(store.enabledHardwareRingSlots, [.ssd])
        store.setHardwareRingSlot(.ssd, enabled: false)
        XCTAssertEqual(store.enabledHardwareRingSlots, [.ssd], "the final ring stays on")

        for metric in HardwareSummaryMetric.allCases where metric != .disk {
            store.setHardwareSummaryMetric(metric, enabled: false)
        }
        XCTAssertEqual(store.enabledHardwareSummaryMetrics, [.disk])
        store.setHardwareSummaryMetric(.disk, enabled: false)
        XCTAssertEqual(store.enabledHardwareSummaryMetrics, [.disk], "the final info item stays on")
    }

    func testEmptyStoredPanelSetsFallBackToDefaults() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set([String](), forKey: SettingsStore.enabledHardwareRingSlotsDefaultsKey)
        defaults.set(["bogus"], forKey: SettingsStore.enabledHardwareSummaryMetricsDefaultsKey)
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.enabledHardwareRingSlots, Set(HardwareRingSlot.allCases))
        XCTAssertEqual(store.enabledHardwareSummaryMetrics, [.download, .upload, .fan, .disk],
                       "an all-invalid set must not leave an empty block")
    }

    func testTemperatureMonitoringDefaultsOnAndPersists() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.hardwareTemperatureMonitoringEnabled)
        XCTAssertEqual(store.cpuRingCenterContent, .temperature)
        XCTAssertEqual(store.gpuRingCenterContent, .temperature)

        store.hardwareTemperatureMonitoringEnabled = false
        store.cpuRingCenterContent = .frequency
        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.hardwareTemperatureMonitoringEnabled)
        XCTAssertEqual(reloaded.cpuRingCenterContent, .frequency)
    }

    func testDisablingTemperatureMonitoringAppliesRingFallbacksPermanently() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        store.hardwareRingConfiguration = HardwareRingConfiguration(
            layout: .dual, primaryMetric: .cpuUsage, secondaryMetric: .cpuTemperature,
            topContent: .value(.cpuTemperature))
        store.hardwareTemperatureMonitoringEnabled = false
        XCTAssertEqual(store.hardwareRingConfiguration.primaryMetric, .cpuUsage)
        XCTAssertEqual(store.hardwareRingConfiguration.secondaryMetric, .gpuUsage)
        XCTAssertEqual(store.hardwareRingConfiguration.topContent, .value(.cpuUsage))
        store.hardwareTemperatureMonitoringEnabled = true
        XCTAssertEqual(store.hardwareRingConfiguration.secondaryMetric, .gpuUsage,
                       "re-enabling temperature must not restore the old temperature selection")
    }

    func testSpeedUnitStyleDefaultsPersistsAndFallsBackOnUnknownValue() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.hardwareSpeedUnitStyle, .standard)
        store.hardwareSpeedUnitStyle = .minimal
        let reopened = SettingsStore(defaults: defaults)
        XCTAssertEqual(reopened.hardwareSpeedUnitStyle, .minimal)

        defaults.set("future-style", forKey: SettingsStore.hardwareSpeedUnitStyleDefaultsKey)
        let fallback = SettingsStore(defaults: defaults)
        XCTAssertEqual(fallback.hardwareSpeedUnitStyle, .standard)
    }

    func testSpeedUnitStyleReadsThroughTheSemanticProvider() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        let provider = CoreSettingsProvider(store: store)
        XCTAssertEqual(provider.value(for: "hardware.speedUnitStyle"), .string("standard"))
        provider.setValue(.string("compact"), for: "hardware.speedUnitStyle")
        XCTAssertEqual(store.hardwareSpeedUnitStyle, .compact)
        provider.setValue(.string("not-a-style"), for: "hardware.speedUnitStyle")
        XCTAssertEqual(store.hardwareSpeedUnitStyle, .compact)
    }

    func testSpeedUnitStyleRoundTripsThroughSettingsExport() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let source = SettingsStore(defaults: defaults)
        source.hardwareSpeedUnitStyle = .compact
        let snapshot = SettingsPreferenceCatalog.snapshot(source)
        XCTAssertEqual(snapshot["hardwareSpeedUnitStyle"], .string("compact"))

        let targetDefaults = UserDefaults(suiteName: name + ".target")!
        defer { targetDefaults.removePersistentDomain(forName: name + ".target") }
        let target = SettingsStore(defaults: targetDefaults)
        SettingsPreferenceCatalog.apply(snapshot, to: target)
        XCTAssertEqual(target.hardwareSpeedUnitStyle, .compact)
    }

    func testTemperatureUnitStyleDefaultsPersistsAndDecodesOldPayload() throws {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.hardwareRingConfiguration.temperatureUnitStyle, .compact)
        store.hardwareRingConfiguration.temperatureUnitStyle = .full
        let reopened = SettingsStore(defaults: defaults)
        XCTAssertEqual(reopened.hardwareRingConfiguration.temperatureUnitStyle, .full)

        // A configuration saved before the field existed must keep compact.
        let legacy = try JSONDecoder().decode(
            HardwareRingConfiguration.self,
            from: Data("{\"layout\":\"single\",\"primaryMetric\":\"cpuUsage\"}".utf8)
        )
        XCTAssertEqual(legacy.temperatureUnitStyle, .compact)
    }

    func testTemperatureUnitStyleReadsAndWritesThroughTheSemanticProvider() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        let provider = CoreSettingsProvider(store: store)
        XCTAssertEqual(provider.value(for: "hardware.temperatureUnitStyle"), .string("compact"))
        provider.setValue(.string("full"), for: "hardware.temperatureUnitStyle")
        XCTAssertEqual(store.hardwareRingConfiguration.temperatureUnitStyle, .full)
        provider.setValue(.string("not-a-style"), for: "hardware.temperatureUnitStyle")
        XCTAssertEqual(store.hardwareRingConfiguration.temperatureUnitStyle, .full)
    }

    func testTemperatureUnitStyleRoundTripsThroughSettingsExport() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let source = SettingsStore(defaults: defaults)
        source.hardwareRingConfiguration.temperatureUnitStyle = .full
        let snapshot = SettingsPreferenceCatalog.snapshot(source)
        XCTAssertEqual(snapshot["hardwareTemperatureUnitStyle"], .string("full"))

        let targetDefaults = UserDefaults(suiteName: name + ".target")!
        defer { targetDefaults.removePersistentDomain(forName: name + ".target") }
        let target = SettingsStore(defaults: targetDefaults)
        SettingsPreferenceCatalog.apply(snapshot, to: target)
        XCTAssertEqual(target.hardwareRingConfiguration.temperatureUnitStyle, .full)
    }
}
