import AppKit
import Combine
import QuartzCore
import SwiftUI

/// The status panel window.
///
/// Issue #186 removes the arrow that `NSPopover` draws. AppKit has no public API
/// to hide it, so the panel is now a borderless `NSPanel` that reproduces the
/// popover's behaviour itself:
///
/// - a user-selectable background (issue #233): native Liquid Glass on
///   macOS 26+ (`NSGlassEffectView`), the pre-Tahoe `NSVisualEffectView`
///   material, or an opaque fill that follows light / dark. Reduce
///   Transparency always forces the opaque fill;
/// - anchored placement with the same edge semantics, gap, screen clamping and
///   flip-to-the-other-side fallback as `NSPopover`;
/// - outside-click dismissal, Escape, app deactivation and the status item's
///   own toggle all close it.
///
/// The panel keeps `NSWindow.contentViewController` as its content owner so the
/// controller's five-second retention contract still applies unchanged.
@MainActor
final class AnchoredStatusPanel: NSPanel {
    static let didCloseNotification = Notification.Name(
        "StatusTrioAnchoredStatusPanelDidClose"
    )
    static let cornerRadius: CGFloat = 16

    /// Called once for every close, on the main actor, after the panel is off
    /// screen. Replaces `NSPopoverDelegate.popoverDidClose(_:)`.
    var onClose: (() -> Void)?

    /// Consulted before Escape closes this panel. Returning `true` means the
    /// handler consumed the key, for example to close an attached detail first.
    var onUnhandledEscape: (() -> Bool)?

    /// Called once when the panel's reveal begins, with whether that reveal is
    /// animated. The controller uses it to start an attached detail's fade at
    /// the same moment, so a restored group appears as one surface.
    var onRevealBegin: ((Bool) -> Void)?

    /// Called for a mouse-down delivered inside this panel. The controller uses
    /// it to turn a hover-opened group into the normal click presentation.
    var onPointerDown: (() -> Void)?

    /// Set for the Debug background-testing route so the panel stays visible
    /// while another application remains active. The controller owns this
    /// value and leaves it false for normal interaction.
    var disablesDismissOnResignForTesting: Bool = false

    /// Consulted by the focus-loss observers (`didResignActive` and another app
    /// activating). Returning `true` defers the close for this notification so
    /// a click on the status item is left to the item's own toggle instead of
    /// closing on mouse-down and reopening on mouse-up (issue #224 follow-up).
    /// The controller wires it to the current pointer and mouse-button state;
    /// `nil` keeps the native "always dismiss on focus loss" behaviour.
    var shouldDeferDismissalOnFocusLoss: (() -> Bool)?

    /// Set only for the Debug background-testing route. A visible nonactivating
    /// panel can still become key when AppKit orders it in; refusing key status
    /// keeps application activation and keyboard focus with the user's app.
    var disablesKeyWindowForTesting: Bool = false {
        didSet {
            becomesKeyOnlyIfNeeded = disablesKeyWindowForTesting
        }
    }

    /// The normal status panel orders itself in regardless of the active app.
    /// Background tests use a normal front order so an active app's windows can
    /// remain above it.
    var avoidsOrderFrontRegardlessForTesting: Bool = false

    /// Height budget shared with the SwiftUI content. The window and the
    /// content must agree on it so overflowing content scrolls instead of
    /// growing the window past the screen (#237).
    let layoutMetrics = StatusPanelLayoutMetrics()

    private var anchor: StatusPanelAnchor?
    private var anchorView: NSView?
    private var anchorRectInView: NSRect = .zero
    private var preferredEdge: NSRectEdge = .minY
    /// Clearance reserved for an auto-hidden Dock on the anchored edge (#229).
    private var dockInset = DockReveal.noInset

    /// The Dock clearance the main panel was placed with. The attached detail
    /// window reuses the same screen budget.
    var currentDockInset: NSEdgeInsets { dockInset }
    private var showCancellables: Set<AnyCancellable> = []

    /// How the panel first appears. Click/shortcut/Dock keep the historical
    /// short fade; the hover path (#355) uses a small drop so the panel reads as
    /// extending out of the menu bar rather than blinking on.
    enum RevealStyle {
        case fade
        /// A small downward travel, shared with the detail, used when the user
        /// picks the drop animation for the click/shortcut path.
        case drop
        /// A short horizontal travel from the anchor, used for the slide
        /// animation.
        case slide
        /// A very short fade.
        case quick
        /// Hover with the attached detail window visible: a slightly longer
        /// fade, shared with the detail, so the two windows stay in step and
        /// no frame movement can make the detail chase the summary.
        case hoverFade
        case hoverDrop
        /// No transition: the panel and its detail appear at once.
        case none
    }

    /// Set by `show` between ordering the window in transparent and revealing it
    /// once the first layout has settled, so a size correction never flashes.
    private var pendingReveal = false
    private var pendingRevealStyle: RevealStyle = .fade
    private var hasNotifiedReveal = false
    /// Non-zero while a reveal drop/slide animation is moving the window frame.
    /// A content measurement that arrives before it settles must retarget the
    /// running animation; otherwise the animation's final frame write snaps
    /// the panel back to its initial, shorter measurement and the taller
    /// content never grows the window.
    private var revealFrameAnimationToken = 0
    private var revealFrameAnimationDuration: TimeInterval = 0
    /// Whether the current presentation already chose its starting alpha. The
    /// summary owner resets it when a new group presentation begins, so a
    /// resize notification cannot restart the reveal.
    private var hasStartedDetailPresentation = false

    /// Marks the start of a new group presentation. The next `showAsDetail`
    /// then decides the starting alpha; later syncs leave it alone.
    func beginDetailPresentation() {
        hasStartedDetailPresentation = false
    }

    /// Lock the actual selected side for this presentation. Intermediate layout
    /// heights cannot flip it; only a placement-environment change renews it.
    private var lockedResizeAnchor: StatusPanelAnchor?
    private var lockedResizeFrame: NSRect?
    private var lockedResizeEdge: NSRectEdge?
    /// The clamped vertical travel bounds for the current placement, refreshed
    /// by `lockResizePlacement` so an animated resize can translate the panel
    /// instead of growing off screen (#321).
    private var verticalPlacementBounds: ClosedRange<CGFloat>?
#if DEBUG
    /// Number of window frame writes since the last reset. Issue #259 uses it in
    /// the convergence regression and in the live diagnostic; release builds
    /// omit it.
    private(set) var frameWriteCount = 0

