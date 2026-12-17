import AppKit
import Carbon
@preconcurrency import ApplicationServices

@MainActor
protocol KeyboardEventFiltering: AnyObject {
    func start(
        events: [CGEventType],
        filtering: Bool,
        interrupted: @escaping () -> Void,
        receive: @escaping (CGEventType, CGEvent) -> Bool
    ) -> Bool
    func stop()
}

// Installed on the main run loop. Filters return true only for events they consume.
@MainActor
final class DesktopInput: KeyboardEventFiltering {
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

extension CGEventType {
    /// `NX_SYSDEFINED` (14). CoreGraphics does not export a named constant for
    /// it, but the event tap can still subscribe to and consume it.
    static let systemDefined = CGEventType(rawValue: 14)!

    /// What a keyboard-cleaning session consumes. Modifier keys arrive as
    /// `flagsChanged`; F1–F12 and the media keys arrive as `systemDefined`
    /// (`NX_SYSDEFINED`), not as ordinary key events.
    static let keyboardCleaning: [CGEventType] = [
        .keyDown, .keyUp, .flagsChanged, .systemDefined
    ]

    /// Pointer input. CGEvent does not expose a public way to tell a trackpad
    /// event from a mouse event, so the optional "block the trackpad too"
    /// setting has to block every pointing device.
    static let pointerInput: [CGEventType] = [
        .mouseMoved,
        .leftMouseDown, .leftMouseUp, .leftMouseDragged,
        .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        .otherMouseDown, .otherMouseUp, .otherMouseDragged,
        .scrollWheel, .tabletPointer, .tabletProximity
    ]

    var isPointerInput: Bool { Self.pointerInput.contains(self) }
}

/// The system-defined event family carries the function-row keys. Only
/// `NX_SUBTYPE_AUX_CONTROL_BUTTONS` (8) is a media/function key; the same
/// event type also carries the power, sleep, restart and shutdown events,
/// which cleaning must never swallow.
enum SystemDefinedEvent {
    static let mediaKeySubtype: Int16 = 8

    static func isMediaKey(_ event: CGEvent) -> Bool {
        guard let event = NSEvent(cgEvent: event), event.type == .systemDefined else {
            return false
        }
        return event.subtype.rawValue == mediaKeySubtype
    }
}

/// The Accessibility grant the keyboard filter needs. Kept here so the panel,
/// Settings and the tests share one check and one System Settings route.
enum AccessibilityPermission {
    /// Privacy & Security → Accessibility. First entry decides the destination;
    /// the second covers the URL scheme itself failing to open.
    static let settingsURLs: [URL] = [
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    ]
    .compactMap(URL.init(string:))

    static var isGranted: Bool { AXIsProcessTrusted() }

    /// Raises the system prompt when macOS still allows one. It returns the
    /// current grant, so a refused (or recently denied) request stays `false`
    /// and the caller has to point the user at System Settings.
    @discardableResult
    static func requestAccessibilityGrant() -> Bool {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(prompt)
    }

    static func openSettings() {
        for url in settingsURLs where NSWorkspace.shared.open(url) { return }
    }
}
