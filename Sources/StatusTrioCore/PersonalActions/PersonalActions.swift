import AppKit

/// The panel releases its view when closed. Keep an active cleaning overlay
/// alive independently of that view.
@MainActor
final class PersonalActions: NSObject, ObservableObject {
    static let shared = PersonalActions()
    @Published private(set) var active: Set<QuickActionID> = []
    @Published private(set) var message: LocalizationKey?
    private let screen = CleaningScreen()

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
        default: return
        }
        active.remove(action)
    }

    func toggle(_ action: QuickActionID, localization: Localization) {
        clearMessage()
        guard action == .cleanScreen else { return }
        if isOn(action) { stop(action); return }
        let started = screen.show(localization: localization) { [weak self] in
            self?.stop(.cleanScreen)
        }
        if started { active.insert(action) } else { message = .personalUnavailable }
    }
}
