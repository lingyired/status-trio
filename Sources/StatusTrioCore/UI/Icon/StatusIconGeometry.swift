import CoreGraphics
import Foundation

enum StatusIconGeometry {
    static let canvas = CGRect(x: 0, y: 0, width: 120, height: 120)

    /// The one content rect both menu-bar surfaces use for a status button.
    ///
    /// The system draws `NSStatusBarButton.image` centred in `bounds`
    /// (`NSButtonCell.imageRect(forBounds:)` reports a zero mid-X offset), so
    /// both the template view and the coloured layer must use exactly this rect
    /// and follow `bounds` whenever AppKit resizes the button. No extra pixel
    /// rounding: matching the system's own centred rect is what keeps the two
    /// surfaces on one grid.
    static func contentFrame(in bounds: CGRect, contentSize: CGSize) -> CGRect {
        CGRect(
            x: bounds.midX - contentSize.width / 2,
            y: bounds.midY - contentSize.height / 2,
            width: contentSize.width,
            height: contentSize.height
        )
    }

    /// The same centred rect, moved onto the device pixel grid.
    ///
    /// Only the menu-bar **instance text** view uses this. A cached instance
    /// raster whose origin sits a fraction of a pixel off the grid is resampled
    /// by the compositor, which softens every glyph. The main icon and the ring
    /// instances keep the exact centred rect: their artwork is not affected by
    /// that resampling the way small text is, and their alignment contracts are
    /// tuned against the unrounded frame. The size is left alone: callers hand
    /// us a raster that already covers whole pixels, so only the origin snaps.
    static func contentFrame(
        in bounds: CGRect,
        contentSize: CGSize,
        snappingTo scale: CGFloat?
    ) -> CGRect {
        let centered = contentFrame(in: bounds, contentSize: contentSize)
        guard let scale, scale.isFinite, scale > 1 else { return centered }
        var snapped = centered
        snapped.origin.x = (centered.origin.x * scale).rounded() / scale
        snapped.origin.y = (centered.origin.y * scale).rounded() / scale
        return snapped
    }

    /// The x coordinate every element of the icon is centred on.
    ///
    /// This is deliberately **not** `canvas.midX`. The artwork is drawn on a
    /// 119-unit-wide box: `status-menubar.svg` runs the battery arc from
    /// `x = 15.5` to `x = 103.5`, so `(15.5 + 103.5) / 2 = 59.5`. The canvas is
    /// 120 wide, making `canvas.midX = 60.0`. Anchoring anything to the canvas
    /// midpoint instead of this constant shifts it half a unit right of all the
    /// hand-drawn art, which is what shipped in 1.3.x and is issue #30.
    static let artworkCenterX: CGFloat = 59.5

    // Derived from the SVG battery endpoints and radius.
    private static let batteryRadius: CGFloat = 51.5
    /// Vertical centre of the battery ring. The centre slot shares it so the
    /// glyph sits on the circle's centre instead of slightly below it.
    static let batteryCenterY: CGFloat = 61.48715261785473
    private static let batteryCenter = CGPoint(x: artworkCenterX, y: batteryCenterY)
    private static let batteryStart: CGFloat = 148.69008689281117 * .pi / 180
    private static let batterySweep: CGFloat = 242.6198262143777 * .pi / 180
    static let batteryValueTopGapWidth: CGFloat = 64
    static let batteryChargingBoltTopGapWidth: CGFloat = 50
    /// The square's top edge is straight (about 103 units wide), so the same
    /// gaps are measured linearly and kept narrower than the circle's arc
    /// lengths; a circle gap of 64 is a ~54-wide chord, which would erase most
    /// of the square's flat top.
    static let roundedSquareValueTopGapWidth: CGFloat = 52
    static let roundedSquareChargingBoltTopGapWidth: CGFloat = 40

    /// Horizontal clearance between the top-gap value text's ink and the ring
    /// arc's centreline. It includes half of the default 8-unit stroke so the
    /// visible inner edge of the arc still clears the glyphs, not just the path.
    static let batteryValueTopGapClearance: CGFloat = 6

    static let batteryValueBaseFontSize: CGFloat = 20
    static let batteryChargingBoltCalibration: CGFloat = 220.0 / 180.0

    /// SF Symbol drawn in the top gap when the battery is connected to power
    /// without charging.
    static var batteryPlugSymbolName: String { SymbolFallback.name("powerplug.portrait.fill", "powerplug.fill", "bolt.fill") }

    /// Optical size of the plug relative to the bolt. The plug's strokes are
    /// thinner than the bolt's solid body, so it is drawn slightly taller to
    /// carry the same visual weight in the gap.
    static let batteryPlugHeightScale: CGFloat = 1.2

    /// The top-gap accessory shares the artwork centre axis. Only its vertical
    /// position follows the bolt's scaling; horizontally it is pinned to
    /// `artworkCenterX`, so neither the plug nor a fallback glyph inherits the
    /// bolt's asymmetric bounding box — which sits ~0.05 units left of centre and
    /// would otherwise drift further left as the glyph is scaled up (Issue #30
    /// top accessory: "插头看着偏左").
    ///
    /// Plug ink top in canvas units before any lift. The plug is the tallest
    /// top-gap icon, so it defines the vertical budget for the whole slot.
    static let batteryTopIndicatorPlugInkTop: CGFloat = 1.5

    /// How far the menu-bar top icons sit above their pre-adjustment position,
    /// in screen points. The plug reaches the canvas top before 24 pt, so the
    /// menu-bar raster reserves matching headroom above the canvas instead of
    /// clipping the raised icon.
    static let batteryTopIndicatorMenuBarRaise: CGFloat = 1

    /// Largest icon size that receives the menu-bar top-icon raise, in points.
    /// Larger icons keep their unadjusted position so the top icon does not
    /// sink relative to the enlarged ring.
    static let batteryTopIndicatorMenuBarRaiseMaxSize: CGFloat = 26

    /// Vertical lift for the Dock tile's top-gap icons, in canvas units.
    /// Matches the default 24 pt menu-bar raise (one screen point = five
    /// canvas units). The rectangular Icon Composer app-icon artwork keeps
    /// the unadjusted position so its approved pixels stay unchanged.
    static let batteryTopIndicatorDockLift: CGFloat = 5

    /// Extra transparent headroom above the ink that keeps anti-aliasing and
    /// the final downsample from touching the raster edge, in screen points.
    static let batteryTopIndicatorHeadroomFringe: CGFloat = 0.25

