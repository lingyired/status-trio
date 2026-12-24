import XCTest
@testable import StatusTrioCore

final class MenuBarMetricRegistryTests: XCTestCase {
    func testAllIdsHaveTitleAndKind() {
        XCTAssertEqual(MenuBarMetricID.allCases.count, 31)
        for metric in MenuBarMetricID.allCases {
            _ = MenuBarMetricRegistry.titleKey(for: metric)
        }
        XCTAssertEqual(MenuBarMetricRegistry.valueKind(for: .wifiConnectionStatus), .text)
        XCTAssertEqual(MenuBarMetricRegistry.valueKind(for: .cpuUsage), .numeric)
        XCTAssertEqual(MenuBarMetricRegistry.valueKind(for: .screenBrightness), .numeric)
    }

    func testPaletteCategoriesCoverEveryMetricExactlyOnce() {
        let expected: [MenuBarMetricCategory: [MenuBarMetricID]] = [
            .cpu: [.cpuUsage, .cpuFrequency, .cpuTemperature],
            .gpu: [.gpuUsage, .gpuTemperature],
            .memory: [.memoryUsage, .memoryUsed, .memoryFree, .memoryPressurePercent],
            .disk: [
                .diskReadSpeed, .diskWriteSpeed, .diskTotalSpeed,
                .diskUsed, .diskFree, .diskExternalTotal, .diskExternalFree,
                .diskUsagePercent, .diskExternalUsagePercent,
                .diskCombinedUsagePercent, .diskCombinedFree,
            ],
            .network: [.networkDownload, .networkUpload, .wifiConnectionStatus],
            .batteryPower: [
                .batteryTemperature, .batteryLevel,
                .systemPower, .inputPower, .batteryPower,
            ],
            .fan: [.fanRPM],
            .displayAudio: [.outputVolume, .screenBrightness],
        ]

        XCTAssertEqual(Set(expected.keys), Set(MenuBarMetricCategory.allCases))
        var seen = Set<MenuBarMetricID>()
        for category in MenuBarMetricCategory.allCases {
            XCTAssertEqual(category.metrics, expected[category], "\(category) order or membership changed")
            for metric in category.metrics {
                XCTAssertTrue(seen.insert(metric).inserted, "\(metric) appears in multiple groups")
                XCTAssertEqual(metric.category, category)
            }
        }
        XCTAssertEqual(seen, Set(MenuBarMetricID.allCases))
        XCTAssertEqual(MenuBarMetricCategory.allCases.map(\.metrics).flatMap { $0 }.count,
                       MenuBarMetricID.allCases.count)
    }

    func testFormats() {
        XCTAssertEqual(MenuBarMetricRegistry.format(45, for: .cpuUsage), "45%")
        XCTAssertEqual(MenuBarMetricRegistry.format(62.4, for: .cpuTemperature), "62°")
        XCTAssertEqual(MenuBarMetricRegistry.format(62.4, for: .cpuTemperature,
                                                   temperatureStyle: .full), "62°C")
        XCTAssertEqual(MenuBarMetricRegistry.format(48.2, for: .gpuTemperature,
                                                   temperatureStyle: .full), "48°C")
        XCTAssertEqual(MenuBarMetricRegistry.format(1500, for: .fanRPM), "1500 RPM")
        XCTAssertEqual(MenuBarMetricRegistry.format(80, for: .batteryLevel), "80%")
        XCTAssertEqual(MenuBarMetricRegistry.format(3.456, for: .cpuFrequency), "3.46 GHz")
        XCTAssertEqual(MenuBarMetricRegistry.format(8 * 1_073_741_824, for: .memoryUsed), "8.0 GB")
        XCTAssertEqual(MenuBarMetricRegistry.format(512 * 1_000_000_000, for: .diskFree), "512.0 GB")
        XCTAssertEqual(MenuBarMetricRegistry.format(2_000_000_000_000, for: .diskExternalTotal), "2.00 TB")
        let total = MenuBarMetricRegistry.format(3_000_000, for: .diskTotalSpeed)
        XCTAssertTrue(total.contains("B"), "total \(total)")
        XCTAssertEqual(MenuBarMetricRegistry.format(42.44, for: .systemPower), "42.4 W")
        XCTAssertEqual(MenuBarMetricRegistry.format(60, for: .diskUsagePercent), "60%")
        XCTAssertEqual(MenuBarMetricRegistry.format(63, for: .diskExternalUsagePercent), "63%")
        XCTAssertEqual(MenuBarMetricRegistry.format(61.2, for: .diskCombinedUsagePercent), "61%")
        XCTAssertEqual(MenuBarMetricRegistry.format(784 * 1_000_000_000, for: .diskCombinedFree), "784.0 GB")
        XCTAssertEqual(MenuBarMetricRegistry.format(2.0, for: .batteryPower), "+2.0 W")
        XCTAssertEqual(MenuBarMetricRegistry.format(-8.25, for: .batteryPower), "-8.2 W")
        let compactSpeed = MenuBarMetricRegistry.format(1_200_000, for: .networkDownload,
                                                        style: .compact)
        XCTAssertEqual(compactSpeed, "1.2M/s")
        XCTAssertEqual(MenuBarMetricRegistry.format(1_200_000, for: .networkUpload,
                                                    style: .minimal), "1.2M")
        let speed = MenuBarMetricRegistry.format(1_200_000, for: .networkDownload)
        XCTAssertTrue(speed.contains("B"), "speed \(speed)")
    }

