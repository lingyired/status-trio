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
        // Presets seed hidden: the main icon is the only menu-bar item until
        // the user (or the guide's setup page) turns a preset on.
        XCTAssertTrue(store.menuBarInstances.instances.allSatisfy { !$0.isEnabled })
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

    func testMigratesLegacyPresetWidthsOnce() {
        let store = scratchStore()
        let localization = makeLocalization()
        var config = MenuBarInstancesConfiguration(schemaVersion: 2)
        let legacy: [(MenuBarPreset, Double)] = [
            (.network, 54), (.cpuTemperature, 46),
            (.gpuTemperature, 46), (.power, 40),
        ]
        for (preset, width) in legacy {
            var instance = preset.makeInstance()
            instance.presetID = preset.rawValue
            if case .lines(var lines) = instance.content {
                lines.minimumWidth = width
                instance.content = .lines(lines)
            }
            config.instances.append(instance)
        }
        store.menuBarInstances = config

        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        let byPreset = Dictionary(uniqueKeysWithValues: store.menuBarInstances.instances.compactMap {
            instance in instance.presetID.map { ($0, instance) }
        })
        XCTAssertEqual(byPreset[MenuBarPreset.network.rawValue]?.content.lines?.minimumWidth, 56)
        XCTAssertEqual(byPreset[MenuBarPreset.cpuTemperature.rawValue]?.content.lines?.minimumWidth, 54)
        XCTAssertEqual(byPreset[MenuBarPreset.gpuTemperature.rawValue]?.content.lines?.minimumWidth, 54)
        XCTAssertEqual(byPreset[MenuBarPreset.power.rawValue]?.content.lines?.minimumWidth, 45)
        XCTAssertEqual(store.menuBarInstances.schemaVersion, 3)
    }

    func testMigrationPreservesCustomPresetWidth() {
        let store = scratchStore()
        let localization = makeLocalization()
        var network = MenuBarPreset.network.makeInstance()
        network.presetID = MenuBarPreset.network.rawValue
        if case .lines(var lines) = network.content {
            lines.minimumWidth = 60
            network.content = .lines(lines)
        }
        store.menuBarInstances = MenuBarInstancesConfiguration(
            schemaVersion: 2,
            instances: [network]
        )

        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        let migrated = store.menuBarInstances.instances.first {
            $0.presetID == MenuBarPreset.network.rawValue
        }
        XCTAssertEqual(migrated?.content.lines?.minimumWidth, 60)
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
