import Foundation

/// The only user preference currently permitted in telemetry attributes.
/// Keep this allowlist narrow: changing it requires an explicit privacy review.
enum AppIconPlacement: String, CaseIterable, Identifiable, Sendable {
    case menuBar
    case dock
    /// Dock only *and* the menu bar stays empty: the main icon and every custom
    /// menu-bar instance are hidden without being deleted.
    case dockOnly
    case both

    var id: Self { self }

    var showsMenuBarIcon: Bool {
        self == .menuBar || self == .both
    }

    var showsDockIcon: Bool {
        self != .menuBar
    }

    /// Whether custom menu-bar instances (rings and text) may draw status items.
    var showsMenuBarInstances: Bool {
        self != .dockOnly
    }
}