    func resetFrameWriteCount() {
        frameWriteCount = 0
    }

    /// The window follows measured layout; it has no separate animation or pin.
    var resizeDiagnostics: StatusPanelResizeDiagnostics {
        StatusPanelResizeDiagnostics(
            windowHeight: frame.height,
            anchoredEdgeY: lockedResizeEdge == .maxY ? frame.minY : frame.maxY,
            targetHeight: layoutMetrics.contentHeight ?? frame.height,
            presentedHeight: frame.height,
            frameWriteCount: frameWriteCount
        )
    }
#endif
    /// Coalesces the three things that can change the window's frame: a content
    /// measurement, the window's own resize, and a screen / Dock / Space change
    /// (issue #259). Each one is applied once, on a later main-actor turn.
    private let layoutUpdateScheduler: StatusPanelLayoutUpdateScheduler
    /// Drives the detail page's side-window height at 120 Hz instead of the
    /// AppKit 60 Hz animator, so page switches track the same clock as the
    /// 120 Hz disclosure lists.
    private let detailResizeCoordinator = StatusPanelResizeCoordinator()
    private var detailResizeCancellable: AnyCancellable?
    private lazy var layoutCoordinator = StatusPanelLayoutCoordinator(
        scheduler: layoutUpdateScheduler,
        applyContentSize: { [weak self] size in self?.applyContentSize(size) },
        reposition: { [weak self] in self?.repositionPlacementOnly() },
        remeasure: { [weak self] in self?.remeasureContent() }
    )
    /// Set while content is installed; asks the hosting controller to report its
    /// size again after the height budget changed.
    private var invalidateContentMeasurement: (() -> Void)?
    /// The hosting controller currently installed as the panel's content.
    private weak var contentHost: NSViewController?

    /// Non-nil while this panel hosts the attached detail page. The frame then
    /// follows the side placement instead of an anchor rectangle.
    private var detailPlacement: StatusPanelDetailPlacement.Placement?

    /// Whether `host` is the content currently installed.
    func isCurrentContentHost(_ host: NSViewController) -> Bool {
        contentHost === host
    }

    init(layoutUpdateScheduler: StatusPanelLayoutUpdateScheduler? = nil) {
        self.layoutUpdateScheduler = layoutUpdateScheduler
            ?? StatusPanelLayoutUpdateScheduler { operation in
                Task { @MainActor in operation() }
            }
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
        isMovable = false
        isMovableByWindowBackground = false
        detailResizeCoordinator.duration = 0.16
        detailResizeCancellable = detailResizeCoordinator.$presentedHeight
            .dropFirst()
            .sink { [weak self] height in self?.applyDetailPresentedHeight(height) }
    }

    /// A borderless, non-activating panel is only key when it says so.
    override var canBecomeKey: Bool { !disablesKeyWindowForTesting }
    override var canBecomeMain: Bool { false }

    @objc(_hasActiveAppearanceIgnoringKeyFocus)
    private func keepsActiveGlassAppearanceIgnoringKeyFocus() -> Bool {
        true
    }

    var isShown: Bool { isVisible }

    // MARK: - Content

    /// Wraps the SwiftUI hosting controller in the panel's glass background and
    /// keeps the window sized to the content's intrinsic size.
    ///
    /// Sizing is driven by `StatusPanelHostingController.viewDidLayout`, not by
    /// the wrapper's own layout pass: the hosting view is the thing whose
    /// intrinsic size changes when a row expands.
    func installContent<Content: View>(
        _ hostingController: StatusPanelHostingController<Content>,
        backgroundStyle: PanelBackgroundStyle,
        liquidGlassAppearance: LiquidGlassAppearance = .standard,
        measurementID: UUID? = nil
    ) {
        layoutMetrics.attachWindow(measurementID: measurementID) { [weak self] height in
            guard let self else { return }
            self.requestContentSize(NSSize(width: 330, height: height))
        }
        contentHost = hostingController
        hostingController.onLayout = { [weak self, weak hostingController] size in
            guard let self, let hostingController else { return }
            // A replaced host can still finish a delayed layout pass. Only the
            // content that is installed now may drive the window (issue #259).
            guard self.isCurrentContentHost(hostingController) else { return }
            // The fills-window scroll area accepts any proposed height, so an
            // unbounded `sizeThatFits` can report infinity. Never pass that to
            // the window: `cappedContentSize` would clamp it to the whole
            // screen budget and leave the summary top-aligned above a blank
            // area on its first open. Use the measured natural height when we
            // have one; otherwise wait for `measure(contentHeight:)`.
            guard let height = self.layoutMetrics.contentHeight ?? Self.finiteHeight(size.height) else {
                return
            }
            self.requestContentSize(NSSize(width: size.width, height: height))
        }
        invalidateContentMeasurement = { [weak hostingController] in
            guard let hostingController else { return }
            hostingController.invalidateSizeMeasurement()
            // Clearing the cache alone does not schedule a layout pass, so the
            // host would never report again. Drive the pass here: the re-measure
            // must produce a fresh measurement, not silently do nothing.
            hostingController.view.needsLayout = true
            hostingController.view.layoutSubtreeIfNeeded()
        }
        layoutCoordinator.invalidate()
        let controller = StatusPanelContentViewController(
            hostingController: hostingController,
            backgroundStyle: backgroundStyle,
            liquidGlassAppearance: liquidGlassAppearance
        )
        contentViewController = controller
    }

    /// Swaps the panel background in place when the setting changes. No-op when
    /// no content is installed yet; the next `installContent` uses the current
    /// style.
    func applyBackgroundStyle(_ style: PanelBackgroundStyle) {
        (contentViewController as? StatusPanelContentViewController)?
            .applyBackgroundStyle(style)
    }

    func applyLiquidGlassAppearance(_ appearance: LiquidGlassAppearance) {
        (contentViewController as? StatusPanelContentViewController)?
            .applyLiquidGlassAppearance(appearance)
    }

    func refreshLiquidGlassAppearanceForSystemColors() {
        (contentViewController as? StatusPanelContentViewController)?
            .refreshLiquidGlassAppearanceForSystemColors()
    }

    /// Rebuilds the background for a Reduce Transparency change without touching
    /// the window or its SwiftUI content.
    func refreshBackgroundForAccessibilityChange() {
        (contentViewController as? StatusPanelContentViewController)?
            .refreshBackgroundForAccessibilityChange()
    }

    // MARK: - Presentation

