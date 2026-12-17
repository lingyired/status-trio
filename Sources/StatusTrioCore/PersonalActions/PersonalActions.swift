import AppKit

@MainActor
protocol CleaningScreenControlling: AnyObject {
    func show(
        localization: Localization,
        keyboardCleaningActive: Bool,
        onExit: @escaping () -> Void
    ) -> Bool
    func updateKeyboardCleaning(_ isActive: Bool)
    func updateDisplay()
    func hide()
}

@MainActor
protocol CleaningKeyboardHinting: AnyObject {
    /// `sticky` keeps the notice up until `hide()`: needed when pointer input
    /// is blocked, because the notice is the only visible way back out.
    func show(text: String, sticky: Bool)
    func hide()
}

extension CleaningScreen: CleaningScreenControlling {}
extension CleaningKeyboardHint: CleaningKeyboardHinting {}

/// The panel releases its view when closed. Keep active switches and the
/// cleaning overlay alive independently of that view.
@MainActor
final class PersonalActions: NSObject, ObservableObject {
    static let shared = PersonalActions()
    @Published private(set) var active: Set<QuickActionID> = [] {
        didSet {
            let keyboardCleaningActive = active.contains(.cleanKeyboard)
            if keyboardCleaningActive != oldValue.contains(.cleanKeyboard) {
                screen.updateKeyboardCleaning(keyboardCleaningActive)
            }
        }
    }
    @Published private(set) var message: LocalizationKey?
    /// Whether the Accessibility grant the keyboard filter needs is in place.
    /// Re-read when the app becomes active again, so granting it in System
    /// Settings updates the panel and the Settings notice without a relaunch.
    @Published private(set) var accessibilityGranted: Bool
    private let screen: CleaningScreenControlling
    private let keyboard: KeyboardEventFiltering
    private let keyboardHint: CleaningKeyboardHinting
    private let permissionProvider: () -> Bool
    private var keyboardSession = 0

    init(
        screen: CleaningScreenControlling = CleaningScreen(),
        keyboard: KeyboardEventFiltering = DesktopInput(),
        keyboardHint: CleaningKeyboardHinting = CleaningKeyboardHint(),
        permissionProvider: @escaping () -> Bool = { AccessibilityPermission.isGranted }
    ) {
        self.screen = screen
        self.keyboard = keyboard
        self.keyboardHint = keyboardHint
        self.permissionProvider = permissionProvider
        self.accessibilityGranted = permissionProvider()
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(stopAll),
            name: NSApplication.willTerminateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshPermissions),
            name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func screenChanged() {
        screen.updateDisplay()
    }

    @objc private func stopAll() {
        stopHiddenActions(keeping: [])
    }

    @objc func refreshPermissions() {
        let granted = permissionProvider()
        if granted != accessibilityGranted { accessibilityGranted = granted }
    }

    func isOn(_ action: QuickActionID) -> Bool { active.contains(action) }

    func stopKeyboardCleaning() {
        guard active.contains(.cleanKeyboard) else { return }
        stop(.cleanKeyboard)
    }

    func quickActionsDidDisappear() {
        stopKeyboardCleaning()
    }

    func quickActionsVisibilityChanged(_ actions: [QuickActionID]) {
        if !actions.contains(.cleanKeyboard) { stopKeyboardCleaning() }
    }

    func clearMessage() {
        if message != nil { message = nil }
    }

    func stopHiddenActions(keeping visible: [QuickActionID]) {
        for action in active.subtracting(visible) { stop(action) }
    }

    private func stop(_ action: QuickActionID) {
        switch action {
        case .cleanScreen: screen.hide()
        case .cleanKeyboard:
            guard active.contains(.cleanKeyboard) else { return }
            keyboardSession &+= 1
            keyboard.stop()
            keyboardHint.hide()
        default: return
        }
        active.remove(action)
    }

    func toggle(_ action: QuickActionID, localization: Localization, blocksPointer: Bool = false) {
        clearMessage()
        if isOn(action) { stop(action); return }
        if action == .cleanKeyboard, !accessibilityGranted {
            if !AccessibilityPermission.requestAccessibilityGrant() { message = .personalPermission }
            refreshPermissions()
            return
        }

        let started: Bool
        let interrupted = { [weak self] in
            self?.stop(action)
            self?.message = .personalInterrupted
        }
        switch action {
        case .cleanScreen:
            started = screen.show(
                localization: localization,
                keyboardCleaningActive: isOn(.cleanKeyboard)
            ) { [weak self] in
                self?.stop(.cleanScreen)
            }
        case .cleanKeyboard:
            keyboardSession &+= 1
            let session = keyboardSession
            let hint = localization.format(.personalKeyboardCleaningHint, ScreenExitHotKey.label)
            let pointerHint = localization.format(
                .personalKeyboardCleaningPointerHint, ScreenExitHotKey.label
            )
            started = keyboard.start(
                events: CGEventType.keyboardCleaning
                    + (blocksPointer ? CGEventType.pointerInput : []),
                filtering: true,
                interrupted: interrupted
            ) { [weak self] type, event in
                guard let self, self.isOn(.cleanKeyboard), self.keyboardSession == session else { return false }
                if type == .systemDefined {
                    // F1–F12: brightness, volume, playback, Mission Control…
                    // Power/sleep/restart events share the event type but use
                    // other subtypes and stay untouched.
                    return SystemDefinedEvent.isMediaKey(event)
                }
                if type.isPointerInput { return blocksPointer }
                if type == .keyDown {
                    let isExit = ScreenExitHotKey.isExitKey(event)
                        && event.getIntegerValueField(.keyboardEventAutorepeat) == 0
                    if isExit {
                        // Close after the event tap returns the key as consumed.
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.isOn(.cleanKeyboard),
                                  self.keyboardSession == session else { return }
                            if self.isOn(.cleanScreen) { self.stop(.cleanScreen) }
                            self.stopKeyboardCleaning()
                        }
                    } else {
                        // Every key is swallowed here, so say why on screen.
                        // Queued off the tap so building the notice never risks
                        // the event-tap timeout.
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.isOn(.cleanKeyboard),
                                  self.keyboardSession == session else { return }
                            self.keyboardHint.show(
                                text: blocksPointer ? pointerHint : hint,
                                sticky: blocksPointer
                            )
                        }
                    }
                }
                return true
            }
            // The pointer cannot click anything while it is blocked, so the
            // exit shortcut has to be visible before the first key press.
            if started, blocksPointer {
                keyboardHint.show(text: pointerHint, sticky: true)
            }
        default:
            return
        }
        if started { active.insert(action) } else { message = .personalUnavailable }
    }
}
