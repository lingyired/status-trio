import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class CollectionCollectorTests: XCTestCase {
    func testEverySampledMetricBelongsToExactlyOneHardwareCollector() {
        let metrics: [HardwareMetricID] = [
            .cpuUsage, .cpuFrequency, .gpuUsage,
            .memoryUsage, .memoryUsedBytes, .memoryFreeBytes, .memoryPressure,
            .cpuTemperature, .gpuTemperature, .batteryTemperature, .fanRPM(index: 0),
            .networkDownload, .networkUpload,
            .diskRead, .diskWrite, .diskTotal,
            .diskUsedBytes, .diskFreeBytes, .diskExternalTotalBytes, .diskExternalFreeBytes,
        ]
        for metric in metrics {
            let owners = CollectionCollector.hardwareCollectors.filter { $0.owns(metric) }
            XCTAssertEqual(owners.count, 1, "\(metric) must belong to exactly one collector")
        }
        XCTAssertNil(CollectionCollector.collector(for: .volume))
        XCTAssertNil(CollectionCollector.collector(for: .wifiSignal))
        XCTAssertNil(CollectionCollector.collector(for: .batteryLevel))
    }

    func testOptionsPreserveEveryLegacyStoredValue() {
        let legacy: [CollectionCollector: [Int]] = [
            .cpuUsage: [2, 3, 4, 5, 6, 7, 8],
            .gpuUsage: [2, 3, 4, 5, 6, 7, 8],
            .memory: [2, 3, 4, 5, 6, 7, 8],
            .network: [1, 2, 3, 4, 5, 6, 7, 8],
            .temperature: [4, 5, 6, 7, 8],
            .diskThroughput: [1, 2, 3, 4, 5, 6, 7, 8],
        ]
        for (collector, values) in legacy {
            for value in values {
                XCTAssertTrue(collector.cadenceOptions.contains(value),
                              "\(collector) dropped legacy value \(value)")
            }
        }
    }

    func testDefaultsAndNewCollectors() {
        XCTAssertEqual(CollectionCollector.cpuUsage.defaultSeconds, 2)
        XCTAssertEqual(CollectionCollector.cpuFrequency.defaultSeconds, 5)
        XCTAssertEqual(CollectionCollector.diskCapacity.defaultSeconds, 15)
        XCTAssertEqual(CollectionCollector.topApps.defaultSeconds, 4)
        XCTAssertEqual(CollectionCollector.systemStatus.defaultSeconds, 15)
        XCTAssertEqual(CollectionCollector.appEnergy.defaultSeconds, 10)
        XCTAssertEqual(CollectionCollector.batteryDetails.defaultSeconds, 2)
    }

    func testPresetsOnlyUseShippedOptions() {
        for preset in CollectionPreset.allCases {
            for (collector, value) in preset.values {
                switch collector.policy {
                case let .slider(range, _):
                    XCTAssertTrue(range.contains(value), "\(preset) uses an out-of-range \(collector) value")
                case let .powerState(defaultSeconds):
                    XCTAssertTrue(SettingsStore.refreshIntervalRange.contains(Double(value)))
                    XCTAssertEqual(defaultSeconds, CollectionCollector.systemStatus.defaultSeconds)
                case .fixed:
                    XCTFail("\(collector) should not be in a preset")
                }
            }
        }
    }

    func testBalancedPresetMatchesEveryDefault() {
        let values = CollectionPreset.balanced.values
        for collector in CollectionCollector.hardwareCollectors {
            XCTAssertEqual(values[collector], collector.defaultSeconds)
        }
        XCTAssertEqual(values[.systemStatus], 15)
        XCTAssertEqual(values[.topApps], 4)
        XCTAssertEqual(values[.appEnergy], 10)
    }

    func testEverySliderRangeContainsItsDefault() {
        for collector in CollectionCollector.allCases {
            XCTAssertTrue(
                collector.cadenceRange.contains(collector.defaultSeconds),
                "\(collector) default is outside its own slider range"
            )
        }
    }

    func testHistoryMetricsMatchChartBackedDetailPages() {
        let charted = HardwareDetailKind.allCases
            .filter(\.hasTrendChart)
            .flatMap(\.historyMetricIDs)
        XCTAssertEqual(Set(charted), Set(HardwareMonitorObservable.historyMetricIDs))
        XCTAssertFalse(HardwareDetailKind.disk.hasTrendChart)
        XCTAssertFalse(HardwareDetailKind.fan.hasTrendChart)
    }

    func testConsumerLabelsAreUnique() {
        XCTAssertEqual(Set(CollectionConsumer.allCases).count, CollectionConsumer.allCases.count)
    }
}