    func show(
        relativeTo rect: NSRect,
        of view: NSView,
        preferredEdge: NSRectEdge,
        dockInset: NSEdgeInsets = DockReveal.noInset,
        revealStyle: RevealStyle = .fade
    ) {
        anchorView = view
        anchorRectInView = rect
        self.preferredEdge = preferredEdge
        self.dockInset = dockInset
        anchor = StatusPanelAnchor(
            screenRect: Self.screenRect(for: rect, in: view),
            preferredEdge: preferredEdge
        )
        // Publish the height cap before the content loads so the first layout
        // already measures against it; otherwise the first frame would be the
        // full, off-screen height (#237).
        updateLayoutMetrics()
        installShowObservers()
        revealFrameAnimationToken = 0
        revealFrameAnimationDuration = 0

        if let content = contentViewController as? StatusPanelContentViewController {
            // Touching `view` loads it; macOS 13 has no `loadViewIfNeeded`.
            _ = content.view
            content.view.layoutSubtreeIfNeeded()
            applyInitialContentSize()
        }
        // Order the window in already sized but fully transparent. The first
        // layout pass after this can still correct the content size; doing it
        // while invisible and then fading the panel in hides the jump that read
        // as a flash on open.
        alphaValue = 0
        layoutMetrics.setPresented(true)
        if avoidsOrderFrontRegardlessForTesting {
            orderFront(nil)
        } else {
            orderFrontRegardless()
        }
        invalidateShadow()
        pendingReveal = true
        pendingRevealStyle = revealStyle
        hasNotifiedReveal = false
        DispatchQueue.main.async { [weak self] in
            self?.revealAfterSettling()
        }
    }

    /// Shows this panel as the attached detail window beside the summary.
    /// Placement comes from `StatusPanelDetailPlacement`; the window only
    /// sizes itself to its measured content and keeps its top edge.
    /// `revealingWithSummary` starts the detail fully transparent so the
    /// summary's reveal fade can bring both windows in on the same clock. When
    /// the summary is already on screen (a detail switch), it shows at once.
    func showAsDetail(
        in placement: StatusPanelDetailPlacement.Placement,
        revealingWithSummary: Bool
    ) {
        // A repeated sync while the group is opening (the summary resizes, a
        // screen notification fires) must not restart the reveal. Only the
        // first sync of a presentation, marked by the summary owner, decides
        // the starting alpha.
        detailPlacement = placement
        anchor = nil
        anchorView = nil
        anchorRectInView = .zero
        updateLayoutMetrics()
        installShowObservers()
        settleDetailLayout()
        if !hasStartedDetailPresentation {
            hasStartedDetailPresentation = true
            alphaValue = revealingWithSummary ? 0 : 1
        }
        layoutMetrics.setPresented(true)
        if avoidsOrderFrontRegardlessForTesting {
            orderFront(nil)
        } else {
            orderFrontRegardless()
        }
        invalidateShadow()
    }

    /// Lays the detail content out once more while the window is still
    /// transparent, so the reveal uses the height the group will keep instead
    /// of the first, incomplete measurement.
    private func settleDetailLayout() {
        guard let content = contentViewController as? StatusPanelContentViewController else {
            return
        }
        _ = content.view
        content.view.layoutSubtreeIfNeeded()
        applyInitialContentSize()
    }

