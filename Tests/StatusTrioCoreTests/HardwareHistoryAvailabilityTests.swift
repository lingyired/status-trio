import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class HardwareHistoryAvailabilityTests: XCTestCase {
    private func makeStore() -> SettingsStore {
        let suite = "HardwareHistoryAvailabilityTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return SettingsStore(defaults: defaults, systemChargeLimit: { nil })
    }

    func testGPUEntryDisappearsWhenRingIsDisabled() {
        let store = makeStore()
        store.setPopupSection(.hardwareMonitor, enabled: true)
        XCTAssertTrue(HardwareDetailEntryResolver.availableKinds(settings: store).contains(.gpu))

        store.setHardwareRingSlot(.gpu, enabled: false)
        let kinds = HardwareDetailEntryResolver.availableKinds(settings: store)
        XCTAssertFalse(kinds.contains(.gpu))
        XCTAssertFalse(HardwareDetailEntryResolver.historyMetricIDs(settings: store).contains(.gpuUsage))
        XCTAssertTrue(kinds.contains(.cpu))
    }

    func testMenuBarDeepLinkKeepsGPUHistoryEntry() {
        let store = makeStore()
        store.setPopupSection(.hardwareMonitor, enabled: true)
        store.setHardwareRingSlot(.gpu, enabled: false)
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: [
            MenuBarInstance(name: "GPU", clickAction: .panel("gpu"))
        ])
        XCTAssertTrue(HardwareDetailEntryResolver.availableKinds(settings: store).contains(.gpu))
        XCTAssertTrue(HardwareDetailEntryResolver.historyMetricIDs(settings: store).contains(.gpuUsage))
    }

    func testPruningRemovesASeriesWithNoRemainingEntry() {
        let service = HardwareMetricsService(automaticScheduling: false)
        let date = Date(timeIntervalSince1970: 1_000)
        service.setHistoryMetricAvailability([.cpuUsage, .gpuUsage])
        service.observable.update(.init(samples: [
            .cpuUsage: .init(value: 10, unit: .percent, sampledAt: date, source: .mach, availability: .measured),
            .gpuUsage: .init(value: 20, unit: .percent, sampledAt: date, source: .mach, availability: .measured)
        ]), now: date)
        XCTAssertTrue(service.observable.historyRowsForDetail.contains {
            $0.values[.gpuUsage] != nil
        })

        service.setHistoryMetricAvailability([.cpuUsage])
        XCTAssertFalse(service.observable.historyRowsForDetail.contains {
            $0.values[.gpuUsage] != nil
        })
        XCTAssertTrue(service.observable.historyRowsForDetail.contains {
            $0.values[.cpuUsage] != nil
        })
    }
}
