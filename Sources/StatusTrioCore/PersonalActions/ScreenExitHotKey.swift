import AppKit
import Carbon

/// The overlay's keyboard escape hatch. The window also handles Cmd-W; this
/// hotkey keeps an exit available if another window owns the keyboard focus.
@MainActor
final class ScreenExitHotKey {
    static let label = "⌃⌥⇧⌘ + Return"
    private static let identifier = EventHotKeyID(signature: 0x4E41_5249, id: 1)
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var perform: (() -> Void)?

    /// Whether a key event is this hotkey's Return with exactly the four
    /// modifiers, used to close the overlay while keyboard cleaning consumes
    /// the event before the Carbon hotkey can see it.
    static func isExitKey(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.keyboardEventKeycode) == kVK_Return &&
        event.flags.intersection(.shortcutModifiers) == .shortcutModifiers
    }

    func start(_ perform: @escaping () -> Void) -> Bool {
        stop()
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            return MainActor.assumeIsolated {
                guard result == noErr, identifier.signature == ScreenExitHotKey.identifier.signature,
                      identifier.id == ScreenExitHotKey.identifier.id else { return OSStatus(eventNotHandledErr) }
                let shortcut = Unmanaged<ScreenExitHotKey>.fromOpaque(context).takeUnretainedValue()
                // Unregister after the Carbon callback returns.
                DispatchQueue.main.async { shortcut.perform?() }
                return noErr
            }
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return false }
        let modifiers = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        guard RegisterEventHotKey(UInt32(kVK_Return), modifiers, Self.identifier,
                                  GetApplicationEventTarget(), 0, &hotKey) == noErr else {
            stop()
            return false
        }
        self.perform = perform
        return true
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        perform = nil
    }
}