    /// Applies the reveal opacity inside the caller's animation group. The
    /// summary reveal already runs with `allowsImplicitAnimation`, so setting
    /// the value here commits in the same transaction and both windows change
    /// opacity on the same frame instead of starting a second animation.
    func revealDetailInGroup(animated: Bool = true) {
        guard isVisible else { return }
        settleDetailLayout()
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            alphaValue = 1
            return
        }
        // `animator()` inside the summary's animation group animates with that
        // group's duration and commits in the same transaction; a plain
        // assignment would make the window opaque at once.
        animator().alphaValue = 1
    }

    /// Fades the attached detail in with the same curve as the summary, for
    /// presentations that are not driven by the summary's own reveal.
    func revealDetail(duration: TimeInterval = 0.08) {
        guard isVisible else { return }
        settleDetailLayout()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            alphaValue = 1
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.allowsImplicitAnimation = true
            self.animator().alphaValue = 1
        } completionHandler: {
            Task { @MainActor [weak self] in
                guard let self, self.isVisible, self.alphaValue < 1 else { return }
                self.alphaValue = 1
            }
        }
    }

    /// Hides the attached detail without running the close callback. Used when
    /// the route changes or the setting turns the side panel off.
    func hideDetail() {
        detailPlacement = nil
        hasStartedDetailPresentation = false
        detailResizeCoordinator.cancel()
        layoutMetrics.setPresented(false)
        guard isVisible else { return }
        orderOut(nil)
    }

    /// Runs one runloop turn after `show`, lays the content out once more, applies
    /// any corrected size while still transparent, and fades the panel in. A
    /// single, short fade reads as the panel simply appearing, rather than a
    /// window that lands at one height and then snaps to another.
    private func revealAfterSettling() {
        guard isVisible, pendingReveal else {
            pendingReveal = false
            return
        }
        pendingReveal = false
        let style = pendingRevealStyle
        pendingRevealStyle = .fade
        contentViewController?.view.layoutSubtreeIfNeeded()
        applyInitialContentSize()
        if style == .none || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            notifyRevealBegin(animated: false)
            alphaValue = 1
            return
        }
        // The reveal callback runs inside the same animation group that fades
        // the summary, so both windows' opacity changes commit in one
        // transaction and start on the same frame.
        switch style {
        case .fade:
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.08
                context.allowsImplicitAnimation = true
                self.notifyRevealBegin()
                self.animator().alphaValue = 1
            }
        case .hoverFade:
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                context.allowsImplicitAnimation = true
                self.notifyRevealBegin()
                self.animator().alphaValue = 1
            }
        case .drop, .hoverDrop:
            // Start a few points higher, nearer the menu-bar icon, and settle
            // down while fading in. The first frame is still fully transparent,
            // so the offset never paints a jump.
            let settledFrame = frame
            var startFrame = settledFrame
            startFrame.origin.y += 10
            setFrame(startFrame, display: false)
            let token = beginRevealFrameAnimation(duration: 0.18)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                context.allowsImplicitAnimation = true
                self.notifyRevealBegin()
                self.animator().setFrame(settledFrame, display: true)
                self.animator().alphaValue = 1
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.finishRevealFrameAnimation(token)
                }
            })
        case .slide:
            // Start a little to the outer side of the anchor and settle in, so
            // the panel reads as sliding out of the menu-bar item. The detail
            // follows its own side of the summary.
            let settledFrame = frame
            var startFrame = settledFrame
            let offsetX: CGFloat
            switch detailPlacement?.side {
            case .left:
                offsetX = -18
            case .right:
                offsetX = 18
            case nil:
                let anchorMidX = anchor?.screenRect.midX ?? settledFrame.midX
                offsetX = settledFrame.midX >= anchorMidX ? 18 : -18
            }
            startFrame.origin.x += offsetX
            setFrame(startFrame, display: false)
            let token = beginRevealFrameAnimation(duration: 0.16)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                context.allowsImplicitAnimation = true
                self.notifyRevealBegin()
                self.animator().setFrame(settledFrame, display: true)
                self.animator().alphaValue = 1
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.finishRevealFrameAnimation(token)
                }
            })
        case .quick:
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.05
                context.allowsImplicitAnimation = true
                self.notifyRevealBegin()
                self.animator().alphaValue = 1
            }
        case .none:
            // Handled above; the switch only needs to stay exhaustive.
            alphaValue = 1
        }
    }

    private func notifyRevealBegin(animated: Bool = true) {
        guard !hasNotifiedReveal else { return }
        hasNotifiedReveal = true
        onRevealBegin?(animated)
    }

    private func beginRevealFrameAnimation(duration: TimeInterval) -> Int {
        revealFrameAnimationDuration = duration
        revealFrameAnimationToken &+= 1
        return revealFrameAnimationToken
    }

    private func finishRevealFrameAnimation(_ token: Int) {
        guard revealFrameAnimationToken == token else { return }
        revealFrameAnimationToken = 0
        revealFrameAnimationDuration = 0
    }

    /// Retargets the in-flight reveal drop/slide animation to a new measured
    /// frame. A plain `setFrame` is overwritten when the original animation
    /// completes, so the corrected height would be lost for good once the
    /// content has already reported its final measurement.
    private func retargetRevealFrameAnimation(to target: NSRect) {
        guard revealFrameAnimationToken != 0 else {
            setFrame(target, display: false)
            return
        }
        revealFrameAnimationToken &+= 1
        let token = revealFrameAnimationToken
        let duration = revealFrameAnimationDuration
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            self.animator().setFrame(target, display: false)
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.finishRevealFrameAnimation(token)
            }
        })
    }

    override func performClose(_ sender: Any?) {
        close()
    }

    override func close() {
        // A hidden window has nothing to tear down; callers rely on `isShown`
        // before they act on a close.
        guard isVisible else { return }
        layoutMetrics.setPresented(false)
        detailPlacement = nil
        detailResizeCoordinator.cancel()
        pendingReveal = false
        pendingRevealStyle = .fade
        revealFrameAnimationToken = 0
        revealFrameAnimationDuration = 0
        lockedResizeAnchor = nil
        lockedResizeFrame = nil
        lockedResizeEdge = nil
        layoutCoordinator.invalidate()
        removeShowObservers()
        super.close()
        NotificationCenter.default.post(name: Self.didCloseNotification, object: self)
        onClose?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            onPointerDown?()
        }
        super.sendEvent(event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if onUnhandledEscape?() == true { return }
            performClose(nil)
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if onUnhandledEscape?() == true { return }
        performClose(nil)
    }

    // MARK: - Placement

    /// The height the last presentation of this detail kept, as a first-frame
    /// floor. A detail page fills in part of its content asynchronously (the
    /// energy ranking, a slow reader's rows), so its very first measurement is
    /// short; opening at that height and then growing reads as the side window
    /// arriving later than the summary. Holding the remembered height until the
    /// real measurement catches up keeps both windows on the same clock.
    var detailHeightFloor: CGFloat?

    /// Sizes the window from the content's current natural measurement, capped
    /// to the screen budget, without a display pass (#237).
    private func applyInitialContentSize() {
        guard let content = contentViewController as? StatusPanelContentViewController else {
            return
        }
        var size = content.intrinsicContentSize
        size.height = layoutMetrics.contentHeight ?? size.height
        if let floor = detailHeightFloor { size.height = max(size.height, floor) }
        guard Self.isFinitePositive(size.width), Self.isFinitePositive(size.height) else { return }
        applyContentFrame(cappedContentSize(size))
    }

    private func applyContentSize(_ size: NSSize) {
        guard Self.isFinitePositive(size.width), Self.isFinitePositive(size.height) else { return }
        let capped = cappedContentSize(size)
        let scale = max(backingScaleFactor, 1)
        let rounded = NSSize(width: ceil(capped.width * scale) / scale, height: ceil(capped.height * scale) / scale)
        applyContentFrame(rounded)
    }

    /// Writes the window frame for a measured content size, or does nothing when
    /// the window already sits at the frame that size produces. The write is not
    /// displayed synchronously: forcing a display here re-enters layout while a
    /// layout pass is still running (issue #259).
    private func applyContentFrame(_ contentSize: NSSize) {
        guard Self.isFinitePositive(contentSize.width),
              Self.isFinitePositive(contentSize.height) else { return }
        // Content already presents its intermediate disclosure height. Starting
        // another window animation here would put layout and chrome on different
        // clocks. Apply only the latest coalesced measurement, once per pixel.
        if detailPlacement == nil, isVisible, !pendingReveal, lockedResizeFrame == nil {
            lockResizePlacement()
        }
        let capped = cappedContentSize(contentSize)
        let scale = max(backingScaleFactor, 1)
        let size = NSSize(width: ceil(capped.width * scale) / scale,
                          height: ceil(capped.height * scale) / scale)
        let target = placementFrame(for: size)
        guard target != frame else { return }
        if detailPlacement != nil, isVisible {
            // A page switch changes the side window's height. Drive it from the
            // 120 Hz coordinator so the glass tracks the display instead of the
            // AppKit animator's 60 Hz clock; contents still snap to their final
            // layout and only the frame eases.
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                detailResizeCoordinator.cancel()
                setFrame(target, display: false)
                invalidateShadow()
            } else {
                detailResizeCoordinator.retarget(to: size.height, fromHeight: frame.height)
            }
        } else if isVisible, revealFrameAnimationToken != 0 {
            retargetRevealFrameAnimation(to: target)
        } else {
            setFrame(target, display: false)
        }
#if DEBUG
        frameWriteCount += 1