    /// Menu-bar placement for the top-gap icons.
    struct BatteryTopIndicatorPlacement: Equatable {
        /// Vertical lift in canvas units (positive moves the icons up).
        let lift: CGFloat
        /// Transparent raster rows above the 120-unit canvas, in screen points.
        /// The menu-bar raster adds the same amount below the canvas so AppKit's
        /// centring keeps the ring, centre glyph and digits exactly where they
        /// are; only the top icons use the headroom.
        let headroom: CGFloat
    }

    /// Resolves how far the top-gap icons move and how much raster headroom the
    /// menu bar needs at one icon size.
    ///
    /// - Plain canvases (`menuBarHeight == nil`): no lift and no headroom, so
    ///   Dock tiles, App Icon artwork, previews and unit rasters are unchanged.
    /// - Menu bar up to `batteryTopIndicatorMenuBarRaiseMaxSize`: raise the top
    ///   icons by `batteryTopIndicatorMenuBarRaise` points while reserving
    ///   raster headroom above the canvas.
    /// - Larger menu-bar icons: keep the unadjusted position (no lift, no
    ///   headroom).
    static func batteryTopIndicatorPlacement(
        iconSize: CGFloat?,
        menuBarHeight: CGFloat?,
        bottomPad: CGFloat
    ) -> BatteryTopIndicatorPlacement {
        guard let iconSize, iconSize.isFinite, iconSize > 0,
              iconSize <= batteryTopIndicatorMenuBarRaiseMaxSize,
              let menuBarHeight, menuBarHeight.isFinite, menuBarHeight > 0
        else {
            return BatteryTopIndicatorPlacement(lift: 0, headroom: 0)
        }
        let unitsPerPoint = canvas.width / iconSize
        let raisedInkTop = batteryTopIndicatorPlugInkTop / unitsPerPoint
            - batteryTopIndicatorMenuBarRaise
        let lift = batteryTopIndicatorMenuBarRaise * unitsPerPoint
        let headroom = raisedInkTop < 0 ? -raisedInkTop + batteryTopIndicatorHeadroomFringe : 0
        return BatteryTopIndicatorPlacement(lift: lift, headroom: headroom)
    }

    static func batteryTopIndicatorCenter(
        boltScale: CGFloat,
        lift: CGFloat = 0
    ) -> CGPoint {
        let bolt = batteryChargingBolt().boundingBoxOfPath
        let pivot = batteryChargingBoltPivot
        return CGPoint(
            x: artworkCenterX,
            y: pivot.y + (bolt.midY - pivot.y) * boltScale - lift
        )
    }

    /// Top-gap bolt at its own pivot, lifted with the plug and every other
    /// top-gap icon. Centre-slot bolts use `batteryChargingBolt(centeredAt:)`
    /// and are not affected.
    static func batteryTopIndicatorBolt(
        scale: CGFloat,
        lift: CGFloat = 0
    ) -> CGPath {
        let path = batteryChargingBolt(scale: scale)
        var transform = CGAffineTransform(translationX: 0, y: -lift)
        return path.copy(using: &transform) ?? path
    }

    static func batteryValueBaseline(fontSize: CGFloat) -> CGPoint {
        let referenceFontSize: CGFloat = 20
        let referenceBaseline: CGFloat = 17
        let currentFontSize: CGFloat = 32
        let currentBaseline: CGFloat = 24
        let slope = (currentBaseline - referenceBaseline) / (currentFontSize - referenceFontSize)
        return CGPoint(
            x: artworkCenterX,
            y: referenceBaseline + (fontSize - referenceFontSize) * slope
        )
    }

    /// A bolt scaled to `targetHeight` and moved so its ink centre lands on
    /// `target`. The centre slot uses this so the charge glyph sits on the same
    /// optical anchor as the Wi-Fi / input-source glyph it replaces (#253).
    static func batteryChargingBolt(centeredAt target: CGPoint, targetHeight: CGFloat) -> CGPath {
        let base = batteryChargingBolt()
        let bounds = base.boundingBoxOfPath
        guard bounds.height.isFinite, bounds.height > 0,
              targetHeight.isFinite, targetHeight > 0 else { return base }
        let scale = targetHeight / bounds.height
        var transform = CGAffineTransform(
            a: scale,
            b: 0,
            c: 0,
            d: scale,
            tx: target.x - bounds.midX * scale,
            ty: target.y - bounds.midY * scale
        )
        return base.copy(using: &transform) ?? base
    }

    private static let wifiOuterCenter = CGPoint(x: artworkCenterX, y: 78.3)
    private static let wifiOuterRadius: CGFloat = 31
    private static let wifiOuterStart: CGFloat = 227.35 * .pi / 180
    private static let wifiOuterEnd: CGFloat = 312.65 * .pi / 180

    static func batteryPoint(forProgress progress: Double, shape: IconRingShape = .circle) -> CGPoint {
        switch shape {
        case .circle:
            let clampedProgress = clampedUnit(progress)
            let angle = batteryStart + batterySweep * CGFloat(clampedProgress)
            return CGPoint(
                x: batteryCenter.x + batteryRadius * cos(angle),
                y: batteryCenter.y + batteryRadius * sin(angle)
            )
        case .roundedSquare, .square:
            let clampedProgress = clampedUnit(progress)
            return squarePoint(shape: shape, atVisibleFraction: clampedProgress)
        }
    }

    static func batteryTrack(
        hasTopGap: Bool = false,
        topGapWidth: CGFloat = batteryChargingBoltTopGapWidth,
        shape: IconRingShape = .circle
    ) -> CGPath {
        ringArc(
            from: 0,
            to: 1,
            hasTopGap: hasTopGap,
            topGapWidth: topGapWidth,
            shape: shape
        )
    }

    static func batteryFill(
        progress: Double,
        hasTopGap: Bool = false,
        topGapWidth: CGFloat = batteryChargingBoltTopGapWidth,
        shape: IconRingShape = .circle
    ) -> CGPath {
        ringArc(
            from: 0,
            to: progress,
            hasTopGap: hasTopGap,
            topGapWidth: topGapWidth,
            shape: shape
        )
    }

    /// A visible segment of the battery's progress-space arc. Progress inside
    /// the top gap is intentionally absent from the returned path.
    static func batteryHighlight(
        from start: Double,
        to end: Double,
        hasTopGap: Bool = false,
        topGapWidth: CGFloat = batteryChargingBoltTopGapWidth,
        shape: IconRingShape = .circle
    ) -> CGPath {
        ringArc(
            from: start,
            to: end,
            hasTopGap: hasTopGap,
            topGapWidth: topGapWidth,
            shape: shape
        )
    }

