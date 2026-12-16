import XCTest
@testable import StatusTrioCore

@MainActor
final class IconGuideSetupTests: XCTestCase {
    private func makeSuite() -> (UserDefaults, String) {
        let name = "IconGuideSetupTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    func testPanelToggleWritesThroughToPopupSections() {
        let (defaults, name) = makeSuite()
        defer { defaults.removeTestSuite(named: name) }
        let settings = SettingsStore(defaults: defaults)

        let needsAuthorization = IconGuideSetupActions.setPopupSection(
            .battery,
            enabled: false,
            settings: settings
        )
        XCTAssertFalse(needsAuthorization)
        XCTAssertFalse(settings.enabledPopupSections.contains(.battery))

        IconGuideSetupActions.setPopupSection(
            .battery,
            enabled: true,
            settings: settings
        )
        XCTAssertTrue(settings.enabledPopupSections.contains(.battery))
    }

    func testBluetoothToggleAsksForAccessOnlyWhenTurningItOn() {
        let (defaults, name) = makeSuite()
        defer { defaults.removeTestSuite(named: name) }
        let settings = SettingsStore(defaults: defaults)

        IconGuideSetupActions.setPopupSection(
            .bluetooth,
            enabled: false,
            settings: settings
        )
        // Turning it on is the only transition that needs the system ask.
        XCTAssertTrue(
            IconGuideSetupActions.setPopupSection(
                .bluetooth,
                enabled: true,
                settings: settings
            )
        )
        // Already on: nothing to ask again.
        XCTAssertFalse(
            IconGuideSetupActions.setPopupSection(
                .bluetooth,
                enabled: true,
                settings: settings
            )
        )
        // Turning it off never asks.
        XCTAssertFalse(
            IconGuideSetupActions.setPopupSection(
                .bluetooth,
                enabled: false,
                settings: settings
            )
        )
    }

    func testMenuBarPresetToggleKeepsTheUsersLayout() throws {
        let (defaults, name) = makeSuite()
        defer { defaults.removeTestSuite(named: name) }
        let settings = SettingsStore(defaults: defaults)
        let localization = Localization(
            defaults: defaults,
            preferredLanguages: ["en"]
        )

        var instance = MenuBarPreset.network.makeBuiltIn(localization: localization)
        // Built-ins now seed hidden; start enabled so this test exercises the
        // off -> on round trip.
        instance.isEnabled = true
        instance.nameOverride = "Desk network"
        if case .lines(var lines) = instance.content {
            lines.minimumWidth = 88
            instance.content = .lines(lines)
        }
        settings.updateMenuBarInstance(instance)

        IconGuideSetupActions.setMenuBarPreset(
            .network,
            enabled: false,
            settings: settings,
            localization: localization
        )

        let disabled = try XCTUnwrap(
            settings.menuBarInstances.instances.first { $0.presetID == "network" }
        )
        XCTAssertFalse(disabled.isEnabled)
        XCTAssertEqual(disabled.nameOverride, "Desk network")
        XCTAssertEqual(disabled.content.lines?.minimumWidth, 88)
        XCTAssertEqual(disabled.id, instance.id)

        IconGuideSetupActions.setMenuBarPreset(
            .network,
            enabled: true,
            settings: settings,
            localization: localization
        )
        XCTAssertTrue(
            IconGuideSetupActions.isMenuBarPresetEnabled(.network, settings: settings)
        )
        // Other presets are untouched by a single toggle.
        XCTAssertEqual(
            settings.menuBarInstances.instances.filter { $0.presetID == "network" }.count,
            1
        )
    }

    func testGuideRowsFollowTheSettingsOrder() {
        let (defaults, name) = makeSuite()
        defer { defaults.removeTestSuite(named: name) }
        let settings = SettingsStore(defaults: defaults)
        let localization = Localization(
            defaults: defaults,
            preferredLanguages: ["en"]
        )

        // Panel: the same order the panel page renders.
        XCTAssertEqual(
            IconGuideSetupActions.orderedPanelSections(settings: settings),
            SettingsStore.defaultPopupSectionOrder
        )

        // Menu bar: the seeded instance order, which is also the menu-bar pane.
        MenuBarInstancePresetSeeder.ensureBuiltIns(
            store: settings,
            localization: localization
        )
        XCTAssertEqual(
            IconGuideSetupActions.orderedMenuBarPresets(settings: settings),
            MenuBarPreset.allCases
        )

        // A user reorder in the menu-bar pane carries over to the guide.
        var config = settings.menuBarInstances
        config.instances.reverse()
        settings.menuBarInstances = config
        XCTAssertEqual(
            IconGuideSetupActions.orderedMenuBarPresets(settings: settings),
            Array(MenuBarPreset.allCases.reversed())
        )
    }

    func testMissingPresetIsRecreatedWhenTicked() {
        let (defaults, name) = makeSuite()
        defer { defaults.removeTestSuite(named: name) }
        let settings = SettingsStore(defaults: defaults)
        let localization = Localization(
            defaults: defaults,
            preferredLanguages: ["en"]
        )
        settings.menuBarInstances = .empty

        IconGuideSetupActions.setMenuBarPreset(
            .memory,
            enabled: true,
            settings: settings,
            localization: localization
        )

        XCTAssertTrue(
            IconGuideSetupActions.isMenuBarPresetEnabled(.memory, settings: settings)
        )
        XCTAssertEqual(
            settings.menuBarInstances.instances.filter { $0.presetID == "memory" }.count,
            1
        )

        // Unticking an absent preset stays a no-op instead of minting one.
        settings.menuBarInstances = .empty
        IconGuideSetupActions.setMenuBarPreset(
            .fan,
            enabled: false,
            settings: settings,
            localization: localization
        )
        XCTAssertTrue(settings.menuBarInstances.instances.isEmpty)
    }
}
