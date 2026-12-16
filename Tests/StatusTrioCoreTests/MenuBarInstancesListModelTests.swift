import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarInstancesListModelTests: XCTestCase {
    private func scratchStore() -> SettingsStore {
        let suite = "menubar.list.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return SettingsStore(defaults: defaults)
    }

    private func makeLocalization(_ language: String = "zh-Hans") -> Localization {
        let suite = "menubar.list.localization.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return Localization(defaults: defaults, preferredLanguages: [language])
    }

    private func contents(_ instance: MenuBarInstance) -> [MenuBarElementContent] {
        instance.content.lines?.top?.elements.map(\.content) ?? []
    }

    private func ordinary(_ preset: MenuBarPreset) -> MenuBarInstance {
        preset.makeInstance()
    }

    func testPresetCatalogUsesUserTemplates() {
        XCTAssertEqual(MenuBarPreset.allCases.count, 9)
        for preset in MenuBarPreset.allCases {
            let instance = preset.makeInstance()
            XCTAssertNotNil(instance.content.lines?.top)
            XCTAssertFalse(instance.name.isEmpty)
        }
    }

    func testCanAddFalseAt20() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        for _ in 0..<20 {
            store.updateMenuBarInstance(ordinary(.cpu))
        }
        XCTAssertFalse(model.canAdd)
        XCTAssertEqual(model.totalCount, 20)
        XCTAssertEqual(store.menuBarInstances.instances.count, 20)
    }

    func testDuplicateNewID() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        let original = ordinary(.memory)
        store.updateMenuBarInstance(original)
        model.duplicate(id: original.id)
        XCTAssertEqual(store.menuBarInstances.instances.count, 2)
        XCTAssertNotEqual(store.menuBarInstances.instances[1].id, original.id)
        XCTAssertEqual(contents(store.menuBarInstances.instances[1]), contents(original))
    }

    func testDuplicateBuiltInBecomesOrdinary() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        let builtIn = MenuBarPreset.memory.makeBuiltIn(localization: makeLocalization())
        store.updateMenuBarInstance(builtIn)
        model.duplicate(id: builtIn.id)

        let copy = store.menuBarInstances.instances[1]
        XCTAssertNil(copy.presetID)
        XCTAssertFalse(copy.isBuiltInPreset)
        model.delete(id: copy.id)
        XCTAssertEqual(store.menuBarInstances.instances.count, 1)
    }

    func testBuiltInCannotBeDeleted() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        let builtIn = MenuBarPreset.network.makeBuiltIn(localization: makeLocalization())
        store.updateMenuBarInstance(builtIn)
        model.delete(id: builtIn.id)
        XCTAssertEqual(store.menuBarInstances.instances.count, 1)
    }

    func testImportClearsBuiltInMetadata() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        let imported = MenuBarPreset.cpu.makeBuiltIn(localization: makeLocalization())
        let result = model.importInstance(imported)
        XCTAssertNotNil(result)
        XCTAssertNil(result?.presetID)
        XCTAssertNil(result?.nameOverride)
    }

    func testRestorePresetKeepsIdentityAndEnabledState() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        let localization = makeLocalization()
        var builtIn = MenuBarPreset.cpu.makeBuiltIn(localization: localization)
        builtIn.isEnabled = false
        builtIn.nameOverride = "My CPU"
        if case .lines(var lines) = builtIn.content {
            lines.top = MenuBarLine(elements: [MenuBarElement(content: .text("changed"))])
            builtIn.content = .lines(lines)
        }
        store.updateMenuBarInstance(builtIn)

        let restored = model.restorePreset(id: builtIn.id, localization: localization)
        XCTAssertEqual(restored?.id, builtIn.id)
        XCTAssertEqual(restored?.isEnabled, false)
        XCTAssertEqual(restored?.nameOverride, nil)
        XCTAssertEqual(restored?.presetID, MenuBarPreset.cpu.rawValue)
        XCTAssertEqual(restored?.name, localization.string(.menuBarPresetCPU))
        XCTAssertEqual(restored?.content.lines?.top?.elements.map(\.content), [.text("CPU ")])
    }

    func testRestoreDefaultNameClearsOnlyOverride() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        let localization = makeLocalization()
        var builtIn = MenuBarPreset.fan.makeBuiltIn(localization: localization)
        builtIn.nameOverride = "My fan"
        store.updateMenuBarInstance(builtIn)

        let restored = model.restoreDefaultName(id: builtIn.id, localization: localization)
        XCTAssertNil(restored?.nameOverride)
        XCTAssertEqual(restored?.name, localization.string(.menuBarPresetFan))
        XCTAssertEqual(restored?.presetID, builtIn.presetID)
    }

    func testRingInstancesAreHiddenAndDoNotShiftTextReordering() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        let first = ordinary(.cpu)
        let ring = MenuBarInstance(
            name: "Ring",
            content: .ring(IconLayerFields(settings: store))
        )
        let second = ordinary(.memory)
        for instance in [first, ring, second] {
            store.updateMenuBarInstance(instance)
        }

        XCTAssertEqual(model.instances.map(\.id), [first.id, second.id])
        XCTAssertTrue(model.canAdd, "a hidden ring still counts only toward the shared ceiling")
        XCTAssertEqual(model.totalCount, 3, "the header count includes the hidden ring row")

        model.move(from: 0, to: 2)
        XCTAssertEqual(
            store.menuBarInstances.instances.map(\.id),
            [ring.id, second.id, first.id],
            "moving the first text row past the last one keeps the ring in place"
        )
    }

    func testMoveDownByOneUsesThePreRemovalDestination() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        let first = ordinary(.cpu)
        let second = ordinary(.memory)
        let third = ordinary(.disk)
        for instance in [first, second, third] {
            store.updateMenuBarInstance(instance)
        }

        // `onMove` reports the insertion index before the item is removed, so
        // one step down from the first row is destination 2, not 1.
        model.move(from: 0, to: 2)
        XCTAssertEqual(
            store.menuBarInstances.instances.map(\.id),
            [second.id, first.id, third.id]
        )

        model.move(from: 1, to: 3)
        XCTAssertEqual(
            store.menuBarInstances.instances.map(\.id),
            [second.id, third.id, first.id]
        )
    }

    func testDeleteAndMovePersist() {
        let store = scratchStore()
        let model = MenuBarInstancesListModel(store: store)
        let a = ordinary(.cpu)
        let b = ordinary(.memory)
        store.updateMenuBarInstance(a)
        store.updateMenuBarInstance(b)
        let firstID = store.menuBarInstances.instances[0].id
        model.move(from: 0, to: 2)
        XCTAssertEqual(store.menuBarInstances.instances[1].id, firstID)
        model.delete(id: a.id)
        XCTAssertEqual(store.menuBarInstances.instances.count, 1)
    }
}