#endif
        invalidateShadow()
    }

    /// Applies one 120 Hz tick of the detail height animation. Only the window
    /// frame moves; the SwiftUI content is already at its final height.
    private func applyDetailPresentedHeight(_ height: CGFloat) {
        guard detailPlacement != nil, isVisible else { return }
        let target = placementFrame(for: NSSize(width: frame.width, height: height))
        guard target != frame else { return }
        setFrame(target, display: false)
        if detailResizeCoordinator.isAtTarget(height) {
            invalidateShadow()
        }
    }

    /// The placed frame for a presented height during an animated resize. The
    /// anchor is the one locked when the animation began, so intermediate
    /// heights cannot flip the panel to the other side of the menu bar / Dock.
    private func placementFrameForPresentedHeight(_ height: CGFloat) -> NSRect {
        if let locked = lockedResizeFrame {
            // Lock the edge of the actual selected placement, including flips
            // and screen clamping, rather than rerunning preferredEdge.
            let y: CGFloat
            switch lockedResizeEdge {
            case .maxY: y = locked.minY
            case .minX, .maxX: y = clampedVerticalOrigin(centered: locked.midY, for: height)
            default: y = locked.maxY - height
            }
            return NSRect(x: locked.minX, y: y,
                          width: locked.width, height: height)
        }
        let width = frame.width
        let size = NSSize(width: width, height: height)
        if let anchor = lockedResizeAnchor ?? currentAnchor() {
            return StatusPanelPlacement.frame(
                contentSize: size,
                anchor: anchor,
                screens: NSScreen.screens.map { StatusPanelScreen($0) },
                dockInset: dockInset
            )
        }
        return NSRect(origin: frame.origin, size: size)
    }

    /// The clamped y-origin that keeps a side-Dock panel vertically on screen
    /// for a given presented height. The panel grows from a fixed x-anchor and
    /// translates vertically instead of being compressed; the horizontal side
    /// and the upper/lower travel bounds come from `verticalPlacementBounds` so
    /// the panel never leaves the screen or overlaps the revealed Dock (#321).
    private func clampedVerticalOrigin(centered center: CGFloat, for height: CGFloat) -> CGFloat {
        guard let bounds = verticalPlacementBounds else {
            return center - height / 2
        }
        return StatusPanelPlacement.clampedVerticalOrigin(
            center: center,
            height: height,
            bounds: bounds
        )
    }

    /// Keep the side already visible to the user, including an initial flip.
    /// If the expanded page would need the other side's larger budget, scroll
    /// on the selected side instead of flipping or growing off screen.
    private func lockResizePlacement() {
        lockedResizeAnchor = currentAnchor()
        lockedResizeFrame = frame
        switch lockedResizeAnchor?.preferredEdge {
        case .minX, .maxX: lockedResizeEdge = .minX
        default:
            lockedResizeEdge = frame.midY > (lockedResizeAnchor?.screenRect.midY ?? frame.maxY) ? .maxY : .minY
        }
        guard let screen = screen else { return }
        // Re-derive the budget from the current geometry every time. Never
        // inherit an old, smaller value with `min`, which permanently stuck a
        // small budget once one resize happened to lock it small (#321).
        // The vertical travel bounds span the whole screen for side Docks so
        // the panel grows to its content height and translates instead of being
        // squeezed around the click point (#321).
        let bounds = StatusPanelPlacement.verticalTravelBounds(
            visibleFrame: screen.visibleFrame,
            dockInset: dockInset
        )
        let available: CGFloat
        switch lockedResizeEdge {
        case .maxY: available = bounds.upperBound - frame.minY
        case .minX, .maxX: available = bounds.upperBound - bounds.lowerBound
        default: available = frame.maxY - bounds.lowerBound
        }
        layoutMetrics.update(maximumPanelHeight: max(1, available))
        verticalPlacementBounds = bounds
    }

    // MARK: - Layout scheduling

    /// Receives the content's measured size. The coordinator applies the latest
    /// measurement on a later main-actor turn instead of resizing during the
    /// layout pass that produced it (issue #259).
    private func requestContentSize(_ size: NSSize) {
        guard isVisible,
              Self.isFinitePositive(size.width),
              Self.isFinitePositive(size.height) else { return }
        layoutCoordinator.requestContentSize(size)
    }

    private static func isFinitePositive(_ value: CGFloat) -> Bool {
        value.isFinite && value > 0
    }

    private static func finiteHeight(_ value: CGFloat) -> CGFloat? {
        isFinitePositive(value) ? value : nil
    }

    private func handleWindowResize() {
        guard isVisible, lockedResizeFrame == nil, !detailResizeCoordinator.isAnimating else { return }
        layoutCoordinator.windowDidResize()
    }

    private func handlePlacementEnvironmentChange() {
        guard isVisible else { return }
        lockedResizeAnchor = nil
        lockedResizeFrame = nil
        lockedResizeEdge = nil
        updateLayoutMetrics()
        // Move to the new anchor before locking a side again. Otherwise the old
        // on-screen frame could be mistaken for a flipped placement at the new
        // anchor while a fresh content measurement is still queued.
        repositionPlacementOnly()
        lockResizePlacement()
        layoutCoordinator.placementEnvironmentChanged()
    }

    /// Asks the content to measure itself again after the height budget changed.
    /// Safe to call from a coordinator turn; never from inside `viewDidLayout`.
    private func remeasureContent() {
        guard isVisible else { return }
        invalidateContentMeasurement?()
        guard let content = contentViewController else { return }
        content.view.needsLayout = true
        content.view.layoutSubtreeIfNeeded()
    }

    /// Re-places the window for its current size. A resize notification only
    /// corrects the anchored edge; it must not replay an older content size
    /// (issue #259).
    private func repositionPlacementOnly() {
        guard isVisible else { return }
        let target = placementFrame(for: cappedContentSize(frame.size))
        guard target != frame else { return }
        setFrame(target, display: false)
#if DEBUG
        frameWriteCount += 1
#endif
        invalidateShadow()
    }

    /// Limits a measured content height to the current screen budget (#237).
    ///
    /// The SwiftUI page deliberately reports its natural height even when it
    /// is scrolling inside the capped window. Capping belongs here, at the
    /// window, so a short page can still be shorter than the budget and hug
    /// its content instead of growing to the cap.
    ///
    /// A Dock-presented detail is the exception: it reads as the second column
    /// of the summary, so it fills exactly the summary's height instead of
    /// hugging shorter content (which left it visibly short of the main panel).
    /// A menu bar detail keeps hugging its content and may grow past the
    /// summary up to the screen budget. The scroll area fills the window and
    /// top-aligns the page.
    private func cappedContentSize(_ size: NSSize) -> NSSize {
        if let detailPlacement {
            let height = detailPlacement.limitsToSummaryHeight
                ? detailPlacement.maximumHeight
                : min(size.height, detailPlacement.maximumHeight)
            return NSSize(width: size.width, height: height)
        }
        guard let maximumHeight = layoutMetrics.maximumPanelHeight else { return size }
        return NSSize(width: size.width, height: min(size.height, maximumHeight))
    }

    /// Recomputes how tall the panel may get and hands the number to the
    /// SwiftUI content. Called when the panel opens and whenever the screen,
    /// Dock, menu bar or Space geometry changes while it is open (#237).
    ///
    /// The published value only changes when the number actually changes, so
    /// a resize notification triggered by our own `setFrame` cannot start a
    /// layout/publish loop.
    private func updateLayoutMetrics() {
        if let detailPlacement {
            layoutMetrics.update(maximumPanelHeight: max(1, detailPlacement.maximumHeight))
            return
        }
        guard let currentAnchor = currentAnchor() else { return }
        layoutMetrics.update(
            maximumPanelHeight: StatusPanelPlacement.maximumPanelHeight(
                anchor: currentAnchor,
                screens: NSScreen.screens.map { StatusPanelScreen($0) },
                dockInset: dockInset
            )
        )
    }

    private func placementFrame(for contentSize: NSSize) -> NSRect {
        if let detailPlacement {
            let height = min(contentSize.height, detailPlacement.maximumHeight)
            return NSRect(
                x: detailPlacement.frame.minX,
                y: detailPlacement.frame.maxY - height,
                width: contentSize.width,
                height: height
            )
        }
        if let locked = lockedResizeFrame, locked.width == contentSize.width {
            return placementFrameForPresentedHeight(contentSize.height)
        }
        guard let currentAnchor = currentAnchor() else {
            return NSRect(origin: frame.origin, size: contentSize)
        }
        return StatusPanelPlacement.frame(
            contentSize: contentSize,
            anchor: currentAnchor,
            screens: NSScreen.screens.map { StatusPanelScreen($0) },
            dockInset: dockInset
        )
    }

    private func currentAnchor() -> StatusPanelAnchor? {
        if let anchorView, let window = anchorView.window {
            let rectInWindow = anchorView.convert(anchorRectInView, to: nil)
            return StatusPanelAnchor(
                screenRect: window.convertToScreen(rectInWindow),
                preferredEdge: preferredEdge
            )
        }
        return anchor
    }

    private static func screenRect(for rect: NSRect, in view: NSView) -> NSRect {
        guard let window = view.window else { return view.convert(rect, to: nil) }
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    // MARK: - Lifecycle observers

    private func installShowObservers() {
        removeShowObservers()
        let center = NotificationCenter.default
        // Covers display changes, menu bar geometry and Dock show/hide (all of
        // which move the usable frame and therefore the height budget).
        center.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.handlePlacementEnvironmentChange()
            }
            .store(in: &showCancellables)
        // A Space change can move the anchor to a screen with a different
        // usable frame even when the screen parameters themselves do not change.
        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.handlePlacementEnvironmentChange()
            }
            .store(in: &showCancellables)
        // The window's content view controller drives the window's height from
        // the hosting view's preferred size. When that size grows after
        // presentation AppKit resizes the window while keeping the top-left
        // corner fixed, so a Dock-anchored panel would grow *downwards* past
        // the screen edge and cover the Dock (issue #229). Re-run placement on
        // every resize so the anchored edge stays put and the panel grows away
        // from the Dock instead.
        center.publisher(for: NSWindow.didResizeNotification, object: self)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.handleWindowResize()
            }
            .store(in: &showCancellables)
        // The panel is a non-activating NSPanel and usually owns keyboard
        // focus while the user stays in another app, so it dismisses itself
        // when the user switches away. The Debug background-test route stays
        // open while the user's foreground app is unchanged, so it omits the
        // focus-loss pair.
        if !disablesDismissOnResignForTesting {
            center.publisher(for: NSApplication.didResignActiveNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.dismissForFocusLossIfNeeded()
                }
                .store(in: &showCancellables)
            // A nonactivating panel can own keyboard focus while another app stays
            // active. Cmd-Tab then switches that app, without a Status Trio resign
            // notification. Observe the workspace as well while the panel is open.
            NSWorkspace.shared.notificationCenter
                .publisher(for: NSWorkspace.didActivateApplicationNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] notification in
                    guard
                        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                            as? NSRunningApplication,
                        app.processIdentifier != ProcessInfo.processInfo.processIdentifier
                    else { return }
                    self?.dismissForFocusLossIfNeeded()
                }
                .store(in: &showCancellables)
        }
    }

    /// Closes the panel for a focus-loss notification unless the controller says
    /// this loss is a click on the status item, which the item's own mouse-up
    /// toggle will handle (issue #224 follow-up).
    private func dismissForFocusLossIfNeeded() {
        guard isVisible else { return }
        if shouldDeferDismissalOnFocusLoss?() == true { return }
        performClose(nil)
    }

    private func removeShowObservers() {
        showCancellables.removeAll()
    }
}

