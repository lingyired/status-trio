import Foundation

/// The outline the icon's outer ring is drawn as.
///
/// Both the menu bar and the Dock draw from one scene, so the shape is carried
/// on `StatusIconAppearance` instead of a per-surface flag. `.circle` is the
/// historical look and stays the default, so a stored scene created before this
/// option existed keeps rendering exactly as it did. `.roundedSquare` uses the
/// same 120-unit footprint, top gap and bottom opening as the circle: only the
/// outline changes, which keeps progress, the accessory position and the
/// charging effect meaningful without new settings.
enum IconRingShape: String, CaseIterable, Identifiable, Codable, Sendable {
    /// The historical circular battery ring.
    case circle
    /// A continuous-corner rounded square ("squircle") with the same footprint.
    case roundedSquare
    /// A right-angle square: the same footprint with no corner rounding.
    case square

    var id: Self { self }
}
