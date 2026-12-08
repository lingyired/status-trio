import Foundation

/// Convenience layer over `SettingsStore` for the list screen. All mutations go
/// through the store so persistence and validation stay in one place.
@MainActor
struct MenuBarInstancesListModel {
    let store: SettingsStore
    static let limit = MenuBarInstancesConfiguration.maximumInstances

    /// The text instances this page lists. Ring instances moved to the App
    /// Icon page and must never appear as row editors here.
    var instances: [MenuBarInstance] {
        store.menuBarInstances.instances.filter { !$0.content.isRing }
    }

    /// The ceiling is shared by every instance kind, so hidden ring rows still
    /// count even though they are not listed. The header shows this same total
    /// so the count and the disabled `+` agree.
    var totalCount: Int {
        store.menuBarInstances.instances.count
    }

    var canAdd: Bool {
        totalCount < Self.limit
    }

    /// Inserts a decoded/shared instance as a new item, assigning a fresh id so
    /// importing the same file twice cannot collide with the source instance.
    @discardableResult
    func importInstance(_ instance: MenuBarInstance) -> MenuBarInstance? {
        guard canAdd else { return nil }
        var imported = instance
        imported.id = UUID()
        imported.presetID = nil
        imported.nameOverride = nil
        store.updateMenuBarInstance(imported)
        return imported
    }

    func duplicate(id: UUID) {
        guard canAdd, let source = instances.first(where: { $0.id == id }) else { return }
        var copy = source
        copy.id = UUID()
        copy.presetID = nil
        copy.nameOverride = nil
        copy.name = source.name
        store.updateMenuBarInstance(copy)
    }

    func delete(id: UUID) {
        store.deleteMenuBarInstance(id: id)
    }

    func move(from source: Int, to destination: Int) {
        // `destination` is the `onMove` insertion index in the list as it was
        // before the removal, but the mapping below needs the index after the
        // item was removed. Moving down therefore shifts by one; moving up
        // already names the surviving row above.
        let insertion = destination > source ? destination - 1 : destination
        // Map the visible rows to the store's full array, so hidden ring rows
        // cannot shift a text row.
        var visible = instances
        guard visible.indices.contains(source) else { return }
        let moved = visible.remove(at: source)
        var all = store.menuBarInstances.instances
        guard let sourceIndex = all.firstIndex(where: { $0.id == moved.id }) else { return }
        all.remove(at: sourceIndex)

        let target = min(max(0, insertion), visible.count)
        let destinationIndex: Int
        if target < visible.count {
            let anchor = visible[target]
            destinationIndex = all.firstIndex(where: { $0.id == anchor.id }) ?? all.count
        } else if let last = visible.last,
                  let lastIndex = all.firstIndex(where: { $0.id == last.id }) {
            destinationIndex = lastIndex + 1
        } else {
            destinationIndex = all.count
        }
        store.moveMenuBarInstance(from: sourceIndex, to: destinationIndex)
    }

    @MainActor
    func restorePreset(id: UUID, localization: Localization) -> MenuBarInstance? {
        guard let source = instances.first(where: { $0.id == id }),
              let preset = MenuBarPreset.preset(for: source.presetID)
        else { return nil }
        let restored = preset.restoredInstance(source, localization: localization)
        store.updateMenuBarInstance(restored)
        return restored
    }

    @MainActor
    func restoreDefaultName(id: UUID, localization: Localization) -> MenuBarInstance? {
        guard var instance = instances.first(where: { $0.id == id }),
              let preset = MenuBarPreset.preset(for: instance.presetID)
        else { return nil }
        instance.nameOverride = nil
        instance.name = localization.string(preset.titleKey)
        store.updateMenuBarInstance(instance)
        return instance
    }

    func setEnabled(_ enabled: Bool, id: UUID) {
        guard var instance = instances.first(where: { $0.id == id }) else { return }
        instance.isEnabled = enabled
        store.updateMenuBarInstance(instance)
    }
}
