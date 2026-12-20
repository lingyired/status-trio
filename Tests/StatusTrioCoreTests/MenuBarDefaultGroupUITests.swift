import AppKit
import SwiftUI
import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarDefaultGroupUITests: XCTestCase {
    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "MenuBarDefaultGroupUITests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func defaultGroup(in store: SettingsStore) throws -> MenuBarGroup {
        try XCTUnwrap(store.menuBarGroups.group(id: MenuBarGroup.defaultID))
    }

    private func groupContaining(_ instanceID: UUID, in store: SettingsStore) -> MenuBarGroup? {
        store.menuBarGroups.group(containingInstance: instanceID)
    }

    // MARK: - Default group presentation

    func testDefaultGroupIsPinnedFirstAndKeepsMainIconControlsLocked() throws {
        let suite = makeDefaults()
        defer { suite.defaults.removePersistentDomain(forName: suite.suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let defaultGroup = try defaultGroup(in: store)
        let customGroup = try XCTUnwrap(store.addMenuBarGroup(name: "Custom"))
        let groups = [customGroup, defaultGroup]

        let ordered = MenuBarGroupUI.orderedGroups(groups)
        XCTAssertEqual(ordered.map(\.id), [defaultGroup.id, customGroup.id])
        XCTAssertEqual(MenuBarGroupUI.customGroups(groups).map(\.id), [customGroup.id])

        XCTAssertTrue(MenuBarGroupUI.isDefaultGroup(defaultGroup))
        XCTAssertFalse(MenuBarGroupUI.canDisable(defaultGroup))
        XCTAssertFalse(MenuBarGroupUI.canDelete(defaultGroup))
        XCTAssertFalse(MenuBarGroupUI.canRemove(.mainIcon, from: defaultGroup))
        XCTAssertTrue(MenuBarGroupUI.canRemove(.instance(UUID()), from: defaultGroup))

        XCTAssertTrue(MenuBarGroupUI.canDisable(customGroup))
        XCTAssertTrue(MenuBarGroupUI.canDelete(customGroup))
        XCTAssertTrue(MenuBarGroupUI.canRemove(.instance(UUID()), from: customGroup))

        XCTAssertTrue(
            MenuBarGroupUI.canDrop(.mainIcon, into: defaultGroup.id, groups: groups),
            "The main icon can still be reordered inside its bound group."
        )
        XCTAssertFalse(
            MenuBarGroupUI.canDrop(.mainIcon, into: customGroup.id, groups: groups),
            "A custom group must never accept the main icon."
        )
        XCTAssertFalse(
            MenuBarGroupUI.canDrop(.mainIcon, into: nil, groups: groups),
            "The main icon cannot be dragged out to the standalone column."
        )
        XCTAssertTrue(MenuBarGroupUI.canDrop(.instance(UUID()), into: customGroup.id, groups: groups))
    }

    func testGroupDisplayNamesUseTheLocalizedDefaultAndStableCustomNumbers() {
        let suite = makeDefaults()
        defer { suite.defaults.removePersistentDomain(forName: suite.suite) }
        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let defaultGroup = MenuBarGroup(id: MenuBarGroup.defaultID, name: "")
        let first = MenuBarGroup(name: "")
        let second = MenuBarGroup(name: "  ")
        let named = MenuBarGroup(name: "Work")
        let groups = [first, named, defaultGroup, second]

        XCTAssertEqual(
            MenuBarGroupUI.displayName(for: defaultGroup, allGroups: groups, localization: localization),
            "Default Group"
        )
        XCTAssertEqual(
            MenuBarGroupUI.displayName(for: first, allGroups: groups, localization: localization),
            "Group 1"
        )
        XCTAssertEqual(
            MenuBarGroupUI.displayName(for: second, allGroups: groups, localization: localization),
            "Group 2",
            "The implicit default group must not consume a custom group's number."
        )
        XCTAssertEqual(
            MenuBarGroupUI.displayName(for: named, allGroups: groups, localization: localization),
            "Work"
        )
    }

    // MARK: - Auto-join prompt

    func testAutoJoinTogglePromptsBeforeTouchingTheStore() throws {
        let suite = makeDefaults()
        defer { suite.defaults.removePersistentDomain(forName: suite.suite) }
        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertFalse(store.menuBarGroups.autoJoinDefaultGroup)
        XCTAssertFalse(store.menuBarGroups.hasPromptedForAutoJoin)

        XCTAssertEqual(
            MenuBarDefaultGroupAutoJoinUI.action(
                requestedEnabled: true,
                currentEnabled: false,
                hasPrompted: false
            ),
            .prompt(.enableFirstTime)
        )
        XCTAssertEqual(
            MenuBarDefaultGroupAutoJoinUI.action(
                requestedEnabled: false,
                currentEnabled: true,
                hasPrompted: true
            ),
            .prompt(.disable)
        )
        XCTAssertEqual(
            MenuBarDefaultGroupAutoJoinUI.action(
                requestedEnabled: true,
                currentEnabled: false,
                hasPrompted: true
            ),
            .prompt(.enableFirstTime)
        )
        XCTAssertEqual(
            MenuBarDefaultGroupAutoJoinUI.action(
                requestedEnabled: false,
                currentEnabled: false,
                hasPrompted: false
            ),
            .none
        )

        // Requesting the toggle only resolved the prompt above.
        XCTAssertFalse(store.menuBarGroups.autoJoinDefaultGroup)
        XCTAssertFalse(store.menuBarGroups.hasPromptedForAutoJoin)

        let onlyNew = try XCTUnwrap(
            MenuBarDefaultGroupAutoJoinChoice.enableNewOnly.update(for: .enableFirstTime)
        )
        XCTAssertEqual(onlyNew, .init(enabled: true, applyToExisting: false))
        XCTAssertEqual(
            try XCTUnwrap(
                MenuBarDefaultGroupAutoJoinChoice.enableAndAddExisting.update(for: .enableFirstTime)
            ),
            .init(enabled: true, applyToExisting: true)
        )
        XCTAssertEqual(
            try XCTUnwrap(
                MenuBarDefaultGroupAutoJoinChoice.disableKeepCurrent.update(for: .disable)
            ),
            .init(enabled: false, applyToExisting: false)
        )
        XCTAssertEqual(
            try XCTUnwrap(
                MenuBarDefaultGroupAutoJoinChoice.disableShowIndependently.update(for: .disable)
            ),
            .init(enabled: false, applyToExisting: true)
        )
        XCTAssertNil(
            MenuBarDefaultGroupAutoJoinChoice.enableNewOnly.update(for: .disable),
            "An alert can only resolve choices that belong to its own prompt."
        )

        store.setAutoJoinDefaultGroup(onlyNew.enabled, applyToExisting: onlyNew.applyToExisting)
        XCTAssertTrue(store.menuBarGroups.autoJoinDefaultGroup)
        XCTAssertTrue(store.menuBarGroups.hasPromptedForAutoJoin)
    }

    // MARK: - Per-instance picker

    func testGroupPickerResolvesLiveMembershipAndFallsBackWhenAGroupDisappears() throws {
        let suite = makeDefaults()
        defer { suite.defaults.removePersistentDomain(forName: suite.suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let defaultGroup = try defaultGroup(in: store)
        let customGroup = try XCTUnwrap(store.addMenuBarGroup(name: "Custom"))
        let instance = MenuBarInstance(name: "Text")
        store.updateMenuBarInstance(instance)

        let options = MenuBarGroupUI.orderedGroups(store.menuBarGroups.groups)
        XCTAssertEqual(options.first?.id, defaultGroup.id)
        XCTAssertTrue(options.contains { $0.id == customGroup.id })

        store.setMenuBarInstanceGroup(instance.id, groupID: customGroup.id)
        XCTAssertEqual(
            MenuBarGroupUI.selectedGroupID(for: instance.id, in: store.menuBarGroups),
            customGroup.id
        )
        XCTAssertEqual(
            MenuBarInstanceGroupAssignment(
                groupID: MenuBarGroupUI.selectedGroupID(for: instance.id, in: store.menuBarGroups)
            ),
            .group(customGroup.id)
        )

        store.setMenuBarInstanceGroup(instance.id, groupID: defaultGroup.id)
        XCTAssertEqual(
            MenuBarGroupUI.selectedGroupID(for: instance.id, in: store.menuBarGroups),
            defaultGroup.id
        )

        store.setMenuBarInstanceGroup(instance.id, groupID: customGroup.id)
        store.deleteMenuBarGroup(id: customGroup.id)
        XCTAssertNil(
            MenuBarGroupUI.selectedGroupID(for: instance.id, in: store.menuBarGroups),
            "A deleted group must make the open picker fall back to Standalone."
        )
        XCTAssertEqual(
            MenuBarInstanceGroupAssignment(
                groupID: MenuBarGroupUI.selectedGroupID(for: instance.id, in: store.menuBarGroups)
            ),
            .standalone
        )
        XCTAssertNil(
            MenuBarGroupUI.resolvedGroupID(UUID(), in: store.menuBarGroups),
            "A stale picker tag resolves to standalone instead of writing a dangling group id."
        )
    }

    // MARK: - Creation entry points

    func testUIInstanceCreationAndDuplicateEntryPointsHonorAutoJoin() throws {
        let suite = makeDefaults()
        defer { suite.defaults.removePersistentDomain(forName: suite.suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let defaultGroup = try defaultGroup(in: store)
        store.setAutoJoinDefaultGroup(true, applyToExisting: false)
        let customGroup = try XCTUnwrap(store.addMenuBarGroup(name: "Custom"))

        let textList = MenuBarInstancesListModel(store: store)
        let sourceText = MenuBarInstance(name: "Source")
        store.updateMenuBarInstance(sourceText)
        store.setMenuBarInstanceGroup(sourceText.id, groupID: customGroup.id)

        let beforeDuplicate = Set(store.menuBarInstances.instances.map(\.id))
        textList.duplicate(id: sourceText.id)
        let textCopy = try XCTUnwrap(
            store.menuBarInstances.instances.first { !beforeDuplicate.contains($0.id) }
        )
        XCTAssertEqual(groupContaining(textCopy.id, in: store)?.id, defaultGroup.id)
        XCTAssertEqual(
            groupContaining(sourceText.id, in: store)?.id,
            customGroup.id,
            "Duplicating must not move the source instance."
        )

        let importedText = try XCTUnwrap(
            textList.importInstance(MenuBarInstance(name: "Imported text"))
        )
        XCTAssertEqual(groupContaining(importedText.id, in: store)?.id, defaultGroup.id)

        let ringList = IconInstancesListModel(store: store, localization: localization)
        let addedRingID = try XCTUnwrap(ringList.addRingInstance())
        XCTAssertEqual(groupContaining(addedRingID, in: store)?.id, defaultGroup.id)

        let duplicatedRingID = try XCTUnwrap(ringList.duplicate(.instance(addedRingID)))
        XCTAssertEqual(groupContaining(duplicatedRingID, in: store)?.id, defaultGroup.id)

        let importSource = MenuBarInstance(
            name: "Imported ring",
            content: .ring(IconLayerFields(settings: store))
        )
        let outcome = ringList.importRingInstances([importSource])
        XCTAssertEqual(outcome.importedIDs, [importSource.id])
        XCTAssertEqual(groupContaining(importSource.id, in: store)?.id, defaultGroup.id)
    }

    func testUIInstanceCreationSourcesNeverWriteTheInstanceListDirectly() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI")
        let files = [
            "Settings/MenuBarInstancesSectionView.swift",
            "Settings/MenuBarInstancesListModel.swift",
            "Settings/IconInstancesListModel.swift",
            "IconGuideSetupView.swift"
        ]
        for file in files {
            let source = try String(
                contentsOf: base.appendingPathComponent(file),
                encoding: .utf8
            )
            XCTAssertFalse(
                source.contains("menuBarInstances = MenuBarInstancesConfiguration"),
                "\(file) must create through store.updateMenuBarInstance so auto-join stays centralized."
            )
            XCTAssertFalse(
                source.contains("menuBarInstances.instances.append"),
                "\(file) must not append instances around the store's group-assignment path."
            )
            XCTAssertTrue(
                source.contains("updateMenuBarInstance("),
                "\(file) must create through store.updateMenuBarInstance so auto-join stays centralized."
            )
        }
    }

    // MARK: - Shared editor picker and localization

    func testBothInstanceEditorsMountTheSharedGroupPicker() throws {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/UI/Settings")
        for file in [
            "MenuBarInstanceEditorView.swift",
            "IconInstancesSectionView.swift"
        ] {
            let source = try String(
                contentsOf: base.appendingPathComponent(file),
                encoding: .utf8
            )
            XCTAssertTrue(
                source.contains("MenuBarInstanceGroupPicker("),
                "\(file) must reuse the shared group picker."
            )
        }
    }

    func testGroupsPageRendersTheAutoJoinSwitchAndDefaultGroupHint() throws {
        let suite = makeDefaults()
        defer { suite.defaults.removePersistentDomain(forName: suite.suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let page = MenuBarGroupsSectionView(
            store: store,
            statusStore: makeStatusStore(),
            localization: localization
        )
        let hosting = NSHostingView(rootView: AnyView(page))
        hosting.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsView.width - SettingsView.sidebarWidth,
            height: SettingsView.height
        )
        hosting.layoutSubtreeIfNeeded()
        let anchors = Set(
            hosting.menuBarGroupUIDescendants()
                .map { $0.accessibilityIdentifier() }
                .filter { !$0.isEmpty }
        )
        XCTAssertTrue(anchors.contains("menubar.groups.autoJoinToggle"))
        XCTAssertTrue(anchors.contains("menubar.groups.defaultGroupHint"))
    }

    func testSharedGroupPickerRendersItsRowAndHint() throws {
        let suite = makeDefaults()
        defer { suite.defaults.removePersistentDomain(forName: suite.suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        let instance = MenuBarInstance(name: "Text")
        store.updateMenuBarInstance(instance)

        let picker = MenuBarInstanceGroupPicker(
            store: store,
            instanceID: instance.id,
            localization: localization
        )
        let hosting = NSHostingView(rootView: AnyView(picker))
        hosting.frame = NSRect(x: 0, y: 0, width: 420, height: 140)
        hosting.layoutSubtreeIfNeeded()
        let anchors = Set(
            hosting.menuBarGroupUIDescendants()
                .map { $0.accessibilityIdentifier() }
                .filter { !$0.isEmpty }
        )
        XCTAssertTrue(anchors.contains("menubar.instance.group.\(instance.id.uuidString)"))
        XCTAssertTrue(anchors.contains("menubar.instance.groupHint.\(instance.id.uuidString)"))
    }

    func testNewDefaultGroupCopyExistsInEveryLanguage() throws {
        let keys: [LocalizationKey] = [
            .menuBarGroupsDefaultGroup,
            .menuBarGroupsDefaultGroupHint,
            .menuBarGroupsAutoJoin,
            .menuBarGroupsAutoJoinHint,
            .menuBarGroupsAutoJoinEnableTitle,
            .menuBarGroupsAutoJoinEnableMessage,
            .menuBarGroupsAutoJoinOnlyNew,
            .menuBarGroupsAutoJoinAddExisting,
            .menuBarGroupsAutoJoinDisableTitle,
            .menuBarGroupsAutoJoinDisableMessage,
            .menuBarGroupsAutoJoinKeepExisting,
            .menuBarGroupsAutoJoinShowIndependently,
            .menuBarInstanceGroup,
            .menuBarInstanceGroupStandalone,
            .menuBarInstanceGroupHint
        ]

        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(
                Localization.resourceBundle(for: language),
                "Missing resource bundle for \(language.rawValue)"
            )
            for key in keys {
                let value = bundle.localizedString(
                    forKey: key.rawValue,
                    value: "__MISSING__",
                    table: nil
                )
                XCTAssertNotEqual(value, "__MISSING__", "\(language.rawValue) is missing \(key.rawValue)")
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "\(language.rawValue) has empty copy for \(key.rawValue)"
                )
                XCTAssertNotEqual(value, key.rawValue, "\(language.rawValue) fell back to the key name")
            }
        }

        let suite = makeDefaults()
        defer { suite.defaults.removePersistentDomain(forName: suite.suite) }
        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["zh-Hans"])
        XCTAssertEqual(localization.string(.menuBarGroupsAutoJoinOnlyNew), "仅应用于新实例")
        XCTAssertEqual(localization.string(.menuBarGroupsAutoJoinAddExisting), "加入默认分组")
        XCTAssertEqual(localization.string(.menuBarGroupsAutoJoinKeepExisting), "保留当前分组")
        XCTAssertEqual(localization.string(.menuBarGroupsAutoJoinShowIndependently), "独立显示")
        XCTAssertEqual(
            localization.string(.menuBarInstanceGroupHint),
            "加入分组后，可自由调整组内实例之间的间隙，让菜单栏更紧凑。"
        )
        let autoJoinHint = localization.string(.menuBarGroupsAutoJoinHint)
        XCTAssertTrue(autoJoinHint.contains("尚未启用"))
        XCTAssertTrue(autoJoinHint.contains("预设"))
    }

    func testGroupRowsShowKindChipOnlyForInstances() {
        let suite = makeDefaults()
        defer { suite.defaults.removePersistentDomain(forName: suite.suite) }
        let store = SettingsStore(defaults: suite.defaults)
        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["zh-Hans"])
        let ring = MenuBarInstance(
            name: "CPU",
            content: .ring(IconLayerFields(settings: store))
        )
        let text = MenuBarInstance(name: "Clock")

        XCTAssertNil(MenuBarGroupUI.kindChipKey(for: nil))
        XCTAssertEqual(MenuBarGroupUI.kindChipKey(for: ring), .menuBarGroupsKindRingChip)
        XCTAssertEqual(MenuBarGroupUI.kindChipKey(for: text), .menuBarGroupsKindTextChip)
        XCTAssertEqual(localization.string(.menuBarGroupsKindRingChip), "图标")
        XCTAssertEqual(localization.string(.menuBarGroupsKindTextChip), "文字")

        func anchors(for instance: MenuBarInstance?) -> Set<String> {
            let row = MenuBarGroupInstanceRow(
                instance: instance, store: store, localization: localization
            ) {
                Color.clear.frame(width: 20, height: 24)
            }
            let hosting = NSHostingView(rootView: row)
            hosting.frame = NSRect(x: 0, y: 0, width: 260, height: 80)
            hosting.layoutSubtreeIfNeeded()
            return Set(
                hosting.menuBarGroupUIDescendants()
                    .map { $0.accessibilityIdentifier() }
                    .filter { !$0.isEmpty }
            )
        }

        XCTAssertFalse(anchors(for: nil).contains("menubar.groups.kindChip"))
        XCTAssertTrue(anchors(for: ring).contains("menubar.groups.kindChip"))
        XCTAssertTrue(anchors(for: text).contains("menubar.groups.kindChip"))
    }
}

@MainActor
private func makeStatusStore() -> SystemStatusStore {
    SystemStatusStore(
        batteryMonitor: MenuBarGroupUIBatteryMonitorStub(),
        wifiMonitor: MenuBarGroupUIWiFiMonitorStub(),
        volumeMonitor: MenuBarGroupUIVolumeMonitorStub()
    )
}

@MainActor
private extension NSView {
    func menuBarGroupUIDescendants() -> [NSView] {
        subviews + subviews.flatMap { $0.menuBarGroupUIDescendants() }
    }
}

@MainActor
private final class MenuBarGroupUIBatteryMonitorStub: BatteryMonitoring {
    let updates: AsyncStream<BatteryStatus>

    init() {
        (updates, _) = AsyncStream.makeStream()
    }

    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}

@MainActor
private final class MenuBarGroupUIWiFiMonitorStub: WiFiMonitoring {
    let updates: AsyncStream<WiFiStatus>

    init() {
        (updates, _) = AsyncStream.makeStream()
    }

    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func requestNameAccess() -> WiFiNameAccessRequestResult { .notNeeded }
}

@MainActor
private final class MenuBarGroupUIVolumeMonitorStub: VolumeMonitoring {
    let updates: AsyncStream<VolumeStatus>

    init() {
        (updates, _) = AsyncStream.makeStream()
    }

    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func setDetailsVisible(_ visible: Bool) {}
}
