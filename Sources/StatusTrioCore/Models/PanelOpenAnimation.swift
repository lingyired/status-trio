import Foundation

/// How the status panel appears when it is opened.
enum PanelOpenAnimation: String, CaseIterable, Identifiable, Sendable {
    /// A short fade at the final size. The default.
    case fade
    /// A small downward travel from the menu bar, then a fade.
    case drop
    /// A short horizontal travel from the menu-bar icon, then a fade.
    case slide
    /// A very short fade, for users who want the panel almost immediately.
    case quick
    /// No transition: the panel is shown at once.
    case none

    var id: Self { self }
}
