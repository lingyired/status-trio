import XCTest
@testable import StatusTrioCore

@MainActor
final class SettingsNavigationModelTests: XCTestCase {
    func testInitialSelectionIsTheAppIconPageInsideItsOpenFolder() {
        let model = SettingsNavigationModel()
        XCTAssertEqual(model.selectedSection, .appIcon)
        XCTAssertEqual(model.selectedItem, .page(.appIcon))
        XCTAssertEqual(
            model.expandedGroups,
            [.iconAndMenuBar, .systemAndDevices, .monitoringAndData],
            "every folder starts open"
        )
    }

    // MARK: - Folder model

    func testEveryPageBelongsToExactlyOneFolder() {
        let listed = SettingsSidebarGroup.allCases.flatMap(\.items)
        XCTAssertEqual(
            Set(listed.map(\.section)),
            Set(SettingsView.Section.allCases),
            "every settings page must be reachable from the sidebar exactly once"
        )
        XCTAssertEqual(
            listed.count,
            SettingsView.Section.allCases.count,
            "App Icon is a single page now, so the sidebar has exactly one row per section"
        )
        for item in listed {
            XCTAssertEqual(
                item.group,
                SettingsSidebarGroup.group(for: item.section),
                "\(item.id) must sit in its owning folder"
            )
        }
        XCTAssertEqual(
            SettingsSidebarGroup.iconAndMenuBar.items.map(\.section),
            [.appIcon, .dock, .menuBarInstances, .menuBarGroups, .colors]
        )
    }

    func testFolderOrderMatchesTheAgreedSidebar() {
        XCTAssertEqual(
            SettingsSidebarGroup.allCases,
            [.iconAndMenuBar, .systemAndDevices, .monitoringAndData, .panelAndApp]
        )
        XCTAssertEqual(
            SettingsSidebarGroup.iconAndMenuBar.items.map(\.id),
            ["page.appIcon", "page.dock", "page.menuBarInstances", "page.menuBarGroups", "page.colors"]
        )
        XCTAssertEqual(
            SettingsSidebarGroup.systemAndDevices.items.map(\.section),
            [.battery, .network, .bluetooth, .audio, .brightness, .keepAwake]
        )
        XCTAssertEqual(SettingsSidebarGroup.monitoringAndData.items.map(\.section), [.monitor, .collection])
        XCTAssertEqual(SettingsSidebarGroup.panelAndApp.items.map(\.section), [.popover, .general, .about])
    }

    // MARK: - Folder expansion

    func testFoldersExpandAndCollapseIndependently() {
        let model = SettingsNavigationModel(expandedGroups: [])

        model.toggle(.systemAndDevices)
        model.toggle(.monitoringAndData)
        XCTAssertEqual(model.expandedGroups, [.systemAndDevices, .monitoringAndData])

        model.toggle(.systemAndDevices)
        XCTAssertFalse(model.isExpanded(.systemAndDevices))
        XCTAssertTrue(model.isExpanded(.monitoringAndData), "other folders stay open")

        model.toggle(.systemAndDevices)
        XCTAssertTrue(model.isExpanded(.systemAndDevices), "each folder toggles on its own")
    }

    func testCollapsingAFolderKeepsTheCurrentPage() {
        let model = SettingsNavigationModel()
        model.select(.battery)
        XCTAssertTrue(model.isExpanded(.systemAndDevices))

        model.toggle(.systemAndDevices)
        XCTAssertEqual(model.selectedSection, .battery)
        XCTAssertFalse(model.isExpanded(.systemAndDevices))
        XCTAssertEqual(model.selectedItem, .page(.battery))
    }

    func testPinnedGroupHoldsThePanelAndAppPages() {
        XCTAssertEqual(
            SettingsSidebarGroup.scrollingGroups + [SettingsSidebarGroup.pinnedGroup],
            SettingsSidebarGroup.allCases,
            "every folder is either scrollable or pinned, never both"
        )
        XCTAssertEqual(SettingsSidebarGroup.pinnedGroup, .panelAndApp)
        XCTAssertEqual(
            SettingsSidebarGroup.pinnedGroup.items.map(\.section),
            [.popover, .general, .about]
        )
    }

    func testPinnedPagesNeverJoinTheExpandedFolderState() {
        let model = SettingsNavigationModel()

        model.toggle(.panelAndApp)
        model.expand(.panelAndApp)
        XCTAssertFalse(model.isExpanded(.panelAndApp), "the footer list is not a folder")
        XCTAssertFalse(model.expandedGroups.contains(.panelAndApp))

        model.select(.about)
        XCTAssertEqual(model.selectedSection, .about)
        XCTAssertFalse(model.expandedGroups.contains(.panelAndApp))
    }

