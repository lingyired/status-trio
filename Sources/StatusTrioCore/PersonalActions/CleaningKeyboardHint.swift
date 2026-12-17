import AppKit
import SwiftUI

/// A small, non-interactive notice at the top of the screen while keyboard
/// cleaning consumes every keystroke: without it the user only sees their
/// typing disappear. It never takes focus or clicks, it joins every Space, and
/// it hides itself shortly after the last key.
@MainActor
final class CleaningKeyboardHint {
    /// How long the notice stays after the last keystroke.
    static let displayDuration: Duration = .seconds(2.5)
    /// Gap between the menu bar and the notice.
    static let topInset: CGFloat = 12

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    /// Center of the top edge of the usable area, below the menu bar.
    static func frame(
        for size: CGSize,
        in visibleFrame: CGRect,
        topInset: CGFloat = topInset
    ) -> CGRect {
        CGRect(
            x: (visibleFrame.midX - size.width / 2).rounded(),
            y: (visibleFrame.maxY - size.height - topInset).rounded(),
            width: size.width,
            height: size.height
        )
    }

    func show(text: String, sticky: Bool = false) {
        guard let screen else { return }
        let panel = panel ?? makePanel()
        let host = NSHostingView(rootView: CleaningKeyboardHintView(text: text))
        let size = host.fittingSize
        host.frame.size = size
        panel.contentView = host
        panel.setFrame(Self.frame(for: size, in: screen.visibleFrame), display: true)
        panel.orderFrontRegardless()

        hideTask?.cancel()
        hideTask = nil
        guard !sticky else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.displayDuration)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        panel?.orderOut(nil)
    }

    /// The screen the user is looking at: the one under the pointer, falling
    /// back to the main screen.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // The notice must never eat a click: the mouse keeps working while the
        // keyboard is blocked.
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        self.panel = panel
        return panel
    }
}

struct CleaningKeyboardHintView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.black.opacity(0.78), in: Capsule())
            .environment(\.colorScheme, .dark)
    }
}