    /// Maps battery progress to the normalized length of its visible arc. All
    /// progress values inside a gap share the midpoint because no point there
    /// is visible; round trips are defined on the visible segments.
    static func visibleFraction(
        forProgress progress: Double,
        hasTopGap: Bool,
        topGapWidth: CGFloat = batteryChargingBoltTopGapWidth,
        shape: IconRingShape = .circle
    ) -> Double {
        let clampedProgress = clampedUnit(progress)
        guard hasTopGap else { return clampedProgress }

        let gap = ringGapFraction(topGapWidth: topGapWidth, shape: shape)
        let gapStart = (1 - gap) / 2
        let gapEnd = gapStart + gap
        if clampedProgress <= gapStart {
            return clampedProgress
        }
        if clampedProgress >= gapEnd {
            return clampedProgress - gap
        }
        return gapStart
    }

    /// Maps a normalized visible-arc coordinate back to progress space. At the
    /// exact midpoint, the left edge is selected deterministically.
    static func progress(
        forVisibleFraction fraction: Double,
        hasTopGap: Bool,
        topGapWidth: CGFloat = batteryChargingBoltTopGapWidth,
        shape: IconRingShape = .circle
    ) -> Double {
        let clampedFraction = clampedUnit(fraction)
        guard hasTopGap else { return clampedFraction }

        let gap = ringGapFraction(topGapWidth: topGapWidth, shape: shape)
        let visibleLength = 1 - gap
        guard visibleLength > 0 else { return 0 }

        let visibleCoordinate = min(visibleLength, clampedFraction)
        let gapStart = visibleLength / 2
        if visibleCoordinate <= gapStart {
            return visibleCoordinate
        }
        return visibleCoordinate + gap
    }

    /// Stops the charging-effect endpoint at the left edge if the battery fill
    /// currently ends inside the top gap.
    static func lastVisibleProgress(
        forProgress progress: Double,
        hasTopGap: Bool,
        topGapWidth: CGFloat = batteryChargingBoltTopGapWidth,
        shape: IconRingShape = .circle
    ) -> Double {
        let clampedProgress = clampedUnit(progress)
        guard hasTopGap else { return clampedProgress }

        let gap = ringGapFraction(topGapWidth: topGapWidth, shape: shape)
        let gapStart = (1 - gap) / 2
        let gapEnd = gapStart + gap
        guard clampedProgress > gapStart, clampedProgress < gapEnd else {
            return clampedProgress
        }
        return gapStart
    }

    /// Maps battery progress to the progress-space arc end for a `.split` top
    /// gap (#205). The gap carries no progress, so the visible arc spans the
    /// whole 0–100% scale: the left visible half is 0–50% and the right visible
    /// half is 50–100%. Feeding the result to `batteryFill` fills exactly the
    /// requested fraction of the visible arc, so 51 and 59 no longer look alike.
    static func splitFillProgress(
        forProgress progress: Double,
        hasTopGap: Bool,
        topGapWidth: CGFloat = batteryChargingBoltTopGapWidth,
        shape: IconRingShape = .circle
    ) -> Double {
        let clampedProgress = clampedUnit(progress)
        guard hasTopGap else { return clampedProgress }
        let visibleArcLength = visibleFraction(
            forProgress: 1,
            hasTopGap: true,
            topGapWidth: topGapWidth,
            shape: shape
        )
        return Self.progress(
            forVisibleFraction: clampedProgress * visibleArcLength,
            hasTopGap: true,
            topGapWidth: topGapWidth,
            shape: shape
        )
    }

    private static func clampedUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    /// The visible path length of a ring, excluding the bottom opening. The
    /// circle's length is its swept arc; the square's is the sampled squircle
    /// perimeter minus the same absolute bottom opening, so both shapes leave
    /// the same visual gap for the footer dots.
    static func ringVisibleLength(shape: IconRingShape) -> CGFloat {
        switch shape {
        case .circle:
            return batteryRadius * batterySweep
        case .roundedSquare, .square:
            return max(0, squarePerimeter(for: shape).length - squareBottomOpeningLength(shape: shape))
        }
    }

    private static func ringGapFraction(topGapWidth: CGFloat, shape: IconRingShape) -> Double {
        guard topGapWidth.isFinite, topGapWidth > 0 else { return 0 }
        let arcLength = ringVisibleLength(shape: shape)
        guard arcLength.isFinite, arcLength > 0 else { return 0 }
        return min(1, max(0, Double(topGapWidth / arcLength)))
    }

    /// Arc-length span of the top gap that just clears value text whose glyph
    /// ink is `inkWidth` wide and centred on `artworkCenterX`.
    ///
    /// The gap is centred on the top of the circle, so each arc end sits
    /// `asin((inkWidth / 2 + clearance) / batteryRadius)` from vertical and the
    /// required arc length is twice that angle times the radius. A three-digit
    /// value such as "100" is wide enough to need a larger gap than the fixed
    /// `batteryValueTopGapWidth`; narrower values keep the historical width.
    ///
    /// The square's top edge is straight, so the same clearance is measured
    /// linearly: the gap is the ink width plus one clearance on each side.
    static func batteryValueGapWidth(
        clearingInkWidth inkWidth: CGFloat,
        shape: IconRingShape = .circle
    ) -> CGFloat {
        guard inkWidth.isFinite, inkWidth > 0 else {
            return shape == .circle ? batteryValueTopGapWidth : roundedSquareValueTopGapWidth
        }
        switch shape {
        case .circle:
            let halfSpan = inkWidth / 2 + batteryValueTopGapClearance
            let ratio = min(1, max(0, Double(halfSpan / batteryRadius)))
            let required = 2 * batteryRadius * CGFloat(asin(ratio))
            guard required.isFinite else { return batteryValueTopGapWidth }
            return max(batteryValueTopGapWidth, required)
        case .roundedSquare, .square:
            let required = inkWidth + 2 * batteryValueTopGapClearance
            guard required.isFinite else { return roundedSquareValueTopGapWidth }
            return max(roundedSquareValueTopGapWidth, required)
        }
    }

