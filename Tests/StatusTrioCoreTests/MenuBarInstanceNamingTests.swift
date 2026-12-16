import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarInstanceNamingTests: XCTestCase {
    private func makeLocalization(_ language: String) -> Localization {
        let suite = "menubar.naming.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return Localization(defaults: defaults, preferredLanguages: [language])
    }

    func testOverrideWinsOverLocalizedPresetName() {
        let localization = makeLocalization("zh-Hans")
        var instance = MenuBarPreset.network.makeBuiltIn(localization: localization)
        instance.nameOverride = "My net"
        XCTAssertEqual(
            MenuBarInstanceNaming.displayName(for: instance, localization: localization),
            "My net"
        )
    }

    func testBuiltInFollowsLanguageWithoutOverride() {
        let zh = makeLocalization("zh-Hans")
        let en = makeLocalization("en")
        let instance = MenuBarPreset.network.makeBuiltIn(localization: zh)
        XCTAssertEqual(MenuBarInstanceNaming.displayName(for: instance, localization: zh), "网络")
        XCTAssertEqual(MenuBarInstanceNaming.displayName(for: instance, localization: en), "Network")
    }

    func testOrdinaryFallsBackToStoredNameAndUntitled() {
        let localization = makeLocalization("en")
        var instance = MenuBarInstance(name: "My instance")
        XCTAssertEqual(
            MenuBarInstanceNaming.displayName(for: instance, localization: localization),
            "My instance"
        )
        instance.name = "  "
        XCTAssertEqual(
            MenuBarInstanceNaming.displayName(for: instance, localization: localization),
            localization.string(.menuBarEditorUntitled)
        )
        XCTAssertEqual(
            MenuBarInstanceNaming.editingName(for: instance, localization: localization),
            "  "
        )
    }

    func testEmptyDraftOverrideStaysEmptyWhileEditingButFallsBackForDisplay() {
        let localization = makeLocalization("en")
        var instance = MenuBarPreset.cpu.makeBuiltIn(localization: localization)
        instance.nameOverride = ""
        XCTAssertEqual(
            MenuBarInstanceNaming.editingName(for: instance, localization: localization),
            ""
        )
        XCTAssertEqual(
            MenuBarInstanceNaming.displayName(for: instance, localization: localization),
            localization.string(.menuBarPresetCPU)
        )
    }

    func testEditingNameForUntouchedBuiltInUsesLocalizedDefault() {
        let localization = makeLocalization("en")
        let instance = MenuBarPreset.disk.makeBuiltIn(localization: localization)
        XCTAssertEqual(
            MenuBarInstanceNaming.editingName(for: instance, localization: localization),
            localization.string(.menuBarPresetDisk)
        )
    }
}
