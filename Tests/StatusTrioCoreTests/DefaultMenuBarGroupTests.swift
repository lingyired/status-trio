import XCTest
@testable import StatusTrioCore

@MainActor
final class DefaultMenuBarGroupTests: XCTestCase {
    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "DefaultMenuBarGroupTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func makeStore(_ defaults: UserDefaults) -> SettingsStore {
        SettingsStore(defaults: defaults, systemChargeLimit: { nil })
    }

    private func defaultGroup(in store: SettingsStore) throws -> MenuBarGroup {
        try XCTUnwrap(store.menuBarGroups.group(id: MenuBarGroup.defaultID))
    }

    private func group(containing instanceID: UUID, in store: SettingsStore) -> MenuBarGroup? {
        store.menuBarGroups.group(containingInstance: instanceID)
    }

    func testFirstLaunchSeedsDefaultAndTwoCustomGroupsOnlyOnce() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults)

        XCTAssertFalse(store.menuBarGroups.autoJoinDefaultGroup)
        XCTAssertFalse(store.menuBarGroups.hasPromptedForAutoJoin)
        XCTAssertEqual(store.menuBarGroups.groups.count, 3)
        XCTAssertEqual(store.menuBarGroups.groups.first?.id, MenuBarGroup.defaultID)
        let defaultGroup = try defaultGroup(in: store)
        XCTAssertTrue(defaultGroup.isEnabled)
        XCTAssertEqual(defaultGroup.members, [.mainIcon])
        XCTAssertEqual(defaultGroup.gap, 2)

        let seededCustomGroups = Array(store.menuBarGroups.groups.dropFirst())
        XCTAssertEqual(seededCustomGroups.count, 2)
        XCTAssertTrue(seededCustomGroups.allSatisfy { $0.members.isEmpty })
        XCTAssertTrue(seededCustomGroups.allSatisfy { $0.gap == 2 })
        for group in seededCustomGroups {
            store.deleteMenuBarGroup(id: group.id)
        }
        XCTAssertEqual(store.menuBarGroups.groups.map(\.id), [MenuBarGroup.defaultID])

        let reloaded = makeStore(defaults)
        XCTAssertEqual(reloaded.menuBarGroups.groups.map(\.id), [MenuBarGroup.defaultID])
    }

    func testRoundTripRestartPreservesDefaultOrderSwitchesAndChoices() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults)
        let a = MenuBarInstance(name: "A")
        let b = MenuBarInstance(name: "B")
        let c = MenuBarInstance(name: "C")
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: [a, b, c])
        let custom = try XCTUnwrap(store.addMenuBarGroup(name: "Custom"))

        XCTAssertTrue(store.setMenuBarInstanceGroup(a.id, groupID: MenuBarGroup.defaultID))
        XCTAssertTrue(store.setMenuBarInstanceGroup(b.id, groupID: nil))
        XCTAssertTrue(store.setMenuBarInstanceGroup(c.id, groupID: custom.id))
        store.moveMenuBarGroupMember(in: MenuBarGroup.defaultID, from: 1, to: 0)

        var updatedDefault = try defaultGroup(in: store)
        updatedDefault.gap = 9
        store.updateMenuBarGroup(updatedDefault)
        var updatedCustom = try XCTUnwrap(store.menuBarGroups.group(id: custom.id))
        updatedCustom.gap = 2
        store.updateMenuBarGroup(updatedCustom)
        store.setAutoJoinDefaultGroup(true, applyToExisting: false)

        XCTAssertEqual(try defaultGroup(in: store).members, [.instance(a.id), .mainIcon])
        XCTAssertEqual(try defaultGroup(in: store).gap, 9)
        XCTAssertTrue(store.menuBarGroups.autoJoinDefaultGroup)
        XCTAssertTrue(store.menuBarGroups.hasPromptedForAutoJoin)

        let reloaded = makeStore(defaults)
        XCTAssertEqual(reloaded.menuBarGroups.groups, store.menuBarGroups.groups)
        XCTAssertTrue(reloaded.menuBarGroups.autoJoinDefaultGroup)
        XCTAssertTrue(reloaded.menuBarGroups.hasPromptedForAutoJoin)
        XCTAssertEqual(reloaded.menuBarGroups.explicitlyIndependentInstanceIDs, [b.id])
        XCTAssertEqual(try defaultGroup(in: reloaded).members, [.instance(a.id), .mainIcon])
        XCTAssertEqual(try defaultGroup(in: reloaded).gap, 9)
        let reloadedCustom = try XCTUnwrap(reloaded.menuBarGroups.group(id: custom.id))
        XCTAssertEqual(reloadedCustom.members, [.instance(c.id)])
        XCTAssertEqual(reloadedCustom.gap, 2)
    }

    func testLegacyMainIconMigrationKeepsOldGroupMembersOrderGapAndTenCustomGroups() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let instances = (0..<20).map { MenuBarInstance(name: "Instance \($0)") }
        MenuBarInstancesPersistence.save(
            MenuBarInstancesConfiguration(instances: instances),
            to: defaults
        )
        var legacyGroups = (0..<12).map { index in
            MenuBarGroup(name: "G\(index)", members: [], gap: Double(index + 1))
        }
        legacyGroups[0] = MenuBarGroup(
            name: "G0",
            members: [.instance(instances[0].id), .mainIcon, .instance(instances[1].id)],
            gap: 7
        )
        let legacyData = try JSONEncoder().encode(
            MenuBarGroupsConfiguration(groups: legacyGroups)
        )
        defaults.set(legacyData, forKey: MenuBarGroupsPersistence.defaultsKey)

        let store = makeStore(defaults)
        XCTAssertEqual(store.menuBarGroups.groups.count, 11)
        XCTAssertEqual(store.menuBarGroups.groups.first?.id, MenuBarGroup.defaultID)
        XCTAssertEqual(try defaultGroup(in: store).members, [.mainIcon])
        let migratedG0 = try XCTUnwrap(store.menuBarGroups.groups.first { $0.name == "G0" })
        XCTAssertEqual(
            migratedG0.members,
            [.instance(instances[0].id), .instance(instances[1].id)]
        )
        XCTAssertEqual(migratedG0.gap, 7)
        XCTAssertEqual(
            store.menuBarGroups.groups.dropFirst().map(\.name),
            (0..<MenuBarGroupsConfiguration.maximumGroups).map { "G\($0)" }
        )

        let reloaded = makeStore(defaults)
        XCTAssertEqual(
            reloaded.menuBarGroups.groups.first { $0.name == "G0" }?.members,
            migratedG0.members
        )
        XCTAssertEqual(
            reloaded.menuBarGroups.groups.first { $0.name == "G0" }?.gap,
            7
        )
    }

    func testDefaultGroupAndParkingCapacityStaySeparate() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults)
        let instances = (0..<MenuBarInstancesConfiguration.maximumInstances)
            .map { MenuBarInstance(name: "I\($0)") }
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: instances)

        var customGroups = store.menuBarGroups.groups.filter { !$0.isDefaultGroup }
        XCTAssertEqual(customGroups.count, 2)
        for index in 0..<(MenuBarGroupsConfiguration.maximumGroups - customGroups.count) {
            customGroups.append(try XCTUnwrap(store.addMenuBarGroup(name: "C\(index)")))
        }
        XCTAssertNil(store.addMenuBarGroup(name: "Overflow"))
        XCTAssertEqual(customGroups.count, MenuBarGroupsConfiguration.maximumGroups)
        XCTAssertEqual(store.menuBarGroups.groups.count, 11)

        for instance in instances {
            XCTAssertTrue(
                store.setMenuBarInstanceGroup(instance.id, groupID: MenuBarGroup.defaultID)
            )
        }
        let populatedDefault = try defaultGroup(in: store)
        XCTAssertEqual(populatedDefault.members.count, 21)
        XCTAssertEqual(
            Set(populatedDefault.members.compactMap(\.instanceID)),
            Set(instances.map(\.id))
        )

        let firstCustom = customGroups[0]
        for index in 0..<MenuBarGroupsConfiguration.maximumMembersPerGroup {
            XCTAssertTrue(
                store.setMenuBarInstanceGroup(instances[index].id, groupID: firstCustom.id)
            )
        }
        XCTAssertFalse(
            store.setMenuBarInstanceGroup(
                instances[MenuBarGroupsConfiguration.maximumMembersPerGroup].id,
                groupID: firstCustom.id
            )
        )
        XCTAssertEqual(
            store.menuBarGroups.group(id: firstCustom.id)?.members.count,
            MenuBarGroupsConfiguration.maximumMembersPerGroup
        )
        XCTAssertTrue(
            try defaultGroup(in: store).members.contains(
                .instance(instances[MenuBarGroupsConfiguration.maximumMembersPerGroup].id)
            ),
            "A rejected cross-group move must leave the instance in its original group."
        )
    }

    func testDefaultGroupRejectsIllegalMovesButAllowsInternalReordering() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults)
        let instance = MenuBarInstance(name: "CPU")
        store.updateMenuBarInstance(instance)
        let custom = try XCTUnwrap(store.addMenuBarGroup(name: "Custom"))

        XCTAssertFalse(store.removeMenuBarGroupMember(.mainIcon))
        XCTAssertFalse(store.addMenuBarGroupMember(.mainIcon, to: custom.id))
        XCTAssertFalse(
            MenuBarGroupMemberDragPayload.mainIcon.drop(in: store, groupID: custom.id)
        )
        XCTAssertFalse(
            MenuBarGroupMemberDragPayload.mainIcon.drop(in: store, groupID: nil)
        )
        XCTAssertEqual(try defaultGroup(in: store).members, [.mainIcon])

        var invalidDefault = try defaultGroup(in: store)
        invalidDefault.isEnabled = false
        invalidDefault.members = []
        invalidDefault.gap = 99
        invalidDefault.name = "Default"
        store.updateMenuBarGroup(invalidDefault)
        let repairedDefault = try defaultGroup(in: store)
        XCTAssertTrue(repairedDefault.isEnabled)
        XCTAssertEqual(repairedDefault.members, [.mainIcon])
        XCTAssertEqual(repairedDefault.gap, MenuBarGroup.gapRange.upperBound)
        XCTAssertEqual(repairedDefault.name, "Default")

        store.deleteMenuBarGroup(id: MenuBarGroup.defaultID)
        XCTAssertNotNil(store.menuBarGroups.group(id: MenuBarGroup.defaultID))

        XCTAssertTrue(store.setMenuBarInstanceGroup(instance.id, groupID: MenuBarGroup.defaultID))
        store.moveMenuBarGroupMember(.instance(instance.id), toPosition: 0, in: MenuBarGroup.defaultID)
        XCTAssertEqual(
            try defaultGroup(in: store).members,
            [.instance(instance.id), .mainIcon]
        )
        store.moveMenuBarGroupMember(in: MenuBarGroup.defaultID, from: 1, to: 0)
        XCTAssertEqual(
            try defaultGroup(in: store).members,
            [.mainIcon, .instance(instance.id)]
        )

        var customWithMainIcon = try XCTUnwrap(store.menuBarGroups.group(id: custom.id))
        customWithMainIcon.members = [.mainIcon]
        store.updateMenuBarGroup(customWithMainIcon)
        XCTAssertEqual(store.menuBarGroups.group(id: custom.id)?.members, [])
        XCTAssertEqual(
            try defaultGroup(in: store).members.filter { $0 == .mainIcon }.count,
            1
        )
    }

    func testSetMenuBarInstanceGroupSharesStandaloneAndDeleteRules() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults)
        let a = MenuBarInstance(name: "A")
        let b = MenuBarInstance(name: "B")
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: [a, b])
        let custom = try XCTUnwrap(store.addMenuBarGroup(name: "Custom"))

        XCTAssertTrue(store.setMenuBarInstanceGroup(a.id, groupID: custom.id))
        XCTAssertEqual(group(containing: a.id, in: store)?.id, custom.id)
        XCTAssertFalse(store.menuBarGroups.explicitlyIndependentInstanceIDs.contains(a.id))

        XCTAssertFalse(store.setMenuBarInstanceGroup(a.id, groupID: UUID()))
        XCTAssertEqual(group(containing: a.id, in: store)?.id, custom.id)
        XCTAssertFalse(store.setMenuBarInstanceGroup(UUID(), groupID: custom.id))

        XCTAssertTrue(store.setMenuBarInstanceGroup(a.id, groupID: nil))
        XCTAssertNil(group(containing: a.id, in: store))
        XCTAssertTrue(store.menuBarGroups.explicitlyIndependentInstanceIDs.contains(a.id))

        XCTAssertTrue(store.setMenuBarInstanceGroup(a.id, groupID: MenuBarGroup.defaultID))
        XCTAssertEqual(group(containing: a.id, in: store)?.id, MenuBarGroup.defaultID)
        XCTAssertFalse(store.menuBarGroups.explicitlyIndependentInstanceIDs.contains(a.id))

        XCTAssertTrue(store.removeMenuBarGroupMember(.instance(a.id)))
        XCTAssertNil(group(containing: a.id, in: store))
        XCTAssertTrue(store.menuBarGroups.explicitlyIndependentInstanceIDs.contains(a.id))

        XCTAssertTrue(store.setMenuBarInstanceGroup(b.id, groupID: custom.id))
        store.deleteMenuBarGroup(id: custom.id)
        XCTAssertNil(store.menuBarGroups.group(id: custom.id))
        XCTAssertNil(group(containing: b.id, in: store))
        XCTAssertTrue(store.menuBarGroups.explicitlyIndependentInstanceIDs.contains(b.id))
    }

    func testFirstAutoJoinDecisionBatchesOnlyOnceAndStandaloneDisableRemovesMembers() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults)
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        var config = store.menuBarInstances
        let legacy = MenuBarInstance(name: "Legacy")
        config.instances.append(legacy)
        store.menuBarInstances = config
        let independent = MenuBarInstance(name: "Independent")
        store.updateMenuBarInstance(independent)
        let groupedInstance = MenuBarInstance(name: "Grouped")
        store.updateMenuBarInstance(groupedInstance)
        let custom = try XCTUnwrap(store.addMenuBarGroup(name: "Custom"))
        XCTAssertTrue(
            store.setMenuBarInstanceGroup(groupedInstance.id, groupID: custom.id)
        )

        store.setAutoJoinDefaultGroup(true, applyToExisting: true)
        let batchedDefault = try defaultGroup(in: store)
        let presetIDs = store.menuBarInstances.instances
            .filter { $0.presetID != nil }
            .map(\.id)
        XCTAssertTrue(store.menuBarGroups.autoJoinDefaultGroup)
        XCTAssertTrue(store.menuBarGroups.hasPromptedForAutoJoin)
        XCTAssertEqual(presetIDs.count, MenuBarPreset.allCases.count)
        for presetID in presetIDs {
            XCTAssertTrue(batchedDefault.members.contains(.instance(presetID)))
        }
        XCTAssertTrue(batchedDefault.members.contains(.instance(legacy.id)))
        XCTAssertTrue(batchedDefault.members.contains(.instance(independent.id)))
        XCTAssertFalse(batchedDefault.members.contains(.instance(groupedInstance.id)))
        XCTAssertEqual(
            store.menuBarGroups.group(id: custom.id)?.members,
            [.instance(groupedInstance.id)]
        )

        store.setAutoJoinDefaultGroup(false, applyToExisting: false)
        XCTAssertFalse(store.menuBarGroups.autoJoinDefaultGroup)
        XCTAssertEqual(try defaultGroup(in: store).members, batchedDefault.members)

        store.setAutoJoinDefaultGroup(true, applyToExisting: true)
        XCTAssertEqual(try defaultGroup(in: store).members, batchedDefault.members)

        store.setAutoJoinDefaultGroup(false, applyToExisting: true)
        let standaloneDefault = try defaultGroup(in: store)
        XCTAssertTrue(standaloneDefault.isEnabled)
        XCTAssertEqual(standaloneDefault.members, [.mainIcon])
        for id in batchedDefault.members.compactMap(\.instanceID) {
            XCTAssertTrue(store.menuBarGroups.explicitlyIndependentInstanceIDs.contains(id))
        }

        store.setAutoJoinDefaultGroup(true, applyToExisting: true)
        let rejoinedDefault = try defaultGroup(in: store)
        XCTAssertEqual(rejoinedDefault.members, batchedDefault.members)
        XCTAssertTrue(store.menuBarGroups.explicitlyIndependentInstanceIDs.isEmpty)
        XCTAssertEqual(
            store.menuBarGroups.group(id: custom.id)?.members,
            [.instance(groupedInstance.id)]
        )
    }

    func testOnlyNewAutoJoinDoesNotRegroupExistingUnassignedInstancesOnReconcile() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults)
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let existing = MenuBarInstance(name: "Existing")
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: [existing])

        store.setAutoJoinDefaultGroup(true, applyToExisting: false)
        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        XCTAssertNil(store.menuBarGroups.group(containingInstance: existing.id))
        XCTAssertFalse(
            store.menuBarGroups.explicitlyIndependentInstanceIDs.contains(existing.id)
        )
    }

    func testFirstEnableOfUnspecifiedBuiltInPresetFollowsSwitchWithoutOverwritingChoices() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])

        let autoJoinStore = makeStore(defaults)
        MenuBarInstancePresetSeeder.ensureBuiltIns(
            store: autoJoinStore,
            localization: localization
        )
        autoJoinStore.setAutoJoinDefaultGroup(true, applyToExisting: false)
        let network = try XCTUnwrap(
            autoJoinStore.menuBarInstances.instances.first {
                $0.presetID == MenuBarPreset.network.rawValue
            }
        )
        var enabledNetwork = network
        enabledNetwork.isEnabled = true
        autoJoinStore.updateMenuBarInstance(enabledNetwork)
        XCTAssertEqual(
            group(containing: network.id, in: autoJoinStore)?.id,
            MenuBarGroup.defaultID
        )

        var disabledNetwork = try XCTUnwrap(
            autoJoinStore.menuBarInstances.instances.first { $0.id == network.id }
        )
        disabledNetwork.isEnabled = false
        autoJoinStore.updateMenuBarInstance(disabledNetwork)
        var reenabledNetwork = try XCTUnwrap(
            autoJoinStore.menuBarInstances.instances.first { $0.id == network.id }
        )
        reenabledNetwork.isEnabled = true
        autoJoinStore.updateMenuBarInstance(reenabledNetwork)
        XCTAssertEqual(
            group(containing: network.id, in: autoJoinStore)?.id,
            MenuBarGroup.defaultID,
            "Disabling and re-enabling must keep the existing group choice."
        )

        let standaloneSuite = "DefaultMenuBarGroupStandalone.\(UUID().uuidString)"
        let standaloneDefaults = UserDefaults(suiteName: standaloneSuite)!
        defer { standaloneDefaults.removePersistentDomain(forName: standaloneSuite) }
        let standaloneStore = makeStore(standaloneDefaults)
        MenuBarInstancePresetSeeder.ensureBuiltIns(
            store: standaloneStore,
            localization: localization
        )
        let firstPreset = try XCTUnwrap(
            standaloneStore.menuBarInstances.instances.first {
                $0.presetID == MenuBarPreset.network.rawValue
            }
        )
        var enabledFirstPreset = firstPreset
        enabledFirstPreset.isEnabled = true
        standaloneStore.updateMenuBarInstance(enabledFirstPreset)
        XCTAssertNil(group(containing: firstPreset.id, in: standaloneStore))
        XCTAssertTrue(
            standaloneStore.menuBarGroups.explicitlyIndependentInstanceIDs.contains(firstPreset.id)
        )

        standaloneStore.setAutoJoinDefaultGroup(true, applyToExisting: true)
        XCTAssertEqual(
            group(containing: firstPreset.id, in: standaloneStore)?.id,
            MenuBarGroup.defaultID
        )
        let otherPresetIDs = standaloneStore.menuBarInstances.instances
            .filter { $0.presetID != nil && $0.id != firstPreset.id }
            .map(\.id)
        XCTAssertEqual(otherPresetIDs.count, MenuBarPreset.allCases.count - 1)
        for id in otherPresetIDs {
            XCTAssertEqual(
                group(containing: id, in: standaloneStore)?.id,
                MenuBarGroup.defaultID
            )
        }
    }

    func testSeedersAndDirectImportPreserveExistingGroupsAndLeaveNewInstancesUnspecified() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = makeStore(defaults)
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let custom = try XCTUnwrap(store.menuBarGroups.groups.first { !$0.isDefaultGroup })
        let existing = MenuBarInstance(name: "Existing")
        store.updateMenuBarInstance(existing)
        XCTAssertTrue(store.setMenuBarInstanceGroup(existing.id, groupID: custom.id))

        MenuBarInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        XCTAssertEqual(group(containing: existing.id, in: store)?.id, custom.id)
        for preset in store.menuBarInstances.instances where preset.presetID != nil {
            XCTAssertNil(
                group(containing: preset.id, in: store),
                "Seeded built-ins stay unspecified until a user decision."
            )
        }

        var imported = store.menuBarInstances
        let direct = MenuBarInstance(name: "Direct import")
        imported.instances.append(direct)
        store.menuBarInstances = imported
        XCTAssertEqual(group(containing: existing.id, in: store)?.id, custom.id)
        XCTAssertNil(group(containing: direct.id, in: store))
        XCTAssertFalse(store.menuBarGroups.explicitlyIndependentInstanceIDs.contains(direct.id))
    }

    func testPersistenceNormalizesDisabledAndDuplicateDefaultGroupsOnWriteAndLoad() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = UUID()
        let b = UUID()
        let customID = UUID()
        let input = MenuBarGroupsConfiguration(groups: [
            MenuBarGroup(
                id: MenuBarGroup.defaultID,
                name: "Default",
                members: [.instance(a), .mainIcon, .mainIcon],
                gap: 99,
                isEnabled: false
            ),
            MenuBarGroup(
                id: customID,
                name: "Custom",
                members: [.mainIcon, .instance(b)],
                gap: 5
            ),
            MenuBarGroup(
                id: MenuBarGroup.defaultID,
                name: "Duplicate Default",
                members: [.instance(UUID())]
            ),
        ])
        MenuBarGroupsPersistence.save(input, to: defaults)

        let loaded = MenuBarGroupsPersistence.load(from: defaults)
        XCTAssertEqual(loaded.groups.filter { $0.id == MenuBarGroup.defaultID }.count, 1)
        let defaultGroup = try XCTUnwrap(
            loaded.groups.first { $0.id == MenuBarGroup.defaultID }
        )
        XCTAssertEqual(loaded.groups.first?.id, MenuBarGroup.defaultID)
        XCTAssertTrue(defaultGroup.isEnabled)
        XCTAssertEqual(defaultGroup.gap, MenuBarGroup.gapRange.upperBound)
        XCTAssertEqual(defaultGroup.members, [.instance(a), .mainIcon])
        let custom = try XCTUnwrap(loaded.groups.first { $0.id == customID })
        XCTAssertEqual(custom.members, [.instance(b)])
        XCTAssertEqual(custom.gap, 5)
    }
}