    static func batteryChargingBolt(scale: CGFloat = 1) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 62.1, y: 2.2))
        path.addQuadCurve(
            to: CGPoint(x: 62.6, y: 3.3),
            control: CGPoint(x: 62.8, y: 2.5)
        )
        path.addLine(to: CGPoint(x: 61.2, y: 7.8))
        path.addLine(to: CGPoint(x: 65.9, y: 7.8))
        path.addQuadCurve(
            to: CGPoint(x: 67.3, y: 8.6),
            control: CGPoint(x: 66.9, y: 7.8)
        )
        path.addQuadCurve(
            to: CGPoint(x: 67, y: 10),
            control: CGPoint(x: 67.6, y: 9.3)
        )
        path.addLine(to: CGPoint(x: 57, y: 21.3))
        path.addQuadCurve(
            to: CGPoint(x: 55.6, y: 21.6),
            control: CGPoint(x: 56.4, y: 22)
        )
        path.addQuadCurve(
            to: CGPoint(x: 55.3, y: 20.5),
            control: CGPoint(x: 55, y: 21.3)
        )
        path.addLine(to: CGPoint(x: 57.4, y: 14.1))
        path.addLine(to: CGPoint(x: 52.9, y: 14.1))
        path.addQuadCurve(
            to: CGPoint(x: 51.6, y: 13.3),
            control: CGPoint(x: 52, y: 14.1)
        )
        path.addQuadCurve(
            to: CGPoint(x: 51.9, y: 12),
            control: CGPoint(x: 51.3, y: 12.6)
        )
        path.addLine(to: CGPoint(x: 61.1, y: 2.7))
        path.addQuadCurve(
            to: CGPoint(x: 62.1, y: 2.2),
            control: CGPoint(x: 61.6, y: 2.1)
        )
        path.closeSubpath()

        guard scale.isFinite, scale > 0, scale != 1 else { return path }
        let pivot = batteryChargingBoltPivot
        var transform = CGAffineTransform(
            a: scale,
            b: 0,
            c: 0,
            d: scale,
            tx: pivot.x * (1 - scale),
            ty: pivot.y * (1 - scale)
        )
        return path.copy(using: &transform) ?? path
    }

    static func batteryChargingBolt(
        basePath: CGPath,
        centeredScale scale: CGFloat,
        fitting canvas: CGRect
    ) -> CGPath {
        guard scale.isFinite, scale > 0, scale != 1 else { return basePath }
        let bounds = basePath.boundingBoxOfPath
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let verticalScale = min(
            scale,
            min(
                (center.y - canvas.minY) / (center.y - bounds.minY),
                (canvas.maxY - center.y) / (bounds.maxY - center.y)
            )
        )
        var transform = CGAffineTransform(
            a: scale,
            b: 0,
            c: 0,
            d: verticalScale,
            tx: center.x * (1 - scale),
            ty: center.y * (1 - verticalScale)
        )
        return basePath.copy(using: &transform) ?? basePath
    }

    static let batteryChargingBoltPivot = CGPoint(x: artworkCenterX, y: 2.1)

    static func wifiArcs(level: Int) -> [CGPath] {
        let bars = min(3, max(0, level))
        let middle = arc(
            center: CGPoint(x: artworkCenterX, y: 78.89),
            radius: 18.5,
            start: 227.5 * .pi / 180,
            end: 312.5 * .pi / 180
        )

        switch bars {
        case 3:
            return [wifiOuterArc(), middle]
        case 2:
            return [middle]
        case 1:
            // Level 1 intentionally returns no arcs because the dot is drawn separately.
            return []
        default:
            return []
        }
    }

    static func wifiOuterArc() -> CGPath {
        arc(
            center: wifiOuterCenter,
            radius: wifiOuterRadius,
            start: wifiOuterStart,
            end: wifiOuterEnd
        )
    }

    static let ethernetStrokeWidth: CGFloat = 4.886659979939819
    static let ethernetDotRadius: CGFloat = 2.4433299899699095

    private static let ethernetSourceBounds = CGRect(
        x: 56.132,
        y: 75.812,
        width: 87.736,
        height: 46.376
    )
    private static let ethernetTargetBounds = CGRect(
        x: 31.5,
        y: 51.19959879638917,
        width: 56,
        height: 29.60080240722166
    )

    static func ethernetChevrons() -> [CGPath] {
        let left = ethernetPolyline([
            CGPoint(x: 79.32, y: 79.64),
            CGPoint(x: 59.96, y: 99),
            CGPoint(x: 79.32, y: 118.36)
        ])
        let right = ethernetPolyline([
            CGPoint(x: 120.68, y: 79.64),
            CGPoint(x: 140.04, y: 99),
            CGPoint(x: 120.68, y: 118.36)
        ])
        return [left, right]
    }

    static func ethernetDots() -> [CGPoint] {
        [
            ethernetPoint(x: 84.688, y: 99),
            ethernetPoint(x: 100, y: 99),
            ethernetPoint(x: 115.312, y: 99)
        ]
    }

    private static func ethernetPolyline(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: ethernetPoint(x: first.x, y: first.y))
        for point in points.dropFirst() {
            path.addLine(to: ethernetPoint(x: point.x, y: point.y))
        }
        return path
    }

    private static func ethernetPoint(x: CGFloat, y: CGFloat) -> CGPoint {
        let scaleX = ethernetTargetBounds.width / ethernetSourceBounds.width
        let scaleY = ethernetTargetBounds.height / ethernetSourceBounds.height
        return CGPoint(
            x: ethernetTargetBounds.minX + (x - ethernetSourceBounds.minX) * scaleX,
            y: ethernetTargetBounds.minY + (y - ethernetSourceBounds.minY) * scaleY
        )
    }

    static func temporaryWedge() -> CGPath {
        let path = CGMutablePath()
        path.addPath(wifiOuterArc())
        path.addLine(to: CGPoint(x: artworkCenterX, y: 77.45))
        path.closeSubpath()
        return path
    }

    static func temporaryScreenOutline() -> CGPath {
        let path = CGMutablePath()
        path.addRoundedRect(
            in: CGRect(x: 50.5, y: 53.5, width: 18, height: 12),
            cornerWidth: 2.5,
            cornerHeight: 2.5
        )
        return path
    }

    static func temporaryScreenStand() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 57.5, y: 65.5))
        path.addLine(to: CGPoint(x: 61.5, y: 65.5))
        path.addLine(to: CGPoint(x: 61.5, y: 67.5))
        path.addLine(to: CGPoint(x: 63, y: 67.5))
        path.addLine(to: CGPoint(x: 63, y: 70.5))
        path.addLine(to: CGPoint(x: 56, y: 70.5))
        path.addLine(to: CGPoint(x: 56, y: 67.5))
        path.addLine(to: CGPoint(x: 57.5, y: 67.5))
        path.closeSubpath()
        return path
    }

    static func sharedWedge() -> CGPath {
        temporaryWedge()
    }

    static func sharedArrowCutout() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: artworkCenterX, y: 51.5))
        path.addLine(to: CGPoint(x: 67.5, y: 59.5))
        path.addLine(to: CGPoint(x: 63, y: 59.5))
        path.addLine(to: CGPoint(x: 63, y: 72.5))
        path.addLine(to: CGPoint(x: 56, y: 72.5))
        path.addLine(to: CGPoint(x: 56, y: 59.5))
        path.addLine(to: CGPoint(x: 51.5, y: 59.5))
        path.closeSubpath()
        return path
    }

    static func wifiDot() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: artworkCenterX, y: 69.9))
        path.addCurve(to: CGPoint(x: 66.5, y: 73), control1: CGPoint(x: 61.0, y: 69.9), control2: CGPoint(x: 65.2, y: 70.8))
        path.addCurve(to: CGPoint(x: 66.5, y: 75), control1: CGPoint(x: 66.7, y: 73.8), control2: CGPoint(x: 66.7, y: 74.3))
        path.addCurve(to: CGPoint(x: artworkCenterX, y: 80.95), control1: CGPoint(x: 63.8, y: 78.8), control2: CGPoint(x: 61.15, y: 80.95))
        path.addCurve(to: CGPoint(x: 52.5, y: 75), control1: CGPoint(x: 57.85, y: 80.95), control2: CGPoint(x: 55.2, y: 78.8))
        path.addCurve(to: CGPoint(x: 52.5, y: 73), control1: CGPoint(x: 52.3, y: 74.3), control2: CGPoint(x: 52.3, y: 73.8))
        path.addCurve(to: CGPoint(x: artworkCenterX, y: 69.9), control1: CGPoint(x: 53.8, y: 70.8), control2: CGPoint(x: 58.0, y: 69.9))
        path.closeSubpath()
        return path
    }

    static func wifiOffSlash() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 39, y: 46))
        path.addLine(to: CGPoint(x: 81, y: 79))
        return path
    }

    static func noInternetOverlay() -> (stem: CGPath, dot: CGPath) {
        let stem = CGMutablePath()
        stem.move(to: CGPoint(x: artworkCenterX, y: 54.5))
        stem.addLine(to: CGPoint(x: artworkCenterX, y: 67))

        let dot = CGMutablePath()
        dot.addEllipse(in: CGRect(x: 56.9, y: 72.9, width: 5.2, height: 5.2))
        return (stem, dot)
    }

    static func hotspotOverlay() -> [CGPath] {
        let left = CGMutablePath()
        left.move(to: CGPoint(x: 53, y: 66))
        left.addLine(to: CGPoint(x: 49, y: 66))
        left.addArc(center: CGPoint(x: 49, y: 58), radius: 8, startAngle: .pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
        left.addLine(to: CGPoint(x: 54, y: 50))

        let right = CGMutablePath()
        right.move(to: CGPoint(x: 66, y: 50))
        right.addLine(to: CGPoint(x: 70, y: 50))
        right.addArc(center: CGPoint(x: 70, y: 58), radius: 8, startAngle: 3 * .pi / 2, endAngle: 5 * .pi / 2, clockwise: false)
        right.addLine(to: CGPoint(x: 65, y: 66))

        let bridge = CGMutablePath()
        bridge.move(to: CGPoint(x: 51, y: 58))
        bridge.addLine(to: CGPoint(x: 68, y: 58))
        return [left, right, bridge]
    }

    static func volumeDots(shape: IconRingShape = .circle) -> [CGPoint] {
        let circleDots = [
            CGPoint(x: 33, y: 104.2),
            CGPoint(x: 50.5, y: 111.2),
            CGPoint(x: 68.5, y: 111.7),
            CGPoint(x: 86, y: 105.8)
        ]
        switch shape {
        case .circle:
            return circleDots
        case .roundedSquare, .square:
            // The circle's dot row follows the bottom arc. The square footer is
            // a straight bar, so the dots flatten onto its centre line; the row
            // then reads as one horizontal indicator instead of a smile.
            let midY = volumeStraightBar(strokeScale: 1.25).left.y
            return circleDots.map { CGPoint(x: $0.x, y: midY) }
        }
    }

    static let volumeDotRadius: CGFloat = 5.5

    static let volumeArcStartAngle: CGFloat = 121.82 * .pi / 180
    static let volumeArcEndAngle: CGFloat = 59.12 * .pi / 180

    static func volumeArcTrack(shape: IconRingShape = .circle, strokeScale: CGFloat = 1.25) -> CGPath {
        switch shape {
        case .circle:
            let path = CGMutablePath()
            path.addArc(
                center: batteryCenter,
                radius: batteryRadius,
                startAngle: volumeArcStartAngle,
                endAngle: volumeArcEndAngle,
                clockwise: true
            )
            return path
        case .roundedSquare, .square:
            let bar = volumeStraightBar(strokeScale: strokeScale)
            let path = CGMutablePath()
            path.move(to: bar.left)
            path.addLine(to: bar.right)
            return path
        }
    }

    static func volumeArcFill(progress: Double, shape: IconRingShape = .circle, strokeScale: CGFloat = 1.25) -> CGPath {
        let clamped = min(1, max(0, progress))
        guard clamped > 0 else { return CGMutablePath() }
        switch shape {
        case .circle:
            let sweep = volumeArcStartAngle - volumeArcEndAngle
            let end = volumeArcStartAngle - sweep * CGFloat(clamped)
            let path = CGMutablePath()
            path.addArc(
                center: batteryCenter,
                radius: batteryRadius,
                startAngle: volumeArcStartAngle,
                endAngle: end,
                clockwise: true
            )
            return path
        case .roundedSquare, .square:
            let bar = volumeStraightBar(strokeScale: strokeScale)
            let path = CGMutablePath()
            path.move(to: bar.left)
            path.addLine(to: CGPoint(
                x: bar.left.x + (bar.right.x - bar.left.x) * CGFloat(clamped),
                y: bar.left.y
            ))
            return path
        }
    }

    /// The straight-bottom-indicator replacement for the circular volume arc:
    /// the chord of the same two arc endpoints. The bar keeps the arc's span but
    /// its bottom edge sits on the ring's outer bottom edge, so it lines up with
    /// the footer dots and pips instead of floating above them.
    private static func volumeStraightBar(strokeScale: CGFloat) -> (left: CGPoint, right: CGPoint) {
        let left = CGPoint(
            x: batteryCenter.x + batteryRadius * cos(volumeArcStartAngle),
            y: batteryCenter.y + batteryRadius * sin(volumeArcStartAngle)
        )
        let right = CGPoint(
            x: batteryCenter.x + batteryRadius * cos(volumeArcEndAngle),
            y: batteryCenter.y + batteryRadius * sin(volumeArcEndAngle)
        )
        // The footer stroke is 7 * strokeScale wide; half of it sits below the
        // centreline. Align that lower edge with the ring's outer bottom edge.
        let halfStroke = 7 * strokeScale / 2
        let midY = ringBottomEdgeY(strokeScale: strokeScale) - halfStroke
        return (
            CGPoint(x: left.x, y: midY),
            CGPoint(x: right.x, y: midY)
        )
    }

    private static func ringArc(
        from start: Double,
        to end: Double,
        hasTopGap: Bool,
        topGapWidth: CGFloat,
        shape: IconRingShape
    ) -> CGPath {
        switch shape {
        case .circle:
            return batteryArc(
                from: start,
                to: end,
                hasTopGap: hasTopGap,
                topGapWidth: topGapWidth
            )
        case .roundedSquare, .square:
            return squareArc(
                shape: shape,
                from: start,
                to: end,
                hasTopGap: hasTopGap,
                topGapWidth: topGapWidth
            )
        }
    }

    static func batteryArc(
        from start: Double,
        to end: Double,
        hasTopGap: Bool,
        topGapWidth: CGFloat
    ) -> CGPath {
        guard start.isFinite, end.isFinite else { return CGMutablePath() }
        let clampedStart = clampedUnit(start)
        let clampedEnd = clampedUnit(end)
        guard clampedEnd > clampedStart else { return CGMutablePath() }

        let path = CGMutablePath()
        guard hasTopGap else {
            path.addPath(arc(
                center: batteryCenter,
                radius: batteryRadius,
                start: batteryStart + batterySweep * CGFloat(clampedStart),
                end: batteryStart + batterySweep * CGFloat(clampedEnd)
            ))
            return path
        }

        let gapFraction = ringGapFraction(topGapWidth: topGapWidth, shape: .circle)
        let gapStartProgress = (1 - gapFraction) / 2
        let gapEndProgress = gapStartProgress + gapFraction

        let firstSegmentEnd = min(clampedEnd, gapStartProgress)
        if firstSegmentEnd > clampedStart {
            path.addPath(arc(
                center: batteryCenter,
                radius: batteryRadius,
                start: batteryStart + batterySweep * CGFloat(clampedStart),
                end: batteryStart + batterySweep * CGFloat(firstSegmentEnd)
            ))
        }

        let secondSegmentStart = max(clampedStart, gapEndProgress)
        if clampedEnd > secondSegmentStart {
            path.addPath(arc(
                center: batteryCenter,
                radius: batteryRadius,
                start: batteryStart + batterySweep * CGFloat(secondSegmentStart),
                end: batteryStart + batterySweep * CGFloat(clampedEnd)
            ))
        }
        return path
    }

    static let airPodsMinimumGapWidth: CGFloat = 16
    static let airPodsMaximumGapWidth: CGFloat = 24
    static let airPodsGapWidth: CGFloat = 18

    /// Vertical lift that makes a split circular ring's top match a closed
    /// single ring at the same size while keeping its top gap. The gap removes
    /// a small slice at the apex, so the arc endpoints sit slightly below the
    /// circle's top; lifting by that sagitta restores the silhouette without
    /// bridging the gap (#457).
    static func airPodsTopGapVerticalCompensation(
        gapWidth: CGFloat = airPodsGapWidth,
        shape: IconRingShape = .circle
    ) -> CGFloat {
        guard shape == .circle else { return 0 }
        let safeGap = gapWidth.isFinite
            ? min(airPodsMaximumGapWidth, max(airPodsMinimumGapWidth, gapWidth))
            : airPodsGapWidth
        let halfAngle = safeGap / (2 * batteryRadius)
        return batteryRadius * (1 - cos(halfAngle))
    }

    static func airPodsTrack(
        position: RingSegmentPosition,
        gapWidth: CGFloat = airPodsGapWidth,
        topGapWidth: CGFloat? = nil,
        shape: IconRingShape = .circle
    ) -> CGPath {
        airPodsArc(
            position: position,
            progress: 1,
            gapWidth: gapWidth,
            topGapWidth: topGapWidth,
            shape: shape
        )
    }

    static func airPodsArc(
        position: RingSegmentPosition,
        progress: Double,
        gapWidth: CGFloat = airPodsGapWidth,
        topGapWidth: CGFloat? = nil,
        shape: IconRingShape = .circle
    ) -> CGPath {
        guard progress.isFinite else { return CGMutablePath() }
        let fraction = min(1, max(0, progress))
        guard fraction > 0 else { return CGMutablePath() }

        let safeGap = resolvedAirPodsGap(
            gapWidth: gapWidth,
            topGapWidth: topGapWidth,
            maximum: ringVisibleLength(shape: shape)
        )
        switch shape {
        case .circle:
            let gapAngle = safeGap / batteryRadius
            let halfSweep = (batterySweep - gapAngle) / 2
            let start: CGFloat
            let end: CGFloat
            switch position {
            case .left:
                start = batteryStart
                end = batteryStart + halfSweep * CGFloat(fraction)
            case .right:
                start = batteryStart + batterySweep
                end = start - halfSweep * CGFloat(fraction)
            }
            return arc(
                center: batteryCenter,
                radius: batteryRadius,
                start: start,
                end: end,
                clockwise: position == .right
            )
        case .roundedSquare, .square:
            let perimeter = squarePerimeter(for: shape)
            let visible = squareVisibleLength(shape: shape)
            guard visible > 0 else { return CGMutablePath() }
            let halfLength = max(0, (visible - safeGap) / 2) * CGFloat(fraction)
            let startDistance = squareStartDistance(shape: shape)
            let path = CGMutablePath()
            switch position {
            case .left:
                perimeter.appendPath(
                    from: startDistance,
                    to: startDistance + halfLength,
                    into: path
                )
            case .right:
                let end = startDistance + visible
                perimeter.appendPath(
                    from: end - halfLength,
                    to: end,
                    into: path
                )
            }
            return path
        }
    }

    /// The gap between the two AirPods halves, clamped so an extreme value can
    /// never invert either half.
    private static func resolvedAirPodsGap(
        gapWidth: CGFloat,
        topGapWidth: CGFloat?,
        maximum: CGFloat
    ) -> CGFloat {
        if let topGapWidth {
            return topGapWidth.isFinite
                ? min(maximum, max(0, topGapWidth))
                : 0
        }
        return gapWidth.isFinite
            ? min(airPodsMaximumGapWidth, max(airPodsMinimumGapWidth, gapWidth))
            : 10
    }

    private static func arc(
        center: CGPoint,
        radius: CGFloat,
        start: CGFloat,
        end: CGFloat,
        clockwise: Bool = false
    ) -> CGPath {
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: clockwise)
        return path
    }
}