    // MARK: - Selecting pages

    func testSelectingPageOpensItsFolder() {
        let model = SettingsNavigationModel()
        model.select(.page(.network))
        XCTAssertEqual(model.selectedSection, .network)
        XCTAssertEqual(model.selectedItem, .page(.network))
        XCTAssertTrue(model.isExpanded(.systemAndDevices), "selecting a page opens its folder")
        XCTAssertTrue(model.isSelected(.page(.network)))
        XCTAssertFalse(model.isSelected(.page(.battery)))
    }

    func testSelectingTheAppIconPageOpensTheIconFolder() {
        let model = SettingsNavigationModel()
        model.toggle(.iconAndMenuBar) // collapse it first
        XCTAssertFalse(model.isExpanded(.iconAndMenuBar))

        model.select(.appIcon)
        XCTAssertEqual(model.selectedSection, .appIcon)
        XCTAssertEqual(model.selectedItem, .page(.appIcon))
        XCTAssertTrue(model.isExpanded(.iconAndMenuBar))
    }

    func testEverySectionIsASingleSidebarPage() {
        let model = SettingsNavigationModel()
        for section in SettingsView.Section.allCases {
            model.select(section)
            XCTAssertEqual(model.selectedSection, section)
            XCTAssertEqual(model.selectedItem, .page(section))
        }
    }

    func testApplyOpensTheRequestedPageAndFolder() {
        let model = SettingsNavigationModel(expandedGroups: [])
        model.apply(section: .appIcon)
        XCTAssertEqual(model.selectedSection, .appIcon)
        XCTAssertEqual(model.selectedItem, .page(.appIcon))
        XCTAssertTrue(model.isExpanded(.iconAndMenuBar))
    }

    // MARK: - Menu-bar instance deep links

    func testRingInstanceDeepLinkRoutesToTheAppIconPageAndKeepsTheID() {
        let store = makeRouteStore()
        let ring = MenuBarInstance(
            name: "Ring",
            content: .ring(IconLayerFields(settings: store))
        )
        store.updateMenuBarInstance(ring)

        let route = SettingsWindowController.resolvedRoute(
            section: .menuBarInstances,
            menuBarInstanceID: ring.id,
            instances: store.menuBarInstances.instances
        )
        XCTAssertEqual(route.section, .appIcon)
        XCTAssertEqual(route.menuBarInstanceID, ring.id)
    }

    func testTextInstanceDeepLinkStaysOnTheMenuBarInstancesPage() {
        let store = makeRouteStore()
        let text = MenuBarInstance(name: "Text", content: .lines(MenuBarLineContent()))
        store.updateMenuBarInstance(text)

        let route = SettingsWindowController.resolvedRoute(
            section: .menuBarInstances,
            menuBarInstanceID: text.id,
            instances: store.menuBarInstances.instances
        )
        XCTAssertEqual(route.section, .menuBarInstances)
        XCTAssertEqual(route.menuBarInstanceID, text.id)
    }

    func testOtherSectionsDropAStrayInstanceID() {
        let store = makeRouteStore()
        let ring = MenuBarInstance(
            name: "Ring",
            content: .ring(IconLayerFields(settings: store))
        )
        store.updateMenuBarInstance(ring)

        let route = SettingsWindowController.resolvedRoute(
            section: .battery,
            menuBarInstanceID: ring.id,
            instances: store.menuBarInstances.instances
        )
        XCTAssertEqual(route.section, .battery)
        XCTAssertNil(route.menuBarInstanceID, "an instance id must not leak into another page")
    }

    func testApplyOpensDeepLinkTargetsFolder() {
        let model = SettingsNavigationModel(expandedGroups: [])

        model.apply(section: .menuBarInstances)
        XCTAssertEqual(model.selectedSection, .menuBarInstances)
        XCTAssertTrue(model.isExpanded(.iconAndMenuBar))

        model.apply(section: .collection)
        XCTAssertEqual(model.selectedSection, .collection)
        XCTAssertTrue(model.isExpanded(.monitoringAndData))

        model.apply(section: .about)
        XCTAssertEqual(model.selectedSection, .about)
        XCTAssertEqual(model.selectedItem, .page(.about), "About selects from the fixed footer")
        XCTAssertFalse(model.isExpanded(.panelAndApp), "the footer list does not expand")
    }

    private func makeRouteStore() -> SettingsStore {
        let suite = "StatusTrioCoreTests.SettingsRoute.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return SettingsStore(defaults: defaults)
    }
}
