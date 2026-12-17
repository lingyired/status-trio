import AppKit

/// One text instance's ink, drawn live into the status button's backing store.
///
/// This is the model Stats uses for its menu-bar readouts: a plain view draws
/// the text itself, with the appearance that is current when AppKit calls
/// `draw(_:)`. Nothing is cached as a bitmap, so a Space swipe between a light
/// and a dark wallpaper re-resolves the ink as the bar redraws — a cached layer
/// or image keeps whatever colour it was rasterized with.
///
/// The view is sized to the instance's measurement and centred in the button,
/// exactly like the template image view it replaces.
@MainActor
final class MenuBarInstanceTextView: NSView {
    private var input: MenuBarRenderInput
    private var measurement: MenuBarInstanceMeasurement
    /// The appearance the ink was last drawn with. Kept only so a change can
    /// invalidate the view even when AppKit does not call
    /// `viewDidChangeEffectiveAppearance` (a Space swipe redraws the bar without
    /// changing the app appearance).
    private var drawnAppearanceName: String?

    init(input: MenuBarRenderInput, measurement: MenuBarInstanceMeasurement) {
        self.input = input
        self.measurement = measurement
        super.init(frame: NSRect(
            origin: .zero,
            size: NSSize(width: measurement.totalWidth, height: measurement.totalHeight)
        ))
        setAccessibilityElement(false)
        autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        // A layer-backed view draws into its own backing store, so AppKit's
        // menu-bar replicant can snapshot the layer instead of walking the view.
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MenuBarInstanceTextView does not support NSCoder")
    }

    /// Adopts a new render input. A change that alters the raster also changes
    /// the view's size, which the caller applies afterwards.
    func update(input: MenuBarRenderInput, measurement: MenuBarInstanceMeasurement) {
        self.input = input
        self.measurement = measurement
        invalidateInk()
    }

    /// Test-visible: how many times the live ink was drawn.
    private(set) var drawCount = 0
    /// Test-visible: how many times the ink was marked stale. `needsDisplay`
    /// alone is not usable as evidence: a view outside a window can be asked to
    /// display and clear the flag without ever reaching `draw(_:)`.
    private(set) var invalidationCount = 0
    /// Test-visible: the appearance name the last draw resolved against.
    private(set) var lastDrawnAppearanceName: String?

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else { return }
        let scale = window?.backingScaleFactor ?? 2
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        _ = MenuBarInstanceRenderer.drawLive(
            input,
            measurement: measurement,
            appearance: effectiveAppearance,
            scale: scale
        )
        drawCount += 1
        lastDrawnAppearanceName = effectiveAppearance.name.rawValue
        drawnAppearanceName = lastDrawnAppearanceName
    }


    /// Marks the ink stale for the current appearance. Called by the runtime
    /// when the bar's appearance changed through a path that does not redraw
    /// the view on its own.
    func invalidateInk() {
        invalidationCount += 1
        needsDisplay = true
    }
}