// MARK: - Square ring geometry

/// The two square outlines, cut by **arc length** from one shared start point.
///
/// A circle can be cut by angle; a square cannot without distorting progress.
/// `.roundedSquare` is a rounded rectangle whose corner arcs are sampled at
/// 0.25-unit steps; `.square` keeps only the four right-angle corners so its
/// path is exact. Both start at the bottom centre and walk in the circle's
/// fill direction, so the top gap and bottom opening mean the same thing in
/// every outline. The rounded rectangle uses the same footprint as the sharp
/// square (and the same bottom opening), so switching shapes never changes
/// the icon's height.
private struct SquarePerimeter: Sendable {
    enum Geometry: Sendable {
        case squircle
        case roundedRectangle(cornerRadius: CGFloat)
        case sharp
    }

    private static let exponent: CGFloat = 5
    private static let samples = 4096

    let geometry: Geometry
    let points: [CGPoint]
    let distances: [CGFloat]
    let length: CGFloat

    init(geometry: Geometry, center: CGPoint, halfSide: CGFloat) {
        let points: [CGPoint]
        switch geometry {
        case .squircle:
            var samples: [CGPoint] = []
            samples.reserveCapacity(Self.samples + 1)
            for index in 0...Self.samples {
                let theta = CGFloat.pi / 2 + 2 * CGFloat.pi * CGFloat(index) / CGFloat(Self.samples)
                samples.append(Self.superellipsePoint(
                    theta: theta,
                    center: center,
                    halfSide: halfSide
                ))
            }
            points = samples
        case let .roundedRectangle(cornerRadius):
            let left = center.x - halfSide
            let right = center.x + halfSide
            let top = center.y - halfSide
            let bottom = center.y + halfSide
            let r = min(max(cornerRadius, 0), halfSide)
            var samples: [CGPoint] = []
            let arcSamples = 64
            samples.append(CGPoint(x: center.x, y: bottom))
            samples.append(CGPoint(x: left + r, y: bottom))
            // bottom-left quarter arc: 90° → 180°
            for index in 1...arcSamples {
                let t = CGFloat(index) / CGFloat(arcSamples)
                let angle = CGFloat.pi / 2 + t * .pi / 2
                samples.append(CGPoint(
                    x: left + r + r * cos(angle),
                    y: bottom - r + r * sin(angle)
                ))
            }
            samples.append(CGPoint(x: left, y: top + r))
            // top-left quarter arc: 180° → 270°
            for index in 1...arcSamples {
                let t = CGFloat(index) / CGFloat(arcSamples)
                let angle = CGFloat.pi + t * .pi / 2
                samples.append(CGPoint(
                    x: left + r + r * cos(angle),
                    y: top + r + r * sin(angle)
                ))
            }
            samples.append(CGPoint(x: right - r, y: top))
            // top-right quarter arc: 270° → 360°
            for index in 1...arcSamples {
                let t = CGFloat(index) / CGFloat(arcSamples)
                let angle = 1.5 * CGFloat.pi + t * .pi / 2
                samples.append(CGPoint(
                    x: right - r + r * cos(angle),
                    y: top + r + r * sin(angle)
                ))
            }
            samples.append(CGPoint(x: right, y: bottom - r))
            // bottom-right quarter arc: 0° → 90°
            for index in 1...arcSamples {
                let t = CGFloat(index) / CGFloat(arcSamples)
                let angle = t * .pi / 2
                samples.append(CGPoint(
                    x: right - r + r * cos(angle),
                    y: bottom - r + r * sin(angle)
                ))
            }
            samples.append(CGPoint(x: center.x, y: bottom))
            points = samples
        case .sharp:
            let left = center.x - halfSide
            let right = center.x + halfSide
            let top = center.y - halfSide
            let bottom = center.y + halfSide
            // Start at the bottom centre, walk left/up/across/down/right and
            // close at the start point again, matching the circle's direction.
            points = [
                CGPoint(x: center.x, y: bottom),
                CGPoint(x: left, y: bottom),
                CGPoint(x: left, y: top),
                CGPoint(x: right, y: top),
                CGPoint(x: right, y: bottom),
                CGPoint(x: center.x, y: bottom)
            ]
        }
        self.init(points: points, geometry: geometry)
    }

