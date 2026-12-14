import AppKit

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
    @Published private(set) var accessibilityGranted = AccessibilityPermission.isGranted
    private let screen = CleaningScreen()
    private let keyboard = DesktopInput()
    private let keyboardHint = CleaningKeyboardHint()

    override init() {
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
        let granted = AccessibilityPermission.isGranted
        if granted != accessibilityGranted { accessibilityGranted = granted }
    }

    func isOn(_ action: QuickActionID) -> Bool { active.contains(action) }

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
            keyboard.stop()
            keyboardHint.hide()
        default: return
        }
        active.remove(action)
    }

    func toggle(_ action: QuickActionID, localization: Localization) {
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
            started = keyboard.start(events: [.keyDown, .keyUp, .flagsChanged], filtering: true,
                                     interrupted: interrupted) { [weak self] type, event in
                guard let self, self.isOn(.cleanKeyboard) else { return false }
                if type == .keyDown {
                    // Every key is swallowed here, so say why on screen. Queued
                    // off the tap so building the first notice never risks the
                    // event-tap timeout.
                    let hint = localization.string(.personalKeyboardCleaningHint)
                    DispatchQueue.main.async { [weak self] in self?.keyboardHint.show(text: hint) }
                }
                if self.isOn(.cleanScreen), type == .keyDown, ScreenExitHotKey.isExitKey(event),
                   event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    // Close the overlay after the event tap returns the key as consumed.
                    DispatchQueue.main.async { [weak self] in self?.stop(.cleanScreen) }
                }
                return true
            }
        default:
            return
        }
        if started { active.insert(action) } else { message = .personalUnavailable }
    }
}
