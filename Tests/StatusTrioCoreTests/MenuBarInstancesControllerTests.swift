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
        var autosaveName: String? {
            didSet { onAutosaveName?(autosaveName) }
        }
        var onAutosaveName: ((String?) -> Void)?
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
        var onAutosaveName: ((String?) -> Void)?
        func makeItem() -> MenuBarStatusItemHandle {
            let handle = FakeHandle()
            handle.onAutosaveName = onAutosaveName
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

    private func placementDefaults() throws -> (UserDefaults, String) {
        let suite = "menubar.instance-placement.tests.\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    private func positionKey(_ id: UUID) -> String {
        StatusItemPlacement.preferredPositionKey(for: MenuBarInstancePlacement.autosaveName(for: id))
    }

    func testNewTextInstanceSeedsOnlyWhenFirstShownAndRestoresUserPosition() throws {
        let (defaults, suite) = try placementDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let mainKey = StatusItemPlacement.preferredPositionKey(for: StatusItemPlacement.mainStatusItemAutosaveName)
        defaults.set(380.0, forKey: mainKey)
        let placement = MenuBarInstancePlacement(
            defaults: defaults, maximumPosition: { 2048 }, visibleMainItemWidth: { 54 }
        )
        let controller = MenuBarInstancesController(
            statusBar: FakeBar(), onUserRemoved: { _ in }, placement: placement
        )
        var item = instance(.cpuUsage, enabled: false)
        let key = positionKey(item.id)
        controller.sync(.init(instances: [item]))
        XCTAssertNil(defaults.object(forKey: key))

        item.isEnabled = true
        controller.sync(.init(instances: [item]), menuBarVisible: false)
        XCTAssertNil(defaults.object(forKey: key))
        controller.sync(.init(instances: [item]))
        XCTAssertEqual(defaults.double(forKey: key), 415)
        XCTAssertEqual(defaults.double(forKey: mainKey), 380)

        defaults.set(746.0, forKey: key) // Simulate AppKit saving a user drag.
        item.isEnabled = false
        controller.sync(.init(instances: [item]))
        defaults.removeObject(forKey: key) // AppKit may remove this while hidden.
        defaults.set(215.0, forKey: mainKey)
        item.isEnabled = true
        controller.sync(.init(instances: [item]))
        XCTAssertEqual(defaults.double(forKey: key), 746)
    }

    func testRingWaitsForFirstRasterAndUsesRightHandFallbackWithoutAnchor() throws {
        let (defaults, suite) = try placementDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let placement = MenuBarInstancePlacement(
            defaults: defaults, maximumPosition: { 2048 }, visibleMainItemWidth: { nil }
        )
        let controller = MenuBarInstancesController(
            statusBar: FakeBar(), onUserRemoved: { _ in }, placement: placement
        )
        let item = MenuBarInstance(content: .ring(IconLayerFields(settings: SettingsStore(defaults: defaults))))
        let key = positionKey(item.id)
        controller.sync(.init(instances: [item]))
        controller.update(id: item.id, renderState: .init(image: nil, width: 0))
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertFalse(try XCTUnwrap(controller.item(for: item.id)).isVisible)

        let image = NSImage(size: NSSize(width: 24, height: 24))
        controller.update(id: item.id, renderState: .init(image: image, width: 24))
        XCTAssertEqual(defaults.double(forKey: key), 200)
        XCTAssertTrue(try XCTUnwrap(controller.item(for: item.id)).isVisible)
    }

    func testUpgradeKeepsLegacyIDsAndExistingSystemPosition() throws {
        let (defaults, suite) = try placementDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let placement = MenuBarInstancePlacement(
            defaults: defaults, maximumPosition: { 2048 }, visibleMainItemWidth: { nil }
        )
        let old = instance(.cpuUsage)
        let saved = instance(.gpuUsage)
        let new = instance(.memoryUsage)
        defaults.set(720.0, forKey: positionKey(saved.id))
        placement.adoptExistingInstances([old.id])
        placement.adoptExistingInstances([old.id, new.id]) // Adoption is once per install.
        let controller = MenuBarInstancesController(
            statusBar: FakeBar(), onUserRemoved: { _ in }, placement: placement
        )
        controller.sync(.init(instances: [old, saved, new]))
        XCTAssertNil(defaults.object(forKey: positionKey(old.id)))
        XCTAssertEqual(defaults.double(forKey: positionKey(saved.id)), 720)
        XCTAssertEqual(defaults.double(forKey: positionKey(new.id)), 200)
    }

    func testRecreatedHandleRestoresHiddenSlotOverAppKitGeneratedPosition() throws {
        let (defaults, suite) = try placementDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let placement = MenuBarInstancePlacement(
            defaults: defaults, maximumPosition: { 2048 }, visibleMainItemWidth: { nil }
        )
        let bar = FakeBar()
        let controller = MenuBarInstancesController(
            statusBar: bar, onUserRemoved: { _ in }, placement: placement
        )
        let item = instance(.cpuUsage)
        let key = positionKey(item.id)
        controller.sync(.init(instances: [item]))
        defaults.set(746.0, forKey: key)
        var empty = item
        if case .lines(var lines) = empty.content {
            lines.top = nil
            lines.bottom = nil
            empty.content = .lines(lines)
        }
        controller.sync(.init(instances: [empty]))
        XCTAssertNil(controller.item(for: item.id))
        defaults.removeObject(forKey: key)
        bar.onAutosaveName = { _ in defaults.set(240.0, forKey: key) }

        controller.sync(.init(instances: [item]))
        XCTAssertEqual(bar.made.count, 2)
        XCTAssertEqual(bar.made.last?.visibilityHistory.first, false)
        XCTAssertEqual(defaults.double(forKey: key), 746)

        defaults.set(512.0, forKey: key)
        controller.sync(.init(instances: [item]))
        XCTAssertEqual(defaults.double(forKey: key), 512)
    }
}