    private init(points: [CGPoint], geometry: Geometry) {
        self.geometry = geometry
        var distances: [CGFloat] = [0]
        distances.reserveCapacity(points.count)
        for index in 1..<points.count {
            distances.append(
                distances[index - 1] + hypot(
                    points[index].x - points[index - 1].x,
                    points[index].y - points[index - 1].y
                )
            )
        }
        self.points = points
        self.distances = distances
        self.length = distances.last ?? 0
    }

    /// The superellipse point at `theta`, matching the circle's parameter
    /// orientation: `theta = pi/2` is the bottom, and increasing `theta` walks
    /// toward the bottom-left, over the top, then down the right side.
    private static func superellipsePoint(
        theta: CGFloat,
        center: CGPoint,
        halfSide: CGFloat
    ) -> CGPoint {
        let cosine = cos(theta)
        let sine = sin(theta)
        let x = center.x + halfSide * signedPower(cosine, exponent: 2 / exponent)
        let y = center.y + halfSide * signedPower(sine, exponent: 2 / exponent)
        return CGPoint(x: x, y: y)
    }

    private static func signedPower(_ value: CGFloat, exponent: CGFloat) -> CGFloat {
        let magnitude = pow(abs(value), exponent)
        return value < 0 ? -magnitude : magnitude
    }

