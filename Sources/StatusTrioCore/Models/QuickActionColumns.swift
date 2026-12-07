import Foundation

/// How many quick-action tiles share one row in the status panel.
///
/// The columns decide the tile width only; the height is a separate choice
/// (`QuickActionTileHeight`), so every row keeps the same tile height whichever
/// count is picked. Four is the shipped layout. Five keeps the panel width,
/// adds one more column and therefore makes every tile narrower, so the tile
/// switches to its compact metrics there.
enum QuickActionColumns: String, CaseIterable, Identifiable, Sendable {
    case two
    case three
    case four
    case five

    var id: Self { self }

    /// The number of tiles one row may hold.
    var count: Int {
        switch self {
        case .two: 2
        case .three: 3
        case .four: 4
        case .five: 5
        }
    }

    /// Five columns make the narrowest tile, so it draws the compact glyph and
    /// type metrics instead of the wider sizes.
    var usesCompactTile: Bool { self == .five }

    var titleKey: LocalizationKey {
        switch self {
        case .two: .settingsQuickActionsColumnsTwo
        case .three: .settingsQuickActionsColumnsThree
        case .four: .settingsQuickActionsColumnsFour
        case .five: .settingsQuickActionsColumnsFive
        }
    }
}
