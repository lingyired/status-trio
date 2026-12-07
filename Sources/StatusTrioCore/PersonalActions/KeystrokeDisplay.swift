import AppKit
import Carbon
import SwiftUI

enum KeystrokeLabel {
    static func make(
        type: CGEventType, event: CGEvent, configuration: KeyDisplayConfiguration,
        mouseLabels: (left: String, right: String, other: String)
    ) -> String? {
        let mode = configuration.mode
        let flags = event.flags.intersection(.shortcutModifiers)
        let modifiers = [(.maskControl, "⌃"), (.maskAlternate, "⌥"), (.maskShift, "⇧"), (.maskCommand, "⌘")]
            .compactMap { (flag: CGEventFlags, symbol: String) in flags.contains(flag) ? symbol : nil }
            .joined()
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard configuration.showsMouse else { return nil }
            let button = type == .leftMouseDown ? mouseLabels.left : type == .rightMouseDown ? mouseLabels.right : mouseLabels.other
            return modifiers.isEmpty ? button : "\(modifiers) \(button)"
        case .flagsChanged:
            // In the all-keys mode, display standalone modifier presses as well as combinations.
            return mode == .all && !modifiers.isEmpty ? modifiers : nil
        case .keyDown:
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                  mode != .command || flags.contains(.maskCommand),
                  mode != .modified || !flags.isEmpty else { return nil }
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let key = specialKeys[Int(code)] ?? layoutLabel(code) ?? "#\(code)"
            return modifiers.isEmpty ? key : "\(modifiers) \(key)"
        default: return nil
        }
    }

    private static func layoutLabel(_ code: UInt16) -> String? {
        if let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           let label = layoutLabel(code, source: current) { return label }
        guard let fallback = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return layoutLabel(code, source: fallback)
    }

    private static func layoutLabel(_ code: UInt16, source: TISInputSource) -> String? {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKey: UInt32 = 0
        var count = 0
        var characters = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                    UInt32(kUCKeyTranslateNoDeadKeysMask), &deadKey,
                                    characters.count, &count, &characters)
        guard status == noErr, count > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: count).uppercased()
    }

    private static let specialKeys: [Int: String] = [
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Space: "␣",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "Esc", kVK_CapsLock: "⇪",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"
    ]
}

struct KeyDisplayBadge: View {
    let text: String
    let configuration: KeyDisplayConfiguration

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: configuration.fontSize, weight: .medium, design: .monospaced))
            .foregroundStyle(IconAppearanceColorConversion.color(from: configuration.textColor))
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                IconAppearanceColorConversion.color(from: configuration.backgroundColor),
                in: RoundedRectangle(cornerRadius: 12)
            )
    }
}

@MainActor
final class KeystrokeDisplay {
    private let keyboard = DesktopInput()
    private let auxiliaryInput = DesktopInput()
    private var panel: NSPanel?
    private var host: NSHostingView<KeyDisplayBadge>?
    private var expiry: Timer?

    func start(
        configuration: @escaping @MainActor () -> KeyDisplayConfiguration,
        suppressed: @escaping @MainActor () -> Bool,
        localization: Localization,
        interrupted: @escaping () -> Void
    ) -> Bool {
        let receive: (CGEventType, CGEvent) -> Bool = { [weak self] type, event in
            guard let self else { return false }
            guard !suppressed(), !IsSecureEventInputEnabled() else {
                self.hide()
                return false
            }

            let settings = configuration()
            let labels = (
                left: localization.string(.keyDisplayMouseLeft),
                right: localization.string(.keyDisplayMouseRight),
                other: localization.string(.keyDisplayMouseOther)
            )
            if let label = KeystrokeLabel.make(type: type, event: event, configuration: settings, mouseLabels: labels) {
                self.show(label, configuration: settings)
            }
            return false
        }
        // Core Graphics can silently remove disallowed types from a mixed mask.
        // Require an actual keyDown tap before reporting the feature as active.
        guard keyboard.start(events: [.keyDown], interrupted: interrupted, receive: receive) else { return false }
        _ = auxiliaryInput.start(
            events: [.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown],
            interrupted: interrupted, receive: receive
        )
        return true
    }

    func stop() {
        keyboard.stop()
        auxiliaryInput.stop()
        hide()
    }

    func hide() {
        expiry?.invalidate()
        expiry = nil
        panel?.orderOut(nil)
        panel = nil
        host = nil
    }

    private func show(_ text: String, configuration: KeyDisplayConfiguration) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main else { return }
        let badge = KeyDisplayBadge(text: text, configuration: configuration)
        if host == nil {
            let host = NSHostingView(rootView: badge)
            let window = NSPanel(
                contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.level = .statusBar
            window.hidesOnDeactivate = false
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.animationBehavior = .none
            window.contentView = host
            self.host = host
            self.panel = window
        }
        guard let host, let panel else { return }
        host.rootView = badge
        let size = host.fittingSize
        let area = screen.visibleFrame
        let margin: CGFloat = 22
        let x = configuration.corner == .left ? area.minX + margin : area.maxX - margin - size.width
        panel.setFrame(NSRect(origin: CGPoint(x: x, y: area.minY + margin), size: size), display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }

        expiry?.invalidate()
        let timer = Timer(timeInterval: configuration.duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        expiry = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
