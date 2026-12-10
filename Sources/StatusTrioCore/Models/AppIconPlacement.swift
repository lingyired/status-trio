import Foundation

/// The only user preference currently permitted in telemetry attributes.
/// Keep this allowlist narrow: changing it requires an explicit privacy review.
enum AppIconPlacement: String, CaseIterable, Identifiable, Sendable {
    case menuBar
    /// The main icon shows only in the Dock; custom menu-bar instances keep
    /// their own status items and stay visible.
    case dock
    /// The main icon shows only in the Dock *and* the menu bar stays empty:
    /// every custom instance is hidden too, without being deleted. The raw
    /// value stays `dockOnly` because it is persisted and reported in telemetry.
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
