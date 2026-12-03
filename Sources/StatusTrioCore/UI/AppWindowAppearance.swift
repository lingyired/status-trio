import AppKit
import Combine

extension StatusTrioAppearance {
    /// The appearance to force on an app window. `nil` lets the window inherit
    /// the system appearance, which is what `.system` needs.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }
}

extension NSWindow {
    /// Forces this window only. Never route the choice through
    /// `NSApp.appearance`: it would also recolour the menu bar status item and
    /// the Dock icon, which must stay on the real system appearance (#406).
    func applyStatusTrioAppearance(_ appearance: StatusTrioAppearance) {
        self.appearance = appearance.nsAppearance
    }
}

extension NSAlert {
    /// Alerts live in their own window, so the app-wide appearance has to be
    /// applied explicitly before `runModal()`.
    @discardableResult
    func applyingStatusTrioAppearance(_ appearance: StatusTrioAppearance) -> Self {
        window.applyStatusTrioAppearance(appearance)
        return self
    }
}

/// Keeps an app window's appearance in sync with the user's choice.
///
/// The panels and windows are long-lived and reused, so this only assigns
/// `window.appearance`; it never recreates or reloads them. Windows that are
/// created lazily (Settings, onboarding) apply the current choice once at
/// creation and then rely on the subscription for later changes.
@MainActor
final class AppWindowAppearance {
    private let settings: SettingsStore
    private let windows: @MainActor () -> [NSWindow]
    private var cancellable: AnyCancellable?

    init(settings: SettingsStore, windows: @escaping @MainActor () -> [NSWindow]) {
        self.settings = settings
        self.windows = windows
        applyCurrent()
        // `@Published` emits before the property updates, so use the received
        // value rather than re-reading the store from the sink.
        cancellable = settings.$statusTrioAppearance
            .removeDuplicates()
            .sink { [weak self] appearance in
                self?.apply(appearance)
            }
    }

    /// Re-applies the current choice, for a window that was created after the
    /// subscription started.
    func applyCurrent() {
        apply(settings.statusTrioAppearance)
    }

    func apply(_ appearance: StatusTrioAppearance) {
        let nsAppearance = appearance.nsAppearance
        for window in windows() {
            window.appearance = nsAppearance
        }
    }
}
