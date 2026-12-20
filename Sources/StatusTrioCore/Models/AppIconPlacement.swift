import Foundation

/// The only user preference currently permitted in telemetry attributes.
/// Keep this allowlist narrow: changing it requires an explicit privacy review.
///
/// This is the retired four-way placement value. It stays decodable so an
/// existing preference can be migrated, and telemetry keeps reporting it as
/// `app_icon_placement`. New code reads `AppIconVisibility` instead.
enum AppIconPlacement: String, CaseIterable, Identifiable, Sendable {
    case menuBar
    /// The main icon showed only in the Dock. The three-switch model cannot
    /// preserve that exactly because the icon switch also owns ring instances;
    /// migration keeps this switch off and leaves text instances visible.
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

    /// Whether the retired four-way value let custom instances draw status
    /// items. New code checks the icon and text switches separately.
    var showsMenuBarInstances: Bool {
        self != .dockOnly
    }
}

/// The three independent visibility switches shown on the Dock settings page.
///
/// `showsMenuBarIcons` controls the main icon and ring (icon) instances as one
/// group. Text instances have their own switch, so icon and text can be hidden
/// independently.
struct AppIconVisibility: Equatable, Hashable, Sendable {
    var showsDockIcon: Bool
    var showsMenuBarIcons: Bool
    var showsMenuBarTextInstances: Bool

    static let `default` = AppIconVisibility(
        showsDockIcon: false,
        showsMenuBarIcons: true,
        showsMenuBarTextInstances: true
    )

    init(
        showsDockIcon: Bool,
        showsMenuBarIcons: Bool,
        showsMenuBarTextInstances: Bool
    ) {
        self.showsDockIcon = showsDockIcon
        self.showsMenuBarIcons = showsMenuBarIcons
        self.showsMenuBarTextInstances = showsMenuBarTextInstances
    }

    /// Maps the retired four-way placement onto the three switches.
    ///
    /// `.dock` kept the main icon out of the menu bar. Because icon instances
    /// now share the menu-bar icon switch, they follow it off while text
    /// instances keep their previous visibility.
    init(legacy placement: AppIconPlacement) {
        switch placement {
        case .menuBar:
            self.init(
                showsDockIcon: false,
                showsMenuBarIcons: true,
                showsMenuBarTextInstances: true
            )
        case .dock:
            self.init(
                showsDockIcon: true,
                showsMenuBarIcons: false,
                showsMenuBarTextInstances: true
            )
        case .dockOnly:
            self.init(
                showsDockIcon: true,
                showsMenuBarIcons: false,
                showsMenuBarTextInstances: false
            )
        case .both:
            self.init(
                showsDockIcon: true,
                showsMenuBarIcons: true,
                showsMenuBarTextInstances: true
            )
        }
    }

    /// Best-effort legacy bucket for telemetry and downgrade compatibility.
    /// Combinations the old four-way value could not express collapse onto
    /// their closest bucket.
    var legacyPlacement: AppIconPlacement {
        if showsDockIcon {
            if showsMenuBarIcons { return .both }
            return showsMenuBarTextInstances ? .dock : .dockOnly
        }
        return .menuBar
    }
}
