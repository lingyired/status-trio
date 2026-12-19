import SwiftUI
import XCTest
@testable import StatusTrioCore

final class MenuBarGroupDropTests: XCTestCase {
    func testUnrelatedJSONDoesNotBecomeAMainIconDrag() {
        XCTAssertThrowsError(try JSONDecoder().decode(MenuBarGroupMemberDragPayload.self, from: Data("{}".utf8)))
    }

    @MainActor
    func testNativeDropMovesInstancesBetweenGroupsAndRowsAndKeepsMainIconBound() throws {
        let suite = "MenuBarGroupDragTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        let one = MenuBarInstance(name: "CPU")
        let two = MenuBarInstance(name: "RAM")
        let three = MenuBarInstance(name: "Disk")
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: [one, two, three])
        let first = try XCTUnwrap(store.addMenuBarGroup())
        let second = try XCTUnwrap(store.addMenuBarGroup())
        let main = MenuBarGroupMemberDragPayload.mainIcon
        let cpu = MenuBarGroupMemberDragPayload.instance(one.id)
        let ram = MenuBarGroupMemberDragPayload.instance(two.id)
        let disk = MenuBarGroupMemberDragPayload.instance(three.id)
        XCTAssertEqual(try JSONDecoder().decode(
            MenuBarGroupMemberDragPayload.self, from: JSONEncoder().encode(cpu)
        ), cpu)
        XCTAssertFalse(cpu.drop(in: store, groupID: nil))
        for payload in [cpu, ram, disk] {
            XCTAssertTrue(payload.drop(in: store, groupID: first.id))
        }
        XCTAssertEqual(store.menuBarGroups.group(id: first.id)?.members, [cpu.member, ram.member, disk.member])
        XCTAssertTrue(disk.drop(in: store, groupID: first.id, row: 0))
        XCTAssertEqual(store.menuBarGroups.group(id: first.id)?.members, [disk.member, cpu.member, ram.member])
        XCTAssertFalse(disk.drop(in: store, groupID: first.id, row: 0))
        XCTAssertFalse(main.drop(in: store, groupID: first.id))
        XCTAssertFalse(main.drop(in: store, groupID: nil))
        XCTAssertEqual(
            store.menuBarGroups.group(id: MenuBarGroup.defaultID)?.members,
            [.mainIcon]
        )
        XCTAssertTrue(cpu.drop(in: store, groupID: second.id))
        XCTAssertEqual(store.menuBarGroups.group(id: first.id)?.members, [disk.member, ram.member])
        XCTAssertEqual(store.menuBarGroups.group(id: second.id)?.members, [cpu.member])
        XCTAssertTrue(cpu.drop(in: store, groupID: nil))
        XCTAssertEqual(store.menuBarGroups.group(id: second.id)?.members, [])
        XCTAssertTrue(store.menuBarGroups.explicitlyIndependentInstanceIDs.contains(one.id))
        store.deleteMenuBarGroup(id: second.id)
        XCTAssertFalse(cpu.drop(in: store, groupID: second.id))
        XCTAssertFalse(MenuBarGroupMemberDragPayload.instance(UUID()).drop(in: store, groupID: first.id))
    }

    @MainActor
    func testSharedMemberRowsWrapLongNamesInBothAppearances() {
        let suite = "MenuBarGroupRowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        let localization = Localization(defaults: defaults, preferredLanguages: ["zh-Hans"])

        func height(_ instance: MenuBarInstance?, _ scheme: ColorScheme) -> CGFloat {
            let row = MenuBarGroupInstanceRow(
                instance: instance, store: store, localization: localization, wrapsName: true
            ) {
                Color.clear.frame(width: 20, height: 24)
            }
            .frame(width: 248)
            .environment(\.colorScheme, scheme)
            return NSHostingView(rootView: row).fittingSize.height
        }

        for scheme in [ColorScheme.light, .dark] {
            XCTAssertGreaterThan(height(nil, scheme), 20)
            for var instance in [
                MenuBarInstance(name: "CPU"),
                MenuBarInstance(name: "CPU", content: .ring(IconLayerFields(settings: store)))
            ] {
                let baseline = height(instance, scheme)
                for name in ["主图标", "电池与功耗"] {
                    instance.nameOverride = name
                    XCTAssertEqual(height(instance, scheme), baseline)
                }
                instance.nameOverride = String(repeating: "电池与功耗", count: 10)
                XCTAssertGreaterThan(height(instance, scheme), baseline + 30)
            }
        }
    }

    func testFirstGroupStartsOpenAndOtherGroupsCanExpandIndependently() {
        var state = MenuBarGroupDisclosure()
        let first = UUID()
        let second = UUID()
        XCTAssertTrue(state.isExpanded(first, first: first))
        XCTAssertFalse(state.isExpanded(second, first: first))
        state.setExpanded(true, for: second)
        XCTAssertTrue(state.isExpanded(first, first: first))
        XCTAssertTrue(state.isExpanded(second, first: first))
        state.setExpanded(false, for: first)
        XCTAssertFalse(state.isExpanded(first, first: first))
        XCTAssertTrue(state.isExpanded(second, first: first))
        state.remove(second)
        XCTAssertFalse(state.isExpanded(second, first: first))
    }

    func testDropUsesFinalRowIndexAndIgnoresGaps() {
        let members: [MenuBarGroupMember] = [.mainIcon, .instance(UUID()), .instance(UUID())]
        let group = MenuBarGroup(name: "A", members: members)
        let frames = members.enumerated().map { index, member in
            MemberFrameInfo(
                groupID: group.id, member: member,
                rect: CGRect(x: 0, y: index * 48, width: 360, height: 40)
            )
        }
        func target(_ x: CGFloat, _ y: CGFloat) -> Int? {
            MemberFrameInfo.destination(at: CGPoint(x: x, y: y), in: group, frames: frames.reversed())
        }
        XCTAssertEqual(target(120, 64), 1)
        XCTAssertEqual(target(20, 16), 0)
        XCTAssertEqual(target(20, 104), 2)
        XCTAssertNil(target(96, 44))
        XCTAssertNil(target(380, 56))
        let other = MenuBarGroup(name: "B", members: members)
        XCTAssertNil(MemberFrameInfo.destination(at: .zero, in: other, frames: frames))
    }

    func testDropUsesFinalIndexAcrossColumnsAndWrappedRows() {
        let members: [MenuBarGroupMember] = [.mainIcon, .instance(UUID()), .instance(UUID())]
        let group = MenuBarGroup(name: "A", members: members)
        let frames = members.enumerated().map { index, member in
            MemberFrameInfo(
                groupID: group.id, member: member,
                rect: CGRect(x: index == 1 ? 100 : 0, y: index == 2 ? 48 : 0, width: 92, height: 40)
            )
        }
        func target(_ x: CGFloat, _ y: CGFloat) -> Int? {
            MemberFrameInfo.destination(at: CGPoint(x: x, y: y), in: group, frames: frames.reversed())
        }
        XCTAssertEqual(target(120, 16), 1)
        XCTAssertEqual(target(20, 16), 0)
        XCTAssertEqual(target(20, 56), 2)
        XCTAssertNil(target(96, 16))
        XCTAssertNil(target(180, 56))
        let other = MenuBarGroup(name: "B", members: members)
        XCTAssertNil(MemberFrameInfo.destination(at: .zero, in: other, frames: frames))
    }
}
