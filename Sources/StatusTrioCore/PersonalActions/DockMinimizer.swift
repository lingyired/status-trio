import AppKit
import ApplicationServices

@MainActor
final class DockMinimizer {
    private struct Click {
        let application: NSRunningApplication
        let window: AXUIElement
        let point: CGPoint
        let time: UInt64
    }

    private let tap = DesktopInput()
    private var click: Click?
    private var deferred: DispatchWorkItem?

    func start(interrupted: @escaping () -> Void) -> Bool {
        tap.start(events: [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .otherMouseDown],
                  interrupted: interrupted) { [weak self] type, event in
            self?.handle(type, event)
            return false
        }
    }

    func stop() {
        tap.stop()
        click = nil
        deferred?.cancel()
        deferred = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .leftMouseDown:
            deferred?.cancel()
            deferred = nil
            click = nil
            guard Self.isPlainClick(event), Self.nearDockEdge(event.location),
                  let application = NSWorkspace.shared.frontmostApplication,
                  let url = application.bundleURL,
                  Self.dockItem(at: event.location, represents: url),
                  let window = Self.focusedWindow(of: application) else { return }
            click = Click(application: application, window: window, point: event.location, time: event.timestamp)

        case .leftMouseUp:
            guard let down = click else { return }
            click = nil
            guard Self.isClickRelease(event, from: down.point, at: down.time),
                  let url = down.application.bundleURL, Self.dockItem(at: event.location, represents: url) else { return }
            // Let Dock finish the click first. Minimize only if it left the original window focused.
            let action = DispatchWorkItem { [weak self] in
                self?.deferred = nil
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == down.application.processIdentifier,
                      let focused = Self.focusedWindow(of: down.application),
                      CFEqual(focused, down.window),
                      Self.value(focused, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole as String,
                      Self.value(focused, "AXFullScreen") as? Bool == false,
                      Self.value(focused, kAXMinimizedAttribute) as? Bool == false,
                      let button = Self.element(focused, kAXMinimizeButtonAttribute),
                      Self.value(button, kAXEnabledAttribute) as? Bool == true else { return }
                var settable = DarwinBoolean(false)
                if AXUIElementIsAttributeSettable(focused, kAXMinimizedAttribute as CFString, &settable) == .success,
                   settable.boolValue {
                    AXUIElementSetAttributeValue(focused, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                } else {
                    AXUIElementPerformAction(button, kAXPressAction as CFString)
                }
            }
            deferred = action
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: action)

        default:
            click = nil
            deferred?.cancel()
            deferred = nil
        }
    }

    private static func isPlainClick(_ event: CGEvent) -> Bool {
        event.flags.intersection(.shortcutModifiers).isEmpty &&
        event.getIntegerValueField(.mouseEventClickState) == 1
    }

    static func isClickRelease(_ event: CGEvent, from point: CGPoint, at time: UInt64) -> Bool {
        isPlainClick(event) &&
        event.timestamp >= time && event.timestamp - time < 400_000_000 &&
        hypot(event.location.x - point.x, event.location.y - point.y) <= 5
    }

    private static func nearDockEdge(_ point: CGPoint) -> Bool {
        NSScreen.screens.contains { screen in
            guard let id = screen.displayID else { return false }
            let frame = CGDisplayBounds(id)
            let margin: CGFloat = 190
            return frame.contains(point) &&
                (point.y >= frame.maxY - margin || point.x <= frame.minX + margin || point.x >= frame.maxX - margin)
        }
    }

    private static func dockItem(at point: CGPoint, represents appURL: URL) -> Bool {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return false }
        let dockAX = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(dockAX, 0.04)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(dockAX, Float(point.x), Float(point.y), &hit) == .success else { return false }
        for _ in 0..<3 {
            guard let item = hit else { return false }
            if value(item, kAXRoleAttribute) as? String == kAXDockItemRole as String {
                guard value(item, kAXSubroleAttribute) as? String == kAXApplicationDockItemSubrole as String else { return false }
                let rawURL = value(item, kAXURLAttribute)
                let url = (rawURL as? URL) ?? (rawURL as? String).flatMap { URL(string: $0) }
                guard let url, url.isFileURL else { return false }
                return url.resolvingSymlinksInPath().path == appURL.resolvingSymlinksInPath().path
            }
            hit = element(item, kAXParentAttribute)
        }
        return false
    }

    private static func focusedWindow(of app: NSRunningApplication) -> AXUIElement? {
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.04)
        return element(application, kAXFocusedWindowAttribute)
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }
}
