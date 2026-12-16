import XCTest
@testable import StatusTrioCore

final class MenuBarPreviewReadingsTests: XCTestCase {
    func testEveryMetricRendersVisibleSampleText() {
        for metric in MenuBarMetricID.allCases {
            let reading = MenuBarPreviewReadings.reading(for: metric)
            XCTAssertEqual(reading.availability, .measured, "\(metric)")
            XCTAssertFalse(reading.text.isEmpty, "\(metric)")
            XCTAssertNotEqual(reading.text, "--", "\(metric)")
            XCTAssertNotEqual(reading.text, MenuBarMetricValueProvider.dash, "\(metric)")
        }
    }

    /// The sample text goes through the same formatter as live readings, so a
    /// preview cannot drift into a second formatting path.
    func testSampleTextUsesTheSharedFormatter() {
        XCTAssertEqual(MenuBarPreviewReadings.reading(for: .cpuUsage).text, "42%")
        XCTAssertEqual(MenuBarPreviewReadings.reading(for: .cpuTemperature).text, "58°")
        XCTAssertEqual(
            MenuBarPreviewReadings.reading(for: .cpuTemperature, temperatureStyle: .full).text,
            "58°C"
        )
        XCTAssertEqual(MenuBarPreviewReadings.reading(for: .fanRPM).text, "1800 RPM")
        XCTAssertEqual(
            MenuBarPreviewReadings.reading(for: .wifiConnectionStatus).text,
            "Wi-Fi"
        )
    }

    func testReadingsCoverEveryRequestedMetric() {
        let metrics: Set<MenuBarMetricID> = [.cpuUsage, .memoryUsed, .batteryLevel]
        let readings = MenuBarPreviewReadings.readings(for: metrics)
        XCTAssertEqual(Set(readings.keys), metrics)
        XCTAssertEqual(readings[.batteryLevel]?.text, "82%")
    }
}

@MainActor
final class MenuBarInstanceEditorPreviewTests: XCTestCase {
    private func makeStore() -> SettingsStore {
        let suite = "menubar.preview.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return SettingsStore(defaults: defaults)
    }

    private func makeLocalization() -> Localization {
        let suite = "menubar.preview.localization.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return Localization(defaults: defaults, preferredLanguages: ["en"])
    }

    /// The whole point of the sample readings: a hidden instance, whose live
    /// pipelines are not running, still renders a readable strip.
    func testDisabledInstancePreviewIsRenderedWithSamples() throws {
        let store = makeStore()
        var instance = MenuBarPreset.cpuTemperature.makeBuiltIn(
            localization: makeLocalization()
        )
        instance.isEnabled = false
        store.updateMenuBarInstance(instance)

        let model = MenuBarInstanceEditorModel(instance: instance, store: store)
        let image = try XCTUnwrap(model.previewImage())
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertGreaterThan(image.size.height, 0)
    }
}
