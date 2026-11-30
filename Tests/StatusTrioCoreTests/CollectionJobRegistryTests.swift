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
        XCTAssertTrue(registry.jobs.first { $0.collector == .temperature }?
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
            runtime: [gpu: [.icon]],
            history: [memory])

        XCTAssertTrue(registry.backgroundConsumers(for: cpu, snapshot: snapshot).contains(.menuBar))
        XCTAssertTrue(registry.backgroundConsumers(for: gpu, snapshot: snapshot).contains(.icon))
        XCTAssertTrue(registry.backgroundConsumers(for: memory, snapshot: snapshot).contains(.background))
        XCTAssertFalse(registry.backgroundConsumers(for: cpu, snapshot: snapshot).contains(.panel))
        XCTAssertFalse(registry.backgroundConsumers(for: memory, snapshot: snapshot).contains(.menuBar))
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
}