// MARK: - Layout coordinator

/// Owns the three sources that can change the panel window's frame and merges
/// them into a single main-actor turn (issue #259): a content measurement, the
/// window's own resize, and a screen / Dock / Space change.
///
/// The distinction matters. A resize notification must only re-place the window
/// for the size it already has — replaying an older content measurement there
/// is what kept the window and the layout pass updating each other. A content
/// measurement may resize the window. A placement-environment change drops
/// measurements taken against the old budget and asks the content to measure
/// again.
@MainActor
final class StatusPanelLayoutCoordinator {
    private let scheduler: StatusPanelLayoutUpdateScheduler
    private let applyContentSize: (NSSize) -> Void
    private let reposition: () -> Void
    private let remeasure: () -> Void

    private var pendingContentSize: NSSize?
    private var needsRemeasure = false

    init(
        scheduler: StatusPanelLayoutUpdateScheduler,
        applyContentSize: @escaping (NSSize) -> Void,
        reposition: @escaping () -> Void,
        remeasure: @escaping () -> Void
    ) {
        self.scheduler = scheduler
        self.applyContentSize = applyContentSize
        self.reposition = reposition
        self.remeasure = remeasure
    }

    func requestContentSize(_ size: NSSize) {
        pendingContentSize = size
        enqueueFlush()
    }

    func windowDidResize() {
        enqueueFlush()
    }

    func placementEnvironmentChanged() {
        needsRemeasure = true
        enqueueFlush()
    }

