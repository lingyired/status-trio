import Foundation

/// Convenience layer over `SettingsStore` for the list screen. All mutations go
/// through the store so persistence and validation stay in one place.
@MainActor
struct MenuBarInstancesListModel {
    let store: SettingsStore
    static let limit = MenuBarInstancesConfiguration.maximumInstances

    var instances: [MenuBarInstance] { store.menuBarInstances.instances }
    var canAdd: Bool { instances.count < Self.limit }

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
        store.moveMenuBarInstance(from: source, to: destination)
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
