import Foundation
import Testing
@testable import StatusTrioCore

@Suite
struct StatusItemPlacementTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "StatusTrioCoreTests.StatusItemPlacement.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private var newKey: String {
        StatusItemPlacement.preferredPositionKey(
            for: StatusItemPlacement.mainStatusItemAutosaveName
        )
    }

    private var legacyKey: String {
        StatusItemPlacement.preferredPositionKey(
            for: StatusItemPlacement.legacyMainStatusItemAutosaveName
        )
    }

    @Test func testReturnsFixedMainAutosaveName() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let name = StatusItemPlacement.prepareMainStatusItem(defaults: defaults)

        #expect(name == "statusTrio.mainStatusItem")
        #expect(
            newKey == "NSStatusItem Preferred Position statusTrio.mainStatusItem"
        )
    }

    @Test func testWritesDefaultWhenNoKeysExist() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        StatusItemPlacement.prepareMainStatusItem(defaults: defaults)

        #expect(defaults.double(forKey: newKey) == 200)
        #expect(defaults.object(forKey: legacyKey) == nil)
    }

    @Test func testKeepsValidStoredPosition() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(321.5, forKey: newKey)

        StatusItemPlacement.prepareMainStatusItem(defaults: defaults)

        #expect(defaults.double(forKey: newKey) == 321.5)
    }

    @Test func testInvalidStoredPositionFallsBackToDefault() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        for stored in [true, 0.0, -12.0, "200"] as [Any] {
            defaults.set(stored, forKey: newKey)
            StatusItemPlacement.prepareMainStatusItem(defaults: defaults)
            #expect(defaults.double(forKey: newKey) == 200)
        }
    }

    @Test func testNonFiniteAndOutOfRangePositionsAreInvalid() {
        #expect(StatusItemPlacement.validPosition(Double.nan) == nil)
        #expect(StatusItemPlacement.validPosition(Double.infinity) == nil)
        #expect(StatusItemPlacement.validPosition(-Double.infinity) == nil)
        #expect(StatusItemPlacement.validPosition(NSNumber(value: true)) == nil)
        #expect(StatusItemPlacement.validPosition(NSNumber(value: 12)) == 12)
        #expect(
            StatusItemPlacement.validPosition(
                5_000,
                maximumPosition: 2_048
            ) == nil
        )
        #expect(
            StatusItemPlacement.validPosition(
                200,
                maximumPosition: 2_048
            ) == 200
        )
    }

    @Test func testOutOfRangeStoredPositionFallsBackToDefault() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(5_822.0, forKey: newKey)

        StatusItemPlacement.prepareMainStatusItem(
            defaults: defaults,
            maximumPosition: 2_048
        )

        #expect(defaults.double(forKey: newKey) == 200)
    }

    @Test func testMigratesLegacyItemZero() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(180.0, forKey: legacyKey)

        StatusItemPlacement.prepareMainStatusItem(defaults: defaults)

        #expect(defaults.double(forKey: newKey) == 180)
        // The legacy entry is read but not modified.
        #expect(defaults.double(forKey: legacyKey) == 180)
    }

    @Test func testNewKeyWinsWhenBothExist() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(111.0, forKey: newKey)
        defaults.set(222.0, forKey: legacyKey)

        StatusItemPlacement.prepareMainStatusItem(defaults: defaults)

        #expect(defaults.double(forKey: newKey) == 111)
        #expect(defaults.double(forKey: legacyKey) == 222)
    }

    @Test func testCachedPositionSurvivesHiddenLaunch() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(345.0, forKey: newKey)

        // Hiding the item makes AppKit remove the public position key.
        StatusItemPlacement.rememberCurrentPosition(defaults: defaults)
        defaults.removeObject(forKey: newKey)

        StatusItemPlacement.prepareMainStatusItem(defaults: defaults)

        #expect(defaults.double(forKey: newKey) == 345)
    }

    @Test func testCachedPositionBeatsLegacyPosition() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(345.0, forKey: newKey)
        StatusItemPlacement.rememberCurrentPosition(defaults: defaults)
        defaults.removeObject(forKey: newKey)
        defaults.set(180.0, forKey: legacyKey)

        StatusItemPlacement.prepareMainStatusItem(defaults: defaults)

        #expect(defaults.double(forKey: newKey) == 345)
    }

    @Test func testRestoreCachedPositionWhenPublicKeyIsMissing() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(345.0, forKey: newKey)
        StatusItemPlacement.rememberCurrentPosition(defaults: defaults)
        defaults.removeObject(forKey: newKey)

        StatusItemPlacement.restoreCachedPosition(defaults: defaults)

        #expect(defaults.double(forKey: newKey) == 345)
    }

    @Test func testUserAdjustedPositionSurvivesRepeatedInitialization() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        StatusItemPlacement.prepareMainStatusItem(defaults: defaults)
        // AppKit writes this when the user drags the icon.
        defaults.set(345.0, forKey: newKey)
        StatusItemPlacement.prepareMainStatusItem(defaults: defaults)
        StatusItemPlacement.prepareMainStatusItem(defaults: defaults)

        #expect(defaults.double(forKey: newKey) == 345)
    }
}
