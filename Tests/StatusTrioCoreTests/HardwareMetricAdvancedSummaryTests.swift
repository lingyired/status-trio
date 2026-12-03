import XCTest
@testable import StatusTrioCore

@MainActor
final class HardwareMetricAdvancedSummaryTests: XCTestCase {
    func testPercentageSummaryUsesPercentUnitsAndLocalizedLabels() {
        let localization = makeLocalization(language: "en")
        let text = HardwareMetricAdvancedSummary.text(
            metric: .cpuUsage,
            options: .default(for: .cpuUsage),
            speedCap: 0,
            localization: localization
        )
        XCTAssertEqual(text, "Warning threshold 75% · Critical threshold 90%")
    }

    func testTemperatureSummaryUsesDegreeUnits() {
        let localization = makeLocalization(language: "en")
        let text = HardwareMetricAdvancedSummary.text(
            metric: .cpuTemperature,
            options: .default(for: .cpuTemperature),
            speedCap: 0,
            localization: localization
        )
        XCTAssertEqual(text, "Warning threshold 85°C · Critical threshold 95°C")
    }

    func testFanSummaryUsesTheRPMFormat() {
        let english = HardwareMetricAdvancedSummary.text(
            metric: .fan,
            options: .default(for: .fan),
            speedCap: 0,
            localization: makeLocalization(language: "en")
        )
        XCTAssertEqual(english, "3000 RPM · 5000 RPM")

        let chinese = HardwareMetricAdvancedSummary.text(
            metric: .fan,
            options: .default(for: .fan),
            speedCap: 0,
            localization: makeLocalization(language: "zh-Hans")
        )
        XCTAssertEqual(chinese, "3000 转/分 · 5000 转/分")
    }

    func testSpeedSummaryShowsTheCap() {
        let localization = makeLocalization(language: "en")
        XCTAssertEqual(
            HardwareMetricAdvancedSummary.text(
                metric: .downloadSpeed,
                options: .default(for: .downloadSpeed),
                speedCap: 1000,
                localization: localization
            ),
            "1000 Mbps"
        )
        XCTAssertEqual(
            HardwareMetricAdvancedSummary.text(
                metric: .uploadSpeed,
                options: .default(for: .uploadSpeed),
                speedCap: 100,
                localization: localization
            ),
            "100 Mbps"
        )
    }

    private func makeLocalization(language: String) -> Localization {
        let name = "StatusTrioCoreTests.HardwareMetricAdvancedSummary.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removeTestSuite(named: name)
        addTeardownBlock { TestUserDefaults.removeSuite(named: name) }
        return Localization(defaults: defaults, preferredLanguages: [language])
    }
}
