import AppKit
import Carbon

// Installed on the main run loop. Filters return true only for events they consume.
@MainActor
final class DesktopInput {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var receive: ((CGEventType, CGEvent) -> Bool)?
    private var interrupted: (() -> Void)?

    func start(
        events: [CGEventType], filtering: Bool = false,
        interrupted: @escaping () -> Void, receive: @escaping (CGEventType, CGEvent) -> Bool
    ) -> Bool {
        stop()
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: filtering ? .defaultTap : .listenOnly,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                // The event belongs to this synchronous callback on the main run loop.
                nonisolated(unsafe) let callbackEvent = event
                let consumed = MainActor.assumeIsolated {
                    let tap = Unmanaged<DesktopInput>.fromOpaque(context).takeUnretainedValue()
                    return tap.handle(type, callbackEvent)
                }
                return consumed ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return false }
        self.port = port
        self.source = source
        self.receive = receive
        self.interrupted = interrupted
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        guard CGEvent.tapIsEnabled(tap: port) else {
            stop()
            return false
        }
        return true
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        self.source = nil
        self.port = nil
        receive = nil
        interrupted = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout:
            if let port {
                CGEvent.tapEnable(tap: port, enable: true)
                if CGEvent.tapIsEnabled(tap: port) { return false }
            }
            interrupted?()
            return false
        case .tapDisabledByUserInput:
            interrupted?()
            return false
        default:
            return receive?(type, event) ?? false
        }
    }
}

extension CGEventFlags {
    static let shortcutModifiers: Self = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
}

@MainActor
final class ScreenExitHotKey {
    static let label = "⌃⌥⇧⌘ + Return"
    private static let identifier = EventHotKeyID(signature: 0x4E41_5249, id: 1)
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var perform: (() -> Void)?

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

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    static var builtIn: NSScreen? {
        screens.first { screen in screen.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false }
    }
}
