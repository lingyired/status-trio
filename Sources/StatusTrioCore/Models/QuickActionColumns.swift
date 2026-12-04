import Foundation

/// How many quick-action tiles share one row in the status panel.
///
/// Four is the shipped layout: a tile is the same square as a hardware-monitor
/// card. Five keeps the panel width, adds one more column, and therefore makes
/// every square smaller and every row shorter. The tile switches to its compact
/// metrics at that width so the glyph, title and status still fit.
enum QuickActionColumns: String, CaseIterable, Identifiable, Sendable {
    case four
    case five

    var id: Self { self }

    /// The number of tiles one row may hold.
    var count: Int {
        switch self {
        case .four: 4
        case .five: 5
        }
    }

    /// Five columns shrink the square by roughly 15 pt, so the tile draws the
    /// compact glyph and type metrics instead of the four-column sizes.
    var usesCompactTile: Bool { self == .five }

    var titleKey: LocalizationKey {
        switch self {
        case .four: .settingsQuickActionsColumnsFour
        case .five: .settingsQuickActionsColumnsFive
        }
    }
}
