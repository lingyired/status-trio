import Combine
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

    /// Right-click menu order: the on/off switch first, then the policy. The
    /// tile presents the action as "Dark Mode", so Dark reads as On and Light
    /// as Off; Automatic only changes what happens over time.
    static let menuOrder: [SystemAppearanceMode] = [.dark, .light, .automatic]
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
    /// Sets the rendered theme without touching automatic switching, and
    /// reports success. The automatic policy replaces it at its next scheduled
    /// transition, which is what makes the change temporary.
    func setTheme(_ dark: Bool) -> Bool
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
        let applied = read() == SystemAppearanceSnapshot(isDark: dark, isAutomatic: false)
        Self.reannounceThemeChange()
        return applied
    }

    /// The setter alone leaves the automatic policy untouched (verified on
    /// macOS 27): the WindowServer only re-applies the schedule at its next
    /// sunrise/sunset transition, so this is a temporary override, exactly what
    /// Control Center's Dark Mode button does.
    func setTheme(_ dark: Bool) -> Bool {
        guard isAvailable, let setDarkFunction else { return false }
        setDarkFunction(dark)
        let applied = read()?.isDark == dark
        Self.reannounceThemeChange()
        return applied
    }

    func setAutomatic(_ automatic: Bool) -> Bool {
        guard isAvailable, let setAutomaticFunction else { return false }
        setAutomaticFunction(automatic)
        let applied = read()?.isAutomatic == automatic
        Self.reannounceThemeChange()
        return applied
    }

    /// Re-broadcasts the system's appearance-change notification after a write.
    ///
    /// SkyLight does post `AppleInterfaceThemeChangedNotification` itself, but a
    /// receiving app that reads `effectiveAppearance` while the bridge is still
    /// settling keeps painting the old theme until the *next* change. Posting
    /// once more makes those apps re-read the settled value, which is what the
    /// Appearance settings pane's own switch effectively does.
    private static func reannounceThemeChange() {
        DistributedNotificationCenter.default().post(
            name: SystemAppearanceController.appearanceChangedNotification,
            object: nil
        )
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
    /// A re-read that is still waiting for the system to settle after a write.
    private var pendingConfirmation: DispatchWorkItem?
    /// App-lifetime observation of external appearance changes.
    private var appearanceCancellable: AnyCancellable?

    /// The distributed notification macOS posts whenever the rendered theme
    /// changes, whoever changed it.
    nonisolated static let appearanceChangedNotification =
        Notification.Name("AppleInterfaceThemeChangedNotification")

    init(
        access: any SystemAppearanceAccessing = SkyLightAppearanceAccess(),
        notificationCenter: NotificationCenter = DistributedNotificationCenter.default()
    ) {
        self.access = access
        refresh()
        // System Settings, Control Center and the automatic schedule all change
        // the theme outside this app; without this the open panel kept showing
        // the old light/dark state until it was reopened.
        appearanceCancellable = notificationCenter
            .publisher(for: Self.appearanceChangedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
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
    ///
    /// With `keepingAutomatic` and an automatic policy in effect (#439), only
    /// the rendered theme flips: the system keeps switching automatically and
    /// replaces the override at its next scheduled transition, matching the
    /// Dark Mode button in Control Center.
    func toggle(keepingAutomatic: Bool = false) {
        guard access.isAvailable, !isApplying else { return }
        if keepingAutomatic, isAutomatic {
            setTemporaryTheme(dark: !isDark)
        } else {
            setMode(isDark ? .light : .dark)
        }
    }

    func setMode(_ mode: SystemAppearanceMode) {
        guard access.isAvailable, !isApplying else { return }
        guard mode != self.mode else {
            refresh()
            return
        }
        pendingConfirmation?.cancel()
        pendingConfirmation = nil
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
        guard !applied || snapshot?.mode != mode else {
            isApplying = false
            return
        }
        // The system can apply the write a beat after the bridge reads it back.
        // Re-read once before reporting a failure, otherwise the tile rolls
        // back to the old theme while the system has already moved on.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingConfirmation = nil
            self.snapshot = self.access.read()
            if self.snapshot?.mode != mode {
                self.lastError = "The system appearance did not change."
            }
            self.isApplying = false
        }
        pendingConfirmation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150), execute: work)
    }

    /// Flips only the rendered theme. The snapshot's policy stays automatic, so
    /// `mode` keeps reading Automatic while the drawn theme is overridden.
    private func setTemporaryTheme(dark: Bool) {
        pendingConfirmation?.cancel()
        pendingConfirmation = nil
        isApplying = true
        lastError = nil
        let applied = access.setTheme(dark)
        snapshot = access.read()
        guard !applied || snapshot?.isDark != dark else {
            isApplying = false
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingConfirmation = nil
            self.snapshot = self.access.read()
            if self.snapshot?.isDark != dark {
                self.lastError = "The system appearance did not change."
            }
            self.isApplying = false
        }
        pendingConfirmation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150), execute: work)
    }
}