    func testHardwareMapping() {
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMonitorMetric(for: .cpuUsage), .cpuUsage)
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMonitorMetric(for: .batteryLevel), .batteryLevel)
        XCTAssertNil(MenuBarMetricRegistry.hardwareMonitorMetric(for: .wifiConnectionStatus))
        XCTAssertNil(MenuBarMetricRegistry.hardwareMonitorMetric(for: .diskReadSpeed))
    }

    func testMenuBarNetworkSpeedsPreserveSubKilobyteTraffic() {
        XCTAssertEqual(MenuBarMetricRegistry.format(0, for: .networkDownload), "0 B/s")
        XCTAssertEqual(MenuBarMetricRegistry.format(24, for: .networkUpload), "24 B/s")
        XCTAssertEqual(MenuBarMetricRegistry.format(999, for: .networkDownload, style: .compact), "999B/s")
        XCTAssertEqual(MenuBarMetricRegistry.format(24, for: .networkDownload, style: .minimal), "24B")
        XCTAssertEqual(MenuBarMetricRegistry.format(999.8, for: .networkDownload), "1 KB/s")
        XCTAssertEqual(MenuBarMetricRegistry.format(1_000, for: .networkDownload), "1 KB/s")
        XCTAssertEqual(MenuBarMetricRegistry.format(24, for: .diskReadSpeed), "24 B/s")
        XCTAssertEqual(MenuBarMetricRegistry.format(0, for: .diskWriteSpeed), "0 B/s")
    }

    func testHardwareMetricIDMapping() {
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricID(for: .diskReadSpeed), .diskRead)
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricID(for: .cpuFrequency), .cpuFrequency)
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricID(for: .memoryUsed), .memoryUsedBytes)
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricID(for: .memoryPressurePercent), .memoryPressure)
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricID(for: .diskFree), .diskFreeBytes)
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricID(for: .diskExternalTotal), .diskExternalTotalBytes)
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricID(for: .diskTotalSpeed), .diskTotal)
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricIDs(for: .diskCombinedFree),
                       [.diskUsedBytes, .diskFreeBytes, .diskExternalTotalBytes, .diskExternalFreeBytes])
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricIDs(
            for: .diskCombinedFree, externalVolumePaths: []
        ), [.diskUsedBytes, .diskFreeBytes])
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricIDs(
            for: .diskCombinedFree, externalVolumePaths: ["/Volumes/SSD"]
        ), [.diskUsedBytes, .diskFreeBytes, .diskExternalTotalBytes, .diskExternalFreeBytes])
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricIDs(
            for: .diskExternalUsagePercent, externalVolumePaths: []
        ), [])
        XCTAssertNil(MenuBarMetricRegistry.hardwareMetricID(for: .systemPower))
        XCTAssertNil(MenuBarMetricRegistry.hardwareMonitorMetric(for: .batteryPower))
        XCTAssertNil(MenuBarMetricRegistry.hardwareMetricID(for: .wifiConnectionStatus))
        XCTAssertNil(MenuBarMetricRegistry.hardwareMetricID(for: .screenBrightness))
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMetricID(for: .batteryTemperature),
                       .batteryTemperature)
        XCTAssertEqual(MenuBarMetricRegistry.hardwareMonitorMetric(for: .batteryTemperature),
                       .batteryTemperature)
    }

    /// Issue #426: a metric's name and the unit of the value it prints must
    /// agree. Battery level is a percentage, so it must not be labelled with the
    /// battery-temperature name; a temperature readout must carry a temperature
    /// name in every language.
    func testTitlesMatchTheUnitEachMetricPrints() {
        let temperatureTitles: Set<LocalizationKey> = [
            .hardwareMonitorTemperature, .hardwareMonitorGPUTemperature,
            .hardwareMonitorBatteryTemperature,
        ]
        for metric in MenuBarMetricID.allCases {
            let title = MenuBarMetricRegistry.titleKey(for: metric)
            let text = MenuBarPreviewReadings.reading(for: metric, temperatureStyle: .full).text
            XCTAssertEqual(text.contains("°"), temperatureTitles.contains(title),
                           "name/value unit mismatch for \(metric): \(title.rawValue) -> \(text)")
        }
    }

    func testBatteryMetricsAreDistinct() {
        XCTAssertEqual(MenuBarMetricRegistry.titleKey(for: .batteryLevel),
                       .settingsHardwareRingTopBatteryPercentage)
        XCTAssertEqual(MenuBarMetricRegistry.titleKey(for: .batteryTemperature),
                       .hardwareMonitorBatteryTemperature)
        XCTAssertNotEqual(MenuBarMetricRegistry.titleKey(for: .batteryLevel),
                          MenuBarMetricRegistry.titleKey(for: .batteryTemperature))
        XCTAssertEqual(MenuBarMetricRegistry.format(82, for: .batteryLevel), "82%")
        XCTAssertEqual(MenuBarMetricRegistry.format(34.2, for: .batteryTemperature), "34°")
        XCTAssertEqual(MenuBarMetricRegistry.format(34.2, for: .batteryTemperature,
                                                    temperatureStyle: .full), "34°C")
    }

    /// The Wi-Fi element's library name is what the metric measures, not the
    /// state it currently reports.
    func testWifiElementIsNamedByMetricNotByState() {
        XCTAssertEqual(MenuBarMetricRegistry.titleKey(for: .wifiConnectionStatus),
                       .menuBarMetricWifiStatus)
        XCTAssertNotEqual(MenuBarMetricRegistry.titleKey(for: .wifiConnectionStatus),
                          .menuBarMetricWifiConnected)
    }
}
