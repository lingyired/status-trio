import AppKit
import XCTest
@testable import StatusTrioCore

/// Issue #454: a menu-bar group merges several items into one status item.
/// These tests pin the stored rules, the persistence round trip and the
/// composition maths the click routing depends on.
final class MenuBarGroupTests: XCTestCase {
    func testValidatedConfigurationAlwaysKeepsMainIconInDefaultGroup() {
        let config = MenuBarGroupsConfiguration(groups: [
            MenuBarGroup(name: "Custom", members: [.mainIcon])
        ])
        let validated = config.validated().config
        XCTAssertTrue(validated.group(id: MenuBarGroup.defaultID)?.members.contains(.mainIcon) == true)
        XCTAssertTrue(validated.group(id: MenuBarGroup.defaultID)?.isEnabled == true)
    }

    // MARK: - Validation

    func testMemberBelongsToFirstGroupOnly() {
        let shared = MenuBarGroupMember.instance(UUID())
        let config = MenuBarGroupsConfiguration(groups: [
            MenuBarGroup(name: "A", members: [shared]),
            MenuBarGroup(name: "B", members: [shared]),
        ])
        let validated = config.validated().config
        XCTAssertEqual(
            validated.groups.first { $0.name == "A" }?.members,
            [shared]
        )
        XCTAssertEqual(
            validated.groups.first { $0.name == "B" }?.members,
            []
        )
    }

    func testMainIconBelongsToFirstGroupOnly() {
        let config = MenuBarGroupsConfiguration(groups: [
            MenuBarGroup(name: "A", members: [.mainIcon]),
            MenuBarGroup(name: "B", members: [.mainIcon]),
        ])
        let validated = config.validated().config
        XCTAssertEqual(validated.groups.first?.id, MenuBarGroup.defaultID)
        XCTAssertEqual(validated.groups.first?.members, [.mainIcon])
        XCTAssertEqual(
            validated.groups.first { $0.name == "A" }?.members,
            []
        )
        XCTAssertEqual(
            validated.groups.first { $0.name == "B" }?.members,
            []
        )
    }

    func testDragPayloadRoundTripsTheMainIcon() throws {
        let data = try JSONEncoder().encode(MenuBarGroupMemberDragPayload.mainIcon)
        let decoded = try JSONDecoder().decode(MenuBarGroupMemberDragPayload.self, from: data)
        XCTAssertEqual(decoded.member, .mainIcon)
    }

    func testGapIsClamped() {
        XCTAssertEqual(MenuBarGroup.clampedGap(-4), 0)
        XCTAssertEqual(MenuBarGroup.clampedGap(99), MenuBarGroup.gapRange.upperBound)
        XCTAssertEqual(MenuBarGroup.clampedGap(.nan), MenuBarGroup.defaultGap)
    }

    func testNewGroupsDefaultToTwoPointGap() {
        XCTAssertEqual(MenuBarGroup.defaultGap, 2)
        XCTAssertEqual(MenuBarGroup().gap, 2)
        XCTAssertEqual(MenuBarGroup.defaultGroup.gap, 2)
        XCTAssertTrue(MenuBarGroupsConfiguration.initial.groups.allSatisfy { $0.gap == 2 })
    }

    func testGroupLimitKeepsFirstGroups() {
        let groups = (0..<14).map { MenuBarGroup(name: "G\($0)") }
        let validated = MenuBarGroupsConfiguration(groups: groups).validated().config
        XCTAssertEqual(
            validated.groups.count,
            MenuBarGroupsConfiguration.maximumGroups + 1
        )
        XCTAssertEqual(validated.groups.first?.id, MenuBarGroup.defaultID)
        XCTAssertEqual(
            validated.groups.dropFirst().map(\.name),
            (0..<MenuBarGroupsConfiguration.maximumGroups).map { "G\($0)" }
        )
    }

    func testEmptyGroupIsKept() {
        let validated = MenuBarGroupsConfiguration(groups: [MenuBarGroup(name: "Empty")]).validated().config
        XCTAssertEqual(validated.groups.count, 2)
        XCTAssertEqual(validated.groups.first?.id, MenuBarGroup.defaultID)
        XCTAssertFalse(
            validated.groups.first { $0.name == "Empty" }?.hasVisibleContent ?? true
        )
    }

    func testFailureTolerantDecodingDropsOnlyBadGroup() throws {
        let good = MenuBarGroup(name: "Good", members: [.instance(UUID())])
        let data = try JSONEncoder().encode(MenuBarGroupsConfiguration(groups: [good]))
        var json = String(data: data, encoding: .utf8) ?? ""
        json = json.replacingOccurrences(of: "\"groups\":[", with: "\"groups\":[{\"id\":\"not-a-uuid\"},")
        let decoded = try JSONDecoder().decode(
            MenuBarGroupsConfiguration.self,
            from: Data(json.utf8)
        )
        XCTAssertEqual(decoded.groups.count, 1)
        XCTAssertEqual(decoded.groups[0].name, "Good")
    }

    // MARK: - Persistence

