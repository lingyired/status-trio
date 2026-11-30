import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class SettingsStoreHardwareRefreshTests: XCTestCase {
    private func withStore(_ prefix: String, _ body: (SettingsStore, UserDefaults) -> Void) {
        let name = "SettingsStoreHardwareRefreshTests.\(prefix).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        body(store, defaults)
        store.flushPendingPersists()
    }

    func testDefaultsMatchGroupFloorsAndTopAppsDefault() {
        withStore("defaults") { store, _ in
            XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 2)
            XCTAssertEqual(store.hardwareGPUUsageRefreshSeconds, 2)
            XCTAssertEqual(store.hardwareMemoryRefreshSeconds, 2)
            XCTAssertEqual(store.hardwareNetworkRefreshSeconds, 2)
            XCTAssertEqual(store.hardwareTemperatureRefreshSeconds, 4)
            XCTAssertEqual(store.hardwareDiskRefreshSeconds, 2)
            XCTAssertEqual(store.hardwareCPUFrequencyRefreshSeconds, 5)
            XCTAssertEqual(store.hardwareDiskCapacityRefreshSeconds, 15)
            XCTAssertEqual(store.hardwareTopAppsRefreshSeconds, 4)
        }
    }

    func testValuesClampToEachCollectorRange() {
        withStore("invalid") { store, _ in
            store.hardwareCPUUsageRefreshSeconds = 0      // below 1 floor
            XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 1)
            store.hardwareCPUUsageRefreshSeconds = 1      // manual 1s is valid
            XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 1)
            store.hardwareTemperatureRefreshSeconds = 2   // below 4 floor
            XCTAssertEqual(store.hardwareTemperatureRefreshSeconds, 4)
            store.hardwareDiskRefreshSeconds = 9          // valid mid-range value
            XCTAssertEqual(store.hardwareDiskRefreshSeconds, 9)
            store.hardwareTopAppsRefreshSeconds = 0       // below 1
            XCTAssertEqual(store.hardwareTopAppsRefreshSeconds, 1)
            store.hardwareTopAppsRefreshSeconds = 31      // above 20
            XCTAssertEqual(store.hardwareTopAppsRefreshSeconds, 20)
            store.hardwareDiskCapacityRefreshSeconds = 500
            XCTAssertEqual(store.hardwareDiskCapacityRefreshSeconds, 300)
        }
    }

    func testLegacySingleValueCopiesToBothChannels() {
        let name = "SettingsStoreHardwareRefreshTests.dual.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(6, forKey: SettingsStore.hardwareCPUUsageRefreshSecondsDefaultsKey)
        defaults.set(9, forKey: SettingsStore.hardwareNetworkRefreshSecondsDefaultsKey)
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertEqual(store.hardwareCPUUsageForegroundRefreshSeconds, 6)
        XCTAssertEqual(store.hardwareCPUUsageBackgroundRefreshSeconds, 6)
        XCTAssertEqual(store.hardwareNetworkForegroundRefreshSeconds, 9)
        XCTAssertEqual(store.hardwareNetworkBackgroundRefreshSeconds, 9)
    }

    func testOneNewChannelWinsAndTheOtherFallsBackToLegacy() {
        let name = "SettingsStoreHardwareRefreshTests.oneSided.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(6, forKey: SettingsStore.hardwareCPUUsageRefreshSecondsDefaultsKey)
        defaults.set(3, forKey: SettingsStore.hardwareCPUUsageForegroundRefreshSecondsDefaultsKey)
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertEqual(store.hardwareCPUUsageForegroundRefreshSeconds, 3)
        XCTAssertEqual(store.hardwareCPUUsageBackgroundRefreshSeconds, 6)
        defaults.removePersistentDomain(forName: name)
    }

    func testChannelsPersistIndependently() {
        withStore("channels") { store, defaults in
            store.setHardwareCadenceSeconds(7, for: .cpuUsage, context: .foreground)
            store.setHardwareCadenceSeconds(11, for: .cpuUsage, context: .background)
            XCTAssertEqual(
                SettingsStore(defaults: defaults).hardwareCadenceSeconds(for: .cpuUsage, context: .foreground),
                7)
            XCTAssertEqual(
                SettingsStore(defaults: defaults).hardwareCadenceSeconds(for: .cpuUsage, context: .background),
                11)
        }
    }

    func testLegacySingleIntervalSeedsEveryGroup() {
        let name = "SettingsStoreHardwareRefreshTests.migrate6.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(6, forKey: SettingsStore.hardwarePanelRefreshSecondsDefaultsKey)
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 6)
        XCTAssertEqual(store.hardwareGPUUsageRefreshSeconds, 6)
        XCTAssertEqual(store.hardwareMemoryRefreshSeconds, 6)
        XCTAssertEqual(store.hardwareNetworkRefreshSeconds, 6)
        XCTAssertEqual(store.hardwareTemperatureRefreshSeconds, 6)
        XCTAssertEqual(store.hardwareDiskRefreshSeconds, 6)
        XCTAssertEqual(store.hardwareCPUFrequencyRefreshSeconds, 5)
        XCTAssertEqual(store.hardwareDiskCapacityRefreshSeconds, 15)
    }

    func testLegacyDefaultLeavesGroupsAtTheirFloors() {
        let name = "SettingsStoreHardwareRefreshTests.migrate1.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(1, forKey: SettingsStore.hardwarePanelRefreshSecondsDefaultsKey)
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertEqual(store.hardwareCPUUsageRefreshSeconds, 2)
        XCTAssertEqual(store.hardwareNetworkRefreshSeconds, 2)
        XCTAssertEqual(store.hardwareTemperatureRefreshSeconds, 4)
    }

    func testCadenceHelpersReadCurrentValues() {
        withStore("helpers") { store, _ in
            store.hardwareNetworkRefreshSeconds = 5
            XCTAssertEqual(store.hardwareCadenceSeconds(for: .network), 5)
            XCTAssertEqual(CollectionCollector.collector(for: .networkDownload), .network)
            XCTAssertNil(CollectionCollector.collector(for: .volume))
        }
    }
}
