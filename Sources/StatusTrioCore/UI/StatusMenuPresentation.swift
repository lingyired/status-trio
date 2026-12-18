import AppKit
import Foundation

/// The outcome of preparing the right-click context menu (#302).
enum StatusMenuPresentationDecision: Equatable {
    /// The status item's screen geometry is trustworthy: pop the menu now.
    case present
    /// The status item geometry is briefly unusable (AppKit lifecycle churn, a
    /// display reconfiguration, or a status-bar visibility toggle). Wait one
    /// run-loop turn and try again instead of popping the menu at a stale spot.
    case retry
}

/// Guards the right-click context menu against the transient, wrong geometry
/// AppKit reports around status-item and menu-bar lifecycle changes.
///
/// The panel presentation path already validates the status item's screen rect
/// through `StatusPanelShortcutPresentationPolicy`; the context menu used the
/// button's local bounds directly, so it had no way to notice that the rect was
/// momentarily wrong and could pop up offset from the icon (#302). This policy
/// reuses the same validation and, instead of presenting at a bad anchor, asks
/// for one more frame until the geometry settles.
enum StatusMenuPresentationPolicy {
    /// Extra run-loop turns to wait before presenting with whatever geometry is
    /// available. A status item that received a click is laid out again within a
    /// frame or two, so this only caps the pathological case; it is not a
    /// user-visible delay on the normal path.
    static let maximumRetries = 2

    /// How far above the `popUp(positioning:at:in:)` point AppKit draws the
    /// Liquid Glass menu window on macOS 26 and later. Measured as about 5pt
    /// on macOS 27.3; without compensating, an anchor clamped to the menu
    /// bar's lower edge puts the drawn top inside the bar, and AppKit turns
    /// the first row (the version line) into a scrollable menu with an
    /// upward chevron (#302).
    static let liquidGlassMenuTopPadding: CGFloat = 5

    /// How far below the intended visible menu top the `popUp` point must sit
    /// on `majorVersion`. macOS 13–15 draw the menu at the point itself and
    /// need no offset; macOS 26 and later use the Liquid Glass menu chrome.
    static func menuTopPadding(
        majorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> CGFloat {
        majorVersion >= 26 ? liquidGlassMenuTopPadding : 0
    }

    static func decision(
        menuBarRect: NSRect?,
        isStatusItemVisible: Bool,
        screens: [StatusPanelShortcutScreen],
        attempt: Int
    ) -> StatusMenuPresentationDecision {
        if isStatusItemVisible,
           let menuBarRect,
           StatusPanelShortcutPresentationPolicy.isUsableMenuBarRect(
               menuBarRect,
               screens: screens
           ) {
            return .present
        }
        // After the retry budget the menu is presented anyway rather than
        // swallowing the click; a clickable status item never reaches this
        // branch in practice.
        return attempt < maximumRetries ? .retry : .present
    }

    /// The screen point to pass to `NSMenu.popUp` so the menu's top-left corner
    /// lands just below the status item and never inside the menu bar.
    ///
    /// The menu used to be anchored in the status button's own coordinates at
    /// `button.bounds.maxY + 4`. The status item is vertically centred inside
    /// the menu bar, so on macOS 15 (a 38pt notched bar) that point still fell
    /// inside the bar: the menu's top edge started under the menu bar, its first
    /// row (the version line) was clipped, and AppKit turned the menu into a
    /// scrollable one with a chevron — the "version only appears after hovering,
    /// and the menu drops down" bug. macOS 26/27's menu-bar geometry differs, so
    /// the old offset happened to land below the bar, but those releases also
    /// draw the Liquid Glass menu window about 5pt above the popUp point.
    /// Screen coordinates, a clamp on the visible top edge, and the
    /// version-specific `menuTopPadding` keep the drawn menu out of the bar on
    /// every supported release.
    static func anchorPoint(
        for statusItemScreenRect: NSRect,
        gap: CGFloat = 4,
        menuBarBottom: CGFloat? = nil,
        majorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> NSPoint {
        // First compute where the menu's visible top edge should land, then
        // move the popUp point down by the OS-specific AppKit top padding so
        // the drawn menu matches it. Clamping the popUp point itself to the bar
        // bottom left the menu lifted into the bar by that padding on macOS 26+.
        var menuTop = statusItemScreenRect.minY - max(0, gap)
        // Never let the menu's top edge start inside the menu bar strip. The
        // status item is vertically centred in the bar, so "a few points below
        // its bottom" can still land above the bar's lower edge (macOS 15's
        // 38pt bar with a notch). Clamping to the bar bottom guarantees the
        // first row — the version line — is never clipped into a scroll menu.
        if let menuBarBottom {
            menuTop = min(menuTop, menuBarBottom)
        }
        return NSPoint(
            x: statusItemScreenRect.minX,
            y: menuTop - menuTopPadding(majorVersion: majorVersion)
        )
    }

    /// The `popUp` point for a status item, deriving the menu-bar bottom from
    /// the item's screen rect instead of trusting one geometry source.
    ///
    /// `NSScreen.visibleFrame` normally reserves the menu bar, but it does not
    /// while the bar is auto-hidden, revealed in full screen, or reported
    /// stale during display churn. Using the reserved area alone then leaves the
    /// menu's first row (the version line) inside the bar and AppKit turns the
    /// menu into a scrollable one with an upward chevron (#302).
    static func anchorPoint(
        for statusItemScreenRect: NSRect,
        screens: [StatusPanelShortcutScreen],
        majorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> NSPoint? {
        let centre = NSPoint(
            x: statusItemScreenRect.midX,
            y: statusItemScreenRect.midY
        )
        guard let host = screens.first(where: { $0.frame.contains(centre) })
            ?? screens.first
        else {
            return nil
        }
        return anchorPoint(
            for: statusItemScreenRect,
            menuBarBottom: menuBarBottom(
                statusItemScreenRect: statusItemScreenRect,
                screenFrame: host.frame,
                visibleFrame: host.visibleFrame
            ),
            majorVersion: majorVersion
        )
    }

    /// The bottom edge of the menu bar on the host screen.
    ///
    /// The status item is vertically centred in the bar, so its screen centre
    /// and the screen top give the bar height without reading a preference: for
    /// a bar of height H on a screen whose top is T, the item's centre is
    /// T − H/2 and the bar bottom is 2 × centre − T. Taking the lower of that
    /// and the reserved visible area keeps the menu's top row out of the bar
    /// whether `visibleFrame` reserves the bar or not.
    static func menuBarBottom(
        statusItemScreenRect: NSRect,
        screenFrame: NSRect,
        visibleFrame: NSRect
    ) -> CGFloat {
        let centredBarBottom = 2 * statusItemScreenRect.midY - screenFrame.maxY
        return min(visibleFrame.maxY, centredBarBottom)
    }

    /// The status button's rect in screen coordinates.
    @MainActor
    static func statusItemScreenRect(for button: NSStatusBarButton) -> NSRect? {
        guard let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }
}
