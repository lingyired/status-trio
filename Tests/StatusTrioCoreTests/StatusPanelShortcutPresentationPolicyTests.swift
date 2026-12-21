import AppKit
import Testing

@testable import StatusTrioCore

struct StatusPanelShortcutPresentationPolicyTests {
    @Test func anOpenPanelClosesAndAClosingPanelIgnoresRepeats() {
        #expect(
            StatusPanelShortcutPresentationPolicy.action(isPopoverShown: true)
                == .close
        )
        #expect(
            StatusPanelShortcutPresentationPolicy.action(isPopoverShown: false)
                == .open
        )
        #expect(
            StatusPanelShortcutPresentationPolicy.action(
                isPopoverShown: false,
                isPopoverClosing: true
            ) == .ignore
        )
    }

    @Test func aVisibleMenuBarAnchorIsPreferred() {
        let screen = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 875)
        )

        let anchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: 700, y: 875, width: 24, height: 25),
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 400, y: 400),
            screens: [screen]
        )

        #expect(anchor == .menuBar)
    }

    @Test func dockOnlyModeUsesThePointerScreenFallback() {
        let primary = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 70, width: 1_440, height: 805)
        )
        let secondary = StatusPanelShortcutScreen(
            frame: NSRect(x: -1_920, y: 0, width: 1_920, height: 1_080),
            visibleFrame: NSRect(x: -1_920, y: 0, width: 1_920, height: 1_055)
        )

        let anchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: 700, y: 875, width: 24, height: 25),
            isMenuBarVisible: false,
            pointerLocation: NSPoint(x: -400, y: 500),
            screens: [primary, secondary]
        )

        #expect(
            anchor == .fallback(
                origin: NSPoint(x: -960, y: 1_054),
                preferredEdge: .minY
            )
        )
    }

    @Test func anOffscreenMenuBarAnchorUsesTheFallback() {
        let screen = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 70, width: 1_440, height: 805)
        )

        let anchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: 2_000, y: 875, width: 24, height: 25),
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 400, y: 400),
            screens: [screen]
        )

        #expect(
            anchor == .fallback(
                origin: NSPoint(x: 720, y: 874),
                preferredEdge: .minY
            )
        )
    }

    @Test func aStaleBottomLeftAnchorUsesTheFallback() {
        let screen = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 70, width: 1_440, height: 805)
        )

        let anchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: 0, y: 0, width: 24, height: 25),
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 400, y: 400),
            screens: [screen]
        )

        #expect(
            anchor == .fallback(
                origin: NSPoint(x: 720, y: 874),
                preferredEdge: .minY
            )
        )
    }

    @Test func aWholeMenuBarWindowIsNotUsedAsTheItemAnchor() {
        let screen = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 70, width: 1_440, height: 805)
        )

        let anchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: 0, y: 875, width: 1_440, height: 25),
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 400, y: 400),
            screens: [screen]
        )

        #expect(
            anchor == .fallback(
                origin: NSPoint(x: 720, y: 874),
                preferredEdge: .minY
            )
        )
    }

    @Test func aMissingMenuBarAnchorUsesAClampedFallback() {
        let screen = StatusPanelShortcutScreen(
            frame: NSRect(x: -100, y: -50, width: 10, height: 10),
            visibleFrame: NSRect(x: -100, y: -50, width: 10, height: 10)
        )

        let anchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: nil,
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 5_000, y: 5_000),
            screens: [screen],
            fallbackInset: 4
        )

        #expect(
            anchor == .fallback(
                origin: NSPoint(x: -95, y: -44),
                preferredEdge: .minY
            )
        )
    }

    @Test func anOffscreenPointerFallsBackToTheFirstKnownScreen() {
        let primary = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 875)
        )

        let anchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: nil,
            isMenuBarVisible: false,
            pointerLocation: NSPoint(x: 10_000, y: 10_000),
            screens: [primary]
        )

        #expect(
            anchor == .fallback(
                origin: NSPoint(x: 720, y: 874),
                preferredEdge: .minY
            )
        )
    }

    @Test func aDisconnectedDisplayAnchorFallsBackToTheScreenUnderThePointer() {
        let activeDisplay = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 875)
        )
        let remainingExternalDisplay = StatusPanelShortcutScreen(
            frame: NSRect(x: 1_440, y: 0, width: 1_920, height: 1_080),
            visibleFrame: NSRect(x: 1_440, y: 0, width: 1_920, height: 1_055)
        )

        let anchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: -400, y: 1_055, width: 24, height: 25),
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 2_000, y: 1_069),
            screens: [activeDisplay, remainingExternalDisplay]
        )

        #expect(anchor == .fallback(
            origin: NSPoint(x: 2_400, y: 1_054),
            preferredEdge: .minY
        ))
    }

    /// In a fullscreen space (or with the menu bar hidden automatically) the
    /// screen reserves no menu-bar height, but the temporarily expanded bar
    /// still holds a real status item. A status-item click must keep it.
    @Test func aTemporarilyExpandedMenuBarKeepsItsStatusItemAnchor() {
        let fullscreenSpace = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 900)
        )

        let clickAnchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: 700, y: 875, width: 24, height: 25),
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 712, y: 887),
            screens: [fullscreenSpace],
            allowsTemporaryMenuBar: true,
            requiresMenuBarOnPointerScreen: true
        )
        #expect(clickAnchor == .menuBar)

        // Other entries (keyboard shortcut, right-click menu) keep the old
        // fallback behavior for a screen with no reserved menu bar.
        let shortcutAnchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: 700, y: 875, width: 24, height: 25),
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 712, y: 887),
            screens: [fullscreenSpace]
        )
        #expect(
            shortcutAnchor == .fallback(
                origin: NSPoint(x: 720, y: 899),
                preferredEdge: .minY
            )
        )
    }

    /// The click's own location is the trustworthy screen. A valid item rect on
    /// another screen (stale AppKit geometry after a display handoff) must fall
    /// back to the clicked screen instead of anchoring to the wrong display.
    @Test func aClickOnAnotherScreenRejectsTheStatusItemAnchor() {
        let primary = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 875)
        )
        let secondary = StatusPanelShortcutScreen(
            frame: NSRect(x: 1_440, y: 0, width: 1_920, height: 1_080),
            visibleFrame: NSRect(x: 1_440, y: 0, width: 1_920, height: 1_055)
        )

        let clickAnchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: 700, y: 875, width: 24, height: 25),
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 2_000, y: 500),
            screens: [primary, secondary],
            requiresMenuBarOnPointerScreen: true
        )
        #expect(
            clickAnchor == .fallback(
                origin: NSPoint(x: 2_400, y: 1_054),
                preferredEdge: .minY
            )
        )

        // The keyboard shortcut is not tied to the pointer and keeps the item.
        let shortcutAnchor = StatusPanelShortcutPresentationPolicy.anchor(
            menuBarRect: NSRect(x: 700, y: 875, width: 24, height: 25),
            isMenuBarVisible: true,
            pointerLocation: NSPoint(x: 2_000, y: 500),
            screens: [primary, secondary]
        )
        #expect(shortcutAnchor == .menuBar)
    }
}
