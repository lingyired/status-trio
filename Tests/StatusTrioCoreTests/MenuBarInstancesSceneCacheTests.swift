import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarInstancesSceneCacheTests: XCTestCase {
    func testOnlyAffectedRingRebuildsAndAgingStillRebuilds() {
        let defaults = UserDefaults(suiteName: "ring-scene-cache.\(UUID().uuidString)")!
        let settings = SettingsStore(defaults: defaults)
        let cache = MenuBarInstancesSceneCache(settings: settings)
        var cpuFields = IconLayerFields(settings: settings)
        cpuFields.bottomIndicatorSource = .hidden
        cpuFields.outerRingContent = .systemBattery
        cpuFields.connectionCenterSource = .hardwareMetric
        cpuFields.centerMetric = .cpuUsage
        var networkFields = cpuFields
        networkFields.centerMetric = .downloadSpeed
        let instances = [MenuBarInstance(content: .ring(cpuFields)),
                         MenuBarInstance(content: .ring(networkFields))]
        let config = MenuBarInstancesConfiguration(instances: instances)
        let ids = Set(instances.map(\.id))
        let start = Date(timeIntervalSince1970: 1000)
        var live = IconInstanceLiveInputs.empty
        live.hardwareSnapshot.samples = [
            .cpuUsage: .init(value: 40, unit: .percent, sampledAt: start, source: .mach, availability: .measured),
            .networkDownload: .init(value: 500, unit: .bytesPerSecond, sampledAt: start,
                                    source: .network, availability: .measured)
        ]
        let environment = IconInstanceSceneEnvironment.installed(
            liveInputs: { .empty }, registry: { BuiltinIconPlugins.makeRegistry() }
        )

        cache.prepare(configuration: config, enabledIDs: ids, liveInputs: live, environment: environment, now: start)
        XCTAssertEqual(cache.sceneBuilds, 2)
        live.hardwareSnapshot.samples[.networkDownload]?.sampledAt = start.addingTimeInterval(2)
        cache.prepare(configuration: config, enabledIDs: ids, liveInputs: live,
                      environment: environment, now: start.addingTimeInterval(2))
        XCTAssertEqual(cache.sceneBuilds, 3, "only the network ring depends on the new sample")
        cache.prepare(configuration: config, enabledIDs: ids, liveInputs: live,
                      environment: environment, now: start.addingTimeInterval(9))
        XCTAssertEqual(cache.sceneBuilds, 4, "CPU expires while the network sample is still fresh")
    }

    func testFanProjectionKeepsAllFanIndicesAndDropsIrrelevantSamples() {
        let now = Date(timeIntervalSince1970: 1000)
        var snapshot = HardwareMetricsSnapshot(samples: [
            .fanRPM(index: 0): .init(value: 800, unit: .rpm, sampledAt: now, source: .smc, availability: .measured),
            .fanRPM(index: 1): .init(value: 1_200, unit: .rpm, sampledAt: now, source: .smc, availability: .measured),
            .cpuUsage: .init(value: 50, unit: .percent, sampledAt: now, source: .mach, availability: .measured)
        ])
        snapshot.fanCount = 2
        let result = MenuBarInstancesSceneCache.project(snapshot, keeping: [.fanRPM(index: 0)], now: now)
        XCTAssertEqual(result.fanCount, 2)
        XCTAssertEqual(result.fanSummarySample.value, 1_200)
        XCTAssertNil(result.samples[.cpuUsage])
    }
}
