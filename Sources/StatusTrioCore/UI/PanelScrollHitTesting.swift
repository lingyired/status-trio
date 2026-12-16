import AppKit

/// Routes a scroll-wheel event to the view under the pointer, but only when
/// that view can actually scroll (issue #237).
///
/// The status panel owns one stable outer scroll view. When its content fits,
/// the wheel still adjusts volume; only actual overflow takes the wheel for
/// scrolling. Keeping this decision separate from the controller makes both
/// cases testable with real AppKit views.
@MainActor
enum PanelScrollHitTesting {
    static func pointerIsOverScrollableScrollView(
        at pointInRootView: NSPoint,
        in rootView: NSView
    ) -> Bool {
        // NSView.hitTest takes a point in its superview's coordinate system.
        // Hosting views are flipped, while their window's container may not be.
        let hitTestPoint = rootView.superview.map {
            rootView.convert(pointInRootView, to: $0)
        } ?? pointInRootView
        var view = rootView.hitTest(hitTestPoint)
        while let currentView = view {
            if let scrollView = currentView as? NSScrollView,
               scrollView.hasVerticalOverflow {
                return true
            }
            view = currentView.superview
        }
        return false
    }

    /// True when the panel's own scroll surface overflows, wherever the pointer
    /// is. The wheel must not become a volume change while the page still has
    /// content below the fold: a pointer between rows (a separator, a card gap,
    /// or a row that hit-tests to the hosting view) can otherwise miss the
    /// scroll view and swallow the gesture as an inaudible volume step.
    static func panelHasOverflowingScrollView(in rootView: NSView) -> Bool {
        firstScrollView(in: rootView)?.hasVerticalOverflow ?? false
    }

    private static func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView { return scrollView }
        for subview in view.subviews {
            if let found = firstScrollView(in: subview) { return found }
        }
        return nil
    }
}

extension NSScrollView {
    /// True when the document is taller than the viewport, so a vertical wheel
    /// event can actually move it.
    var hasVerticalOverflow: Bool {
        guard let documentView else { return false }
        return documentView.frame.height - contentView.bounds.height > 0.5
    }
}
