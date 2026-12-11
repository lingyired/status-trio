import XCTest
@testable import StatusTrioCore

@MainActor
final class IconLayerFieldsTests: XCTestCase {
    /// The value type travels inside the menu-bar instance blob, so its Codable
    /// shape has to survive a save/reload unchanged.
    func testClassicRoundTrips() throws {
        let fields = IconLayerFields.classic
        let data = try JSONEncoder().encode(fields)
        let decoded = try JSONDecoder().decode(IconLayerFields.self, from: data)
        XCTAssertEqual(decoded, fields)
    }

    /// `validated()` only sanitises numbers: the two battery thresholds are
    /// percentages, so anything outside `0...100` is clamped instead of rejected.
    func testValidatedClampsThresholds() {
        var fields = IconLayerFields.classic
        fields.batteryCriticalThreshold = -5
        fields.batteryFullThreshold = 150

        let validated = fields.validated()

        XCTAssertEqual(validated.batteryCriticalThreshold, 0)
        XCTAssertEqual(validated.batteryFullThreshold, 100)
        XCTAssertEqual(validated.outerRingContent, fields.outerRingContent)
        XCTAssertEqual(validated.batteryStatusColors, fields.batteryStatusColors)
        XCTAssertEqual(validated.hardwareRingConfiguration, fields.hardwareRingConfiguration)
    }

    /// `classic` is the single-icon defaults. A brand-new store in an isolated
    /// domain must produce exactly that snapshot, so later instance work can rely
    /// on "instance defaults == today's icon".
    func testSnapshotMatchesFreshStore() throws {
        let suite = "StatusTrioCoreTests.IconLayerFields.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }

        let store = SettingsStore(defaults: defaults)

        // The snapshot materializes the appearance fields (size, shape, stroke
        // and both symbol scales) because they are per-instance now; every other
        // field is still the classic default.
        var snapshot = IconLayerFields(settings: store)
        XCTAssertEqual(snapshot.appearance?.iconSize, store.iconSize)
        XCTAssertEqual(snapshot.appearance?.ringShape, store.ringShape)
        XCTAssertEqual(snapshot.appearance?.ringStrokeStyle, store.ringStrokeStyle)
        XCTAssertEqual(snapshot.appearance?.batterySymbolScale, store.batterySymbolScale)
        XCTAssertEqual(snapshot.appearance?.wifiSymbolScale, store.wifiSymbolScale)
        snapshot.appearance = nil
        snapshot.centerMetric = nil
        snapshot.centerCustomIcon = nil
        XCTAssertEqual(snapshot, IconLayerFields.classic)
    }
}
