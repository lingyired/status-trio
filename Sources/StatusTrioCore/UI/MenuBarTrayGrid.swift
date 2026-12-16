/// The tray has one cell per app switch, even if both the app and its
/// helper publish status items. Keep the chosen provider intact for clicks.
struct MenuBarTrayGrid {
    static let columnCount = 5
    private static let collapsedLimit = columnCount * 2

    let items: [MenuBarTrayItem]

    init(_ candidates: [MenuBarTrayItem], switchID: (MenuBarTrayItem) -> String?) {
        var slots: [String: Int] = [:]
        var unique: [MenuBarTrayItem] = []
        for candidate in candidates {
            guard let id = switchID(candidate), !id.isEmpty else {
                unique.append(candidate)
                continue
            }
            guard let slot = slots[id] else {
                slots[id] = unique.count
                unique.append(candidate)
                continue
            }
            // Prefer a positioned menu item over a placeholder, then the
            // host over a helper. Never move the application's original slot.
            let current = unique[slot].owner
            let next = candidate.owner
            if current?.hasPosition != next?.hasPosition {
                if next?.hasPosition == true { unique[slot] = candidate }
            } else if next?.bundleIdentifier == id && current?.bundleIdentifier != id {
                unique[slot] = candidate
            }
        }
        items = unique
    }

    var overflowCount: Int { max(0, items.count - Self.collapsedLimit) }

    func visibleItems(expanded: Bool) -> ArraySlice<MenuBarTrayItem> {
        items.prefix(expanded ? items.count : Self.collapsedLimit)
    }
}
