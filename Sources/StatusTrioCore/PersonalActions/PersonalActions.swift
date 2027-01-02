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
    private let escapeHoldDuration: Duration
    private var keyboardSession = 0
    private var keyboardDismissalHint: String?
    private var escapeHoldTask: Task<Void, Never>?

    init(
        screen: CleaningScreenControlling = CleaningScreen(),
        keyboard: KeyboardEventFiltering = DesktopInput(),
        keyboardHint: CleaningKeyboardHinting = CleaningKeyboardHint(),
        permissionProvider: @escaping () -> Bool = { AccessibilityPermission.isGranted },
        escapeHoldDuration: Duration = KeyboardCleaningExit.holdDuration
    ) {
        self.screen = screen
        self.keyboard = keyboard
        self.keyboardHint = keyboardHint
        self.permissionProvider = permissionProvider
        self.escapeHoldDuration = escapeHoldDuration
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
        if !granted { stopKeyboardCleaning() }
    }

    func isOn(_ action: QuickActionID) -> Bool { active.contains(action) }

    func stopKeyboardCleaning() {
        guard active.contains(.cleanKeyboard) else { return }
        stop(.cleanKeyboard)
    }

    func quickActionsDidDisappear() {
        // Moving away dismisses the status panel, but cleaning is app-wide.
        // The overlay and pointer-blocking mode already display their own exit hints.
        guard isOn(.cleanKeyboard), !isOn(.cleanScreen), let keyboardDismissalHint else { return }
        keyboardHint.show(text: keyboardDismissalHint, sticky: false)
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
            cancelEscapeHold()
            keyboard.stop()
            keyboardDismissalHint = nil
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
            let hint = localization.string(.personalKeyboardCleaningHint)
            let pointerHint = localization.string(.personalKeyboardCleaningPointerHint)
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
                    let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                    if KeyboardCleaningExit.isEscape(event) {
                        // Key repeat must not restart the hold.
                        if !isRepeat { beginEscapeHold(session: session) }
                    } else {
                        // Any other key makes this a deliberate Esc hold, not
                        // an accidental brush against the key.
                        cancelEscapeHold()
                    }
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
                } else if type == .keyUp, KeyboardCleaningExit.isEscape(event) {
                    cancelEscapeHold()
                }
                return true
            }
            // The pointer cannot click anything while it is blocked, so the
            // exit shortcut has to be visible before the first key press.
            if started {
                keyboardDismissalHint = blocksPointer ? nil : hint
                if blocksPointer { keyboardHint.show(text: pointerHint, sticky: true) }
            }
        default:
            return
        }
        if started { active.insert(action) } else { message = .personalUnavailable }
    }

    private func beginEscapeHold(session: Int) {
        cancelEscapeHold()
        let duration = escapeHoldDuration
        escapeHoldTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: duration)
            } catch {
                return
            }
            guard !Task.isCancelled, let self,
                  self.isOn(.cleanKeyboard), self.keyboardSession == session else { return }
            self.escapeHoldTask = nil
            if self.isOn(.cleanScreen) { self.stop(.cleanScreen) }
            self.stopKeyboardCleaning()
        }
    }

    private func cancelEscapeHold() {
        escapeHoldTask?.cancel()
        escapeHoldTask = nil
    }
}
