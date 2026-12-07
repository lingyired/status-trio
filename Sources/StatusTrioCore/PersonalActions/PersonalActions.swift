import AppKit
@preconcurrency import ApplicationServices

/// The panel releases its view when closed. Keep active switches and the pending
/// Continuity Camera request alive independently of that view.
@MainActor
final class PersonalActions: NSObject, ObservableObject, @preconcurrency NSServicesMenuRequestor {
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
    private let dock = DockMinimizer()
    private let keyDisplay = KeystrokeDisplay()
    private let destination: NSPasteboard

    init(destination: NSPasteboard = .general) {
        self.destination = destination
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(stopAll),
            name: NSApplication.willTerminateNotification, object: nil)
    }

    @objc private func screenChanged() {
        screen.updateDisplay()
        keyDisplay.hide()
    }
    @objc private func stopAll() { stopHiddenActions(keeping: []) }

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
        case .dockMinimize: dock.stop()
        case .keyDisplay: keyDisplay.stop()
        default: return
        }
        active.remove(action)
    }

    func toggle(_ action: QuickActionID, localization: Localization,
                keyDisplayConfiguration: @escaping @MainActor () -> KeyDisplayConfiguration) {
        clearMessage()
        if isOn(action) { stop(action); return }
        if action == .cleanKeyboard || action == .dockMinimize {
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
            keyDisplay.hide()
            started = screen.show(localization: localization, keyboardCleaningActive: isOn(.cleanKeyboard)) { [weak self] in
                self?.stop(.cleanScreen)
            }
        case .cleanKeyboard:
            keyDisplay.hide()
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
        case .dockMinimize:
            started = dock.start(interrupted: interrupted)
        case .keyDisplay:
            started = keyDisplay.start(
                configuration: keyDisplayConfiguration,
                suppressed: { [weak self] in
                    self?.isOn(.cleanKeyboard) == true || self?.isOn(.cleanScreen) == true
                },
                localization: localization,
                interrupted: interrupted
            )
            guard started else {
                if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
                message = .keyDisplayPermission
                return
            }
        default: return
        }
        if started { active.insert(action) } else { message = .personalUnavailable }
    }

    func readSelection(from pasteboard: NSPasteboard) -> Bool {
        guard pasteboard.canReadItem(withDataConformingToTypes: NSImage.imageTypes),
              let image = NSImage(pasteboard: pasteboard),
              let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            message = .personalCaptureFailed
            return false
        }
        let rep = NSBitmapImageRep(cgImage: bitmap)
        let item = NSPasteboardItem()
        if let png = rep.representation(using: .png, properties: [:]) { item.setData(png, forType: .png) }
        if let tiff = rep.tiffRepresentation(using: .lzw, factor: 0) { item.setData(tiff, forType: .tiff) }
        guard !item.types.isEmpty else { message = .personalCaptureFailed; return false }
        destination.clearContents()
        let copied = destination.writeObjects([item])
        message = copied ? .personalCopied : .personalCaptureFailed
        return copied
    }
}
