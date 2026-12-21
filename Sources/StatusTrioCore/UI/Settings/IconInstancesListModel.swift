import Combine
import Foundation

/// Stable identity for one row of the App Icon list.
///
/// The main icon is a synthesized row: it is always first, it has no
/// `MenuBarInstance`, and it cannot be renamed, disabled or deleted. Keeping
/// that distinct from an instance id stops a missing instance from ever being
/// mistaken for the main row.
enum IconInstanceRowID: Hashable, Sendable {
    case main
    case instance(UUID)
}

/// One selectable row: the main icon or one `.ring` menu-bar instance.
enum IconInstanceRow: Identifiable, Sendable {
    case main
    case instance(MenuBarInstance)

    var id: IconInstanceRowID {
        switch self {
        case .main: return .main
        case .instance(let instance): return .instance(instance.id)
        }
    }

    var instance: MenuBarInstance? {
        switch self {
        case .main: return nil
        case .instance(let instance): return instance
        }
    }

    var isMain: Bool {
        if case .main = self { return true }
        return false
    }
}

/// The list model for the App Icon page.
///
/// It is a thin, testable projection over `SettingsStore`: every mutation goes
/// through the store's existing instance APIs, so persistence, validation and
/// the 20-instance ceiling stay in one place. Only `.ring` instances appear
/// here; the text instances keep their own Menu Bar Text Layout page.
@MainActor
final class IconInstancesListModel: ObservableObject {
    let store: SettingsStore
    private var localization: Localization

    static let limit = MenuBarInstancesConfiguration.maximumInstances

    /// The selected row. Adding or deleting adjusts it so the page always has
    /// an editor to show.
    @Published var selection: IconInstanceRowID = .main

    init(store: SettingsStore, localization: Localization) {
        self.store = store
        self.localization = localization
    }

    // MARK: - Import / export

    /// Only ring instances travel through the App Icon page; text instances
    /// keep their own document on the Menu Bar Text Layout page.
    var ringInstancesForExport: [MenuBarInstance] {
        store.menuBarInstances.instances.filter { $0.content.isRing }
    }

    struct ImportOutcome: Equatable {
        var importedIDs: [UUID] = []
        var rejectedKindCount = 0
        var overLimitCount = 0
        var duplicateCount = 0

        var isEmpty: Bool { importedIDs.isEmpty }
    }

    /// Appends the ring instances of a decoded document.
    ///
    /// Text instances are rejected: this page never owns them. Duplicate ids are
    /// skipped, the shared 20-instance ceiling still applies, and the first
    /// accepted instance becomes the selected row so the import is visible.
    func importRingInstances(_ decoded: [MenuBarInstance]) -> ImportOutcome {
        var outcome = ImportOutcome()
        var remaining = max(0, Self.limit - store.menuBarInstances.instances.count)
        var knownIDs = Set(store.menuBarInstances.instances.map(\.id))

        for instance in decoded {
            guard instance.content.isRing else {
                outcome.rejectedKindCount += 1
                continue
            }
            guard knownIDs.insert(instance.id).inserted else {
                outcome.duplicateCount += 1
                continue
            }
            guard remaining > 0 else {
                outcome.overLimitCount += 1
                continue
            }
            // Imported rings are ordinary instances, even when the exported
            // source was a built-in preset: importing must not create a second
            // undeletable built-in or inherit its name override.
            var imported = instance
            imported.presetID = nil
            imported.nameOverride = nil
            store.updateMenuBarInstance(imported)
            outcome.importedIDs.append(instance.id)
            remaining -= 1
        }

        if let first = outcome.importedIDs.first {
            selection = .instance(first)
        }
        return outcome
    }

    /// Adopts a new interface language for the default "Ring N" name. The list
    /// itself re-renders through the page's observed localization; this keeps
    /// the next added instance in step with it.
    func updateLocalization(_ localization: Localization) {
        self.localization = localization
    }

    // MARK: - Rows

    /// The main icon first, then the ring instances in their stored order.
    var rows: [IconInstanceRow] {
        [.main] + ringInstances.map { .instance($0) }
    }

    var ringInstances: [MenuBarInstance] {
        store.menuBarInstances.instances.filter { $0.content.isRing }
    }

    /// The total instance count counts text rows too: the ceiling is shared,
    /// and a text row must not be silently evicted by a new ring.
    var canAdd: Bool {
        store.menuBarInstances.instances.count < Self.limit
    }

    var selectedInstance: MenuBarInstance? {
        instance(for: selection)
    }

