import Foundation

/// The three system appearance states macOS exposes through its appearance
/// policy: an explicit light/dark choice, or automatic day/night switching.
///
/// Reading and writing uses SkyLight's guarded appearance entry points, the same
/// ones the Appearance settings pane drives. They are private framework
/// functions, not a public API, so every symbol is resolved at runtime and a
/// missing symbol makes the action unavailable instead of crashing.
enum SystemAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case light
    case dark
    case automatic

    var id: Self { self }
}

struct SystemAppearanceSnapshot: Equatable, Sendable {
    let isDark: Bool
    let isAutomatic: Bool

    var mode: SystemAppearanceMode {
        if isAutomatic { return .automatic }
        return isDark ? .dark : .light
    }
}

/// The tiny surface the controller needs from the system, injectable so tests
/// never touch the real appearance.
protocol SystemAppearanceAccessing: AnyObject {
    var isAvailable: Bool { get }
    func read() -> SystemAppearanceSnapshot?
    /// Forces light/dark (turns automatic switching off) and reports success.
    func setDark(_ dark: Bool) -> Bool
    /// Enables/disables automatic switching and reports success.
    func setAutomatic(_ automatic: Bool) -> Bool
}

/// SkyLight-backed access. All four entry points have shipped since macOS
/// 10.14 and are still exported on macOS 27; the runtime lookup keeps older or
/// future systems safe if Apple moves or removes them.
final class SkyLightAppearanceAccess: SystemAppearanceAccessing {
    private typealias AppearanceGetter = @convention(c) () -> Bool
    private typealias AppearanceSetter = @convention(c) (Bool) -> Void

    private static let frameworkPath =
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

    private let handle: UnsafeMutableRawPointer?
    private let getDark: AppearanceGetter?
    private let setDarkFunction: AppearanceSetter?
    private let getAutomatic: AppearanceGetter?
    private let setAutomaticFunction: AppearanceSetter?

    var isAvailable: Bool {
        handle != nil && getDark != nil && setDarkFunction != nil
            && getAutomatic != nil && setAutomaticFunction != nil
    }

    init(osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        // The app floor is macOS 13; refuse anything older rather than probing
        // a framework layout this code was never written for.
        guard osVersion.majorVersion >= 13,
              let handle = dlopen(Self.frameworkPath, RTLD_NOW | RTLD_LOCAL) else {
            self.handle = nil
            self.getDark = nil
            self.setDarkFunction = nil
            self.getAutomatic = nil
            self.setAutomaticFunction = nil
            return
        }
        self.handle = handle
        self.getDark = Self.resolve(handle, "SLSGetAppearanceThemeLegacy")
        self.setDarkFunction = Self.resolve(handle, "SLSSetAppearanceThemeLegacy")
        self.getAutomatic = Self.resolve(handle, "SLSGetAppearanceThemeSwitchesAutomatically")
        self.setAutomaticFunction = Self.resolve(handle, "SLSSetAppearanceThemeSwitchesAutomatically")
    }

    deinit {
        if let handle { dlclose(handle) }
    }

    func read() -> SystemAppearanceSnapshot? {
        guard isAvailable, let getDark, let getAutomatic else { return nil }
        return SystemAppearanceSnapshot(
            isDark: getDark(),
            isAutomatic: getAutomatic()
        )
    }

    func setDark(_ dark: Bool) -> Bool {
        guard isAvailable, let setDarkFunction, let setAutomaticFunction else { return false }
        // An automatic policy would immediately override a forced theme, so a
        // manual choice first pins the policy to manual.
        setAutomaticFunction(false)
        setDarkFunction(dark)
        return read() == SystemAppearanceSnapshot(isDark: dark, isAutomatic: false)
    }

    func setAutomatic(_ automatic: Bool) -> Bool {
        guard isAvailable, let setAutomaticFunction else { return false }
        setAutomaticFunction(automatic)
        return read()?.isAutomatic == automatic
    }

    private static func resolve<T>(_ handle: UnsafeMutableRawPointer, _ name: String) -> T? {
        guard let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: T.self)
    }
}

/// Owns the appearance action's state. The controller is a thin, testable layer:
/// the bridge does the private-API work, the controller decides what the tile
/// shows and restores the observed state when a write does not land.
@MainActor
final class SystemAppearanceController: ObservableObject {
    @Published private(set) var snapshot: SystemAppearanceSnapshot?
    @Published private(set) var isApplying = false
    @Published private(set) var lastError: String?

    private let access: any SystemAppearanceAccessing

    init(access: any SystemAppearanceAccessing = SkyLightAppearanceAccess()) {
        self.access = access
        refresh()
    }

    var isAvailable: Bool { access.isAvailable }
    var isDark: Bool { snapshot?.isDark ?? false }
    var isAutomatic: Bool { snapshot?.isAutomatic ?? false }
    var mode: SystemAppearanceMode {
        snapshot?.mode ?? (isDark ? .dark : .light)
    }

    func refresh() {
        guard access.isAvailable else {
            snapshot = nil
            return
        }
        snapshot = access.read()
    }

    /// Left click: switch to the opposite explicit theme. From Automatic this
    /// pins the currently rendered theme's opposite, which is what a light/dark
    /// toggle is expected to do.
    func toggle() {
        guard access.isAvailable, !isApplying else { return }
        setMode(isDark ? .light : .dark)
    }

    func setMode(_ mode: SystemAppearanceMode) {
        guard access.isAvailable, !isApplying else { return }
        guard mode != self.mode else {
            refresh()
            return
        }
        isApplying = true
        lastError = nil
        let applied: Bool
        switch mode {
        case .automatic:
            applied = access.setAutomatic(true)
        case .light, .dark:
            applied = access.setDark(mode == .dark)
        }
        snapshot = access.read()
        if !applied || snapshot?.mode != mode {
            // Never leave a fabricated switch state: re-read whichever theme the
            // system actually settled on and surface the failure.
            snapshot = access.read()
            lastError = "The system appearance did not change."
        }
        isApplying = false
    }
}