    func invalidate() {
        pendingContentSize = nil
        needsRemeasure = false
        scheduler.invalidate()
    }

    /// Runs one merged pass. `internal` so the coalescing behaviour is testable
    /// without a window; production reaches it through the scheduler.
    func flush() {
        if needsRemeasure {
            needsRemeasure = false
            // A measurement taken before the budget changed no longer describes
            // the available space, so it must not decide the new frame.
            pendingContentSize = nil
            remeasure()
            // `remeasure` drives a layout pass, so the fresh measurement usually
            // arrives synchronously. Apply it in this turn: waiting for another
            // one would drop a real update whenever the environment change did
            // not actually alter the budget.
            if let size = pendingContentSize {
                pendingContentSize = nil
                applyContentSize(size)
                return
            }
            reposition()
            return
        }
        if let size = pendingContentSize {
            pendingContentSize = nil
            applyContentSize(size)
            return
        }
        // A bare resize only re-places the window; it never replays content.
        reposition()
    }

    private func enqueueFlush() {
        scheduler.enqueue { [weak self] in
            self?.flush()
        }
    }
}

// MARK: - Content view controller

/// A hosting controller that reports the SwiftUI content's ideal size whenever
/// it lays out. It is the panel's sizing signal for expanding rows and detail
/// pages, and it replaces the layout feedback `NSPopover` used to provide.
@MainActor
final class StatusPanelHostingController<Content: View>: NSHostingController<Content> {
    var onLayout: ((NSSize) -> Void)?
    private var lastReportedSize: NSSize = .zero

    /// Drops the remembered measurement so the next layout pass reports again,
    /// even when the content's own ideal size did not change. Used after the
    /// panel's height budget changed (issue #259).
    func invalidateSizeMeasurement() {
        lastReportedSize = .zero
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // Ask for the ideal size at the panel width with an unbounded height.
        // `view.fittingSize` can echo the hosting view's current (possibly
        // stale) bounds while a route transition is still settling; a stale
        // report would leave the panel at the detail page's height after going
        // back, clipping the taller summary at the top.
        let width = view.bounds.width > 0 ? view.bounds.width : view.fittingSize.width
        let proposed = NSSize(width: max(width, 1), height: .greatestFiniteMagnitude)
        let measured = sizeThatFits(in: proposed)
        let candidates = [measured, view.fittingSize]
        guard let size = candidates.first(where: {
            $0.width.isFinite && $0.height.isFinite && $0.width > 0 && $0.height > 0
        }) else { return }
        // Compare with a display-pixel tolerance: a re-layout that differs only
        // by a fraction of a physical pixel is the same presented size. Without
        // it a sub-point wobble republishes on every pass and fights the window
        // animation. A real change of a pixel still gets through.
        let scale = max(view.window?.backingScaleFactor ?? 1, 1)
        let tolerance = 1.0 / scale
        let unchanged = abs(size.width - lastReportedSize.width) < tolerance
            && abs(size.height - lastReportedSize.height) < tolerance
        guard !unchanged else { return }
        lastReportedSize = size
        onLayout?(size)
    }
}

/// Solid fill used when the panel renders opaque — either the user picked
/// `.solid`, or macOS "Reduce Transparency" is on (issues #233 / #234).
///
/// `NSColor.windowBackgroundColor` is a dynamic color. Resolving `.cgColor`
/// once, at `loadView()` time, freezes whatever appearance happened to be
/// current then (often a dark menu-bar/SwiftUI drawing context) and never
/// follows the panel's own `effectiveAppearance` afterwards — a light-mode
/// panel then paints a black background behind dark text. Resolving inside
/// `updateLayer()` under `effectiveAppearance` keeps it correct on first show,
/// and `viewDidChangeEffectiveAppearance()` repaints when the system or the
/// screen appearance changes, so the fill follows light / dark automatically.
@MainActor
final class SolidPanelBackgroundView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@available(macOS 26.0, *)
final class AdaptiveGlassEffectView: NSGlassEffectView {
    var ignoresHitTesting: Bool = false
    var isInteractiveGlass: Bool = false {
        didSet {
            guard isInteractiveGlass != oldValue else { return }
            applyInteractiveState()
        }
    }
    var tintColorOverride: NSColor? = nil {
        didSet {
            guard tintColorOverride != oldValue else { return }
            applyGlassAppearance()
        }
    }
    var liquidGlassAppearance: LiquidGlassAppearance = .standard {
        didSet {
            guard liquidGlassAppearance != oldValue else { return }
            applyGlassAppearance()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if ignoresHitTesting { return nil }
        return super.hitTest(point)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyGlassAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyGlassAppearance()
    }

    func applyGlassAppearance() {
        applyInteractiveState()
        let spec = liquidGlassAppearance.resolvedRenderSpec()
        style = spec.glassStyle == .clear ? .clear : .regular
        if let tintColorOverride {
            tintColor = tintColorOverride
        } else {
            tintColor = liquidGlassAppearance.resolvedTintColor(for: effectiveAppearance)
        }
    }

    private func applyInteractiveState() {
        if #available(macOS 27.0, *) {
            effectIsInteractive = isInteractiveGlass
        }
    }
}

/// Hosts the SwiftUI content inside the panel's background.
@MainActor
final class StatusPanelContentViewController: NSViewController {
    let hostingController: NSViewController

    /// The user's chosen style. The effective style can differ when Reduce
    /// Transparency forces a solid fill.
    private(set) var backgroundStyle: PanelBackgroundStyle
    private(set) var liquidGlassAppearance: LiquidGlassAppearance
    /// Injectable so tests can exercise the non-solid paths on a machine that
    /// has Reduce Transparency turned on.
    private let isReduceTransparencyEnabled: () -> Bool
    private var backgroundView: NSView?
    /// The style actually installed last, so a Reduce Transparency toggle only
    /// rebuilds the background when the effective style really changed.
    private var installedEffectiveStyle: PanelBackgroundStyle?
    private var installedUsesFloatingGlassCards: Bool?

