import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarGroupRegressionTests: XCTestCase {
    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "MenuBarGroupRegressionTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    func testDraggingIntoFullGroupPreservesTheMembersOriginalGroup() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        let instances = (0..<(MenuBarGroupsConfiguration.maximumMembersPerGroup + 1)).map {
            MenuBarInstance(name: "Item \($0)")
        }
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: instances)

        let fullMembers = instances.prefix(MenuBarGroupsConfiguration.maximumMembersPerGroup)
            .map { MenuBarGroupMember.instance($0.id) }
        let movingMember = MenuBarGroupMember.instance(instances.last!.id)
        let fullGroup = try XCTUnwrap(store.addMenuBarGroup(name: "Full"))
        let sourceGroup = try XCTUnwrap(store.addMenuBarGroup(name: "Source"))
        for member in fullMembers {
            XCTAssertTrue(store.addMenuBarGroupMember(member, to: fullGroup.id))
        }
        XCTAssertTrue(store.addMenuBarGroupMember(movingMember, to: sourceGroup.id))

        let before = store.menuBarGroups
        let payload = MenuBarGroupMemberDragPayload.instance(instances.last!.id)
        XCTAssertFalse(payload.drop(in: store, groupID: fullGroup.id))

        XCTAssertEqual(store.menuBarGroups, before)
        XCTAssertEqual(store.menuBarGroups.group(id: fullGroup.id)?.members, fullMembers)
        XCTAssertEqual(store.menuBarGroups.group(id: sourceGroup.id)?.members, [movingMember])
    }

    func testStartupDropsDanglingGroupMembersAndPersistsTheRepair() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let liveInstance = MenuBarInstance(name: "Live")
        let groupID = UUID()
        MenuBarInstancesPersistence.save(
            MenuBarInstancesConfiguration(instances: [liveInstance]),
            to: defaults
        )
        MenuBarGroupsPersistence.save(
            MenuBarGroupsConfiguration(groups: [
                MenuBarGroup(
                    id: groupID,
                    name: "Stored",
                    members: [.instance(liveInstance.id), .instance(UUID()), .mainIcon]
                )
            ]),
            to: defaults
        )

        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        let expected: [MenuBarGroupMember] = [.instance(liveInstance.id)]
        XCTAssertEqual(store.menuBarGroups.group(id: groupID)?.members, expected)
        XCTAssertEqual(
            store.menuBarGroups.group(id: MenuBarGroup.defaultID)?.members,
            [.mainIcon]
        )

        let reloaded = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertEqual(reloaded.menuBarGroups.group(id: groupID)?.members, expected)
    }

    func testLegacyImportWithoutGroupsPrunesGroupsAgainstReplacedInstances() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        let oldInstance = MenuBarInstance(name: "Old")
        let importedInstance = MenuBarInstance(name: "Imported")
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: [oldInstance])
        let group = try XCTUnwrap(store.addMenuBarGroup(name: "Old Group"))
        XCTAssertTrue(store.addMenuBarGroupMember(.instance(oldInstance.id), to: group.id))

        let encodedInstances = try JSONEncoder().encode(
            MenuBarInstancesConfiguration(instances: [importedInstance])
        )
        let legacyPreferences: [String: SettingsTransferValue] = [
            "menuBarInstances": .string(String(decoding: encodedInstances, as: UTF8.self))
        ]
        let prepared = SettingsPreferenceCatalog.prepare(legacyPreferences)
        XCTAssertTrue(prepared.warnings.isEmpty)
        SettingsPreferenceCatalog.apply(prepared.values, to: store)

        XCTAssertEqual(store.menuBarInstances.instances.map(\.id), [importedInstance.id])
        XCTAssertEqual(store.menuBarGroups.group(id: group.id)?.members, [])
        XCTAssertTrue(store.menuBarGroups.groupedInstanceIDs.isEmpty)
    }

    func testImportingElevenGroupsKeepsTheFirstTen() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        let instances = (0..<11).map { MenuBarInstance(name: "Instance \($0)") }
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: instances)
        let groups = (0..<11).map { index in
            MenuBarGroup(name: "Group \(index)", members: [.instance(instances[index].id)])
        }
        let encoded = try JSONEncoder().encode(MenuBarGroupsConfiguration(groups: groups))
        let value = SettingsTransferValue.string(String(decoding: encoded, as: UTF8.self))

        let prepared = SettingsPreferenceCatalog.prepare(["menuBarGroups": value])
        XCTAssertTrue(prepared.warnings.isEmpty)
        SettingsPreferenceCatalog.apply(prepared.values, to: store)

        XCTAssertEqual(
            store.menuBarGroups.groups.count,
            MenuBarGroupsConfiguration.maximumGroups + 1
        )
        XCTAssertEqual(store.menuBarGroups.groups.first?.id, MenuBarGroup.defaultID)
        XCTAssertEqual(
            store.menuBarGroups.groups.dropFirst().map(\.name),
            (0..<MenuBarGroupsConfiguration.maximumGroups).map { "Group \($0)" }
        )
        let reloaded = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertEqual(reloaded.menuBarGroups.groups.map(\.name), store.menuBarGroups.groups.map(\.name))
    }
}
