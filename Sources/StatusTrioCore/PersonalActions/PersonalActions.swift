import AppKit
@preconcurrency import ApplicationServices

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
    private let screen = CleaningScreen()
    private let keyboard = DesktopInput()

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(stopAll),
            name: NSApplication.willTerminateNotification, object: nil)
    }

    @objc private func screenChanged() {
        screen.updateDisplay()
    }

    @objc private func stopAll() {
        stopHiddenActions(keeping: [])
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
        case .cleanKeyboard: keyboard.stop()
        default: return
        }
        active.remove(action)
    }

    func toggle(_ action: QuickActionID, localization: Localization) {
        clearMessage()
        if isOn(action) { stop(action); return }
        if action == .cleanKeyboard {
            let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            guard AXIsProcessTrustedWithOptions(prompt) else { message = .personalPermission; return }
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
