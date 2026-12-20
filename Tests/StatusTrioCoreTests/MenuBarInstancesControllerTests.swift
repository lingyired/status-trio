import AppKit
import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarInstancesControllerTests: XCTestCase {
    @MainActor
    final class FakeHandle: MenuBarStatusItemHandle {
        var length: CGFloat = 0
        var isVisible = true {
            didSet { visibilityHistory.append(isVisible) }
        }
        private(set) var visibilityHistory: [Bool] = []
        var autosaveName: String?
        var hasRemovalBehavior = false
        var image: NSImage? {
            didSet {
                if image !== oldValue { imageAssignmentCount += 1 }
            }
        }
        private(set) var imageAssignmentCount = 0
        var button: NSStatusBarButton? { nil }
        var onVisibilityChange: ((Bool) -> Void)?

        func resetVisibilityHistory() {
            visibilityHistory.removeAll()
        }
    }

    @MainActor
    final class FakeBar: MenuBarStatusBarProviding {
        var made: [FakeHandle] = []
        func makeItem() -> MenuBarStatusItemHandle {
            let handle = FakeHandle()
            made.append(handle)
            return handle
        }
    }

    private var removed: [UUID] = []

    private func makeController() -> (MenuBarInstancesController, FakeBar) {
        let bar = FakeBar()
        removed = []
        let controller = MenuBarInstancesController(statusBar: bar, onUserRemoved: { [weak self] id in
            self?.removed.append(id)
        })
        return (controller, bar)
    }

    private func instance(_ metric: MenuBarMetricID, enabled: Bool = true) -> MenuBarInstance {
        MenuBarInstance(isEnabled: enabled, top: MenuBarLine(segments: [.metric(metric)]))
    }

    private func ringInstance(enabled: Bool = true) -> MenuBarInstance {
        MenuBarInstance(
            name: "Ring",
            isEnabled: enabled,
            content: .ring(.classic)
        )
    }

    func testCreateOneItemPerDisplayableInstance() {
        let (controller, _) = makeController()
        controller.sync(MenuBarInstancesConfiguration(instances: [instance(.cpuUsage), instance(.gpuUsage)]))
        XCTAssertEqual(controller.itemIDs.count, 2)
    }

    func testRepairDetachedItemsReaddsVisibleItemsWithoutWindow() {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        guard let handle = controller.item(for: a.id) as? FakeHandle else {
            return XCTFail("expected a fake handle")
        }
        handle.resetVisibilityHistory()

        controller.repairDetachedItems()

        XCTAssertEqual(
            handle.visibilityHistory,
            [false, true],
            "a detached status item should be hidden and re-added"
        )
    }

    func testAutosaveNamePerInstance() {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        XCTAssertEqual(controller.item(for: a.id)?.autosaveName, "statusTrio.menuBarInstance.\(a.id.uuidString)")
    }

    func testDefaultGroupReusesMainItemWithoutCreatingAnother() {
        let bar = FakeBar()
        let mainItem = FakeHandle()
        mainItem.autosaveName = StatusItemPlacement.mainStatusItemAutosaveName
        var defaultVisibility: [Bool] = []
        let controller = MenuBarInstancesController(
            statusBar: bar,
            onUserRemoved: { _ in },
            defaultGroupItem: mainItem,
            setDefaultGroupVisible: { defaultVisibility.append($0) }
        )
        let groups = MenuBarGroupsConfiguration(groups: [.defaultGroup])
            .validated()
            .config

        controller.sync(MenuBarInstancesConfiguration.empty, groups: groups)

        XCTAssertTrue(bar.made.isEmpty, "the default group must not create a second status item")
        XCTAssertTrue(controller.groupItem(for: MenuBarGroup.defaultID) === mainItem)
        XCTAssertEqual(mainItem.autosaveName, StatusItemPlacement.mainStatusItemAutosaveName)
        XCTAssertEqual(defaultVisibility.last, true)

        controller.updateGroup(
            id: MenuBarGroup.defaultID,
            renderState: MenuBarRenderState(image: nil, width: 0)
        )
        XCTAssertEqual(defaultVisibility.last, false)

        controller.updateGroup(
            id: MenuBarGroup.defaultID,
            renderState: MenuBarRenderState(
                image: NSImage(size: NSSize(width: 20, height: 20)),
                width: 20
            )
        )
        XCTAssertEqual(defaultVisibility.last, true)

        defaultVisibility.removeAll()
        controller.repairDetachedItems()
        XCTAssertTrue(
            defaultVisibility.isEmpty,
            "the controller that owns the original item runs its wake repair"
        )
    }

    func testRemovalBehaviorEnabled() {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        XCTAssertTrue(controller.item(for: a.id)?.hasRemovalBehavior ?? false)
    }

    func testLengthMatchesRenderState() {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        controller.update(id: a.id, renderState: MenuBarRenderState(image: nil, width: 57))
        XCTAssertEqual(controller.item(for: a.id)?.length, 57)
    }

    func testRepeatedStableFootprintDoesNotReassignStatusItemImage() throws {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        let footprint = NSImage(size: NSSize(width: 57, height: 24))
        controller.update(id: a.id, renderState: MenuBarRenderState(image: footprint, width: 57))
        let handle = try XCTUnwrap(controller.item(for: a.id) as? FakeHandle)
        XCTAssertEqual(handle.imageAssignmentCount, 1)

        // Content updates keep the same footprint object; reassigning it would
        // make AppKit redraw its menu-bar replicant snapshot for no visual gain.
        controller.update(id: a.id, renderState: MenuBarRenderState(image: footprint, width: 57))
        XCTAssertEqual(handle.imageAssignmentCount, 1)
    }

    func testDisableOnlyHidesNotRemoves() {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage, enabled: true)
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        var disabled = a
        disabled.isEnabled = false
        controller.sync(MenuBarInstancesConfiguration(instances: [disabled]))
        XCTAssertTrue(controller.itemIDs.contains(a.id))
        XCTAssertEqual(controller.item(for: a.id)?.isVisible, false)
    }

    func testVisibilitySwitchesHideOnlyTheirInstanceKindAndKeepBothItemsAlive() {
        let (controller, _) = makeController()
        let text = instance(.cpuUsage)
        let ring = ringInstance()
        let configuration = MenuBarInstancesConfiguration(instances: [text, ring])
        controller.sync(
            configuration,
            visibility: AppIconVisibility(
                showsDockIcon: false,
                showsMenuBarIcons: true,
                showsMenuBarTextInstances: true
            )
        )
        controller.update(
            id: ring.id,
            renderState: MenuBarRenderState(
                image: NSImage(size: NSSize(width: 20, height: 20)),
                width: 20
            )
        )
        XCTAssertTrue(controller.item(for: text.id)?.isVisible == true)
        XCTAssertTrue(controller.item(for: ring.id)?.isVisible == true)

        controller.sync(
            configuration,
            visibility: AppIconVisibility(
                showsDockIcon: false,
                showsMenuBarIcons: false,
                showsMenuBarTextInstances: true
            )
        )
        XCTAssertTrue(controller.item(for: text.id)?.isVisible == true)
        XCTAssertTrue(controller.item(for: ring.id)?.isVisible == false)
        XCTAssertEqual(controller.itemIDs.count, 2, "hiding a kind must not delete its saved slot")

        controller.sync(
            configuration,
            visibility: AppIconVisibility(
                showsDockIcon: false,
                showsMenuBarIcons: true,
                showsMenuBarTextInstances: false
            )
        )
        XCTAssertTrue(controller.item(for: text.id)?.isVisible == false)
        XCTAssertTrue(controller.item(for: ring.id)?.isVisible == true)
        XCTAssertEqual(controller.itemIDs.count, 2)
    }

    func testProgrammaticVisibleDoesNotCallOnUserRemoved() {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        var disabled = a
        disabled.isEnabled = false
        controller.sync(MenuBarInstancesConfiguration(instances: [disabled]))
        XCTAssertTrue(removed.isEmpty)
    }

    func testExternalVisibleFalseCallsOnUserRemovedOnce() {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        // A user drag flips the item before KVO reports it; the report then
        // matches the handle's current value and is judged normally.
        controller.item(for: a.id)?.isVisible = false
        controller.notifyExternalVisibilityChange(id: a.id, newVisible: false)
        XCTAssertEqual(removed, [a.id])
    }

    func testStaleExternalReportIsIgnored() {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        XCTAssertTrue(controller.item(for: a.id)?.isVisible == true)
        // A delayed report that no longer matches the handle describes a state
        // the item already left (our own hide-then-show); it is not a removal.
        controller.notifyExternalVisibilityChange(id: a.id, newVisible: false)
        XCTAssertTrue(removed.isEmpty)
    }

    func testDeletingInstanceRemovesItem() {
        let (controller, _) = makeController()
        let a = instance(.cpuUsage)
        let b = instance(.gpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a, b]))
        controller.sync(MenuBarInstancesConfiguration(instances: [b]))
        XCTAssertFalse(controller.itemIDs.contains(a.id))
        XCTAssertTrue(controller.itemIDs.contains(b.id))
    }

    func testDeletingInstancePurgesAutosaveState() {
        let bar = FakeBar()
        var purged: [UUID] = []
        let controller = MenuBarInstancesController(
            statusBar: bar,
            onUserRemoved: { _ in },
            purgeAutosaveState: { purged.append($0) }
        )
        let a = instance(.cpuUsage)
        let b = instance(.gpuUsage)
        controller.sync(MenuBarInstancesConfiguration(instances: [a, b]))
        controller.sync(MenuBarInstancesConfiguration(instances: [b]))
        XCTAssertEqual(purged, [a.id])
    }

    func testEmptiedInstanceKeepsAutosaveState() {
        let bar = FakeBar()
        var purged: [UUID] = []
        let controller = MenuBarInstancesController(
            statusBar: bar,
            onUserRemoved: { _ in },
            purgeAutosaveState: { purged.append($0) }
        )
        var a = instance(.cpuUsage)
        if case .lines(var lines) = a.content {
            lines.top = nil
            lines.bottom = nil
            a.content = .lines(lines)
        }
        controller.sync(MenuBarInstancesConfiguration(instances: [a]))
        // Still configured, just not displayable: the saved position must
        // survive so refilling the lines restores the item where it was.
        XCTAssertTrue(purged.isEmpty)
    }

    func testZeroWidthGroupIsHiddenUntilItHasRenderableContent() {
        let (controller, _) = makeController()
        let instance = instance(.cpuUsage)
        let group = MenuBarGroup(
            name: "Group",
            members: [.instance(instance.id)]
        )
        let groups = MenuBarGroupsConfiguration(groups: [group])

        controller.sync(
            MenuBarInstancesConfiguration(instances: [instance]),
            groups: groups
        )
        XCTAssertTrue(controller.groupItem(for: group.id)?.isVisible == true)

        controller.updateGroup(
            id: group.id,
            renderState: MenuBarRenderState(image: nil, width: 0)
        )
        XCTAssertFalse(controller.groupItem(for: group.id)?.isVisible == true)

        controller.updateGroup(
            id: group.id,
            renderState: MenuBarRenderState(image: NSImage(size: NSSize(width: 10, height: 10)), width: 10)
        )
        XCTAssertTrue(controller.groupItem(for: group.id)?.isVisible == true)
    }

    func testAutosaveCleanerRemovesMarkerKeysOnly() {
        let suite = "menubar.autosave.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let id = UUID()
        let marker = "statusTrio.menuBarInstance.\(id.uuidString)"
        let otherKey = "NSStatusItem Preferred Position statusTrio.menuBarInstance.\(UUID().uuidString)"
        defaults.set(120.0, forKey: "NSStatusItem Preferred Position \(marker)")
        defaults.set(true, forKey: "NSStatusItem VisibleCC Item-\(marker)")
        defaults.set(50.0, forKey: otherKey)
        defaults.set(1, forKey: "UnrelatedKey")

        MenuBarInstanceAutosaveCleaner.purge(instanceID: id, defaults: defaults)

        XCTAssertNil(defaults.object(forKey: "NSStatusItem Preferred Position \(marker)"))
        XCTAssertNil(defaults.object(forKey: "NSStatusItem VisibleCC Item-\(marker)"))
        XCTAssertNotNil(defaults.object(forKey: otherKey))
        XCTAssertNotNil(defaults.object(forKey: "UnrelatedKey"))
    }
}