    func instance(for id: IconInstanceRowID) -> MenuBarInstance? {
        guard case .instance(let uuid) = id else { return nil }
        return store.menuBarInstances.instances.first {
            $0.id == uuid && $0.content.isRing
        }
    }

    /// Selects the row a preview-strip thumbnail stands for.
    ///
    /// The strip identifies the synthesized main icon with
    /// `IconPreviewItem.mainIconID`; every other identity is a ring instance
    /// id. The strip's tap action routes through here, so the mapping between
    /// a thumbnail and a list row is one testable step. An id that no longer
    /// has a ring row (a deleted instance, a stale callback) is ignored rather
    /// than selecting an editor-less row.
    func selectPreviewIcon(id: UUID) {
        if id == IconPreviewItem.mainIconID {
            selection = .main
        } else if instance(for: .instance(id)) != nil {
            selection = .instance(id)
        }
    }

    // MARK: - Reorder

    /// Reorders one ring row using `onMove` coordinates in `rows`, where row 0
    /// is the synthesized main icon.
    ///
    /// The main icon never moves: it owns the primary status item, so a ring
    /// dragged above it becomes the first ring instead of rewriting which item
    /// is the main one. Only ring rows are written back, and text instances
    /// keep their relative order, so this page cannot disturb the Menu Bar
    /// Layout page's rows.
    func move(from source: Int, to destination: Int) {
        let rings = ringInstances
        let ringSource = source - 1
        guard source > 0, rings.indices.contains(ringSource) else { return }
        // `destination` is the `onMove` insertion index in the list as it was
        // before the removal, but the mapping below needs the index after the
        // row was removed. Moving down therefore shifts by one; moving up
        // already names the surviving row above.
        let insertion = destination > source ? destination - 1 : destination
        let ringTarget = min(max(0, insertion - 1), rings.count - 1)
        guard ringTarget != ringSource else { return }

        var reordered = rings
        let moved = reordered.remove(at: ringSource)
        reordered.insert(moved, at: ringTarget)

        // Map the visible ring rows to the store's full array, so hidden text
        // rows cannot shift a ring.
        var all = store.menuBarInstances.instances
        guard let sourceIndex = all.firstIndex(where: { $0.id == moved.id }) else { return }
        all.remove(at: sourceIndex)

        // Anchor on the ring that now follows the moved one, else on the one
        // before it, so text rows between rings keep their relative order.
        let successor = ringTarget + 1 < reordered.count ? reordered[ringTarget + 1] : nil
        let predecessor = successor == nil ? reordered[ringTarget - 1] : nil
        let destinationIndex: Int
        if let successor, let index = all.firstIndex(where: { $0.id == successor.id }) {
            destinationIndex = index
        } else if let predecessor, let index = all.firstIndex(where: { $0.id == predecessor.id }) {
            destinationIndex = index + 1
        } else {
            return
        }
        store.moveMenuBarInstance(from: sourceIndex, to: destinationIndex)
    }

    // MARK: - Mutations

    /// Creates a ring from the current main icon's layers, selects it, and
    /// returns its id. Returns `nil` when the shared 20-instance ceiling is
    /// already reached.
    @discardableResult
    func addRingInstance() -> UUID? {
        guard canAdd else { return nil }
        let instance = MenuBarInstance(
            name: nextRingName(),
            content: .ring(IconLayerFields(settings: store))
        )
        store.updateMenuBarInstance(instance)
        selection = .instance(instance.id)
        return instance.id
    }

    /// Copies one complete ring instance into a new ordinary one (new id and
    /// name, no preset identity), preserving its layers and interaction state.
    /// Refused at the ceiling so the button and the model agree on what is possible.
    @discardableResult
    func duplicate(_ id: IconInstanceRowID) -> UUID? {
        guard canAdd, let source = instance(for: id), source.content.ring != nil else {
            return nil
        }
        // Copy the whole instance, not only its layers: duplicated built-ins
        // keep their click/hover/right-click actions, detail presentation and
        // switch state, then become an ordinary deletable copy. This matches
        // the text-instance page's duplicate semantics.
        var copy = source
        copy.id = UUID()
        copy.presetID = nil
        copy.nameOverride = nil
        copy.name = nextRingName()
        store.updateMenuBarInstance(copy)
        selection = .instance(copy.id)
        return copy.id
    }

