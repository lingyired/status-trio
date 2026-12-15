import AppKit
import Combine
import SwiftUI
import os

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let store: SettingsStore
    private let statusStore: SystemStatusStore
    private let chargingEffectClock: ChargingEffectClock
    private let localization: Localization
    private let inputSourceController: InputSourceController
    private let globalShortcutController: GlobalShortcutController?
    private let chargeToFullNow: ChargeToFullNowController?
    private let legacyChargeLimit: LegacyChargeLimitController?
    private let activationPolicy: AppActivationPolicy
    private let showIconGuide: () -> Void
    private let backgroundUITesting: BackgroundUITestingConfiguration
    private let presentWindow: @MainActor (NSWindow, SettingsWindowPresentation) -> Void
    private var localizationCancellable: AnyCancellable?
    private var authorizationCancellable: AnyCancellable?
    /// Issue #406: the shared Colors panel is app-owned, so it needs the same
    /// appearance as the Settings window that opens it.
    private var colorPanelAppearanceCancellable: AnyCancellable?
    /// Issue #406: forces the user's appearance on the Settings window only.
    private var appAppearance: AppWindowAppearance?
    private var ownsActivationPolicy = false
    private var previewVisibilityObserver: ((Bool) -> Void)?
    private var isPreviewWindowVisible = false
    /// Track the published initial state as well as subsequent updates, so a
    /// refresh of an already-known grant is not mistaken for a permission decision.
    private var lastBluetoothAuthorization: BluetoothAuthorizationStatus
    /// The sidebar tab a panel action asked for. Kept until `SettingsView`
    /// takes it, because the first presentation posts its notification before
    /// the SwiftUI view necessarily exists.
    private var pendingSection: SettingsView.Section?
    /// The menu-bar instance to select when opening the page that owns it:
    /// the text-instance page for `.lines`, the App Icon page for `.ring`.
    private var pendingMenuBarInstanceID: UUID?

    init(
        store: SettingsStore,
        statusStore: SystemStatusStore,
        localization: Localization,
        activationPolicy: AppActivationPolicy,
        showIconGuide: @escaping () -> Void,
        chargingEffectClock: ChargingEffectClock = ChargingEffectClock(),
        inputSourceController: InputSourceController? = nil,
        globalShortcutController: GlobalShortcutController? = nil,
        chargeToFullNow: ChargeToFullNowController? = nil,
        legacyChargeLimit: LegacyChargeLimitController? = nil,
        backgroundUITesting: BackgroundUITestingConfiguration = .disabled,
        presentWindow: @escaping @MainActor (NSWindow, SettingsWindowPresentation) -> Void = {
            window, mode in mode.present(window)
        }
    ) {
        self.store = store
        self.statusStore = statusStore
        self.chargingEffectClock = chargingEffectClock
        self.localization = localization
        self.inputSourceController = inputSourceController ?? InputSourceController()
        self.globalShortcutController = globalShortcutController
        self.chargeToFullNow = chargeToFullNow
        self.legacyChargeLimit = legacyChargeLimit
        self.activationPolicy = activationPolicy
        self.showIconGuide = showIconGuide
        self.backgroundUITesting = backgroundUITesting
        self.presentWindow = presentWindow
        self.lastBluetoothAuthorization = statusStore.bluetoothDevices.authorizationStatus
        super.init(window: nil)

        appAppearance = AppWindowAppearance(settings: store) { [weak self] in
            guard let self, let window = self.window else { return [] }
            return [window]
        }

        localizationCancellable = localization.$resolvedLanguage
            .removeDuplicates()
            .sink { [weak self] language in
                self?.applyLocalization(language: language)
            }

        // SwiftUI `ColorPicker` opens the shared Colors panel, which is its own
        // app-owned window. Match the app appearance when it appears (#406).
        colorPanelAppearanceCancellable = NotificationCenter.default
            .publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] notification in
                guard let self,
                      let window = notification.object as? NSWindow,
                      window is NSColorPanel else { return }
                window.applyStatusTrioAppearance(self.store.statusTrioAppearance)
            }

        // A system Bluetooth permission prompt steals focus and can dismiss or
        // background this window. Once the user decides, bring Settings back so
        // they land where they were instead of hunting for the window.
        authorizationCancellable = statusStore.bluetoothDevices.$authorizationStatus
            .dropFirst()
            .sink { [weak self] status in
                guard let self else { return }
                let wasUndetermined = self.lastBluetoothAuthorization == .notDetermined
                self.lastBluetoothAuthorization = status
                if wasUndetermined, status != .notDetermined {
                    self.resurface()
                }
            }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func startPreviewResourceObservation(_ observer: @escaping (Bool) -> Void) {
        guard previewVisibilityObserver == nil else { return }
        previewVisibilityObserver = observer
        observer(isPreviewWindowVisible)
    }

    func stopPreviewResourceObservation() {
        guard previewVisibilityObserver != nil else { return }
        previewVisibilityObserver = nil
    }

    func show() {
        show(section: nil)
    }

    /// Development-only test affordance: restore the default content size and
    /// centre the window, then let the window's frame autosave keep it.
    private func resetWindowSize() {
        guard let window else { return }
        let contentSize = SettingsView.defaultContentSize(
            for: window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        )
        window.setContentSize(contentSize)
        window.center()
    }

    /// Resolves a page request that may carry a menu-bar instance.
    ///
    /// A ring instance is edited on the App Icon page now, so its deep link is
    /// redirected there while the id is kept for the page's selection. A text
    /// instance keeps the Menu Bar Layout page. Any other section has no
    /// instance selection and drops a stray id, so it cannot leak into the next
    /// page that opens.
    static func resolvedRoute(
        section: SettingsView.Section?,
        menuBarInstanceID: UUID?,
        instances: [MenuBarInstance]
    ) -> (section: SettingsView.Section?, menuBarInstanceID: UUID?) {
        guard section == .menuBarInstances else {
            return (section, nil)
        }
        guard let id = menuBarInstanceID,
              instances.first(where: { $0.id == id })?.content.isRing == true else {
            return (section, menuBarInstanceID)
        }
        return (.appIcon, id)
    }

    /// Shows the window and, when requested, reveals one sidebar page. The
    /// status panel uses this to open the app's own battery settings.
    ///
    /// A menu-bar-instance deep link whose id is a ring instance opens the App
    /// Icon page instead: ring editors live there now, and the text-instance
    /// page only lists `.lines` rows. The queued id is kept so that page can
    /// select the requested ring.
    func show(section: SettingsView.Section?, menuBarInstanceID: UUID? = nil) {
        let route = Self.resolvedRoute(
            section: section,
            menuBarInstanceID: menuBarInstanceID,
            instances: store.menuBarInstances.instances
        )
        if let section = route.section {
            pendingSection = section
            pendingMenuBarInstanceID = route.menuBarInstanceID
        }
        dockActivationLogger.notice("Settings.show existing=\(self.window != nil)")
        let window = window ?? makeWindow()
        self.window = window
        // A window restored or resized by any path other than creation (state
        // restoration, a stale frame from a previous version, or an external
        // resize) must still respect the minimum that keeps the menu-bar
        // instance switches visible.
        if !backgroundUITesting.isEnabled {
            Self.enforceMinimumContentSize(on: window)
        }
        // A freshly created window has not seen the subscription yet.
        appAppearance?.applyCurrent()
        statusStore.setSettingsVisible(true)
        applyLocalization()
        if !backgroundUITesting.isEnabled {
            enterActivationPolicyIfNeeded()
        } else {
            BackgroundUIWindowPlacement.position(window, display: backgroundUITesting.display)
        }
        // The user may have approved the power helper in System Settings since
        // the last look; refresh so the toggle and its approval note are current.
        presentWindow(window, backgroundUITesting.isEnabled ? .background : .activating)
        if backgroundUITesting.isEnabled {
            let displayID = (window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                as? NSNumber)?.uint32Value ?? 0
            dockActivationLogger.notice(
                """
                Settings.background requestedDisplay=\(self.backgroundUITesting.display.rawValue, privacy: .public) \
                displayID=\(displayID) \(dockActivationFocusSnapshot(window: window), privacy: .public)
                """
            )
        }
        setPreviewWindowVisible(true)
        if pendingSection != nil {
            NotificationCenter.default.post(name: .settingsSelectSection, object: nil)
        }
    }

    /// Reads the queued instance without clearing it.
    ///
    /// Both instance pages receive the same section notification, including the
    /// page that is about to be replaced. Each page checks this id against its
    /// own rows first and only then calls `takePendingMenuBarInstanceID()`, so a
    /// link meant for one page cannot be swallowed by the other.
    func peekPendingMenuBarInstanceID() -> UUID? {
        pendingMenuBarInstanceID
    }

    /// Called by `SettingsView` on appear and when the tab notification fires.
    func takePendingMenuBarInstanceID() -> UUID? {
        defer { pendingMenuBarInstanceID = nil }
        return pendingMenuBarInstanceID
    }

    func takePendingSection() -> SettingsView.Section? {
        defer { pendingSection = nil }
        return pendingSection
    }

    func windowWillClose(_ notification: Notification) {
        globalShortcutController?.endRecording()
        statusStore.setSettingsVisible(false)
        leaveActivationPolicyIfNeeded()
        setPreviewWindowVisible(false)
        window = nil
    }

    /// Re-fronts an existing Settings window after a system permission dialog.
    /// Reading Bluetooth authorization for the first popover also publishes a
    /// transition from `.notDetermined`; it must never create a Settings window
    /// or reopen one the user has closed.
    func resurface() {
        guard let window else { return }
        guard !backgroundUITesting.isEnabled else {
            dockActivationLogger.notice("Settings.resurface suppressed for background UI testing")
            return
        }
        // Opening the status panel can publish the first authorization read.
        // Settings must not steal that user interaction or dismiss its panel.
        guard !statusStore.isPopoverVisible else {
            dockActivationLogger.notice("Settings.resurface suppressed while status popover is visible")
            return
        }
        dockActivationLogger.notice("Settings.resurface existing=true")
        presentWindow(window, .activating)
        setPreviewWindowVisible(true)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        dockActivationLogger.notice(
            """
            Settings became key popoverVisible=\(self.statusStore.isPopoverVisible) \
            \(dockActivationFocusSnapshot(window: self.window), privacy: .public)
            """
        )
    }

    func windowDidResignKey(_ notification: Notification) {
        dockActivationLogger.notice(
            """
            Settings resigned key popoverVisible=\(self.statusStore.isPopoverVisible) \
            \(dockActivationFocusSnapshot(window: self.window), privacy: .public)
            """
        )
    }

    /// Frame autosave key for the Settings window. Kept in one place so the
    /// restore-on-launch path and the AppKit save path cannot drift apart.
    static let frameAutosaveName = "SettingsWindow.Sidebar.v1"

    /// Raises a restored frame to the Settings window minimum, keeping the
    /// window's current size when it is already large enough.
    static func enforceMinimumContentSize(on window: NSWindow) {
        let current = window.contentRect(forFrameRect: window.frame).size
        let clamped = contentSizeClampedToMinimum(current)
        guard clamped != current else { return }
        window.setContentSize(clamped)
    }

    /// Pure size policy behind `enforceMinimumContentSize`, so the clamp can be
    /// verified without creating a window.
    static func contentSizeClampedToMinimum(_ size: NSSize) -> NSSize {
        NSSize(
            width: max(size.width, SettingsView.minimumWidth),
            height: max(size.height, SettingsView.minimumHeight)
        )
    }

    /// Clamps a proposed live-resize frame width to the drag floor. The window
    /// may be dragged below the open minimum (1000 pt) but never below 900 pt.
    static func frameSizeClampedToDragMinimum(_ size: NSSize) -> NSSize {
        NSSize(width: max(size.width, SettingsView.dragMinimumWidth), height: size.height)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        Self.frameSizeClampedToDragMinimum(frameSize)
    }

    private func makeWindow() -> NSWindow {
        let contentSize = SettingsView.defaultContentSize(for: NSScreen.main?.visibleFrame)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            // `.resizable` gives the green title-bar button its zoom/full-screen
            // behaviour and lets the user drag the edges. The content minimum is
            // the live-drag floor (900); opening the window still raises it to
            // `SettingsView.minimumWidth` (1000).
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentMinSize = NSSize(
            width: SettingsView.dragMinimumWidth,
            height: SettingsView.minimumHeight
        )
        // Standard macOS full-screen support for a resizable, titled window.
        // Settings presents in temporary regular activation mode with the Dock
        // visible, which full screen keeps (#304).
        window.collectionBehavior.insert(.fullScreenPrimary)

        let rootView = LocalizedRootView(localization: localization) {
            SettingsView(
                store: store,
                statusStore: statusStore,
                localization: localization,
                inputSourceController: inputSourceController,
                globalShortcutController: globalShortcutController,
                chargeToFullNow: chargeToFullNow,
                legacyChargeLimit: legacyChargeLimit,
                onShowIconGuide: showIconGuide,
                consumePendingSection: { [weak self] in self?.takePendingSection() },
                peekPendingMenuBarInstanceID: { [weak self] in self?.peekPendingMenuBarInstanceID() },
                consumePendingMenuBarInstance: { [weak self] in self?.takePendingMenuBarInstanceID() },
                onResetWindowSize: { [weak self] in self?.resetWindowSize() }
            )
            .environmentObject(chargingEffectClock)
        }

        window.contentView = NSHostingView(rootView: rootView)
        window.delegate = self
        window.isReleasedWhenClosed = true
        window.isMovableByWindowBackground = true
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        if backgroundUITesting.isEnabled {
            // Test launches must stay deterministic: fixed default size, centred,
            // and never touching the developer's saved Settings frame.
            window.setContentSize(contentSize)
            window.center()
        } else if !window.setFrameUsingName(Self.frameAutosaveName) {
            // First launch (no saved frame): use the default size and centre it.
            // On later launches `setFrameUsingName` has already restored both the
            // saved size and position, so do not overwrite them with
            // `setContentSize`/`center` (#304).
            window.setContentSize(contentSize)
            window.center()
        } else {
            // A saved frame can predate the current minimum. Raise it to the
            // minimum instead of leaving a window that hides settings controls;
            // a larger saved frame is never shrunk here.
            Self.enforceMinimumContentSize(on: window)
        }
        if !backgroundUITesting.isEnabled {
            // Register for future saves only after restoring, so the initial
            // default frame is not written over the user's last frame.
            window.setFrameAutosaveName(Self.frameAutosaveName)
        }
        return window
    }

    private func applyLocalization(language: AppLanguage? = nil) {
        let language = language ?? localization.resolvedLanguage
        window?.title = localization.string(.settingsTitle, language: language)
        window?.contentView?.userInterfaceLayoutDirection = language.nsLayoutDirection
    }

    private func enterActivationPolicyIfNeeded() {
        guard !ownsActivationPolicy else { return }
        ownsActivationPolicy = true
        activationPolicy.enterTemporaryRegularMode()
    }

    private func leaveActivationPolicyIfNeeded() {
        guard ownsActivationPolicy else { return }
        ownsActivationPolicy = false
        activationPolicy.leaveTemporaryRegularMode()
    }

    private func setPreviewWindowVisible(_ visible: Bool) {
        guard isPreviewWindowVisible != visible else { return }
        isPreviewWindowVisible = visible
        previewVisibilityObserver?(visible)
    }
}

extension Notification.Name {
    /// Set by the status panel when it needs the Settings window to reveal a
    /// particular sidebar tab (for example the app's own battery settings).
    static let settingsSelectSection = Notification.Name(
        "StatusTrio.settingsSelectSection"
    )
}
