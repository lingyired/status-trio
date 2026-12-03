import Foundation

/// The appearance of Status Trio's own windows (issue #406).
///
/// `.system` leaves every app window without a forced appearance, so the app
/// keeps following macOS exactly as it always has. `.light`/`.dark` force only
/// the app's own windows: the menu bar status item and the Dock icon must keep
/// following the real system appearance, which is why `NSApp.appearance` is
/// never set (see `AppWindowAppearance`).
enum StatusTrioAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }
}

extension StatusTrioAppearance {
    /// Reads the persisted choice without a live store. System-level alert
    /// presenters that run outside a controller use this so an alert opened
    /// from a forced appearance is not drawn in the system one.
    @MainActor
    static func persisted(in defaults: UserDefaults = .standard) -> StatusTrioAppearance {
        defaults
            .string(forKey: SettingsStore.statusTrioAppearanceDefaultsKey)
            .flatMap(StatusTrioAppearance.init(rawValue:)) ?? .system
    }
}
