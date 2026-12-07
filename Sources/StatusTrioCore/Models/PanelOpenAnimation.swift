import Foundation

/// How the status panel appears when it is opened.
enum PanelOpenAnimation: String, CaseIterable, Identifiable, Sendable {
    /// A short fade at the final size. The default.
    case fade
    /// A small downward travel from the menu bar, then a fade.
    case drop
    /// No transition: the panel is shown at once.
    case none

    var id: Self { self }
}
