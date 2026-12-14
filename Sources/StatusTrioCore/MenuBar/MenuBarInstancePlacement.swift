import Foundation

/// App-local, per-device placement for the menu bar. Not part of exported presets.
@MainActor
struct MenuBarInstancePlacement {
    let defaults: UserDefaults
    let maximumPosition: () -> Double
    let visibleMainItemWidth: () -> Double?

    private static let adoptedExistingInstancesKey = "statusTrio.menuBarInstancePlacement.adoptedExisting"

    nonisolated static func autosaveName(for id: UUID) -> String {
        "statusTrio.menuBarInstance.\(id.uuidString)"
    }

    /// Pre-feature UUIDs can have no AppKit key even if previously positioned.
    /// Adopt them before built-ins are seeded so an upgrade doesn't reorder them.
    func adoptExistingInstances(_ ids: [UUID]) {
        guard !defaults.bool(forKey: Self.adoptedExistingInstancesKey) else { return }
        for id in ids { markPlaced(id) }
        defaults.set(true, forKey: Self.adoptedExistingInstancesKey)
    }

    /// Called before AppKit can generate a position for a newly registered item.
    func shouldStartHidden(_ id: UUID) -> Bool {
        // Recreated handles also wait until we can restore their last hidden slot.
        if savedPosition(for: cacheKey(id)) != nil { return true }
        guard !defaults.bool(forKey: placedKey(id)) else { return false }
        if savedPosition(for: positionKey(id)) != nil {
            markPlaced(id)
            return false
        }
        return true
    }

    func prepareToShow(_ id: UUID) {
        let key = positionKey(id)
        if !defaults.bool(forKey: placedKey(id)) {
            let maximum = maximumPosition()
            let mainKey = StatusItemPlacement.preferredPositionKey(
                for: StatusItemPlacement.mainStatusItemAutosaveName
            )
            let target: Double
            if let width = visibleMainItemWidth(), width.isFinite, width > 1,
               let mainPosition = savedPosition(for: mainKey),
               let left = StatusItemPlacement.validPosition(
                   mainPosition + width / 2 + 8, maximumPosition: maximum
               ) {
                // Preferred positions increase leftward. Nudge past the main item's
                // center, not a whole extra slot; actual order remains AppKit's.
                target = left
            } else {
                target = StatusItemPlacement.defaultMainStatusItemPosition
            }
            defaults.set(target, forKey: key)
            markPlaced(id)
        } else if let cached = savedPosition(for: cacheKey(id)) {
            // Naming a recreated handle may already generate a default key.
            // The cache is a one-shot snapshot of an actual hide, so it wins
            // over that key, but must not override future user moves.
            defaults.set(cached, forKey: key)
            defaults.removeObject(forKey: cacheKey(id))
        }
    }

    func rememberBeforeHiding(_ id: UUID) {
        guard defaults.bool(forKey: placedKey(id)),
              let saved = savedPosition(for: positionKey(id)) else { return }
        defaults.set(saved, forKey: cacheKey(id))
    }

    private func savedPosition(for key: String) -> Double? {
        StatusItemPlacement.validPosition(defaults.object(forKey: key), maximumPosition: maximumPosition())
    }

    private func markPlaced(_ id: UUID) {
        defaults.set(true, forKey: placedKey(id))
    }

    private func positionKey(_ id: UUID) -> String {
        StatusItemPlacement.preferredPositionKey(for: Self.autosaveName(for: id))
    }

    private func placedKey(_ id: UUID) -> String { Self.autosaveName(for: id) + ".initialPlacementComplete" }
    private func cacheKey(_ id: UUID) -> String { Self.autosaveName(for: id) + ".cachedPreferredPosition" }
}
