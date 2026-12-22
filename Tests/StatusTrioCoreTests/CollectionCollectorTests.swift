import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class CollectionCollectorTests: XCTestCase {
    func testEverySampledMetricBelongsToExactlyOneHardwareCollector() {
        let metrics: [HardwareMetricID] = [
            .cpuUsage, .cpuFrequency, .gpuUsage, .anePower, .aneUsage, .aneMemoryActivity,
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
            for (collector, pair) in preset.values {
                XCTAssertTrue(
                    collector.foregroundRange.contains(pair.foreground),
                    "\(preset) foreground for \(collector) is out of range")
                XCTAssertTrue(
                    collector.backgroundRange.contains(pair.background),
                    "\(preset) background for \(collector) is out of range")
            }
        }
        XCTAssertTrue(CollectionCollector.cpuUsage.foregroundRange.contains(1))
        XCTAssertTrue(CollectionCollector.cpuUsage.backgroundRange.contains(1))
        XCTAssertEqual(CollectionCollector.cpuUsage.foregroundDefaultSeconds, 2)
        XCTAssertEqual(CollectionCollector.cpuUsage.backgroundDefaultSeconds, 2)
        XCTAssertEqual(CollectionCollector.cpuUsage.foregroundRange.upperBound, 20)
        XCTAssertEqual(CollectionCollector.topApps.foregroundRange.upperBound, 20)
        XCTAssertEqual(CollectionPreset.responsive.values[.cpuUsage],
                       CollectionCadencePair(foreground: 1, background: 1))
    }

    func testBalancedPresetMatchesEveryDefault() {
        let values = CollectionPreset.balanced.values
        for collector in CollectionCollector.hardwareCollectors {
            XCTAssertEqual(values[collector],
                           CollectionCadencePair(foreground: collector.defaultSeconds,
                                                 background: collector.defaultSeconds))
        }
        XCTAssertEqual(values[.systemStatus], CollectionCadencePair(foreground: 15, background: 15))
        XCTAssertEqual(values[.topApps], CollectionCadencePair(foreground: 4, background: 4))
        XCTAssertEqual(values[.appEnergy], CollectionCadencePair(foreground: 10, background: 10))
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
