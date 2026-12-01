import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class CollectionSettingsTests: XCTestCase {
    private func makeStore() -> (SettingsStore, UserDefaults, String) {
        let name = "CollectionSettingsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        return (store, defaults, name)
    }

    func testDefaultsResolveToBalanced() {
        let (store, defaults, name) = makeStore()
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(store.currentSamplingPreset, .balanced)
    }

    func testPresetNetworkAndDiskCadence() {
        let (store, defaults, name) = makeStore()
        defer { defaults.removePersistentDomain(forName: name) }
        store.applySamplingProfile(.eco)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .network), 3)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .diskThroughput), 3)
        store.applySamplingProfile(.balanced)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .network), 2)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .diskThroughput), 2)
        store.applySamplingProfile(.responsive)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .network), 1)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .diskThroughput), 1)
    }

    func testApplyingPresetWritesEveryValue() {
        let (store, defaults, name) = makeStore()
        defer { defaults.removePersistentDomain(forName: name) }
        store.applySamplingProfile(.eco)
        XCTAssertEqual(store.currentSamplingPreset, .eco)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .cpuUsage, context: .foreground), 5)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .cpuUsage, context: .background), 5)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .cpuFrequency), 10)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .diskCapacity), 60)
        XCTAssertEqual(store.refreshIntervalOnBatterySeconds, 30)
        XCTAssertEqual(store.refreshIntervalOnPowerSeconds, 30)
        XCTAssertEqual(store.hardwareTopAppsRefreshSeconds, 5)
        XCTAssertEqual(store.highEnergyAppsRefreshIntervalSeconds, 30)

        store.setHardwareCadenceSeconds(7, for: .cpuUsage, context: .background)
        XCTAssertNil(store.currentSamplingPreset)
        store.applySamplingProfile(.responsive)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .cpuUsage, context: .foreground), 1)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .cpuUsage, context: .background), 1)
        XCTAssertEqual(store.currentSamplingPreset, .responsive)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .cpuFrequency), 2)
        XCTAssertEqual(store.hardwareCadenceSeconds(for: .diskCapacity), 10)
    }

    func testSingleEditBecomesCustom() {
        let (store, defaults, name) = makeStore()
        defer { defaults.removePersistentDomain(forName: name) }
        store.setHardwareCadenceSeconds(10, for: .network)
        XCTAssertNil(store.currentSamplingPreset)
        store.applySamplingProfile(.balanced)
        XCTAssertEqual(store.currentSamplingPreset, .balanced)
    }

    func testNewKeysDefaultAndPersist() {
        let (store, defaults, name) = makeStore()
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(store.hardwareCPUUsageForegroundRefreshSeconds, 2)
        XCTAssertEqual(store.hardwareCPUUsageBackgroundRefreshSeconds, 2)
        XCTAssertEqual(store.hardwareCPUFrequencyForegroundRefreshSeconds, 5)
        XCTAssertEqual(store.hardwareCPUFrequencyBackgroundRefreshSeconds, 5)
        XCTAssertEqual(store.hardwareDiskCapacityForegroundRefreshSeconds, 15)
        XCTAssertEqual(store.hardwareDiskCapacityBackgroundRefreshSeconds, 15)
        store.setHardwareCadenceSeconds(10, for: .cpuFrequency, context: .foreground)
        store.setHardwareCadenceSeconds(60, for: .diskCapacity, context: .background)
        XCTAssertEqual(
            defaults.integer(forKey: SettingsStore.hardwareCPUFrequencyForegroundRefreshSecondsDefaultsKey),
            10
        )
        XCTAssertEqual(
            defaults.integer(forKey: SettingsStore.hardwareDiskCapacityBackgroundRefreshSecondsDefaultsKey),
            60
        )
    }

    func testSlowSampleKeepsItsFreshnessWindow() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var sample = HardwareMetricSample(
            value: 42, unit: .percent, sampledAt: start,
            source: .mach, availability: .measured)
        sample.freshnessWindow = 40
        XCTAssertTrue(sample.isFresh(at: start.addingTimeInterval(30)))
        XCTAssertFalse(sample.isFresh(at: start.addingTimeInterval(41)))
        XCTAssertEqual(sample.expiring(at: start.addingTimeInterval(30)).availability, .measured)
        XCTAssertEqual(sample.expiring(at: start.addingTimeInterval(41)).availability, .stale)
    }

    func testUIRefreshIntervalDefaultsPersistsAndClamps() {
        let (store, defaults, name) = makeStore()
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(store.hardwareUIRefreshIntervalSeconds, 1)
        store.hardwareUIRefreshIntervalSeconds = 3
        XCTAssertEqual(
            defaults.integer(forKey: SettingsStore.hardwareUIRefreshIntervalSecondsDefaultsKey),
            3
        )
        store.hardwareUIRefreshIntervalSeconds = 99
        XCTAssertEqual(store.hardwareUIRefreshIntervalSeconds, 5)
        store.hardwareUIRefreshIntervalSeconds = 0
        XCTAssertEqual(store.hardwareUIRefreshIntervalSeconds, 1)
    }

    func testCollectorCadenceFloorsAtMetricMinimum() async {
        let clock = CollectionTestClock()
        let service = HardwareMetricsService(
            automaticScheduling: false,
            now: { clock.date },
            reader: { _, _ in .empty }
        )
        service.cadenceProvider = { _, _ in 3 }
        service.begin(.panel, metrics: [.cpuTemperature])
        XCTAssertEqual(service.currentTickIntervalForTesting, 4,
                       "temperature never reads faster than its 4 s floor")
        service.stopAll()
    }
}

private final class CollectionTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = Date(timeIntervalSince1970: 1_700_000_000)
    var date: Date {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