    /// Deletes one ring and selects the row that takes its place: the next one,
    /// else the previous one, else the main icon.
    func delete(_ id: IconInstanceRowID) {
        guard case .instance(let uuid) = id, let instance = instance(for: id) else { return }
        let index = ringInstances.firstIndex(where: { $0.id == instance.id }) ?? 0
        let countBefore = store.menuBarInstances.instances.count
        store.deleteMenuBarInstance(id: uuid)
        guard store.menuBarInstances.instances.count < countBefore else { return }

        let remaining = rows
        if selection == id {
            // `rows` starts with the main row, so the deleted ring's successor
            // sits one slot after its index in `ringInstances`.
            let nextIndex = min(index + 1, remaining.count - 1)
            selection = remaining[max(0, nextIndex)].id
        }
    }

    /// Renames one ring. The main row has no stored name, and a blank name is
    /// ignored instead of producing an unnamed row. A built-in keeps the
    /// override only when the new name differs from its localized default.
    func rename(_ id: IconInstanceRowID, to name: String) {
        guard var instance = instance(for: id) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentName = instance.isBuiltInPreset
            ? MenuBarInstanceNaming.displayName(for: instance, localization: localization)
            : instance.name
        guard !trimmed.isEmpty, trimmed != currentName else { return }
        if instance.isBuiltInPreset {
            let defaultName = MenuBarInstanceNaming.defaultName(
                for: instance, localization: localization
            )
            instance.nameOverride = trimmed == defaultName ? nil : trimmed
        } else {
            instance.nameOverride = nil
        }
        instance.name = trimmed
        store.updateMenuBarInstance(instance)
    }

    /// Restores a built-in ring's template content and default name while
    /// keeping its id, position and enabled state. Ordinary rings and unknown
    /// future preset ids are refused.
    @MainActor
    @discardableResult
    func restorePreset(id: IconInstanceRowID) -> MenuBarInstance? {
        guard let source = instance(for: id),
              let preset = IconInstancePreset.preset(for: source.presetID)
        else { return nil }
        let restored = preset.restoredInstance(source, localization: localization)
        store.updateMenuBarInstance(restored)
        return restored
    }

    /// Clears only a built-in's custom name, leaving its edited appearance and
    /// switch untouched.
    @MainActor
    @discardableResult
    func restoreDefaultName(id: IconInstanceRowID) -> MenuBarInstance? {
        guard var instance = instance(for: id),
              let preset = IconInstancePreset.preset(for: instance.presetID)
        else { return nil }
        instance.nameOverride = nil
        instance.name = localization.string(preset.titleKey)
        store.updateMenuBarInstance(instance)
        return instance
    }

    /// Writes the row's switch straight to the store, preserving every other
    /// field of the instance.
    func setEnabled(_ id: IconInstanceRowID, _ enabled: Bool) {
        guard var instance = instance(for: id), instance.isEnabled != enabled else { return }
        instance.isEnabled = enabled
        store.updateMenuBarInstance(instance)
    }

    /// Pulls the selection back to a row that still exists after an external
    /// write (delete, import, normalization). Selecting the main icon is always
    /// valid, so this cannot leave an empty editor.
    func synchronizeSelection() {
        if case .instance = selection, selectedInstance == nil {
            selection = .main
        }
    }

    // MARK: - Naming

    /// "Ring N" in the UI language, picking the first number that is not
    /// already used so deleting and adding again does not produce duplicates.
    private func nextRingName() -> String {
        let used = Set(ringInstances.map(\.name))
        var number = 1
        while used.contains(localization.format(.settingsAppIconRingName, number)) {
            number += 1
        }
        return localization.format(.settingsAppIconRingName, number)
    }
}

/// One row's one-line summary: the arc's own source name, or "Disabled".
///
/// The key is exposed separately from the text so the row and its tests agree
/// on which localized string is used instead of matching English copy.
@MainActor
enum IconInstanceRowSummary {
    static func key(isEnabled: Bool, outerRingContent: OuterRingContent) -> LocalizationKey {
        guard isEnabled else { return .settingsAppIconRowDisabled }
        switch outerRingContent {
        case .systemBattery: return .settingsRingContentSystemBattery
        case .airPodsBattery: return .settingsRingContentAirPodsBattery
        case .hardwareMonitor: return .settingsRingContentHardwareMonitor
        }
    }

    static func text(
        for instance: MenuBarInstance,
        localization: Localization
    ) -> String {
        text(
            isEnabled: instance.isEnabled,
            outerRingContent: instance.content.ring?.outerRingContent ?? .systemBattery,
            localization: localization
        )
    }

    static func text(
        isEnabled: Bool,
        outerRingContent: OuterRingContent,
        localization: Localization
    ) -> String {
        localization.string(key(isEnabled: isEnabled, outerRingContent: outerRingContent))
    }
}
