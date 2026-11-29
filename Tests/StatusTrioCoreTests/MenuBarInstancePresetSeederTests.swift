import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarInstancePresetSeederTests: XCTestCase {
    private func scratchStore() -> SettingsStore {
        let suite = "menubar.seeder.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return SettingsStore(defaults: defaults)
    }

    private func makeLocalization(_ language: String = "zh-Hans") -> Localization {
        let suite = "menubar.seeder.localization.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return Localization(defaults: defaults, preferredLanguages: [language])
    }

    func testSeedsAllBuiltInsInOrder() {
        let store = scratchStore()
        let localization = makeLocalization()
        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        XCTAssertEqual(store.menuBarInstances.instances.count, 9)
        XCTAssertEqual(
            store.menuBarInstances.instances.compactMap(\.presetID),
            MenuBarPreset.allCases.map(\.rawValue)
        )
        XCTAssertTrue(store.menuBarInstances.instances.allSatisfy(\.isBuiltInPreset))
        XCTAssertTrue(store.menuBarInstances.instances.allSatisfy(\.isEnabled))
        XCTAssertEqual(
            store.menuBarInstances.instances.first?.name,
            localization.string(.menuBarPresetNetwork)
        )
    }

    func testSeedingIsIdempotent() {
        let store = scratchStore()
        let localization = makeLocalization()
        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        XCTAssertEqual(store.menuBarInstances.instances.count, 9)
    }

    func testAdoptsAnExistingSameNameInstance() {
        let store = scratchStore()
        let localization = makeLocalization()
        var existing = MenuBarPreset.network.makeInstance()
        existing.name = localization.string(.menuBarPresetNetwork)
        store.updateMenuBarInstance(existing)

        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        XCTAssertEqual(store.menuBarInstances.instances.count, 9)
        let adopted = store.menuBarInstances.instances.first { $0.id == existing.id }
        XCTAssertEqual(adopted?.presetID, MenuBarPreset.network.rawValue)
        XCTAssertNil(adopted?.nameOverride)
    }

    func testDoesNotExceedTheInstanceLimit() {
        let store = scratchStore()
        let localization = makeLocalization()
        for _ in 0..<20 {
            var instance = MenuBarPreset.cpu.makeInstance()
            instance.name = UUID().uuidString
            store.updateMenuBarInstance(instance)
        }
        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        XCTAssertEqual(store.menuBarInstances.instances.count, 20)
        XCTAssertTrue(store.menuBarInstances.instances.allSatisfy { $0.presetID == nil })
    }
}