    /// Interpolated point at a distance from the bottom of the ring, walking in
    /// the circle's fill direction. Distances wrap so negative or past-end
    /// values still resolve.
    func point(atDistance distance: CGFloat) -> CGPoint {
        guard length > 0, points.count > 1 else { return .zero }
        var normalized = distance.truncatingRemainder(dividingBy: length)
        if normalized < 0 { normalized += length }
        var low = 0
        var high = distances.count - 1
        while low + 1 < high {
            let mid = (low + high) / 2
            if distances[mid] <= normalized { low = mid } else { high = mid }
        }
        let span = distances[high] - distances[low]
        let fraction = span > 0 ? (normalized - distances[low]) / span : 0
        let start = points[low]
        let end = points[high]
        return CGPoint(
            x: start.x + (end.x - start.x) * fraction,
            y: start.y + (end.y - start.y) * fraction
        )
    }

    /// Appends the visible path between two arc-length positions.
    ///
    /// The squircle is walked in one-unit steps (far below a menu-bar pixel and
    /// cheap enough for the charging effect's 20 Hz redraws); the sharp square
    /// adds its corner vertices exactly so the stroke's miter never gets cut.
    func appendPath(from start: CGFloat, to end: CGFloat, into path: CGMutablePath) {
        guard end > start, start.isFinite, end.isFinite, length > 0 else { return }
        path.move(to: point(atDistance: start))
        switch geometry {
        case .squircle, .roundedRectangle:
            let step: CGFloat = 1
            var distance = start + step
            while distance < end {
                path.addLine(to: point(atDistance: distance))
                distance += step
            }
        case .sharp:
            for (point, distance) in zip(points, distances) where distance > start && distance < end {
                path.addLine(to: point)
            }
        }
        path.addLine(to: point(atDistance: end))
    }
}