    init(
        hostingController: NSViewController,
        backgroundStyle: PanelBackgroundStyle,
        liquidGlassAppearance: LiquidGlassAppearance = .standard,
        isReduceTransparencyEnabled: @escaping () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        }
    ) {
        self.hostingController = hostingController
        self.backgroundStyle = backgroundStyle
        self.liquidGlassAppearance = liquidGlassAppearance
        self.isReduceTransparencyEnabled = isReduceTransparencyEnabled
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let container = NSView(frame: .zero)
        container.wantsLayer = true
        // Clip at the window's root as well as at the glass surface. The
        // glass rounds its own material; it does not round its ancestor's
        // backing layer or rectangular descendant drawing outside the curve.
        container.layer?.cornerRadius = AnchoredStatusPanel.cornerRadius
        container.layer?.masksToBounds = true
        view = container

        addChild(hostingController)
        installBackground(in: container)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        syncWindowShadow()
    }

    /// Swaps the background without rebuilding the window or re-creating the
    /// SwiftUI content. Called when the setting changes while the panel exists.
    func applyBackgroundStyle(_ style: PanelBackgroundStyle) {
        guard style != backgroundStyle else { return }
        backgroundStyle = style
        guard isViewLoaded else { return }
        installBackground(in: view)
    }

    func applyLiquidGlassAppearance(_ appearance: LiquidGlassAppearance) {
        guard appearance != liquidGlassAppearance else { return }
        let previousFloating = usesFloatingGlassCards
        liquidGlassAppearance = appearance
        guard isViewLoaded else { return }
        if usesFloatingGlassCards != previousFloating {
            installBackground(in: view)
            return
        }
        if #available(macOS 26.0, *), let glass = backgroundView as? AdaptiveGlassEffectView {
            glass.liquidGlassAppearance = appearance
        }
    }

    func refreshLiquidGlassAppearanceForSystemColors() {
        guard isViewLoaded else { return }
        if #available(macOS 26.0, *), let glass = backgroundView as? AdaptiveGlassEffectView {
            glass.applyGlassAppearance()
        }
    }

    /// Rebuilds the background when the effective style changes because the user
    /// toggled Reduce Transparency. Driven by the same system notification as the
    /// SwiftUI card layer so the window and its content never disagree.
    func refreshBackgroundForAccessibilityChange() {
        guard isViewLoaded else { return }
        guard effectiveBackgroundStyle != installedEffectiveStyle
                || usesFloatingGlassCards != installedUsesFloatingGlassCards else { return }
        installBackground(in: view)
    }

    /// Reduce Transparency keeps the panel opaque for accessibility; it wins
    /// over the user's choice and forces the solid fill.
    private var effectiveBackgroundStyle: PanelBackgroundStyle {
        PanelBackgroundStyle.renderStyle(
            for: backgroundStyle,
            reduceTransparency: isReduceTransparencyEnabled()
        )
    }

    var usesFloatingGlassCards: Bool {
        effectiveBackgroundStyle == .liquidGlass
            && liquidGlassAppearance.layout == .floatingCards
    }

    private func installBackground(in container: NSView) {
        installedEffectiveStyle = effectiveBackgroundStyle
        installedUsesFloatingGlassCards = usesFloatingGlassCards
        backgroundView?.removeFromSuperview()
        backgroundView = nil
        hostingController.view.removeFromSuperview()

        if usesFloatingGlassCards {
            container.layer?.cornerRadius = 0
            container.layer?.masksToBounds = false
            hostingController.view.frame = container.bounds
            hostingController.view.autoresizingMask = [.width, .height]
            container.addSubview(hostingController.view)
            syncWindowShadow()
            return
        }

        container.layer?.cornerRadius = AnchoredStatusPanel.cornerRadius
        container.layer?.masksToBounds = true
        let background = makeBackgroundView(in: container)
        background.autoresizingMask = [.width, .height]
        container.addSubview(background)
        backgroundView = background

        // The glass path already embedded the hosting view in its own plain
        // container; every other path hosts the content directly above the
        // background in `container`.
        if hostingController.view.superview == nil {
            hostingController.view.frame = container.bounds
            hostingController.view.autoresizingMask = [.width, .height]
            container.addSubview(hostingController.view)
        }
        syncWindowShadow()
    }

    private func syncWindowShadow() {
        view.window?.hasShadow = !usesFloatingGlassCards
    }

    private func makeBackgroundView(in container: NSView) -> NSView {
        switch effectiveBackgroundStyle {
        case .liquidGlass:
            if #available(macOS 26.0, *) {
                let glass = AdaptiveGlassEffectView(frame: container.bounds)
                glass.cornerRadius = AnchoredStatusPanel.cornerRadius
                glass.liquidGlassAppearance = liquidGlassAppearance
                glass.applyGlassAppearance()
                // Keep the SwiftUI hosting view one plain container away from
                // `NSGlassEffectView.contentView`. Assigning the hosting view
                // directly lets the glass view treat the hosting view's
                // intrinsic content size as its own and resize/reposition the
                // panel window whenever a detail page changes the content
                // height (#183 follow-up).
                let glassContent = NSView(frame: glass.bounds)
                glassContent.autoresizingMask = [.width, .height]
                hostingController.view.frame = glassContent.bounds
                hostingController.view.autoresizingMask = [.width, .height]
                glassContent.addSubview(hostingController.view)
                glass.contentView = glassContent
                return glass
            }
            // Older systems cannot render Liquid Glass; `.resolved` normally
            // prevents this, but fall back to the classic material if a direct
            // caller still asks for it.
            return makeClassicMaterialBackground(in: container)
        case .classicMaterial:
            return makeClassicMaterialBackground(in: container)
        case .solid:
            let solid = SolidPanelBackgroundView(frame: container.bounds)
            solid.wantsLayer = true
            solid.layer?.cornerRadius = AnchoredStatusPanel.cornerRadius
            solid.layer?.masksToBounds = true
            return solid
        }
    }

    private func makeClassicMaterialBackground(in container: NSView) -> NSView {
        let effect = NSVisualEffectView(frame: container.bounds)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = AnchoredStatusPanel.cornerRadius
        effect.layer?.masksToBounds = true
        return effect
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let container: NSView
        if #available(macOS 26.0, *), let glass = backgroundView as? NSGlassEffectView {
            // The hosting view now lives inside a plain container inside the
            // glass; match that container, not the glass view itself, so any
            // glass content insets cannot clip the content's top edge.
            container = hostingController.view.superview ?? glass
        } else {
            container = view
        }
        // Always fill the actual window. A final-height pin would move the
        // content before the measured disclosure and window have reached it.
        hostingController.view.frame = container.bounds
    }

    var intrinsicContentSize: NSSize {
        hostingController.view.layoutSubtreeIfNeeded()
        let fitting = hostingController.view.fittingSize
        if fitting.width.isFinite, fitting.height.isFinite,
           fitting.width > 0, fitting.height > 0 {
            return fitting
        }
        return hostingController.preferredContentSize
    }
}
