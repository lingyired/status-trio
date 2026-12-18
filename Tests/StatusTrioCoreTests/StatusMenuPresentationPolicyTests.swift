import AppKit
import Testing

@testable import StatusTrioCore

struct StatusMenuPresentationPolicyTests {
    private let screen = StatusPanelShortcutScreen(
        frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
        visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 875)
    )

    /// A plausible status-item rect for the screen above: 24×25 at the top.
    private var statusItemRect: NSRect {
        NSRect(x: 700, y: 875, width: 24, height: 25)
    }

    @Test func aSaneStatusItemRectPresentsImmediately() {
        #expect(decision(rect: statusItemRect, visible: true, attempt: 0) == .present)
    }

    @Test func aMissingRectRetriesAndThenGivesUpToPresent() {
        #expect(decision(rect: nil, visible: true, attempt: 0) == .retry)
        #expect(
            decision(
                rect: nil,
                visible: true,
                attempt: StatusMenuPresentationPolicy.maximumRetries - 1
            ) == .retry
        )
        #expect(
            decision(
                rect: nil,
                visible: true,
                attempt: StatusMenuPresentationPolicy.maximumRetries
            ) == .present
        )
    }

    @Test func aHiddenStatusItemIsNotTrusted() {
        #expect(decision(rect: statusItemRect, visible: false, attempt: 0) == .retry)
    }

    @Test func theWholeMenuBarWindowIsRejected() {
        // AppKit briefly reports the whole menu-bar window during lifecycle
        // churn; a 24pt status item is much smaller than half the screen.
        let wholeBar = NSRect(x: 0, y: 875, width: 1_440, height: 25)
        #expect(decision(rect: wholeBar, visible: true, attempt: 0) == .retry)
    }

    @Test func aRectDetachedFromTheMenuBarIsRejected() {
        // A mid-screen rect can never be a status item in the menu bar.
        let detached = NSRect(x: 700, y: 400, width: 24, height: 25)
        #expect(decision(rect: detached, visible: true, attempt: 0) == .retry)
    }

    @Test func aRectOffEveryScreenIsRejected() {
        let offScreen = NSRect(x: 5_000, y: 2_000, width: 24, height: 25)
        #expect(decision(rect: offScreen, visible: true, attempt: 0) == .retry)
    }

    @Test func aZeroSizedRectIsRejected() {
        let empty = NSRect(x: 700, y: 875, width: 0, height: 0)
        #expect(decision(rect: empty, visible: true, attempt: 0) == .retry)
    }

    @Test func theMenuAnchorsJustBelowTheStatusItemInScreenCoordinates() {
        // macOS 15 regression: anchoring with `button.bounds.maxY` put the
        // menu's top edge above the icon, clipping the version row into a
        // scrollable menu. The anchor is now the icon's lower edge minus the
        // gap, in screen coordinates, so the button's flipped state cannot
        // matter. On macOS 26+ AppKit draws the Liquid Glass menu window above
        // the popUp point, so the point itself sits that much lower.
        let point = StatusMenuPresentationPolicy.anchorPoint(
            for: statusItemRect,
            gap: 4,
            majorVersion: 27
        )
        #expect(point.x == statusItemRect.minX)
        #expect(
            point.y == statusItemRect.minY - 4
                - StatusMenuPresentationPolicy.liquidGlassMenuTopPadding
        )
        #expect(
            visibleMenuTop(for: point, majorVersion: 27)
                == statusItemRect.minY - 4
        )
    }

    @Test func aNegativeGapNeverPushesTheMenuOntoTheIcon() {
        let point = StatusMenuPresentationPolicy.anchorPoint(
            for: statusItemRect,
            gap: -10,
            majorVersion: 27
        )
        #expect(
            visibleMenuTop(for: point, majorVersion: 27)
                == statusItemRect.minY
        )
    }

    @Test func theMenuNeverStartsInsideTheMenuBar() {
        // The status item is centred in the menu bar, so its bottom can sit more
        // than `gap` points above the bar's lower edge. Clamp to that edge so
        // the first row (the version line) is never clipped into a scroll menu.
        let clamped = StatusMenuPresentationPolicy.anchorPoint(
            for: statusItemRect,
            gap: 4,
            menuBarBottom: statusItemRect.minY - 10,
            majorVersion: 27
        )
        #expect(
            visibleMenuTop(for: clamped, majorVersion: 27)
                == statusItemRect.minY - 10
        )

        // A bar bottom below the natural anchor leaves it unchanged.
        let natural = StatusMenuPresentationPolicy.anchorPoint(
            for: statusItemRect,
            gap: 4,
            menuBarBottom: statusItemRect.minY - 1,
            majorVersion: 27
        )
        #expect(
            visibleMenuTop(for: natural, majorVersion: 27)
                == statusItemRect.minY - 4
        )
    }

    @Test func theScreenAnchorClampsToTheDerivedBarBottom() {
        // Auto-hidden/full-screen menu bar: visibleFrame no longer reserves the
        // bar, so the centred status item is the only clue to the real bottom.
        let hiddenBarScreen = StatusPanelShortcutScreen(
            frame: screen.frame,
            visibleFrame: screen.frame
        )
        // A 38pt notched bar: the bar bottom is 862, the 25pt item is centred.
        let item = NSRect(x: 700, y: 868.5, width: 24, height: 25)
        let point = StatusMenuPresentationPolicy.anchorPoint(
            for: item,
            screens: [hiddenBarScreen],
            majorVersion: 27
        )
        #expect(point?.x == item.minX)
        #expect(
            point?.y == 862
                - StatusMenuPresentationPolicy.liquidGlassMenuTopPadding
        )
        #expect(visibleMenuTop(for: point, majorVersion: 27) == 862)
    }

    @Test func theMenuTopPaddingStartsWithLiquidGlass() {
        #expect(StatusMenuPresentationPolicy.liquidGlassMenuTopPadding == 5)
        #expect(StatusMenuPresentationPolicy.menuTopPadding(majorVersion: 13) == 0)
        #expect(StatusMenuPresentationPolicy.menuTopPadding(majorVersion: 15) == 0)
        #expect(StatusMenuPresentationPolicy.menuTopPadding(majorVersion: 26) == 5)
        #expect(StatusMenuPresentationPolicy.menuTopPadding(majorVersion: 27) == 5)

        // macOS 13–15 place the menu at the popUp point; macOS 26+ moves the
        // point down to compensate for the Liquid Glass window's upward draw.
        let preLiquidGlass = StatusMenuPresentationPolicy.anchorPoint(
            for: statusItemRect,
            gap: 4,
            majorVersion: 15
        )
        let tahoe = StatusMenuPresentationPolicy.anchorPoint(
            for: statusItemRect,
            gap: 4,
            majorVersion: 26
        )
        #expect(preLiquidGlass.y == statusItemRect.minY - 4)
        #expect(tahoe.y == statusItemRect.minY - 4 - 5)
        #expect(
            visibleMenuTop(for: tahoe, majorVersion: 26)
                == statusItemRect.minY - 4
        )
    }

    @Test func theBuiltInDisplayBelowAnExternalOneAnchorsBelowItsMenuBar() {
        // Measured macOS 27 layout: the lower 1800×1169 built-in Retina display
        // is the main display with a 39pt menu bar; the 2560×1440 external
        // display sits above it. `visibleFrame.maxY` is the built-in bar's
        // lower edge, so clamping the popUp point there used to lift the menu
        // into the bar and collapse its version row into an up-chevron.
        let builtIn = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_800, height: 1_169),
            visibleFrame: NSRect(x: 0, y: 86, width: 1_800, height: 1_044)
        )
        let external = StatusPanelShortcutScreen(
            frame: NSRect(x: -760, y: 1_169, width: 2_560, height: 1_440),
            visibleFrame: NSRect(x: -760, y: 1_169, width: 2_560, height: 1_440)
        )
        let item = NSRect(x: 1_536, y: 1_136, width: 42, height: 27)

        let point = StatusMenuPresentationPolicy.anchorPoint(
            for: item,
            screens: [builtIn, external],
            majorVersion: 27
        )
        let menuTop = visibleMenuTop(for: point, majorVersion: 27)
        let macOS26Point = StatusMenuPresentationPolicy.anchorPoint(
            for: item,
            screens: [builtIn, external],
            majorVersion: 26
        )

        #expect(point?.x == item.minX)
        #expect(point?.y == 1_125)
        #expect(macOS26Point?.y == 1_125)
        #expect(menuTop == builtIn.visibleFrame.maxY)
        #expect(builtIn.visibleFrame.maxY == 1_130)
    }

    @Test func theExternalDisplayAboveUsesItsOwnNotchlessBarGeometry() {
        // The upper external display's visibleFrame does not reserve its 30pt
        // menu bar, so the derived bar bottom comes from the centred status
        // item. The anchor still lands the menu below that bar.
        let builtIn = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_800, height: 1_169),
            visibleFrame: NSRect(x: 0, y: 86, width: 1_800, height: 1_044)
        )
        let external = StatusPanelShortcutScreen(
            frame: NSRect(x: -760, y: 1_169, width: 2_560, height: 1_440),
            visibleFrame: NSRect(x: -760, y: 1_169, width: 2_560, height: 1_440)
        )
        let item = NSRect(x: 1_536, y: 2_580.5, width: 42, height: 27)

        let point = StatusMenuPresentationPolicy.anchorPoint(
            for: item,
            screens: [builtIn, external],
            majorVersion: 27
        )
        let menuTop = visibleMenuTop(for: point, majorVersion: 27)
        let derivedBarBottom = 2 * item.midY - external.frame.maxY

        #expect(point?.x == item.minX)
        #expect(point?.y == 2_571.5)
        #expect(menuTop == item.minY - 4)
        #expect(derivedBarBottom == 2_579)
        #expect(menuTop < derivedBarBottom)
    }

    @Test func aSecondaryDisplayBelowTheMainDisplayStillAnchorsToItsOwnBar() {
        // A screen above the clicked display is not what broke the anchor:
        // the same geometry must hold with the secondary display below the
        // main display in negative screen coordinates. Its visibleFrame does
        // not reserve the bar, so the centred status item must supply the
        // bar's lower edge and the clamp must work with negative values.
        let main = StatusPanelShortcutScreen(
            frame: NSRect(x: 0, y: 0, width: 1_440, height: 900),
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 875)
        )
        let below = StatusPanelShortcutScreen(
            frame: NSRect(x: 240, y: -1_080, width: 1_440, height: 1_080),
            visibleFrame: NSRect(x: 240, y: -1_080, width: 1_440, height: 1_080)
        )
        // A 31pt bar spans y = -31 ... 0; a 22pt item is centred in it, so
        // its natural 4pt-gap anchor (-30.5) falls inside the bar and clamps.
        let barBottom: CGFloat = -31
        let barHeight: CGFloat = 31
        let itemHeight: CGFloat = 22
        let item = NSRect(
            x: 900,
            y: barBottom + (barHeight - itemHeight) / 2,
            width: 24,
            height: itemHeight
        )

        let point = StatusMenuPresentationPolicy.anchorPoint(
            for: item,
            screens: [main, below],
            majorVersion: 27
        )
        let menuTop = visibleMenuTop(for: point, majorVersion: 27)

        #expect(point?.x == item.minX)
        #expect(
            point?.y == barBottom
                - StatusMenuPresentationPolicy.liquidGlassMenuTopPadding
        )
        #expect(menuTop == barBottom)
        #expect(menuTop <= below.visibleFrame.maxY)
    }

    @Test func theBarBottomUsesTheLowerGeometrySource() {
        // A stale reserved edge above the centred value must not win.
        let lower = StatusMenuPresentationPolicy.menuBarBottom(
            statusItemScreenRect: statusItemRect,
            screenFrame: screen.frame,
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 890)
        )
        #expect(lower == 875)

        // A reserved edge below the centred value still clamps lower; opening
        // two points low is safe, clipping the first row is not.
        let lowerReserved = StatusMenuPresentationPolicy.menuBarBottom(
            statusItemScreenRect: statusItemRect,
            screenFrame: screen.frame,
            visibleFrame: NSRect(x: 0, y: 0, width: 1_440, height: 860)
        )
        #expect(lowerReserved == 860)
    }

    private func visibleMenuTop(
        for point: NSPoint?,
        majorVersion: Int
    ) -> CGFloat {
        (point?.y ?? CGFloat.nan)
            + StatusMenuPresentationPolicy.menuTopPadding(majorVersion: majorVersion)
    }

    private func decision(
        rect: NSRect?,
        visible: Bool,
        attempt: Int
    ) -> StatusMenuPresentationDecision {
        StatusMenuPresentationPolicy.decision(
            menuBarRect: rect,
            isStatusItemVisible: visible,
            screens: [screen],
            attempt: attempt
        )
    }
}
