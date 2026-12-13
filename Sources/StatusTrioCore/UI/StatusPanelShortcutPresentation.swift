import AppKit

struct StatusPanelShortcutScreen {
    let frame: NSRect
    let visibleFrame: NSRect
}

enum StatusPanelShortcutAnchor: Equatable {
    case menuBar
    case fallback(origin: NSPoint, preferredEdge: NSRectEdge)
}

enum StatusPanelShortcutPresentationAction: Equatable {
    case open
    case close
    case ignore
}

enum StatusPanelShortcutPresentationPolicy {
    static func action(
        isPopoverShown: Bool,
        isPopoverClosing: Bool = false
    ) -> StatusPanelShortcutPresentationAction {
        if isPopoverClosing {
            return .ignore
        }
        return isPopoverShown ? .close : .open
    }

    /// - Parameters:
    ///   - allowsTemporaryMenuBar: accept a status-item rect even when the
    ///     screen reserves no menu-bar height. In a fullscreen space, or with
    ///     the menu bar set to hide automatically, the bar is only temporarily
    ///     expanded for this click, but the item geometry is still real.
    ///   - requiresMenuBarOnPointerScreen: reject an otherwise valid item rect
    ///     that belongs to a different screen than the click. Used by the
    ///     status-item click, where the click location is the trustworthy
    ///     screen; the keyboard shortcut keeps preferring the item anchor.
    static func anchor(
        menuBarRect: NSRect?,
        isMenuBarVisible: Bool,
        pointerLocation: NSPoint,
        screens: [StatusPanelShortcutScreen],
        allowsTemporaryMenuBar: Bool = false,
        requiresMenuBarOnPointerScreen: Bool = false,
        fallbackInset: CGFloat = 1
    ) -> StatusPanelShortcutAnchor {
        if isMenuBarVisible,
           let menuBarRect,
           isUsableMenuBarRect(
               menuBarRect,
               screens: screens,
               allowsTemporaryMenuBar: allowsTemporaryMenuBar
           ),
           !requiresMenuBarOnPointerScreen
            || isOnPointerScreen(menuBarRect, pointerLocation: pointerLocation, screens: screens) {
            return .menuBar
        }

        // Use one stable, menu-bar-like point rather than Dock-tile geometry:
        // the pointer only selects the screen that should receive the panel.
        let screen =
            screens.first { $0.frame.contains(pointerLocation) }
            ?? screens.first
        guard let screen else {
            return .fallback(origin: .zero, preferredEdge: .minY)
        }

        let visibleFrame = screen.visibleFrame
        let horizontalInset = min(
            max(0, fallbackInset),
            max(0, visibleFrame.width / 2)
        )
        let verticalInset = min(
            max(0, fallbackInset),
            max(0, visibleFrame.height / 2)
        )
        let origin = NSPoint(
            x: min(
                max(visibleFrame.midX, visibleFrame.minX + horizontalInset),
                visibleFrame.maxX - horizontalInset
            ),
            y: visibleFrame.maxY - verticalInset
        )
        return .fallback(origin: origin, preferredEdge: .minY)
    }

    /// Validates the screen rect AppKit reports for the status item before it is
    /// used as an anchor. Shared by the shortcut/panel path and the right-click
    /// context menu guard (#302), which must reject the same transient geometry.
    static func isUsableMenuBarRect(
        _ rect: NSRect,
        screens: [StatusPanelShortcutScreen],
        allowsTemporaryMenuBar: Bool = false
    ) -> Bool {
        guard rect.width > 0,
              rect.height > 0,
              rect.minX.isFinite,
              rect.maxX.isFinite,
              rect.minY.isFinite,
              rect.maxY.isFinite else {
            return false
        }
        guard let screen = screens.first(where: { $0.frame.intersects(rect) }) else {
            return false
        }

        // A status item is small. Reject a stale bottom-left frame and the
        // whole menu-bar window that AppKit briefly reports during lifecycle
        // churn; both produce a plausible but wrong keyboard anchor.
        //
        // A zero menu-bar height is normal in a fullscreen space or with an
        // automatically hidden menu bar: the bar is only expanded for the
        // click. Keep the same top-edge and size checks with a fixed tolerance
        // in that case instead of rejecting the real item.
        let menuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY
        guard menuBarHeight > 0 || allowsTemporaryMenuBar,
              rect.width <= screen.frame.width / 2,
              rect.height <= max(menuBarHeight * 1.5, 32),
              abs(rect.maxY - screen.frame.maxY) <= max(menuBarHeight, 8) else {
            return false
        }
        return true
    }

    /// Whether the menu-bar rect and the pointer land on the same screen. An
    /// unknown pointer screen cannot disprove the anchor, so it keeps it.
    private static func isOnPointerScreen(
        _ rect: NSRect,
        pointerLocation: NSPoint,
        screens: [StatusPanelShortcutScreen]
    ) -> Bool {
        guard let pointerScreen = screens.first(where: { $0.frame.contains(pointerLocation) }) else {
            return true
        }
        guard let rectScreen = screens.first(where: { $0.frame.intersects(rect) }) else {
            return false
        }
        return rectScreen.frame.equalTo(pointerScreen.frame)
    }
}
