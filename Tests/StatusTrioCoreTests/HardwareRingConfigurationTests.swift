import XCTest
@testable import StatusTrioCore

final class HardwareRingConfigurationTests: XCTestCase {
    func testCodableRoundTripPreservesAllParts() throws {
        let configuration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuUsage,
            secondaryMetric: .gpuUsage,
            topContent: .value(.cpuTemperature),
            color: HardwareRingColorConfiguration(monochrome: false, thresholdColors: true),
            overrides: [
                .cpuUsage: HardwareMetricRingOptions(
                    displayMinimum: 0, displayMaximum: 100,
                    warningThreshold: 70, criticalThreshold: 85
                )
            ]
        )
        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(HardwareRingConfiguration.self, from: data)
        XCTAssertEqual(decoded, configuration)
    }

    func testTopContentTaggedCoding() throws {
        let cases: [HardwareRingTopContent] = [
            .automatic, .hidden, .symbol(.gpuUsage), .value(.fan),
            .batteryPercentage, .chargingIndicator, .memoryPressure
        ]
        for content in cases {
            let data = try JSONEncoder().encode(content)
            let decoded = try JSONDecoder().decode(HardwareRingTopContent.self, from: data)
            XCTAssertEqual(decoded, content)
        }
    }

    func testBatteryTopContentNeedsNoMetricButUsesBattery() {
        XCTAssertNil(HardwareRingTopContent.batteryPercentage.referencedMetric)
        XCTAssertNil(HardwareRingTopContent.chargingIndicator.referencedMetric)
        XCTAssertTrue(HardwareRingTopContent.batteryPercentage.usesBatteryStatus)
        XCTAssertTrue(HardwareRingTopContent.chargingIndicator.usesBatteryStatus)
        XCTAssertFalse(HardwareRingTopContent.value(.cpuUsage).usesBatteryStatus)
        XCTAssertNil(HardwareRingTopContent.memoryPressure.referencedMetric)
        XCTAssertFalse(HardwareRingTopContent.memoryPressure.usesBatteryStatus)
    }

    func testMissingFieldsDecodeToDefaults() throws {
        let json = Data(#"{"layout":"dual","primaryMetric":"fan"}"#.utf8)
        let decoded = try JSONDecoder().decode(HardwareRingConfiguration.self, from: json)
        XCTAssertEqual(decoded.layout, .dual)
        XCTAssertEqual(decoded.primaryMetric, .fan)
        XCTAssertEqual(decoded.topContent, .automatic)
        XCTAssertFalse(decoded.color.monochrome)
        XCTAssertFalse(decoded.color.thresholdColors)
        XCTAssertTrue(decoded.overrides.isEmpty)
    }

    func testMissingPressureColorsDecodeToHistoricalDefaults() throws {
        let json = Data(#"{"monochrome":false,"thresholdColors":true}"#.utf8)
        let decoded = try JSONDecoder().decode(HardwareRingColorConfiguration.self, from: json)
        XCTAssertEqual(decoded.memoryPressureNormalColor,
                       IconRGBA(red: 52.0 / 255, green: 199.0 / 255, blue: 89.0 / 255, alpha: 1))
        XCTAssertEqual(decoded.memoryPressureWarningColor, HardwareRingColorConfiguration.warningColor)
        XCTAssertEqual(decoded.memoryPressureCriticalColor, HardwareRingColorConfiguration.criticalColor)
    }

    func testPressureColorsRoundTrip() throws {
        let configuration = HardwareRingColorConfiguration(
            monochrome: false,
            thresholdColors: true,
            memoryPressureNormalColor: .init(red: 0.1, green: 0.2, blue: 0.3, alpha: 1),
            memoryPressureWarningColor: .init(red: 0.4, green: 0.5, blue: 0.6, alpha: 1),
            memoryPressureCriticalColor: .init(red: 0.7, green: 0.8, blue: 0.9, alpha: 1)
        )
        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(HardwareRingColorConfiguration.self, from: data)
        XCTAssertEqual(decoded, configuration)
    }

    func testLegacyColorModeMigratesToTwoToggles() throws {
        func decode(_ mode: String) throws -> HardwareRingColorConfiguration {
            let json = Data("{\"mode\":\"\(mode)\"}".utf8)
            return try JSONDecoder().decode(HardwareRingColorConfiguration.self, from: json)
        }
        XCTAssertEqual(try decode("status"), HardwareRingColorConfiguration(monochrome: false, thresholdColors: true))
        XCTAssertEqual(try decode("fixed"), HardwareRingColorConfiguration(monochrome: false, thresholdColors: false))
        XCTAssertEqual(try decode("monochrome"), HardwareRingColorConfiguration(monochrome: true, thresholdColors: false))
    }

    func testUnknownLayoutStringFallsBackToDefault() throws {
        let json = Data(#"{"layout":"hyper","primaryMetric":"cpuUsage"}"#.utf8)
        let decoded = try JSONDecoder().decode(HardwareRingConfiguration.self, from: json)
        XCTAssertEqual(decoded.layout, .single)
        XCTAssertEqual(decoded.primaryMetric, .cpuUsage)
    }

    func testPercentageMetricsForceFixedRange() {
        let options = HardwareMetricRingOptions(
            displayMinimum: 10, displayMaximum: 200,
            warningThreshold: 90, criticalThreshold: 80
        ).normalized(for: .gpuUsage)
        XCTAssertEqual(options.displayMinimum, 0)
        XCTAssertEqual(options.displayMaximum, 100)
        // warning >= critical is invalid, so both reset to defaults.
        XCTAssertEqual(options.warningThreshold, 80)
        XCTAssertEqual(options.criticalThreshold, 95)
    }

    func testSingleLayoutClearsSecondaryMetric() {
        let configuration = HardwareRingConfiguration(
            layout: .single, primaryMetric: .cpuUsage, secondaryMetric: .gpuUsage
        ).normalized()
        XCTAssertNil(configuration.secondaryMetric)
        XCTAssertEqual(configuration.referencedMetrics, [.cpuUsage])
    }

    func testDualLayoutEnsuresDistinctSecondary() {
        let configuration = HardwareRingConfiguration(
            layout: .dual, primaryMetric: .cpuUsage, secondaryMetric: .cpuUsage
        ).normalized()
        XCTAssertNotEqual(configuration.normalizedSecondaryMetric, .cpuUsage)
        XCTAssertEqual(configuration.referencedMetrics.count, 2)
        XCTAssertEqual(Set(configuration.referencedMetrics).count, 2)
    }

    func testReferencedMetricsIncludePinnedTopMetric() {
        let configuration = HardwareRingConfiguration(
            layout: .single,
            primaryMetric: .cpuUsage,
            topContent: .value(.cpuTemperature)
        )
        XCTAssertEqual(configuration.referencedMetrics, [.cpuUsage, .cpuTemperature])
    }

    func testTemperatureRangePreservedButBogusRepaired() {
        let options = HardwareMetricRingOptions(
            displayMinimum: 20, displayMaximum: 90,
            warningThreshold: 70, criticalThreshold: 85
        ).normalized(for: .cpuTemperature)
        XCTAssertEqual(options.displayMinimum, 20)
        XCTAssertEqual(options.displayMaximum, 90)

        let bogus = HardwareMetricRingOptions(
            displayMinimum: 80, displayMaximum: 40,
            warningThreshold: 70, criticalThreshold: 85
        ).normalized(for: .cpuTemperature)
        XCTAssertLessThan(bogus.displayMinimum, bogus.displayMaximum)
    }

    func testFanDynamicSentinelKept() {
        let options = HardwareMetricRingOptions.default(for: .fan).normalized(for: .fan)
        XCTAssertEqual(options.displayMinimum, 0)
        XCTAssertEqual(options.displayMaximum, 0)
    }

    func testTopMarkerScaleClampsAndDefaultsOnDecode() throws {
        XCTAssertEqual(HardwareRingConfiguration(topMarkerScale: 5).topMarkerScale, 1.6)
        XCTAssertEqual(HardwareRingConfiguration(topMarkerScale: 0.1).topMarkerScale, 0.6)
        let json = Data(#"{"layout":"single","primaryMetric":"cpuUsage"}"#.utf8)
        let decoded = try JSONDecoder().decode(HardwareRingConfiguration.self, from: json)
        XCTAssertEqual(decoded.topMarkerScale, 1.0)
    }
}

extension HardwareRingConfigurationTests {
    func testLegacyTopIconModesMigrateToValue() {
        let automatic = HardwareRingConfiguration(layout: .single, primaryMetric: .gpuUsage, topContent: .automatic)
        XCTAssertEqual(automatic.migratingLegacyTopIcon().topContent, .value(.gpuUsage))

        let symbol = HardwareRingConfiguration(layout: .single, primaryMetric: .cpuUsage, topContent: .symbol(.fan))
        XCTAssertEqual(symbol.migratingLegacyTopIcon().topContent, .value(.fan))

        let hidden = HardwareRingConfiguration(layout: .single, topContent: .hidden)
        XCTAssertEqual(hidden.migratingLegacyTopIcon().topContent, .hidden)

        let value = HardwareRingConfiguration(layout: .single, topContent: .value(.cpuTemperature))
        XCTAssertEqual(value.migratingLegacyTopIcon().topContent, .value(.cpuTemperature))
    }

    func testTopMarkerOnlyMetricsAreNotCardMetricsAndRoundTrip() throws {
        XCTAssertTrue(HardwareMonitorMetric.volume.usesStatusSnapshot)
        XCTAssertTrue(HardwareMonitorMetric.wifiSignal.usesStatusSnapshot)
        XCTAssertFalse(HardwareMonitorMetric.cpuUsage.usesStatusSnapshot)
        XCTAssertFalse(HardwareMonitorMetric.defaultCardMetrics.contains(.volume))
        XCTAssertFalse(HardwareMonitorMetric.defaultCardMetrics.contains(.wifiSignal))
        XCTAssertEqual(HardwareMonitorMetric.volume.metricID, HardwareMetricID.volume)
        XCTAssertEqual(HardwareMonitorMetric.wifiSignal.metricID, HardwareMetricID.wifiSignal)

        for metric in [HardwareMonitorMetric.volume, .wifiSignal] {
            let content = HardwareRingTopContent.value(metric)
            let data = try JSONEncoder().encode(content)
            XCTAssertEqual(try JSONDecoder().decode(HardwareRingTopContent.self, from: data), content)
        }
    }

    func testBatteryLevelIsAPercentageArcMetric() {
        XCTAssertTrue(HardwareMonitorMetric.batteryLevel.isPercentageMetric)
        XCTAssertTrue(HardwareMonitorMetric.batteryLevel.usesStatusSnapshot)
        XCTAssertEqual(HardwareMonitorMetric.batteryLevel.metricID, .batteryLevel)
        let options = HardwareMetricRingOptions.default(for: .batteryLevel)
            .normalized(for: .batteryLevel)
        XCTAssertEqual(options.displayMinimum, 0)
        XCTAssertEqual(options.displayMaximum, 100)
    }

    func testBatteryLevelIsOfferedInTheArcMenu() {
        XCTAssertTrue(HardwareMonitorMetric.otherArcMetrics.contains(.batteryLevel))
    }

    func testCPUFrequencyIsACentreOnlyMetric() {
        XCTAssertEqual(HardwareMonitorMetric.cpuFrequency.metricID, .cpuFrequency)
        XCTAssertFalse(HardwareMonitorMetric.cpuFrequency.isPercentageMetric)
        XCTAssertFalse(HardwareMonitorMetric.defaultCardMetrics.contains(.cpuFrequency))
        XCTAssertFalse(HardwareMonitorMetric.otherArcMetrics.contains(.cpuFrequency))
        let sample = HardwareMetricSample(
            value: 3.5, unit: .none, sampledAt: .now, source: .mach,
            availability: .measured)
        XCTAssertNil(HardwareRingMapper.progress(
            metric: .cpuFrequency, sample: sample,
            options: .default(for: .cpuFrequency), now: .now),
            "CPU frequency has no arc share")
    }

    func testBatteryLevelColorIsNotEditableInTheCustomRing() {
        XCTAssertFalse(HardwareMonitorMetric.colorEditableArcMetrics.contains(.batteryLevel))
        XCTAssertTrue(HardwareMonitorMetric.colorEditableArcMetrics.contains(.memoryUsage))
    }

    func testReplacingUnavailableTemperaturesFallsBackToUsageEverywhere() {
        let configuration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuTemperature,
            secondaryMetric: .gpuTemperature,
            topContent: .value(.gpuTemperature))
        let replaced = configuration.replacingUnavailableTemperatures()
        XCTAssertEqual(replaced.primaryMetric, .cpuUsage)
        XCTAssertEqual(replaced.secondaryMetric, .gpuUsage)
        XCTAssertEqual(replaced.topContent, .value(.gpuUsage))
    }

    func testReplacingUnavailableTemperaturesAvoidsDuplicatePrimaryMetric() {
        let configuration = HardwareRingConfiguration(
            layout: .dual,
            primaryMetric: .cpuUsage,
            secondaryMetric: .cpuTemperature,
            topContent: .value(.cpuUsage))
        let replaced = configuration.replacingUnavailableTemperatures()
        XCTAssertEqual(replaced.primaryMetric, .cpuUsage)
        XCTAssertEqual(replaced.secondaryMetric, .gpuUsage,
                       "the duplicate CPU usage must normalize to a distinct metric")
    }

    func testReplacingUnavailableTemperaturesLeavesOtherMetricsAlone() {
        let configuration = HardwareRingConfiguration(
            layout: .single, primaryMetric: .memoryUsage, topContent: .symbol(.fan))
        XCTAssertEqual(configuration.replacingUnavailableTemperatures(), configuration)
    }
}