    func testPersistenceRoundTrip() {
        let suite = UserDefaults(suiteName: "MenuBarGroupTests.\(UUID().uuidString)")!
        defer { suite.removePersistentDomain(forName: suite.description) }
        let instanceID = UUID()
        let group = MenuBarGroup(
            name: "System",
            members: [.instance(instanceID)],
            gap: 2,
            clickAction: .panel("battery")
        )
        MenuBarGroupsPersistence.save(
            MenuBarGroupsConfiguration(groups: [group]),
            to: suite
        )
        let loaded = MenuBarGroupsPersistence.load(from: suite)
        XCTAssertEqual(loaded.groups.count, 2)
        XCTAssertEqual(loaded.groups.first?.id, MenuBarGroup.defaultID)
        XCTAssertEqual(loaded.groups.first?.members, [.mainIcon])
        XCTAssertTrue(loaded.groups.first?.isEnabled == true)
        XCTAssertEqual(loaded.groups.dropFirst().map(\.id), [group.id])
        XCTAssertEqual(loaded.groups.dropFirst().first, group)
    }

    func testCorruptBlobRestoresInitialState() {
        let suite = UserDefaults(suiteName: "MenuBarGroupTests.\(UUID().uuidString)")!
        suite.set(Data("not json".utf8), forKey: MenuBarGroupsPersistence.defaultsKey)
        let loaded = MenuBarGroupsPersistence.load(from: suite)
        XCTAssertEqual(loaded.groups.count, 3)
        XCTAssertEqual(loaded.groups.first?.id, MenuBarGroup.defaultID)
        XCTAssertTrue(loaded.groups.dropFirst().allSatisfy { $0.members.isEmpty })
        XCTAssertFalse(loaded.autoJoinDefaultGroup)
        XCTAssertFalse(loaded.hasPromptedForAutoJoin)
    }

    // MARK: - Composition

    func testCompositionLaysOutMembersWithGap() {
        let first = MenuBarGroupMember.instance(UUID())
        let second = MenuBarGroupMember.instance(UUID())
        let inks = [
            MenuBarGroupMemberInk(member: first, system: image(width: 10, height: 12), custom: nil, size: NSSize(width: 10, height: 12)),
            MenuBarGroupMemberInk(member: second, system: image(width: 20, height: 8), custom: nil, size: NSSize(width: 20, height: 8)),
        ]
        let composition = MenuBarGroupRenderer.compose(inks, gap: 4)
        XCTAssertNotNil(composition)
        XCTAssertEqual(composition?.size.width, 34)
        XCTAssertEqual(composition?.size.height, 12)
    }

    func testGroupedMainClickUsesActualInkFrameAndNearestGap() throws {
        let cpu = MenuBarGroupMember.instance(UUID())
        let battery = MenuBarGroupMember.instance(UUID())
        let inks = [cpu, battery, .mainIcon].map {
            MenuBarGroupMemberInk(member: $0, system: image(width: 20, height: 20),
                                  custom: nil, size: NSSize(width: 20, height: 20))
        }
        let composition = try XCTUnwrap(MenuBarGroupRenderer.compose(inks, gap: 7))
        let bounds = CGRect(x: 0, y: 0, width: 58, height: 24)
        func hit(_ x: CGFloat, frame: CGRect? = nil) -> MenuBarGroupMember? {
            composition.clickTarget(buttonX: x, bounds: bounds, layerFrame: frame)
        }
        // Centering a 74 pt strip in 58 pt shifts its first pixel to -8.
        XCTAssertEqual(hit(46), .mainIcon)
        XCTAssertEqual(hit(42), battery)
        XCTAssertEqual(hit(43), .mainIcon)
        XCTAssertEqual(hit(19), battery)
        XCTAssertEqual(hit(0), cpu)
        let resized = CGRect(x: 6, y: 2, width: 74, height: 20)
        XCTAssertEqual(hit(56, frame: resized), battery)
        XCTAssertEqual(hit(60, frame: resized), .mainIcon)
    }

    func testRawMemberLookupExcludesGaps() {
        let first = MenuBarGroupMember.instance(UUID())
        let second = MenuBarGroupMember.instance(UUID())
        let inks = [
            MenuBarGroupMemberInk(member: first, system: image(width: 10, height: 12), custom: nil, size: NSSize(width: 10, height: 12)),
            MenuBarGroupMemberInk(member: second, system: image(width: 10, height: 12), custom: nil, size: NSSize(width: 10, height: 12)),
        ]
        let composition = MenuBarGroupRenderer.compose(inks, gap: 6)
        XCTAssertEqual(composition?.member(at: 5), first)
        XCTAssertNil(composition?.member(at: 12))
        XCTAssertEqual(composition?.member(at: 17), second)
    }

    func testZeroGapMakesMembersAdjacent() {
        let first = MenuBarGroupMember.instance(UUID())
        let second = MenuBarGroupMember.instance(UUID())
        let inks = [
            MenuBarGroupMemberInk(member: first, system: image(width: 10, height: 12), custom: nil, size: NSSize(width: 10, height: 12)),
            MenuBarGroupMemberInk(member: second, system: image(width: 10, height: 12), custom: nil, size: NSSize(width: 10, height: 12)),
        ]
        let composition = MenuBarGroupRenderer.compose(inks, gap: 0)
        XCTAssertEqual(composition?.size.width, 20)
        XCTAssertEqual(composition?.member(at: 10), second)
    }

    func testEmptyCompositionReturnsNil() {
        XCTAssertNil(MenuBarGroupRenderer.compose([], gap: 4))
    }

    private func image(width: CGFloat, height: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        return image
    }
}
