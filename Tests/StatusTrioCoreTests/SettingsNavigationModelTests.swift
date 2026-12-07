import XCTest
@testable import StatusTrioCore

@MainActor
final class SettingsNavigationModelTests: XCTestCase {
    func testInitialSelectionIsAppIconAppearanceInsideItsOpenFolder() {
        let model = SettingsNavigationModel()
        XCTAssertEqual(model.selectedSection, .appIcon)
        XCTAssertEqual(model.selectedSubtopic, .appIconAppearance)
        XCTAssertEqual(model.selectedItem, .appIcon(.appIconAppearance))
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
        XCTAssertEqual(listed.count, SettingsView.Section.allCases.count + 3,
                       "the three extra entries are the App Icon leaves that share .appIcon")
        for item in listed {
            XCTAssertEqual(
                item.group,
                SettingsSidebarGroup.group(for: item.section),
                "\(item.id) must sit in its owning folder"
            )
        }
        XCTAssertEqual(
            SettingsSubtopic.allCases.map { SettingsSidebarItem.appIcon($0) },
            SettingsSidebarGroup.iconAndMenuBar.items.prefix(SettingsSubtopic.allCases.count).map { $0 }
        )
    }

    func testFolderOrderMatchesTheAgreedSidebar() {
        XCTAssertEqual(
            SettingsSidebarGroup.allCases,
            [.iconAndMenuBar, .systemAndDevices, .monitoringAndData, .panelAndApp]
        )
        XCTAssertEqual(
            SettingsSidebarGroup.iconAndMenuBar.items.map(\.id),
            [
                "appIcon.appIconAppearance",
                "appIcon.appIconRing",
                "appIcon.appIconMiddleIcon",
                "appIcon.appIconBottomIndicator",
                "page.menuBarInstances",
            ]
        )
        XCTAssertEqual(
            SettingsSidebarGroup.systemAndDevices.items.map(\.section),
            [.battery, .network, .bluetooth, .audio, .brightness, .keyDisplay, .keepAwake]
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
        XCTAssertNil(model.selectedSubtopic)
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

    func testSelectingPageOpensItsFolderAndClearsTheLeaf() {
        let model = SettingsNavigationModel()
        model.select(.page(.network))
        XCTAssertEqual(model.selectedSection, .network)
        XCTAssertNil(model.selectedSubtopic)
        XCTAssertEqual(model.selectedItem, .page(.network))
        XCTAssertTrue(model.isExpanded(.systemAndDevices), "selecting a page opens its folder")
        XCTAssertTrue(model.isSelected(.page(.network)))
        XCTAssertFalse(model.isSelected(.page(.battery)))
    }

    func testSelectingAnAppIconLeafOpensIconFolder() {
        let model = SettingsNavigationModel()
        model.toggle(.iconAndMenuBar) // collapse it first
        XCTAssertFalse(model.isExpanded(.iconAndMenuBar))

        model.select(.appIcon(.appIconBottomIndicator))
        XCTAssertEqual(model.selectedSection, .appIcon)
        XCTAssertEqual(model.selectedSubtopic, .appIconBottomIndicator)
        XCTAssertTrue(model.isExpanded(.iconAndMenuBar))
    }

    func testSelectingCategoryWithLeavesReturnsToRememberedLeaf() {
        let model = SettingsNavigationModel()
        model.selectSubtopic(.appIconMiddleIcon)
        model.select(.network)
        model.select(.appIcon)
        XCTAssertEqual(
            model.selectedSubtopic,
            .appIconMiddleIcon,
            "re-entering a category should return to the leaf the user last viewed"
        )
    }

    func testSinglePaneCategoriesHaveNoLeaf() {
        let model = SettingsNavigationModel()
        for section in [SettingsView.Section.battery, .audio, .bluetooth, .menuBarInstances] {
            model.select(section)
            XCTAssertEqual(model.selectedSection, section)
            XCTAssertNil(model.selectedSubtopic, "\(section) has no leaf subtopic")
        }
    }

    func testApplyOpensTheRequestedLeafAndFolder() {
        let model = SettingsNavigationModel(expandedGroups: [])
        model.apply(section: .appIcon, subtopic: .appIconRing)
        XCTAssertEqual(model.selectedSection, .appIcon)
        XCTAssertEqual(model.selectedSubtopic, .appIconRing)
        XCTAssertTrue(model.isExpanded(.iconAndMenuBar))
    }

    func testApplyOpensDeepLinkTargetsFolder() {
        let model = SettingsNavigationModel(expandedGroups: [])

        model.apply(section: .menuBarInstances, subtopic: nil)
        XCTAssertEqual(model.selectedSection, .menuBarInstances)
        XCTAssertTrue(model.isExpanded(.iconAndMenuBar))

        model.apply(section: .collection, subtopic: nil)
        XCTAssertEqual(model.selectedSection, .collection)
        XCTAssertTrue(model.isExpanded(.monitoringAndData))

        model.apply(section: .about, subtopic: nil)
        XCTAssertEqual(model.selectedSection, .about)
        XCTAssertEqual(model.selectedItem, .page(.about), "About selects from the fixed footer")
        XCTAssertFalse(model.isExpanded(.panelAndApp), "the footer list does not expand")
    }

    func testApplyFallsBackToDefaultWhenLeafBelongsToAnotherCategory() {
        let model = SettingsNavigationModel()
        model.apply(section: .audio, subtopic: .appIconRing)
        XCTAssertEqual(model.selectedSection, .audio)
        XCTAssertNil(
            model.selectedSubtopic,
            "a stale leaf must never render the wrong category's page"
        )
        XCTAssertTrue(model.isExpanded(.systemAndDevices))
    }

    func testApplyWithoutLeafOpensTheCategoryDefault() {
        let model = SettingsNavigationModel()
        model.apply(section: .appIcon, subtopic: nil)
        XCTAssertEqual(model.selectedSection, .appIcon)
        XCTAssertEqual(model.selectedSubtopic, .appIconAppearance)
    }

    func testSectionSubtopicsMatchTheLeafOwnership() {
        XCTAssertTrue(SettingsView.Section.network.subtopics.isEmpty)
        XCTAssertTrue(SettingsView.Section.brightness.subtopics.isEmpty)
        XCTAssertTrue(SettingsView.Section.popover.subtopics.isEmpty)
        XCTAssertTrue(SettingsView.Section.general.subtopics.isEmpty)
        XCTAssertTrue(SettingsView.Section.about.subtopics.isEmpty)
        XCTAssertTrue(SettingsView.Section.battery.subtopics.isEmpty)
        XCTAssertTrue(SettingsView.Section.audio.subtopics.isEmpty)
        XCTAssertTrue(SettingsView.Section.bluetooth.subtopics.isEmpty)
        XCTAssertTrue(SettingsView.Section.menuBarInstances.subtopics.isEmpty)

        XCTAssertEqual(
            SettingsView.Section.appIcon.subtopics,
            [.appIconAppearance, .appIconRing, .appIconMiddleIcon, .appIconBottomIndicator]
        )
        XCTAssertTrue(SettingsView.Section.appIcon.hasSubtopics)
    }
}