private extension StatusIconGeometry {
    /// The outlines are built once for the process rather than per frame.
    static let squirclePerimeter = SquarePerimeter(
        geometry: .squircle,
        center: CGPoint(x: artworkCenterX, y: batteryCenterY),
        halfSide: batteryRadius
    )
    static let roundedSquarePerimeter = SquarePerimeter(
        geometry: .roundedRectangle(cornerRadius: 12),
        center: CGPoint(x: artworkCenterX, y: batteryCenterY),
        halfSide: batteryRadius
    )

    static let sharpSquarePerimeter = SquarePerimeter(
        geometry: .sharp,
        center: CGPoint(x: artworkCenterX, y: batteryCenterY),
        halfSide: batteryRadius
    )
    /// The rounded square keeps the circle's bottom opening. The sharp square
    /// keeps its bottom corners and leaves a narrower notch, so the footer pips
    /// sit inside a complete square edge instead of hanging under an open arch.
    static let roundedSquareBottomOpeningLength: CGFloat = batteryRadius * (2 * .pi - batterySweep)
    static let sharpSquareBottomOpeningLength: CGFloat = 80

    static func squareBottomOpeningLength(shape: IconRingShape) -> CGFloat {
        // Both outlines keep the same bottom opening and therefore the same
        // height: the rounded square used to inherit the circle-sized gap,
        // which cut away its bottom corners and left it visibly shorter than
        // the sharp square.
        shape == .roundedSquare || shape == .square
            ? sharpSquareBottomOpeningLength
            : roundedSquareBottomOpeningLength
    }

    static func squareStartDistance(shape: IconRingShape) -> CGFloat {
        squareBottomOpeningLength(shape: shape) / 2
    }

    static func squareVisibleLength(shape: IconRingShape) -> CGFloat {
        max(0, squarePerimeter(for: shape).length - squareBottomOpeningLength(shape: shape))
    }

    static func squarePoint(shape: IconRingShape, atVisibleFraction fraction: Double) -> CGPoint {
        let clamped = min(1, max(0, fraction.isFinite ? fraction : 0))
        return squarePerimeter(for: shape).point(
            atDistance: squareStartDistance(shape: shape)
                + squareVisibleLength(shape: shape) * CGFloat(clamped)
        )
    }

    static func squareArc(
        shape: IconRingShape,
        from start: Double,
        to end: Double,
        hasTopGap: Bool,
        topGapWidth: CGFloat
    ) -> CGPath {
        let path = CGMutablePath()
        let visible = squareVisibleLength(shape: shape)
        guard start.isFinite, end.isFinite, visible > 0 else { return path }
        let clampedStart = min(1, max(0, start))
        let clampedEnd = min(1, max(0, end))
        guard clampedEnd > clampedStart else { return path }
        let perimeter = squarePerimeter(for: shape)

        func distance(_ progress: Double) -> CGFloat {
            squareStartDistance(shape: shape) + visible * CGFloat(progress)
        }

        guard hasTopGap else {
            perimeter.appendPath(
                from: distance(clampedStart),
                to: distance(clampedEnd),
                into: path
            )
            return path
        }

        let gapFraction = ringGapFraction(topGapWidth: topGapWidth, shape: shape)
        let gapStartProgress = (1 - gapFraction) / 2
        let gapEndProgress = gapStartProgress + gapFraction

        let firstSegmentEnd = min(clampedEnd, gapStartProgress)
        if firstSegmentEnd > clampedStart {
            perimeter.appendPath(
                from: distance(clampedStart),
                to: distance(firstSegmentEnd),
                into: path
            )
        }
        let secondSegmentStart = max(clampedStart, gapEndProgress)
        if clampedEnd > secondSegmentStart {
            perimeter.appendPath(
                from: distance(secondSegmentStart),
                to: distance(clampedEnd),
                into: path
            )
        }
        return path
    }
}

extension StatusIconGeometry {
    /// The y coordinate of the ring's outer bottom edge: the lower side of the
    /// bottom stroke. The sharp square's footer pips sit on it so the pip row
    /// lines up with the bottom border's outer edge.
    static func ringBottomEdgeY(strokeScale: CGFloat) -> CGFloat {
        let scale = OuterRingState.normalizedStrokeScale(Double(strokeScale))
        return batteryCenterY + batteryRadius + 4 * CGFloat(scale)
    }

    /// The rounded square's round footer dots, lifted from the straight row so
    /// their bottoms sit on the ring's outer bottom edge (the same baseline as
    /// the sharp square's pips).
    static func volumeFooterDotCenters(strokeScale: Double) -> [CGPoint] {
        let dotRadiusScale = 1 + (CGFloat(strokeScale) - 1) * 0.5
        let radius = volumeDotRadius * dotRadiusScale
        let bottom = ringBottomEdgeY(strokeScale: CGFloat(strokeScale))
        return volumeDots(shape: .roundedSquare).map { point in
            CGPoint(x: point.x, y: bottom - radius)
        }
    }

    /// The sharp square's footer pips: the circle's four footer positions turned
    /// into right-angle squares whose bottoms sit on the ring's bottom edge.
    static func volumeFooterPips(strokeScale: Double) -> [CGRect] {
        let dotRadiusScale = 1 + (CGFloat(strokeScale) - 1) * 0.5
        let side = volumeDotRadius * 2 * dotRadiusScale
        let bottom = ringBottomEdgeY(strokeScale: CGFloat(strokeScale))
        return volumeDots(shape: .square).map { point in
            CGRect(x: point.x - side / 2, y: bottom - side, width: side, height: side)
        }
    }

    fileprivate static func squarePerimeter(for shape: IconRingShape) -> SquarePerimeter {
        switch shape {
        case .circle:
            return squirclePerimeter
        case .roundedSquare:
            return roundedSquarePerimeter
        case .square:
            return sharpSquarePerimeter
        }
    }

}
