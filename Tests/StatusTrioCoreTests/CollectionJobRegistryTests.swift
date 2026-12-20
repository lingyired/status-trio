import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class CollectionJobRegistryTests: XCTestCase {
    private func snapshot(
        rings: Bool = true,
        slots: Set<HardwareRingSlot> = Set(HardwareRingSlot.allCases),
        summary: Bool = true,
        summaryMetrics: Set<HardwareSummaryMetric> = Set(HardwareSummaryMetric.allCases),
        cpuCenter: HardwareRingCenterContent = .frequency,
        gpuCenter: HardwareRingCenterContent = .temperature,
        temperature: Bool = true,
        menuBarJobs: Set<CollectionJobID> = [],
        iconJobs: [CollectionConsumer: Set<CollectionJobID>] = [:],
        runtime: [CollectionJobID: Set<CollectionConsumer>] = [:],
        history: Set<CollectionJobID> = []
    ) -> CollectionUsageSnapshot {
        CollectionUsageSnapshot(
            hardwareMonitorEnabled: true,
            showsHardwareRings: rings,
            enabledRingSlots: slots,
            showsSummaryRow: summary,
            enabledSummaryMetrics: summaryMetrics,
            cpuRingCenter: cpuCenter,
            gpuRingCenter: gpuCenter,
            temperatureMonitoringEnabled: temperature,
            configuredMenuBarJobs: menuBarJobs,
            configuredIconJobs: iconJobs,
            runtimeConsumers: runtime,
            backgroundHistoryJobs: history
        )
    }

    func testBuiltInCatalogHasEveryJobExactlyOnce() {
        let registry = CollectionBuiltInCatalog.registry
        XCTAssertEqual(registry.jobs.count, CollectionCollector.allCases.count)
        XCTAssertEqual(registry.hardwareJobs.count, CollectionCollector.hardwareCollectors.count)
        XCTAssertEqual(Set(registry.jobs.map(\.id)).count, registry.jobs.count)

        let metricOwners = registry.jobs.flatMap { job in
            job.metrics.map { ($0, job.id) }
        }
        let grouped = Dictionary(grouping: metricOwners, by: \.0)
        XCTAssertTrue(grouped.values.allSatisfy { $0.count == 1 },
                      "each metric must belong to exactly one job")
        XCTAssertTrue(registry.jobs.first { $0.collector == .fan }?
            .metrics.contains(CollectionMetricID(.fanRPM(index: 0))) == true)
        XCTAssertFalse(registry.jobs.first { $0.collector == .temperature }?
            .metrics.contains(CollectionMetricID(.fanRPM(index: 0))) == true)
    }

    func testForegroundUsageFollowsConfiguredSurfaces() {
        let registry = CollectionBuiltInCatalog.registry
        let cpu = CollectionJobID.builtin(.cpuUsage)
        let network = CollectionJobID.builtin(.network)
        let temperature = CollectionJobID.builtin(.temperature)

        let full = snapshot()
        XCTAssertTrue(registry.foregroundUsed(for: cpu, snapshot: full))
        XCTAssertTrue(registry.usagePlaces(for: cpu, context: .foreground, snapshot: full)
            .contains { if case .detail(.cpu) = $0.place { return true } else { return false } })
        XCTAssertTrue(registry.foregroundUsed(for: network, snapshot: full))
        XCTAssertTrue(registry.foregroundUsed(for: temperature, snapshot: full))

        let noRings = snapshot(rings: false)
        XCTAssertFalse(registry.foregroundUsed(for: cpu, snapshot: noRings),
                       "CPU detail is not reachable without its ring")

        let noSummary = snapshot(summary: false)
        XCTAssertFalse(registry.foregroundUsed(for: network, snapshot: noSummary))

        let temperatureOff = snapshot(temperature: false)
        XCTAssertFalse(registry.foregroundUsed(for: temperature, snapshot: temperatureOff))
    }

    func testBackgroundUsageIsStaticForMenuBarAndHistory() {
        let registry = CollectionBuiltInCatalog.registry
        let cpu = CollectionJobID.builtin(.cpuUsage)
        let gpu = CollectionJobID.builtin(.gpuUsage)
        let memory = CollectionJobID.builtin(.memory)

        let snapshot = snapshot(
            menuBarJobs: [cpu],
            iconJobs: [.dock: [gpu]],
            runtime: [:],
            history: [memory])

        XCTAssertTrue(registry.backgroundConsumers(for: cpu, snapshot: snapshot).contains(.menuBar))
        XCTAssertTrue(registry.backgroundConsumers(for: gpu, snapshot: snapshot).contains(.dock))
        XCTAssertTrue(registry.backgroundConsumers(for: memory, snapshot: snapshot).contains(.background))
        XCTAssertFalse(registry.backgroundConsumers(for: cpu, snapshot: snapshot).contains(.panel))
        XCTAssertFalse(registry.backgroundConsumers(for: memory, snapshot: snapshot).contains(.menuBar))
    }

    func testBackgroundHistoryOwnershipFollowsSummarySurface() {
        let suite = "CollectionJobRegistryTests.backgroundHistory.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        store.setPopupSection(.hardwareMonitor, enabled: true)
        store.hardwareBackgroundHistoryEnabled = true
        store.setHardwareRingSlot(.gpu, enabled: false)
        let hardware = HardwareMetricsService(
            automaticScheduling: false,
            reader: { _, _ in .empty })
        let snapshot = LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware)
            .snapshot()
        XCTAssertFalse(snapshot.backgroundHistoryJobs.contains(.builtin(.gpuUsage)))
        XCTAssertTrue(snapshot.backgroundHistoryJobs.contains(.builtin(.cpuUsage)))
    }

    func testLegacySnapshotProviderFindsConfiguredMainIconJob() {
        let suite = "CollectionJobRegistryTests.icon.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        var configuration = store.iconConfiguration
        configuration.composition.outerRing = SlotSelection(
            primary: .hardwareMonitor,
            fallback: nil)
        store.iconConfiguration = configuration
        var bindings = store.iconSlotBindings
        bindings.outerRing = IconSlotBindingSelection(
            primary: IconContentBinding(
                pluginID: "builtin.hardware-monitor",
                presentationID: "ring"))
        store.iconSlotBindings = bindings
        store.appIconPlacement = .both

        let hardware = HardwareMetricsService(
            automaticScheduling: false,
            reader: { _, _ in .empty })
        let snapshot = LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware)
            .snapshot()
        XCTAssertFalse(snapshot.configuredIconJobs[.icon, default: []].isEmpty)
        XCTAssertFalse(snapshot.configuredIconJobs[.dock, default: []].isEmpty)
    }

    func testLegacySnapshotProviderIconJobsFollowIndependentVisibilitySwitches() {
        let suite = "CollectionJobRegistryTests.iconVisibility.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        var configuration = store.iconConfiguration
        configuration.composition.outerRing = SlotSelection(
            primary: .hardwareMonitor,
            fallback: nil
        )
        store.iconConfiguration = configuration
        var bindings = store.iconSlotBindings
        bindings.outerRing = IconSlotBindingSelection(
            primary: IconContentBinding(
                pluginID: "builtin.hardware-monitor",
                presentationID: "ring"
            )
        )
        store.iconSlotBindings = bindings

        store.appIconVisibility = AppIconVisibility(
            showsDockIcon: false,
            showsMenuBarIcons: true,
            showsMenuBarTextInstances: true
        )
        let hardware = HardwareMetricsService(
            automaticScheduling: false,
            reader: { _, _ in .empty }
        )
        let menuOnly = LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware)
            .snapshot()
        XCTAssertFalse(menuOnly.configuredIconJobs[.icon, default: []].isEmpty)
        XCTAssertNil(menuOnly.configuredIconJobs[.dock])

        store.showsDockIcon = true
        store.showsMenuBarIcons = false
        let dockOnly = LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware)
            .snapshot()
        XCTAssertNil(dockOnly.configuredIconJobs[.icon])
        XCTAssertFalse(dockOnly.configuredIconJobs[.dock, default: []].isEmpty)
    }

    func testCadenceStoreAndPresetCatalogCoverEveryPolicy() {
        let suite = "CollectionJobRegistryTests.cadence.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        let registry = CollectionBuiltInCatalog.registry
        let cadence = CollectionCadenceStore(settings: store, registry: registry)

        XCTAssertEqual(cadence.values(for: .builtin(.cpuUsage)),
                       [.foreground: 2, .background: 2])
        XCTAssertEqual(cadence.values(for: .builtin(.topApps)), [.single: 4])
        XCTAssertEqual(cadence.values(for: .builtin(.systemStatus)),
                       [.onBattery: 15, .onPower: 15])
        XCTAssertTrue(cadence.values(for: .builtin(.batteryDetails)).isEmpty)

        let presets = CollectionPresetCatalog(settings: store, registry: registry)
        XCTAssertEqual(presets.currentPreset(), .balanced)
        XCTAssertEqual(presets.values(for: .eco)[.builtin(.cpuUsage)],
                       .dual(CollectionCadencePair(foreground: 5, background: 5)))
        presets.apply(.eco)
        XCTAssertEqual(presets.currentPreset(), .eco)
        XCTAssertEqual(cadence.value(for: .builtin(.cpuUsage), key: .background), 5)
    }

    func testSettingsBindingRegistrySupportsBuiltInAndCustomJobs() {
        let suite = "CollectionJobRegistryTests.bindings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })

        let builtIn = CollectionJobSettingsBindingRegistry.builtIn
        let topApps = builtIn.binding(for: .builtin(.topApps))
        XCTAssertEqual(topApps?.value(in: store), 4)
        XCTAssertEqual(topApps?.status(in: store), .onDemand)

        var registry = builtIn
        let customID = CollectionJobID("com.example.plugin.single")
        registry.register(FakeSingleJobBinding(), for: customID)
        let custom = registry.binding(for: customID)
        XCTAssertEqual(custom?.value(in: store), 7)
        XCTAssertEqual(custom?.status(in: store), .background)
    }

    func testLegacySnapshotProviderFindsConfiguredMenuBarJob() {
        let suite = "CollectionJobRegistryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        var instance = MenuBarInstance.default()
        instance.isEnabled = true
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: [instance])

        let hardware = HardwareMetricsService(
            automaticScheduling: false,
            reader: { _, _ in .empty })
        let snapshot = LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware)
            .snapshot()
        XCTAssertTrue(snapshot.configuredMenuBarJobs.contains(.builtin(.cpuUsage)))
    }

    func testLegacySnapshotProviderMenuBarJobsFollowTextSwitchAndGroupState() {
        let suite = "CollectionJobRegistryTests.menuBarVisibility.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        let instance = MenuBarInstance.default()
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: [instance])
        let hardware = HardwareMetricsService(
            automaticScheduling: false,
            reader: { _, _ in .empty }
        )

        store.showsMenuBarIcons = false
        store.showsMenuBarTextInstances = true
        let iconHidden = LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware)
            .snapshot()
        XCTAssertTrue(
            iconHidden.configuredMenuBarJobs.contains(.builtin(.cpuUsage)),
            "the text switch owns text-instance jobs independently of the icon switch"
        )

        store.showsMenuBarIcons = true
        store.showsMenuBarTextInstances = false
        let textHidden = LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware)
            .snapshot()
        XCTAssertFalse(textHidden.configuredMenuBarJobs.contains(.builtin(.cpuUsage)))

        store.showsMenuBarTextInstances = true
        var group = MenuBarGroup(name: "Group", members: [.instance(instance.id)], isEnabled: false)
        store.updateMenuBarGroup(group)
        let disabledGroup = LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware)
            .snapshot()
        XCTAssertFalse(disabledGroup.configuredMenuBarJobs.contains(.builtin(.cpuUsage)))

        group.isEnabled = true
        store.updateMenuBarGroup(group)
        let enabledGroup = LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware)
            .snapshot()
        XCTAssertTrue(enabledGroup.configuredMenuBarJobs.contains(.builtin(.cpuUsage)))
    }
}

@MainActor
private struct FakeSingleJobBinding: CollectionJobSettingsBinding {
    func value(in store: SettingsStore) -> Int { 7 }
    func setValue(_ value: Int, in store: SettingsStore) {}
    func isEnabled(in store: SettingsStore) -> Bool { true }
    func status(in store: SettingsStore) -> CollectionJobRowStatus { .background }
}
