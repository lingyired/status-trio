import AppKit
import SwiftUI

@MainActor
final class CleaningScreen {
    private var panel: NSPanel?
    private let shortcut = ScreenExitHotKey()
    private var onExit: (() -> Void)?

    func show(localization: Localization, keyboardCleaningActive: Bool, onExit: @escaping () -> Void) -> Bool {
        guard let screen = NSScreen.builtIn else { return false }
        self.onExit = onExit
        _ = shortcut.start(onExit)
        let window = CleaningScreenPanel(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        window.endCleaning = onExit
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        let content = CleaningScreenHost(rootView: CleaningScreenView(
            localization: localization,
            keyboardCleaningActive: keyboardCleaningActive,
            exit: onExit
        ))
        content.sizingOptions = []
        window.contentView = content
        window.setFrame(screen.frame, display: true)
        panel = window
        window.orderFrontRegardless()
        // Keep the standard close shortcut in the overlay's window so other
        // windows, including those on external displays, keep their own Cmd-W.
        if screen.frame.contains(NSEvent.mouseLocation) { window.makeKey() }
        return true
    }

    func updateKeyboardCleaning(_ isActive: Bool) {
        guard let content = panel?.contentView as? CleaningScreenHost else { return }
        content.rootView.keyboardCleaningActive = isActive
    }

    func updateDisplay() {
        guard let panel else { return }
        if let screen = NSScreen.builtIn {
            panel.setFrame(screen.frame, display: true)
        } else {
            onExit?()
        }
    }

    func hide() {
        shortcut.stop()
        panel?.orderOut(nil)
        panel = nil
        onExit = nil
    }
}

private final class CleaningScreenPanel: NSPanel {
    private static let shortcutModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
    var endCleaning: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isKeyWindow, let endCleaning,
              event.modifierFlags.intersection(Self.shortcutModifiers) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "w" else {
            return super.performKeyEquivalent(with: event)
        }
        if !event.isARepeat { endCleaning() }
        return true
    }
}

private final class CleaningScreenHost: NSHostingView<CleaningScreenView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct CleaningScreenView: View {
    let localization: Localization
    var keyboardCleaningActive: Bool
    let exit: () -> Void

    var shortcutHint: String {
        if keyboardCleaningActive {
            localization.format(.personalCleaningKeyboardExitHint, ScreenExitHotKey.label)
        } else {
            localization.format(.personalCleaningExitHint, "⌘W")
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 12) {
                Text(localization.string(.personalCleaningTitle))
                    .font(.system(size: 32, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(shortcutHint)
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
            }

            Button(action: exit) {
                Text(localization.string(.personalExit))
                    .font(.system(size: 14, weight: .semibold))
                    .frame(minWidth: 112, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 480)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .environment(\.colorScheme, .dark)
    }
}
