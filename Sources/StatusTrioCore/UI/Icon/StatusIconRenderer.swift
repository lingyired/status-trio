import AppKit
import CoreGraphics
import CoreText

/// Cache key for the measured ink offset of one SF Symbol configuration.
/// The layout box SF Symbols report is not centred on the glyph ink; the
/// offset lets the renderer anchor what the user sees, not the image's
/// bounding box. Measurement is keyed by every input that changes the shape.
private struct SymbolInkKey: Hashable {
    let name: String
    let variableValue: Double
    let pointSize: Double
}

/// A small locked cache because the renderer is called from animation frames
/// and from background-free previews. Measuring the ink involves a bitmap
/// draw, so it must happen once per distinct symbol configuration.
private final class SymbolInkOffsetCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [SymbolInkKey: CGFloat] = [:]
    private var order: [SymbolInkKey] = []

    func offsetX(for key: SymbolInkKey, measure: () -> CGFloat) -> CGFloat {
        lock.lock()
        defer { lock.unlock() }
        if let cached = storage[key] {
            order.removeAll { $0 == key }
            order.append(key)
            return cached
        }
        let measured = measure()
        storage[key] = measured
        order.append(key)
        if order.count > 256 { storage[order.removeFirst()] = nil }
        return measured
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll(keepingCapacity: false)
        order.removeAll(keepingCapacity: false)
    }
}

/// The same ink measurement for an input source's own icon file, which is a
/// bitmap or PDF whose visible ink is not centred in the box `NSImage.size`
/// reports. The normalized pixel dimensions are part of the key because the
/// same file can be decoded at more than one bounded size; ink measured in one
/// pixel space must never be reused for another.
private final class ImageInkOffsetCache: @unchecked Sendable {
    private struct Key: Hashable {
        let url: URL
        let pixelWidth: Int
        let pixelHeight: Int
    }

    private struct Entry {
        weak var image: NSImage?
        let offsetX: CGFloat
    }

    private let lock = NSLock()
    private var storage: [Key: Entry] = [:]
    private var order: [Key] = []
    private let maximumEntries = 64

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll(keepingCapacity: false)
        order.removeAll(keepingCapacity: false)
    }

    func offsetX(
        for url: URL,
        image: NSImage,
        pixelWidth: Int,
        pixelHeight: Int,
        measure: () -> CGFloat
    ) -> CGFloat {
        let key = Key(url: url, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        lock.lock()
        defer { lock.unlock() }
        if let cached = storage[key], cached.image === image {
            touch(key)
            return cached.offsetX
        }
        let measured = measure()
        storage[key] = Entry(image: image, offsetX: measured)
        order.append(key)
        while order.count > maximumEntries {
            storage[order.removeFirst()] = nil
        }
        return measured
    }

    private func touch(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}

enum StatusIconRenderer {
    private static let symbolInkOffsetCache = SymbolInkOffsetCache()
    private static let imageInkOffsetCache = ImageInkOffsetCache()

    static func resetInkOffsetCaches() {
        symbolInkOffsetCache.reset()
        imageInkOffsetCache.reset()
    }

    static let centerSymbolBasePointSize: CGFloat = 38
    /// How far the menu-bar artwork is nudged up inside the status button, in
    /// image points. AppKit centres the raster in the button, so every point of
    /// extra raster height moves the artwork `pad/2` pt; the raster therefore
    /// carries `2 * menuBarArtworkLift` of transparent bottom padding. The top
    /// rows of the artwork are never taken away, so the nudged icon still
    /// cannot be clipped by the menu bar's top edge. Only the menu-bar raster
    /// pads; Dock tiles and settings previews keep their own canvas.
    static let menuBarArtworkLift: CGFloat = 0.5

    /// Transparent padding appended under the menu-bar artwork: twice the
    /// visual lift, because centring the taller raster splits the extra height
    /// evenly between the two sides.
    static var menuBarArtworkBottomPad: CGFloat { menuBarArtworkLift * 2 }

    /// Menu-bar height in points from the screen's frame and visible frame.
    /// The visible frame starts below the menu bar and its 1 pt separator.
    static func menuBarHeight(screenFrame: CGRect, visibleFrame: CGRect) -> CGFloat {
        let raw = screenFrame.maxY - visibleFrame.maxY
        guard raw.isFinite, raw > 0 else { return 30 }
        let content = raw > 1 ? raw - 1 : raw
        return content > 0 ? content : 30
    }

    @MainActor
    static func currentMenuBarHeight() -> CGFloat {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return 30 }
        return menuBarHeight(screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
    }

    static func menuBarPlacement(
        iconSize: CGFloat,
        menuBarHeight: CGFloat?
    ) -> StatusIconGeometry.BatteryTopIndicatorPlacement {
        StatusIconGeometry.batteryTopIndicatorPlacement(
            iconSize: iconSize,
            menuBarHeight: menuBarHeight,
            bottomPad: menuBarArtworkBottomPad
        )
    }

    /// The raster size the menu-bar entry points produce: the icon plus the
    /// bottom pad and symmetric headroom around the canvas. Presenters that
    /// position a menu-bar layer (the chromatic overlay) must use this size so
    /// both halves stay on the same grid.
    static func menuBarPresentationSize(
        for size: CGFloat,
        menuBarHeight: CGFloat? = nil
    ) -> CGSize {
        let placement = menuBarPlacement(iconSize: size, menuBarHeight: menuBarHeight)
        return CGSize(
            width: size,
            height: size + menuBarArtworkBottomPad + 2 * placement.headroom
        )
    }

    /// Appends transparent rows below a rendered menu-bar bitmap so AppKit's
    /// centring lifts the artwork without losing any ink at the top.
    private static func paddedBelow(
        _ image: CGImage,
        size: CGFloat,
        scale: CGFloat,
        bottomPad: CGFloat = menuBarArtworkBottomPad
    ) -> CGImage? {
        let padPx = Int((bottomPad * scale).rounded(.up))
        guard padPx > 0, image.width > 0, image.height > 0 else { return image }
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height + padPx,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: image.width, height: image.height + padPx))
        // CGContext's origin is bottom-left: drawing at `padPx` puts the
        // artwork at the top of the taller bitmap, with the pad underneath.
        context.draw(image, in: CGRect(
            x: 0, y: padPx,
            width: image.width, height: image.height
        ))
        return context.makeImage()
    }
    /// The centre slot's numeric/label text is drawn slightly smaller than a
    /// symbol at the same scale, so a percentage does not read heavier than the
    /// network or Bluetooth glyph it replaces.
    static let centerTextBaselineFactor: CGFloat = 0.9
    private static let defaultBatteryValueTextScale = 1.8

    /// Anchored to the artwork's centre, not the canvas midpoint: the vector
    /// art is drawn on a 119-unit box centred at 59.5, so `canvas.midX` (60.0)
    /// puts every SF Symbol half a unit right of it. The symbol's ink is then
    /// measured and compensated separately; see issue #30 and
    /// `drawOfficialSymbol`.
    static let centerAnchor = CGPoint(
        x: StatusIconGeometry.artworkCenterX,
        y: StatusIconGeometry.batteryCenterY
    )
    private static let wifiSymbolCenter = centerAnchor

    /// Unified optical alpha for all inactive tracks (battery groove, Wi-Fi muted signal, volume hidden dots).
    private static let inactiveTrackAlpha: CGFloat = 0.22
    private static let bluetoothBlueOnLightBackground = CGColor(
        red: 0,
        green: 102.0 / 255.0,
        blue: 204.0 / 255.0,
        alpha: 1
    )
    private static let bluetoothBlueOnDarkBackground = CGColor(
        red: 77.0 / 255.0,
        green: 163.0 / 255.0,
        blue: 1,
        alpha: 1
    )




    /// Creates a transparent, correctly sized image to reserve the status-item
    /// button footprint while a Core Animation layer draws over it.
    @MainActor
    static func transparentMenuBarImage(
        size: CGFloat,
        scale: CGFloat,
        menuBarHeight: CGFloat? = nil
    ) -> NSImage? {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return nil }
        let placement = menuBarPlacement(iconSize: size, menuBarHeight: menuBarHeight)

        let pixelLength = (size * scale).rounded(.up)
        guard pixelLength.isFinite,
              let pixelDimension = Int(exactly: pixelLength),
              pixelDimension > 0,
              pixelDimension <= Int.max / 4
        else {
            return nil
        }

        let bottomPad = menuBarArtworkBottomPad + 2 * placement.headroom
        let paddedHeight = pixelDimension + Int((bottomPad * scale).rounded(.up))
        guard let paddedContext = CGContext(
            data: nil,
            width: pixelDimension,
            height: paddedHeight,
            bitsPerComponent: 8,
            bytesPerRow: paddedHeight > 0 ? pixelDimension * 4 : 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        paddedContext.clear(CGRect(x: 0, y: 0, width: pixelDimension, height: paddedHeight))
        // Keep the placeholder's footprint aligned with the padded artwork:
        // the chromatic overlay is anchored to the same presentation size.
        guard let cgImage = paddedContext.makeImage() else { return nil }
        return NSImage(
            cgImage: cgImage,
            size: NSSize(
                width: size,
                height: size + bottomPad
            )
        )
    }

    /// Draws the status glyph into an existing context, using the renderer's
    /// canvas coordinates. Avoids the intermediate bitmap that `render` creates.






    private static func drawChargingEffect(
        _ frame: ChargingEffectFrame,
        highlightColor: CGColor,
        lineWidth: CGFloat,
        hasTopGap: Bool,
        topGapWidth: CGFloat,
        shape: IconRingShape,
        in context: CGContext
    ) {
        let lineCap: CGLineCap = shape == .square ? .butt : .round
        let lineJoin: CGLineJoin = shape == .square ? .miter : .round
        if let tailRange = frame.tailRange {
            let tailPath = StatusIconGeometry.batteryHighlight(
                from: tailRange.lowerBound,
                to: tailRange.upperBound,
                hasTopGap: hasTopGap,
                topGapWidth: topGapWidth,
                shape: shape
            )
            let strokedTail = tailPath.copy(
                strokingWithWidth: lineWidth,
                lineCap: lineCap,
                lineJoin: lineJoin,
                miterLimit: 10
            )
            let transparent = highlightColor.copy(alpha: 0) ?? highlightColor
            let bright = highlightColor.copy(alpha: min(1, max(0, frame.tailAlpha)) * highlightColor.alpha) ?? highlightColor
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [transparent, bright, transparent] as CFArray,
                locations: [0, 0.82, 1]
            ) {
                context.saveGState()
                context.addPath(strokedTail)
                context.clip()
                context.drawLinearGradient(
                    gradient,
                    start: StatusIconGeometry.batteryPoint(forProgress: tailRange.lowerBound, shape: shape),
                    end: StatusIconGeometry.batteryPoint(forProgress: tailRange.upperBound, shape: shape),
                    options: []
                )
                context.restoreGState()
            }
        }

        if frame.headIsVisible, frame.beadAlpha > 0 {
            let center = StatusIconGeometry.batteryPoint(forProgress: frame.headProgress, shape: shape)
            let radius = lineWidth * 0.5 * 1.18
            context.setFillColor(highlightColor.copy(alpha: min(1, frame.beadAlpha) * highlightColor.alpha) ?? highlightColor)
            context.fillEllipse(in: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
        }

        if frame.headIsVisible, frame.heartbeatAlpha > 0 {
            let center = StatusIconGeometry.batteryPoint(forProgress: frame.headProgress, shape: shape)
            let radius = lineWidth * 0.95 * frame.heartbeatScale
            context.setFillColor(highlightColor.copy(alpha: min(1, frame.heartbeatAlpha) * highlightColor.alpha) ?? highlightColor)
            context.fillEllipse(in: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
        }
    }

    /// Draws the plug at the bolt's optical size and center, so the arc's top
    /// gap reads the same whichever indicator is showing.
    private static func drawBatteryPlug(
        boltScale: CGFloat,
        foreground: CGColor,
        topIndicatorLift: CGFloat,
        in context: CGContext
    ) {
        let boltHeight = StatusIconGeometry.batteryChargingBolt().boundingBoxOfPath.height
        let targetHeight = boltHeight * boltScale * StatusIconGeometry.batteryPlugHeightScale
        drawBatteryPlug(
            targetHeight: targetHeight,
            center: StatusIconGeometry.batteryTopIndicatorCenter(
                boltScale: boltScale,
                lift: topIndicatorLift
            ),
            foreground: foreground,
            in: context
        )
    }

    /// Draws the plug at an explicit optical height around `center`; the centre
    /// slot uses this so the plug matches the bolt it replaces (#253).
    private static func drawBatteryPlug(
        targetHeight: CGFloat,
        center: CGPoint,
        foreground: CGColor,
        in context: CGContext
    ) {
        guard targetHeight.isFinite, targetHeight > 0 else { return }
        drawOfficialSymbol(
            name: StatusIconGeometry.batteryPlugSymbolName,
            pointSize: batteryPlugPointSize(targetHeight: targetHeight),
            center: center,
            foreground: foreground,
            in: context
        )
    }



    private static func usesDarkStatusPalette(foreground: CGColor) -> Bool {
        guard let color = NSColor(cgColor: foreground)?.usingColorSpace(.deviceRGB) else {
            return false
        }
        return color.brightnessComponent < 0.5
    }

    static func bluetoothColor(foreground: CGColor) -> CGColor {
        usesDarkStatusPalette(foreground: foreground)
            ? bluetoothBlueOnLightBackground
            : bluetoothBlueOnDarkBackground
    }



    /// Where a label's visible ink is centred in the middle connection slot.
    ///
    /// Text shares the slot with the Wi-Fi, Ethernet, Bluetooth and input-source
    /// glyphs, so it is centred on the same point they are: the ink centre of
    /// `wifiSymbolCenter`, not a second anchor of its own.
    ///
    /// The historic `y = 87` anchor compensated the renderer's flipped text
    /// matrix with the wrong sign, so the drawn ink centre was
    /// `87 - 2 * bounds.midY` instead of `87`. That cancels only at the default
    /// percentage size: every larger label — a 160 % input-source marker above
    /// all — climbed up into the ring's charging indicator by twice its own
    /// half-height. Anchoring the ink centre itself makes the position
    /// independent of the text's size, which is what a label that follows the
    /// Wi-Fi size control needs.
    // Centre text shares the SF Symbol anchor so a label sits on the same slot
    // centre as the Wi-Fi glyph at every scale (issue #30). The ink-bounds
    // compensation below then keeps it optically centred.
    private static let centerTextInkCenter = wifiSymbolCenter

    /// Uses the middle connection position for a large, label-free percentage.


    private static func batteryValueFontSize(scale: Double) -> CGFloat {
        StatusIconGeometry.batteryValueBaseFontSize * CGFloat(scale)
    }

    static func batteryChargingBoltScale(textScale: Double) -> CGFloat {
        let boltHeight = StatusIconGeometry.batteryChargingBolt().boundingBoxOfPath.height
        let targetHeight = batteryTopIndicatorHeight(textScale: textScale)
        guard boltHeight.isFinite, boltHeight > 0, targetHeight > 0 else {
            return CGFloat(textScale / defaultBatteryValueTextScale)
                * StatusIconGeometry.batteryChargingBoltCalibration
        }
        return targetHeight / boltHeight
    }

    /// Height shared by every top-gap glyph. The bolt is calibrated to match the
    /// percentage numerals, and the plug matches the bolt.
    private static func batteryTopIndicatorHeight(textScale: Double) -> CGFloat {
        let fontSize = batteryValueFontSize(scale: textScale)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: "100",
                attributes: [.font: batteryValueFont(size: fontSize)]
            )
        )
        let glyphHeight = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds]).height
        guard glyphHeight.isFinite, glyphHeight > 0 else {
            return StatusIconGeometry.batteryChargingBolt().boundingBoxOfPath.height
                * CGFloat(textScale / defaultBatteryValueTextScale)
                * StatusIconGeometry.batteryChargingBoltCalibration
        }
        return CGFloat(glyphHeight) * StatusIconGeometry.batteryChargingBoltCalibration
    }

    /// Glyph-path ink width of a top-gap value string at its configured scale,
    /// measured the same way `drawSceneAccessoryText` centres it. Feeds the
    /// ring's top-gap width so three-digit values clear the arc ends.
    private static func accessoryTextInkWidth(_ text: IconTextState) -> CGFloat {
        let fontSize = batteryValueFontSize(scale: text.scale)
        // A full temperature unit is drawn as one centred group ("50°C"), so the
        // whole group's ink decides how wide the gap must open.
        if text.text.count > 2, text.text.hasSuffix("°C") {
            return accessoryTemperatureGroupInkWidth(
                number: String(text.text.dropLast(2)),
                fontSize: fontSize
            )
        }
        // A trailing degree glyph rides toward the gap edge by design — the
        // numeric part is what stays centred — so only measure the number.
        let measured = text.text.count > 1 && text.text.hasSuffix("°")
            ? String(text.text.dropLast())
            : text.text
        return accessoryTextInkWidth(measured, fontSize: fontSize)
    }

    /// Ink width of a number + "°C" group laid out exactly like
    /// `drawTemperatureUnitText` draws it.
    private static func accessoryTemperatureGroupInkWidth(number: String, fontSize: CGFloat) -> CGFloat {
        let unitFontSize = accessoryUnitFontSize(fontSize)
        return accessoryTextInkWidth(number, fontSize: fontSize)
            + accessoryNumberToUnitGap(fontSize)
            + accessoryTextInkWidth("°", fontSize: unitFontSize)
            + accessoryUnitGlyphGap(fontSize)
            + accessoryTextInkWidth("C", fontSize: unitFontSize)
    }

    private static func accessoryTextInkWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
        let line = sceneTextLine(
            text,
            color: CGColor(gray: 1, alpha: 1),
            fontSize: fontSize
        )
        return CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds]).width
    }

    private static func accessoryUnitFontSize(_ fontSize: CGFloat) -> CGFloat {
        fontSize * 0.72
    }

    private static func accessoryNumberToUnitGap(_ fontSize: CGFloat) -> CGFloat {
        fontSize * 0.06
    }

    private static func accessoryUnitGlyphGap(_ fontSize: CGFloat) -> CGFloat {
        fontSize * 0.02
    }

    /// Top-gap arc length for a ring. Value text widens the gap to clear its own
    /// glyph ink (a three-digit "100" used to touch the arcs); fixed-width
    /// symbols (bolt, plug) keep the symbolic gap.
    /// Sharp squares keep their right-angle corners and flat stroke ends; the
    /// circle and squircle keep the historical round joins and caps.
    private static func applyRingStrokeStyle(shape: IconRingShape, in context: CGContext) {
        context.setLineJoin(shape == .square ? .miter : .round)
        context.setLineCap(shape == .square ? .butt : .round)
    }

    /// Strokes a ring's translucent inactive track without accumulating alpha.
    ///
    /// Only the rounded-square outline is sampled into a polyline of hundreds
    /// of short segments. Core Graphics antialiases each segment separately, so
    /// stroking its 22%-alpha track straight onto the context accumulates alpha
    /// where partially covered neighbours overlap: the sampled outline shows
    /// bright pinpoints along otherwise uniform grey ink. Painting that stroke
    /// at full ink inside a layer of the track's own opacity makes the
    /// overlaps opaque, and the layer composites the finished stroke once.
    /// The circle is one true arc and the sharp square has only five vertices,
    /// so both keep the direct stroke and its exact existing pixels.
    private static func strokeRingTrack(
        _ path: CGPath,
        shape: IconRingShape,
        color: CGColor,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        context.setLineWidth(lineWidth)
        guard shape == .roundedSquare, color.alpha > 0 else {
            context.setStrokeColor(color)
            context.addPath(path)
            context.strokePath()
            return
        }
        context.saveGState()
        context.setAlpha(color.alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setStrokeColor(color.copy(alpha: 1) ?? color)
        context.addPath(path)
        context.strokePath()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    static func ringTopGapWidth(
        gap: RingGapStyle,
        accessory: RingAccessoryState?,
        shape: IconRingShape = .circle
    ) -> CGFloat {
        switch gap {
        case .indicator:
            return shape == .circle
                ? StatusIconGeometry.batteryChargingBoltTopGapWidth
                : StatusIconGeometry.roundedSquareChargingBoltTopGapWidth
        case .value, .closed:
            if case let .text(text)? = accessory {
                return StatusIconGeometry.batteryValueGapWidth(
                    clearingInkWidth: accessoryTextInkWidth(text),
                    shape: shape
                )
            }
            return shape == .circle
                ? StatusIconGeometry.batteryValueTopGapWidth
                : StatusIconGeometry.roundedSquareValueTopGapWidth
        }
    }

    /// Glyph height per point of symbol size, measured once. SF Symbols report
    /// sizes rounded to whole points, so this reference size stays large enough
    /// for the rounding to be negligible. This calibration asks only for the
    /// symbol's layout height; measuring ink here would rasterize a 200-point
    /// glyph at the previous path's 8x sampling and retain millions of bytes
    /// for an offset this path never reads.
    private static let batteryPlugHeightPerPoint: CGFloat = {
        let referencePointSize: CGFloat = 200
        let image = configuredSymbolImage(
            name: StatusIconGeometry.batteryPlugSymbolName,
            pointSize: referencePointSize,
            foreground: .labelColor
        )
        guard let image else { return 1.34 }
        let height = image.size.height
        guard height.isFinite, height > 0 else { return 1.34 }
        return height / referencePointSize
    }()

    private static func batteryPlugPointSize(targetHeight: CGFloat) -> CGFloat {
        let fallbackPointSize: CGFloat = 38
        let pointSize = targetHeight / batteryPlugHeightPerPoint
        return pointSize.isFinite && pointSize > 0 ? pointSize : fallbackPointSize
    }

    static var defaultCriticalColor: CGColor {
        CGColor(red: 255.0 / 255.0, green: 59.0 / 255.0, blue: 48.0 / 255.0, alpha: 1)
    }

    private static func batteryValueFont(size: CGFloat) -> NSFont {
        let fallback = NSFont.systemFont(ofSize: size, weight: .bold)
        guard let descriptor = fallback.fontDescriptor.withDesign(.rounded) else {
            return fallback
        }
        return NSFont(descriptor: descriptor, size: size) ?? fallback
    }

    private static func drawEthernet(
        in context: CGContext,
        foreground: CGColor
    ) {
        context.setStrokeColor(foreground)
        context.setLineWidth(StatusIconGeometry.ethernetStrokeWidth)
        for path in StatusIconGeometry.ethernetChevrons() {
            context.addPath(path)
            context.strokePath()
        }

        context.setFillColor(foreground)
        let radius = StatusIconGeometry.ethernetDotRadius
        for point in StatusIconGeometry.ethernetDots() {
            context.fillEllipse(
                in: CGRect(
                    x: point.x - radius,
                    y: point.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
            )
        }
    }



    static func centerSymbolPointSize(for scale: Double) -> CGFloat {
        guard scale.isFinite, scale > 0 else {
            return centerSymbolBasePointSize
        }
        return centerSymbolBasePointSize * CGFloat(scale)
    }

    static func centerTextPointSize(for scale: Double) -> CGFloat {
        centerSymbolPointSize(for: scale) * centerTextBaselineFactor
    }

    /// Optical height for the centre slot's vector bolt/plug. An SF Symbol's
    /// point size is not its ink height: at the default Wi-Fi scale (1.6) the
    /// Wi-Fi glyph's ink measures ~49.5 canvas units, while the vector bolt only
    /// reached 38 with the old 0.62 factor — visibly smaller than the glyph it
    /// replaces. 0.8 puts its ink back on the Wi-Fi glyph's height.
    static func centerChargingGlyphHeight(for scale: Double) -> CGFloat {
        centerSymbolPointSize(for: scale) * centerChargingGlyphHeightFactor
    }

    private static let centerChargingGlyphHeightFactor: CGFloat = 0.8

    private static func drawTintedImage(
        _ image: NSImage,
        maxDimension: CGFloat,
        center: CGPoint,
        tint: CGColor,
        inkCenterOffsetX: CGFloat = 0,
        in context: CGContext
    ) {
        let sourceSize = image.size
        guard sourceSize.width.isFinite,
              sourceSize.height.isFinite,
              sourceSize.width > 0,
              sourceSize.height > 0 else {
            return
        }

        let scale = min(
            maxDimension / sourceSize.width,
            maxDimension / sourceSize.height
        )
        let size = CGSize(
            width: sourceSize.width * scale,
            height: sourceSize.height * scale
        )
        let targetRect = CGRect(
            x: center.x - size.width / 2 - inkCenterOffsetX * scale,
            y: -(center.y + size.height / 2),
            width: size.width,
            height: size.height
        )

        context.saveGState()
        defer { context.restoreGState() }
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = graphicsContext
        context.scaleBy(x: 1, y: -1)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(
            in: targetRect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        context.setFillColor(tint)
        context.setBlendMode(.sourceIn)
        context.fill(targetRect)
        context.endTransparencyLayer()
    }



    private static func drawTemporaryConnectionMark(
        wifiScale: Double,
        in context: CGContext,
        foreground: CGColor
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }
        applyWiFiScale(wifiScale, in: context)

        context.setFillColor(foreground)
        context.setStrokeColor(foreground)
        context.setLineWidth(7)
        context.addPath(StatusIconGeometry.temporaryWedge())
        context.drawPath(using: .fillStroke)

        context.saveGState()
        context.setBlendMode(.clear)
        context.setLineWidth(2.5)
        context.addPath(StatusIconGeometry.temporaryScreenOutline())
        context.strokePath()
        context.addPath(StatusIconGeometry.temporaryScreenStand())
        context.fillPath()
        context.restoreGState()
    }

    private static func drawSharedConnectionMark(
        wifiScale: Double,
        in context: CGContext,
        foreground: CGColor
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }
        applyWiFiScale(wifiScale, in: context)

        context.setFillColor(foreground)
        context.setStrokeColor(foreground)
        context.setLineWidth(7)
        context.addPath(StatusIconGeometry.sharedWedge())
        context.drawPath(using: .fillStroke)

        context.saveGState()
        context.setBlendMode(.clear)
        context.addPath(StatusIconGeometry.sharedArrowCutout())
        context.fillPath()
        context.restoreGState()
    }

    private static func applyWiFiScale(_ wifiScale: Double, in context: CGContext) {
        let scale = CGFloat(wifiScale)
        guard scale.isFinite, scale > 0, scale != 1 else { return }

        let pivot = wifiSymbolCenter
        context.translateBy(x: pivot.x, y: pivot.y)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -pivot.x, y: -pivot.y)
    }

    /// A Wi-Fi icon at full strength.
    ///
    /// "Use Wi-Fi icon for Ethernet" is a look, not a reading: the link is a
    /// cable, so there is no signal for the icon to report. Borrowing the Wi-Fi
    /// radio's RSSI anyway made the icon answer a question nobody asked — it
    /// went flat and grey with Wi-Fi off, and moved with the Wi-Fi signal beside
    /// a row that was on a cable.




    /// Draws an SF Symbol so its visible ink, not its layout box, lands on
    /// `center`.
    ///
    /// `NSImage`'s symbol box carries side bearings, and the ink is not
    /// symmetric inside it: `wifi` at the default size reports an 81-point box
    /// while its ink bbox centre sits 0.344 points left of the box centre.
    /// Centering the box therefore still leaves the glyph visibly left of the
    /// hand-drawn battery ring, which is the recurrence of #30. Measure and
    /// apply that bearing here, once per symbol configuration.
    private static func drawOfficialSymbol(
        name: String,
        variableValue: Double = 1.0,
        pointSize: CGFloat,
        center: CGPoint = wifiSymbolCenter,
        foreground: CGColor,
        in context: CGContext
    ) {
        guard let symbol = configuredSymbol(
            name: name,
            variableValue: variableValue,
            pointSize: pointSize,
            foreground: NSColor(cgColor: foreground) ?? .labelColor
        ) else { return }

        context.saveGState()
        defer { context.restoreGState() }

        let gc = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = gc

        context.scaleBy(x: 1, y: -1)

        let targetRect = CGRect(
            x: center.x - symbol.image.size.width / 2 - symbol.inkCenterOffsetX,
            y: -(center.y + symbol.image.size.height / 2),
            width: symbol.image.size.width,
            height: symbol.image.size.height
        )
        symbol.image.draw(in: targetRect)
    }

    private struct ConfiguredSymbol {
        let image: NSImage
        let inkCenterOffsetX: CGFloat
    }

    private static func configuredSymbol(
        name: String,
        variableValue: Double = 1.0,
        pointSize: CGFloat,
        foreground: NSColor
    ) -> ConfiguredSymbol? {
        guard let image = configuredSymbolImage(
            name: name,
            variableValue: variableValue,
            pointSize: pointSize,
            foreground: foreground
        ) else { return nil }

        let key = SymbolInkKey(
            name: name,
            variableValue: variableValue,
            pointSize: Double(pointSize)
        )
        let offset = symbolInkOffsetCache.offsetX(for: key) {
            measureInkCenterOffsetX(of: image)
        }
        return ConfiguredSymbol(image: image, inkCenterOffsetX: offset)
    }

    private static func configuredSymbolImage(
        name: String,
        variableValue: Double = 1.0,
        pointSize: CGFloat,
        foreground: NSColor
    ) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            .applying(.init(hierarchicalColor: foreground))
        return NSImage(
            systemSymbolName: name,
            variableValue: variableValue,
            accessibilityDescription: nil
        )?.withSymbolConfiguration(config)
    }

    /// Horizontal distance from the image's layout-box centre to the centre of
    /// its visible ink. Rasterising at 6x keeps the measurement below the
    /// 0.25-point quantum of the 120-unit icon grid. Imported files cap their
    /// measurement context independently because their logical point size can
    /// be much larger than their bounded decoded bitmap.
    private static func measureInkCenterOffsetX(
        of image: NSImage,
        maximumPixelLength: Int? = nil
    ) -> CGFloat {
        let defaultPixelScale: CGFloat = 6
        let pixelScale: CGFloat
        if let maximumPixelLength {
            let largestLogicalDimension = max(image.size.width, image.size.height)
            guard maximumPixelLength > 0,
                  largestLogicalDimension.isFinite,
                  largestLogicalDimension > 0 else {
                return 0
            }
            pixelScale = min(
                defaultPixelScale,
                CGFloat(maximumPixelLength) / largestLogicalDimension
            )
        } else {
            pixelScale = defaultPixelScale
        }
        let width = Int((image.size.width * pixelScale).rounded(.up))
        let height = Int((image.size.height * pixelScale).rounded(.up))
        guard width > 0, height > 0,
              width <= 16_384, height <= 16_384,
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return 0
        }

        context.scaleBy(x: pixelScale, y: pixelScale)
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()

        guard let data = context.data else { return 0 }
        let bytesPerRow = context.bytesPerRow
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var minX = width
        var maxX = -1
        for y in 0..<height {
            let row = y * bytesPerRow
            for x in 0..<width {
                guard bytes[row + x * 4 + 3] > 0 else { continue }
                minX = min(minX, x)
                maxX = max(maxX, x)
            }
        }
        guard minX <= maxX else { return 0 }

        let inkMidX = (CGFloat(minX) + CGFloat(maxX) + 1) / 2 / pixelScale
        return inkMidX - image.size.width / 2
    }

}

extension StatusIconRenderer {
    /// The two surfaces one menu bar icon is drawn on.
    struct MenuBarLayers {
        /// Template image for every monochrome primitive. The system tints it for
        /// the menu bar's current Space and keeps the tint live while a Space
        /// switch is dragged, and it also reserves the item's footprint.
        let base: NSImage
        /// Custom-colour raster for the primitives that carry a status colour, or
        /// `nil` when the icon is monochrome.
        let overlay: CGImage?

        init(base: NSImage, overlay: CGImage? = nil) {
            self.base = base
            self.overlay = overlay
        }
    }

    /// Splits a scene into the template base and the custom-colour overlay.
    ///
    /// The base carries every monochrome primitive, and the overlay carries the
    /// status colours on top of it, which is the order the renderer already
    /// paints in; compositing them reproduces the scene while letting the system
    /// re-tint the monochrome primitives for the Space that is on top (#112).
    @MainActor
    static func menuBarLayers(
        scene: IconSceneState,
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance?,
        phase: ChargingEffectPhase? = nil,
        menuBarHeight: CGFloat? = nil
    ) -> MenuBarLayers? {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return nil }

        let base: NSImage
        if let templateBase = menuBarTemplateBase(
            scene: scene,
            size: size,
            scale: scale,
            appearance: appearance,
            menuBarHeight: menuBarHeight
        ) {
            base = templateBase
        } else if !scene.chromaticRegions.isEmpty,
                  let placeholder = transparentMenuBarImage(
                      size: size,
                      scale: scale,
                      menuBarHeight: menuBarHeight
                  ) {
            // The monochrome primitives could not be rasterized but the scene
            // still carries status colours: keep the item's footprint so the
            // chromatic overlay is still visible.
            placeholder.isTemplate = true
            base = placeholder
        } else {
            return nil
        }

        return MenuBarLayers(
            base: base,
            overlay: menuBarChromaticImage(
                scene: scene,
                size: size,
                scale: scale,
                appearance: appearance,
                phase: phase,
                menuBarHeight: menuBarHeight
            )
        )
    }

    /// The template base alone: every monochrome primitive, marked so the system
    /// re-tints it for the Space that is on top.
    ///
    /// This is the half of `menuBarLayers` that changes only when the icon state
    /// does, so the animation path can leave it installed across ticks and
    /// rasterize the overlay on its own. `nil` means the primitives could not be
    /// produced; callers keep the icon they are already showing and retry on the
    /// next state change.
    @MainActor
    static func menuBarTemplateBase(
        scene: IconSceneState,
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance?,
        menuBarHeight: CGFloat? = nil
    ) -> NSImage? {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return nil }
        guard let image = rasterizedMenuBarImage(
            scene: scene,
            size: size,
            scale: scale,
            appearance: appearance,
            phase: nil,
            regions: scene.templateRegions,
            menuBarHeight: menuBarHeight
        ) else {
            return nil
        }
        image.isTemplate = true
        return image
    }

    /// The custom-colour half of the same split, or `nil` when the scene draws
    /// with the label colour alone and there is nothing to overlay.
    ///
    /// The animated overlay is built through this entry point so a 20-Hz tick
    /// never re-rasterizes the monochrome primitives.
    @MainActor
    static func menuBarChromaticImage(
        scene: IconSceneState,
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance?,
        phase: ChargingEffectPhase? = nil,
        menuBarHeight: CGFloat? = nil
    ) -> CGImage? {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return nil }
        let regions = scene.chromaticRegions
        guard !regions.isEmpty else { return nil }
        let placement = menuBarPlacement(iconSize: size, menuBarHeight: menuBarHeight)
        guard let image = render(
            scene: scene,
            environment: renderEnvironment(
                size: size,
                scale: scale,
                appearance: appearance,
                supersample: 2,
                menuBarHeight: menuBarHeight
            ),
            phase: phase,
            regions: regions
        ) else {
            return nil
        }
        // Same bottom pad as the template base so both menu-bar halves stay on
        // one grid while the artwork is nudged up.
        return paddedBelow(
            image,
            size: size,
            scale: scale,
            bottomPad: menuBarArtworkBottomPad + placement.headroom
        )
    }

    /// Menu bar entry point.
    ///
    /// Renders the requested primitives and marks the result as a template image
    /// when none of them carries a status colour. Prefer `menuBarLayers`, which
    /// splits the monochrome primitives from the status colours so the system can
    /// keep re-tinting the monochrome ones during a Space drag (#112).
    static func menuBarImage(
        scene: IconSceneState,
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance? = nil,
        phase: ChargingEffectPhase? = nil,
        regions: IconSceneRegion = .all,
        menuBarHeight: CGFloat? = nil
    ) -> NSImage? {
        guard let image = rasterizedMenuBarImage(
            scene: scene,
            size: size,
            scale: scale,
            appearance: appearance,
            phase: phase,
            regions: regions,
            menuBarHeight: menuBarHeight
        ) else {
            return nil
        }
        return menuBarTemplateAdjusted(image, scene: scene, regions: regions)
    }

    /// Rasterizes the requested menu-bar primitives into an eagerly drawn
    /// `NSImage` instead of the lazily drawn handler image that `image(...)`
    /// returns.
    ///
    /// AppKit snapshots a status item's button through
    /// `CGImageForProposedRect:`, and a drawing-handler `NSImage` re-runs the
    /// whole Core Graphics render (including SF Symbol vector resolution) on
    /// every snapshot. The menu bar re-renders only when the scene or the
    /// button's effective appearance changes, so paying that cost once per
    /// presentation instead of once per snapshot removes a continuous idle CPU
    /// drain without changing what is drawn.
    private static func rasterizedMenuBarImage(
        scene: IconSceneState,
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance?,
        phase: ChargingEffectPhase?,
        regions: IconSceneRegion,
        menuBarHeight: CGFloat? = nil
    ) -> NSImage? {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return nil }
        let placement = menuBarPlacement(iconSize: size, menuBarHeight: menuBarHeight)
        guard let cgImage = render(
            scene: scene,
            environment: renderEnvironment(
                size: size,
                scale: scale,
                appearance: appearance,
                supersample: 2,
                menuBarHeight: menuBarHeight
            ),
            phase: phase,
            regions: regions
        ) else {
            return nil
        }
        let bottomPad = Self.menuBarArtworkBottomPad + placement.headroom
        guard let padded = Self.paddedBelow(
            cgImage,
            size: size,
            scale: scale,
            bottomPad: bottomPad
        ) else { return nil }
        return NSImage(
            cgImage: padded,
            size: NSSize(
                width: size,
                height: size + bottomPad + placement.headroom
            )
        )
    }

    /// Applies the menu bar's template rule to an already-rendered image. The
    /// decision is derived only from the scene's colour roles, so it is stable
    /// across appearances and matches the render cache, whose key already includes
    /// the scene.
    static func menuBarTemplateAdjusted(
        _ image: NSImage,
        scene: IconSceneState,
        regions: IconSceneRegion = .all
    ) -> NSImage {
        image.isTemplate = regions.isSubset(of: scene.templateRegions)
        return image
    }

    static func preRenderedMenuBarImage(
        scene: IconSceneState,
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance,
        phase: ChargingEffectPhase,
        regions: IconSceneRegion = .all,
        menuBarHeight: CGFloat? = nil
    ) -> NSImage? {
        guard let image = rasterizedMenuBarImage(
            scene: scene,
            size: size,
            scale: scale,
            appearance: appearance,
            phase: phase,
            regions: regions,
            menuBarHeight: menuBarHeight
        ) else {
            return nil
        }
        return menuBarTemplateAdjusted(image, scene: scene, regions: regions)
    }

    static func render(
        scene: IconSceneState,
        environment: StatusIconRenderEnvironment,
        phase: ChargingEffectPhase? = nil,
        regions: IconSceneRegion = .all
    ) -> CGImage? {
        let size = environment.size
        let scale = environment.scale
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return nil }

        // Menu-bar output supersamples (environment.supersample > 1): draw onto a
        // larger grid, then resample once to the target pixel size. Rasterising
        // the SF Symbol straight at the final ~12-18 pt size snapped its
        // anti-aliased ink to the pixel grid by up to a physical pixel, varying
        // with icon size (the #30 size-dependent residual). One high-quality
        // downsample removes that per-size snapping and puts the glyph on the
        // same pixel grid as the ring.
        let supersample = max(1, min(4, environment.supersample))
        let workingScale = scale * CGFloat(supersample)
        let pixelLength = (size * workingScale).rounded(.up)
        let headroom = environment.topHeadroom.isFinite ? max(0, environment.topHeadroom) : 0
        let workingHeadroom = (headroom * workingScale).rounded(.up)
        guard pixelLength.isFinite,
              workingHeadroom.isFinite,
              let pixelDimension = Int(exactly: pixelLength),
              let headroomDimension = Int(exactly: workingHeadroom),
              pixelDimension > 0,
              headroomDimension >= 0,
              pixelDimension <= Int.max / 4,
              pixelDimension + headroomDimension <= Int.max / 4,
              let context = CGContext(
                  data: nil,
                  width: pixelDimension,
                  height: pixelDimension + headroomDimension,
                  bitsPerComponent: 8,
                  bytesPerRow: pixelDimension * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }

        context.scaleBy(x: workingScale, y: workingScale)
        guard draw(
            scene: scene,
            in: context,
            size: size,
            foreground: environment.foreground,
            criticalColor: environment.criticalColor,
            statusPalette: environment.statusPalette,
            phase: phase,
            regions: regions,
            topIndicatorLift: environment.topIndicatorLift ?? 0,
            topIndicatorHeadroom: headroom * StatusIconGeometry.canvas.width / size
        ) else {
            return nil
        }
        guard let hiImage = context.makeImage() else { return nil }
        guard supersample > 1 else { return hiImage }

        let finalLength = (size * scale).rounded(.up)
        let finalHeadroom = (headroom * scale).rounded(.up)
        guard finalLength.isFinite,
              finalHeadroom.isFinite,
              let finalDimension = Int(exactly: finalLength),
              let finalHeadroomDimension = Int(exactly: finalHeadroom),
              finalDimension > 0,
              finalHeadroomDimension >= 0,
              finalDimension <= Int.max / 4,
              finalDimension + finalHeadroomDimension <= Int.max / 4,
              let finalContext = CGContext(
                  data: nil,
                  width: finalDimension,
                  height: finalDimension + finalHeadroomDimension,
                  bitsPerComponent: 8,
                  bytesPerRow: finalDimension * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return hiImage
        }
        finalContext.interpolationQuality = .high
        finalContext.draw(
            hiImage,
            in: CGRect(
                x: 0,
                y: 0,
                width: finalDimension,
                height: finalDimension + finalHeadroomDimension
            )
        )
        return finalContext.makeImage() ?? hiImage
    }

    static func image(
        scene: IconSceneState,
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance? = nil,
        phase: ChargingEffectPhase? = nil,
        regions: IconSceneRegion = .all,
        supersample: Int = 1
    ) -> NSImage? {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return nil }

        // Validate the scene and dimensions synchronously while keeping an NSImage
        // drawing handler so automatic appearances resolve again on every draw.
        guard render(
            scene: scene,
            environment: renderEnvironment(size: size, scale: scale, appearance: appearance, supersample: supersample),
            phase: phase,
            regions: regions
        ) != nil else {
            return nil
        }

        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            var didDraw = false
            let draw = {
                guard let context = NSGraphicsContext.current?.cgContext,
                      let cgImage = render(
                          scene: scene,
                          environment: renderEnvironment(size: size, scale: scale, appearance: nil, supersample: supersample),
                          phase: phase,
                          regions: regions
                      ) else {
                    return
                }
                context.saveGState()
                context.draw(cgImage, in: rect)
                context.restoreGState()
                didDraw = true
            }
            if let appearance {
                appearance.performAsCurrentDrawingAppearance(draw)
            } else {
                draw()
            }
            return didDraw
        }
    }

    static func renderEnvironment(
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance?,
        supersample: Int = 1,
        menuBarHeight: CGFloat? = nil
    ) -> StatusIconRenderEnvironment {
        let resolvedAppearance = appearance ?? NSAppearance.currentDrawing()
        let match = resolvedAppearance.bestMatch(from: [.aqua, .darkAqua])
        var isDark = match == .darkAqua
        if match == nil {
            // No aqua/darkAqua match (e.g. a vibrant appearance): fall back to
            // the label colour's own brightness so dark bars still get white
            // ink instead of an invisible black.
            var labelBrightness: CGFloat = 0
            resolvedAppearance.performAsCurrentDrawingAppearance {
                labelBrightness = NSColor.labelColor.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0
            }
            isDark = labelBrightness > 0.5
        }
        let palette = BatteryStatusColorPalette.resolved(appearance: resolvedAppearance)
        let placement = menuBarHeight.map {
            menuBarPlacement(iconSize: size, menuBarHeight: $0)
        }
        return StatusIconRenderEnvironment(
            size: size,
            scale: scale,
            foreground: CGColor(gray: isDark ? 1 : 0, alpha: 1),
            criticalColor: palette.critical,
            statusPalette: palette,
            supersample: supersample,
            topIndicatorLift: placement?.lift,
            topHeadroom: placement?.headroom ?? 0
        )
    }

    /// Draws only the resolved visual state. The current renderer supports the
    /// one continuous ring produced by the mapper; empty or segmented ring
    /// arrays return false so unsupported scenes cannot masquerade as blank or
    /// partial output.
    @discardableResult
    static func draw(
        scene: IconSceneState,
        in context: CGContext,
        size: CGFloat,
        foreground: CGColor,
        criticalColor: CGColor,
        statusPalette: BatteryStatusColorPalette? = nil,
        phase: ChargingEffectPhase? = nil,
        regions: IconSceneRegion = .all,
        topIndicatorLift: CGFloat = 0,
        topIndicatorHeadroom: CGFloat = 0
    ) -> Bool {
        guard size.isFinite, size > 0, supports(scene) else { return false }
        let darkInk = (NSColor(cgColor: foreground)?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0) >= 0.5
        let palette = (statusPalette ?? .inferred(foreground: foreground, critical: criticalColor))
            .applying(scene.statusColors, darkAppearance: darkInk)
            .applying(
                bluetoothIcon: scene.bluetoothIconColor,
                foreground: foreground,
                darkAppearance: darkInk
            )

        context.saveGState()
        defer { context.restoreGState() }

        let scale = size / StatusIconGeometry.canvas.width
        context.translateBy(x: 0, y: size)
        context.scaleBy(x: scale, y: -scale)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        if let ring = scene.outerRing {
            drawSceneRing(
                ring,
                in: context,
                foreground: foreground,
                statusPalette: palette,
                phase: phase,
                regions: regions,
                topIndicatorLift: topIndicatorLift,
                topIndicatorHeadroom: max(0, topIndicatorHeadroom)
            )
        }
        if let center = scene.center, regions.contains(.center) {
            drawSceneCenter(center, in: context, foreground: foreground, statusPalette: palette)
        }
        if let footer = scene.footer {
            drawSceneFooter(
                footer,
                in: context,
                foreground: foreground,
                statusPalette: palette,
                shape: scene.outerRing?.shape ?? .circle,
                ringStrokeScale: scene.outerRing?.strokeScale ?? 1.25,
                regions: regions
            )
        }
        return true
    }

    private static func supports(_ scene: IconSceneState) -> Bool {
        if let ring = scene.outerRing {
            switch ring.layout {
            case .standard:
                guard ring.segments.count == 1 else { return false }
            case .leftRight:
                let positions = ring.segments.compactMap(\.position)
                guard ring.segments.count == 2,
                      positions.count == 2,
                      Set(positions) == Set([.left, .right]) else { return false }
            }
        }
        if case let .dots(dots) = scene.footer,
           dots.count > StatusIconGeometry.volumeDots().count {
            return false
        }
        return true
    }

    private static func drawAirPodsRing(
        _ ring: OuterRingState,
        in context: CGContext,
        foreground: CGColor,
        statusPalette: BatteryStatusColorPalette,
        regions: IconSceneRegion,
        topIndicatorLift: CGFloat
    ) {
        let sharedTopGapWidth: CGFloat? = ring.accessory == nil
            ? nil
            : ringTopGapWidth(gap: .value, accessory: ring.accessory, shape: ring.shape)
        let lineWidth = min(12, 8 * CGFloat(ring.strokeScale))
        // Round caps consume one line width from the 18-unit gap on circle and
        // rounded-square rings. Square rings use butt caps, so shorten their
        // centreline gap by the same amount to keep the visible gap matching.
        let renderedTopGapWidth: CGFloat?
        if ring.accessory == nil, ring.shape == .square {
            renderedTopGapWidth = max(0, StatusIconGeometry.airPodsGapWidth - lineWidth)
        } else {
            renderedTopGapWidth = sharedTopGapWidth
        }
        context.saveGState()
        defer { context.restoreGState() }
        if ring.accessory == nil {
            let compensation = StatusIconGeometry.airPodsTopGapVerticalCompensation(shape: ring.shape)
            if compensation > 0 {
                context.translateBy(x: 0, y: -compensation)
            }
        }
        applyRingStrokeStyle(shape: ring.shape, in: context)
        if regions.contains(.ringTrack) {
            let path = CGMutablePath()
            for position in [RingSegmentPosition.left, .right] {
                path.addPath(StatusIconGeometry.airPodsTrack(
                    position: position,
                    topGapWidth: renderedTopGapWidth,
                    shape: ring.shape
                ))
            }
            strokeRingTrack(
                path,
                shape: ring.shape,
                color: sceneColor(for: ring.inactiveColor, foreground: foreground, statusPalette: statusPalette),
                lineWidth: lineWidth,
                in: context
            )
        }
        if regions.contains(.ringFill) {
            for segment in ring.segments {
                guard let position = segment.position else { continue }
                context.setLineWidth(lineWidth)
                context.setStrokeColor(sceneColor(for: segment.color, foreground: foreground, statusPalette: statusPalette))
                context.addPath(StatusIconGeometry.airPodsArc(
                    position: position,
                    progress: segment.progress,
                    topGapWidth: renderedTopGapWidth,
                    shape: ring.shape
                ))
                context.strokePath()
            }
        }
    }

    private static func resolvedCenterSymbolName(name: String, fallback: String?, color: IconColorRole) -> String {
        if availableSymbol(name) { return name }
        if let fallback, availableSymbol(fallback) { return fallback }
        return color == .bluetooth ? BluetoothDeviceRowIcon.genericSymbol : "wifi"
    }

    private static let airPodsTopSymbolHeightsPerPoint: [String: CGFloat] = {
        ["airpods", "headphones"].reduce(into: [:]) { heights, name in
            let referencePointSize: CGFloat = 200
            if let height = configuredSymbol(
                name: name, pointSize: referencePointSize, foreground: .labelColor
            )?.image.size.height, height.isFinite, height > 0 {
                heights[name] = height / referencePointSize
            }
        }
    }()

    private static func airPodsTopSymbolPointSize(name: String, targetHeight: CGFloat) -> CGFloat {
        let heightPerPoint = airPodsTopSymbolHeightsPerPoint[name] ?? 1.34
        let pointSize = targetHeight / heightPerPoint
        return pointSize.isFinite && pointSize > 0 ? pointSize : 18
    }

    private static func drawAirPodsTopSymbol(
        _ symbol: IconSymbolState,
        foreground: CGColor,
        statusPalette: BatteryStatusColorPalette,
        topIndicatorLift: CGFloat,
        in context: CGContext
    ) {
        switch symbol.source {
        case let .symbol(name, variableValue, fallback):
            let resolvedName = resolvedCenterSymbolName(name: name, fallback: fallback, color: symbol.color)
            let usesFallback = !availableSymbol(name)
            let indicatorTextScale = symbol.scale
            let center = StatusIconGeometry.batteryTopIndicatorCenter(
                boltScale: batteryChargingBoltScale(textScale: indicatorTextScale),
                lift: topIndicatorLift
            )
            let calibratedHeight = batteryTopIndicatorHeight(textScale: indicatorTextScale)
            let availableHeight = max(1, center.y * 2 - 2)
            let pointSize = airPodsTopSymbolPointSize(
                name: resolvedName,
                targetHeight: min(calibratedHeight, availableHeight)
            )
            drawOfficialSymbol(
                name: resolvedName,
                variableValue: usesFallback ? 1 : (variableValue ?? 1),
                pointSize: pointSize,
                center: center,
                foreground: sceneColor(for: symbol.color, foreground: foreground, statusPalette: statusPalette),
                in: context
            )
        case .primitive(.bolt):
            // #361: the dual (left/right) ring's top marker can be a hardware
            // ring's charging bolt, which is a primitive rather than a symbol —
            // draw it with the same battery geometry the single ring uses.
            let indicatorScale = batteryChargingBoltScale(textScale: symbol.scale)
            let bolt = StatusIconGeometry.batteryTopIndicatorBolt(
                scale: indicatorScale,
                lift: topIndicatorLift
            )
            context.setFillColor(
                sceneColor(for: symbol.color, foreground: foreground, statusPalette: statusPalette)
            )
            context.addPath(bolt)
            context.fillPath()
        case .primitive(.plug):
            drawBatteryPlug(
                boltScale: batteryChargingBoltScale(textScale: symbol.scale),
                foreground: sceneColor(for: symbol.color, foreground: foreground, statusPalette: statusPalette),
                topIndicatorLift: topIndicatorLift,
                in: context
            )
        case .primitive:
            // The other primitives (wired port, screen/arrow wedges) are centre
            // artwork, not top markers; nothing to draw in the accessory slot.
            return
        case .image:
            return
        }
    }

    private static func drawSceneRing(
        _ ring: OuterRingState,
        in context: CGContext,
        foreground: CGColor,
        statusPalette: BatteryStatusColorPalette,
        phase: ChargingEffectPhase?,
        regions: IconSceneRegion,
        topIndicatorLift: CGFloat,
        topIndicatorHeadroom: CGFloat
    ) {
        let drawsRing = !regions.isDisjoint(with: [.ringTrack, .ringFill, .ringEffect])
        let drawsAccessory = regions.contains(.ringAccessory) && ring.accessory != nil
        guard drawsRing || drawsAccessory else { return }

        if ring.layout == .leftRight {
            drawAirPodsRing(
                ring,
                in: context,
                foreground: foreground,
                statusPalette: statusPalette,
                regions: regions,
                topIndicatorLift: topIndicatorLift
            )
            if regions.contains(.ringAccessory), let accessory = ring.accessory {
                context.saveGState()
                context.setShadow(
                    offset: CGSize(width: 0, height: 0.75),
                    blur: 0.75,
                    color: CGColor(gray: 0, alpha: 0.38)
                )
                switch accessory {
                case let .symbol(symbol):
                    drawAirPodsTopSymbol(
                        symbol,
                        foreground: foreground,
                        statusPalette: statusPalette,
                        topIndicatorLift: topIndicatorLift,
                        in: context
                    )
                case let .text(text):
                    let fontSize = batteryValueFontSize(scale: text.scale)
                    drawSceneAccessoryText(
                        text.text,
                        color: sceneColor(for: text.color, foreground: foreground, statusPalette: statusPalette),
                        fontSize: fontSize,
                        baseline: StatusIconGeometry.batteryValueBaseline(fontSize: fontSize),
                        in: context
                    )
                }
                context.restoreGState()
            }
            return
        }

        guard let segment = ring.segments.first else { return }
        let hasTopGap = ring.gap != .closed
        let topGapWidth = ringTopGapWidth(gap: ring.gap, accessory: ring.accessory, shape: ring.shape)
        let lineWidth = 8 * CGFloat(ring.strokeScale)
        applyRingStrokeStyle(shape: ring.shape, in: context)

        // In `.split` mode the top gap carries no progress, so the arc and its
        // charging effect follow a progress-space head that fills the visible
        // arc evenly (left half 0–50%, right half 50–100%, #205).
        let drawProgress = ring.gapProgressMode == .split
            ? StatusIconGeometry.splitFillProgress(
                forProgress: segment.progress,
                hasTopGap: hasTopGap,
                topGapWidth: topGapWidth,
                shape: ring.shape
            )
            : segment.progress

        let arcColor = sceneColor(for: segment.color, foreground: foreground, statusPalette: statusPalette)
        let effectFrame = ring.effect.flatMap { _ in
            phase.flatMap {
                ChargingEffectPolicy.frame(
                    progress: drawProgress,
                    phase: $0,
                    hasTopGap: hasTopGap,
                    topGapWidth: topGapWidth,
                    shape: ring.shape
                )
            }
        }
        let effectHighlight = effectFrame.map { _ in ChargingEffectPalette.automaticHighlight(for: arcColor) }

        if regions.contains(.ringTrack) {
            strokeRingTrack(
                StatusIconGeometry.batteryTrack(
                    hasTopGap: hasTopGap,
                    topGapWidth: topGapWidth,
                    shape: ring.shape
                ),
                shape: ring.shape,
                color: sceneColor(for: ring.inactiveColor, foreground: foreground, statusPalette: statusPalette),
                lineWidth: lineWidth,
                in: context
            )
        }

        if regions.contains(.ringFill) {
            context.setLineWidth(lineWidth)
            context.setStrokeColor(arcColor)
            context.addPath(StatusIconGeometry.batteryFill(
                progress: drawProgress,
                hasTopGap: hasTopGap,
                topGapWidth: topGapWidth,
                shape: ring.shape
            ))
            context.strokePath()
        }

        if regions.contains(.ringEffect), let effectFrame, let effectHighlight {
            drawChargingEffect(
                effectFrame,
                highlightColor: effectHighlight,
                lineWidth: lineWidth,
                hasTopGap: hasTopGap,
                topGapWidth: topGapWidth,
                shape: ring.shape,
                in: context
            )
        }

        guard regions.contains(.ringAccessory), let accessory = ring.accessory else { return }
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: 0.75),
            blur: 0.75,
            color: CGColor(gray: 0, alpha: 0.38)
        )
        defer { context.restoreGState() }

        switch accessory {
        case let .text(text):
            drawSceneAccessoryText(
                text.text,
                color: sceneColor(for: text.color, foreground: foreground, statusPalette: statusPalette),
                fontSize: batteryValueFontSize(scale: text.scale),
                baseline: StatusIconGeometry.batteryValueBaseline(fontSize: batteryValueFontSize(scale: text.scale)),
                in: context
            )
        case let .symbol(symbol):
            if case .primitive(.bolt) = symbol.source {
                let baseColor = sceneColor(for: symbol.color, foreground: foreground, statusPalette: statusPalette)
                let indicatorScale = batteryChargingBoltScale(textScale: symbol.scale)
                let heartbeatFrame = ring.effect?.pulsesAccessory == true ? effectFrame : nil
                let fitting = CGRect(
                    x: StatusIconGeometry.canvas.minX,
                    y: -topIndicatorHeadroom,
                    width: StatusIconGeometry.canvas.width,
                    height: StatusIconGeometry.canvas.height + topIndicatorHeadroom
                )
                let bolt = heartbeatFrame.map { frame in
                    StatusIconGeometry.batteryChargingBolt(
                        basePath: StatusIconGeometry.batteryTopIndicatorBolt(
                            scale: indicatorScale,
                            lift: topIndicatorLift
                        ),
                        centeredScale: CGFloat(frame.boltScale),
                        fitting: fitting
                    )
                } ?? StatusIconGeometry.batteryTopIndicatorBolt(
                    scale: indicatorScale,
                    lift: topIndicatorLift
                )
                var boltColor = baseColor
                if let heartbeatFrame {
                    let highlight = ring.effect?.tintsAccessory == true
                        ? ChargingEffectPalette.chargingBoltHighlight(for: arcColor, using: effectHighlight ?? arcColor)
                        : baseColor
                    boltColor = ChargingEffectPalette.blend(
                        baseColor,
                        with: highlight,
                        amount: heartbeatFrame.boltArcColorAmount
                    )
                }
                context.setFillColor(boltColor)
                context.addPath(bolt)
                context.fillPath()
            } else if case .primitive(.plug) = symbol.source {
                drawBatteryPlug(
                    boltScale: batteryChargingBoltScale(textScale: symbol.scale),
                    foreground: sceneColor(for: symbol.color, foreground: foreground, statusPalette: statusPalette),
                    topIndicatorLift: topIndicatorLift,
                    in: context
                )
            } else {
                drawSceneSymbol(
                    symbol,
                    center: StatusIconGeometry.batteryTopIndicatorCenter(
                        boltScale: batteryChargingBoltScale(textScale: symbol.scale),
                        lift: topIndicatorLift
                    ),
                    foreground: foreground,
                    statusPalette: statusPalette,
                    in: context
                )
            }
        }
    }

    /// Reference-calibrated multiplier for an explicitly-sized centre.
    ///
    /// The V1 schema sizes the centre by *visible ink height* percentage
    /// (`IconCenterSizingPolicy`), not by the raw point-size multiplier the
    /// legacy path uses. The multiplier is derived from the policy's shared
    /// raster calibration so every source (battery text, Wi-Fi, glyphs) lands on
    /// the same visible height.
    static func normalizedCenterCalibration(
        for center: CenterState,
        percentage: Double,
        environment: StatusIconRenderEnvironment
    ) -> (identity: String, multiplier: CGFloat)? {
        _ = environment
        guard percentage.isFinite else { return nil }
        let policyPercentage = IconCenterSizingPolicy.normalizedPercentage(percentage)
        let multiplier = IconCenterSizingPolicy.drawingMultiplier(
            percentage: policyPercentage,
            referenceVisibleHeight: IconCenterSizingPolicy.baselineVisibleHeight
        )
        guard multiplier.isFinite, multiplier > 0 else { return nil }
        let identity = [
            "normalized",
            center.kindIdentity,
            "p=" + String(policyPercentage.bitPattern, radix: 16),
            "baseline=" + String(IconCenterSizingPolicy.baselineVisibleHeight.bitPattern, radix: 16)
        ].joined(separator: "|")
        return (identity: identity, multiplier: CGFloat(multiplier))
    }

    private static func drawSceneCenter(
        _ center: CenterState,
        in context: CGContext,
        foreground: CGColor,
        statusPalette: BatteryStatusColorPalette
    ) {
        switch center {
        case let .text(text):
            let fontSize = centerTextPointSize(for: centerScale(of: text.scale, normalized: text.normalizedSizePercentage))
            let color = sceneColor(for: text.color, foreground: foreground, statusPalette: statusPalette)
            // A custom character keeps the face picked in the icon picker;
            // every value source keeps the historical bold rounded numerals.
            let customFont: NSFont? = text.fontFamily != nil || text.isBold != nil
                ? MenuBarInstanceRenderer.characterFont(
                    for: MenuBarIconSpec(
                        source: .character(text.text),
                        fontFamily: text.fontFamily,
                        isBold: text.isBold
                    ),
                    size: fontSize
                )
                : nil
            if text.text.count > 1, text.text.hasSuffix("°") {
                // Keep the number optically centred and let the degree symbol sit
                // to its right without shifting the digits left.
                let numberLine = sceneTextLine(String(text.text.dropLast()), color: color, fontSize: fontSize, font: customFont)
                let numberBounds = CTLineGetBoundsWithOptions(numberLine, [.useGlyphPathBounds])
                drawSceneAccessoryText(
                    text.text,
                    color: color,
                    fontSize: fontSize,
                    baseline: CGPoint(
                        x: centerTextInkCenter.x,
                        y: centerTextInkCenter.y + numberBounds.midY
                    ),
                    degreeLift: -fontSize * 0.42,
                    in: context
                )
                return
            }
            let line = sceneTextLine(text.text, color: color, fontSize: fontSize, font: customFont)
            let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            context.setFillColor(color)
            // CoreText measures ink y-up while the text matrix flips glyphs, so
            // the baseline sits *below* the target by the bounds' own midY.
            // Subtracting it here is what pushed larger labels upwards.
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(
                x: centerTextInkCenter.x - bounds.midX,
                y: centerTextInkCenter.y + bounds.midY
            )
            CTLineDraw(line, context)
        case let .symbol(symbol):
            drawSceneSymbol(
                symbol,
                center: wifiSymbolCenter,
                foreground: foreground,
                statusPalette: statusPalette,
                in: context,
                normalizedSizePercentage: symbol.normalizedSizePercentage
            )
        }
    }

    /// Applies the V1 explicit visible-size percentage when present.
    ///
    /// The scale arriving here is already the final one: `IconPaletteResolver`
    /// multiplied it by the appearance's centre factor. Only an explicit
    /// `normalizedSizePercentage` replaces it (that is an absolute visible-ink
    /// height), so the legacy path must not scale again.
    private static func centerScale(of scale: Double, normalized: Double?) -> Double {
        guard let normalized else { return scale }
        return IconCenterSizingPolicy.drawingMultiplier(
            percentage: normalized,
            referenceVisibleHeight: IconCenterSizingPolicy.baselineVisibleHeight
        )
    }

    private static func drawSceneSymbol(
        _ symbol: IconSymbolState,
        center: CGPoint,
        foreground: CGColor,
        statusPalette: BatteryStatusColorPalette,
        in context: CGContext,
        normalizedSizePercentage: Double? = nil
    ) {
        let tint = sceneColor(for: symbol.color, foreground: foreground, statusPalette: statusPalette)
        let pointSize = centerSymbolPointSize(
            for: centerScale(of: symbol.scale, normalized: normalizedSizePercentage)
        )
        switch symbol.source {
        case let .primitive(primitive):
            switch primitive {
            case .wiredPort:
                drawEthernet(in: context, foreground: tint)
            case .screenWedge:
                drawTemporaryConnectionMark(wifiScale: symbol.scale, in: context, foreground: tint)
            case .arrowWedge:
                drawSharedConnectionMark(wifiScale: symbol.scale, in: context, foreground: tint)
            case .bolt:
                // The charge glyphs are vector art authored for the top gap, so
                // the centre slot sizes them from its own point budget and moves
                // their ink centre onto the slot anchor (#253).
                let path = StatusIconGeometry.batteryChargingBolt(
                    centeredAt: center,
                    targetHeight: centerChargingGlyphHeight(for: symbol.scale)
                )
                context.setFillColor(tint)
                context.addPath(path)
                context.fillPath()
            case .plug:
                // The plug's strokes are thinner than the bolt's solid body, so
                // it is drawn 20% taller for the same visual weight — the same
                // rule the top gap uses.
                drawBatteryPlug(
                    targetHeight: centerChargingGlyphHeight(for: symbol.scale)
                        * StatusIconGeometry.batteryPlugHeightScale,
                    center: center,
                    foreground: tint,
                    in: context
                )
            }
        case let .symbol(name, variableValue, fallback):
            let chosen = availableSymbol(name) ? name : fallback.flatMap { availableSymbol($0) ? $0 : nil }
            let resolved = chosen ?? (symbol.color == .bluetooth ? BluetoothDeviceRowIcon.genericSymbol : "wifi")
            drawOfficialSymbol(
                name: resolved,
                variableValue: chosen == nil ? 1 : (variableValue ?? 1),
                pointSize: pointSize,
                center: center,
                foreground: tint,
                in: context
            )
        case let .image(url, fallbackSymbol):
            if let image = IconImageDecodeCache.shared.decodedImage(for: url) {
                guard let representation = image.representations.first else { return }
                let inkOffsetX = imageInkOffsetCache.offsetX(
                    for: url,
                    image: image,
                    pixelWidth: representation.pixelsWide,
                    pixelHeight: representation.pixelsHigh
                ) {
                    measureInkCenterOffsetX(
                        of: image,
                        maximumPixelLength: 1024
                    )
                }
                drawTintedImage(image,
                                maxDimension: 42 * (pointSize / centerSymbolBasePointSize),
                                center: center,
                                tint: tint,
                                inkCenterOffsetX: inkOffsetX,
                                in: context)
            } else {
                let fallback = availableSymbol(fallbackSymbol)
                    ? fallbackSymbol
                    : BluetoothDeviceRowIcon.genericSymbol
                drawOfficialSymbol(name: fallback, pointSize: pointSize, center: center,
                                   foreground: tint, in: context)
            }
        }
    }

    private static func availableSymbol(_ name: String) -> Bool {
        SymbolFallback.isAvailable(name)
    }

    private static func drawSceneFooter(
        _ footer: FooterState,
        in context: CGContext,
        foreground: CGColor,
        statusPalette: BatteryStatusColorPalette,
        shape: IconRingShape,
        ringStrokeScale: Double,
        regions: IconSceneRegion
    ) {
        guard !regions.isDisjoint(with: [.footerTrack, .footerFill]) else { return }

        switch footer {
        case let .dots(dots):
            let active = sceneColor(for: dots.color, foreground: foreground, statusPalette: statusPalette)
            let inactive = sceneColor(for: dots.inactiveColor, foreground: foreground, statusPalette: statusPalette)
            if shape == .square {
                // Right-angle pips flush with the ring's bottom edge: the square
                // outline's footer reads as a dashed continuation of the border.
                for (index, rect) in StatusIconGeometry.volumeFooterPips(strokeScale: ringStrokeScale)
                    .prefix(dots.count).enumerated() {
                    let isActive = index < dots.activeCount
                    guard isActive ? regions.contains(.footerFill) : regions.contains(.footerTrack) else {
                        continue
                    }
                    context.setFillColor(isActive ? active : inactive)
                    context.fill(rect)
                }
            } else {
                // The rounded square keeps round dots but drops them to the
                // ring's bottom edge, matching the sharp square's baseline.
                let points = shape == .roundedSquare
                    ? StatusIconGeometry.volumeFooterDotCenters(strokeScale: ringStrokeScale)
                    : StatusIconGeometry.volumeDots(shape: shape)
                let dotRadiusScale = 1 + (dots.strokeScale - 1) * 0.5
                let radius = StatusIconGeometry.volumeDotRadius * CGFloat(dotRadiusScale)
                for (index, point) in points.prefix(dots.count).enumerated() {
                    let isActive = index < dots.activeCount
                    guard isActive ? regions.contains(.footerFill) : regions.contains(.footerTrack) else {
                        continue
                    }
                    context.setFillColor(isActive ? active : inactive)
                    context.fillEllipse(in: CGRect(
                        x: point.x - radius,
                        y: point.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    ))
                }
            }
        case let .arc(arc):
            let hidden = sceneColor(for: arc.inactiveColor, foreground: foreground, statusPalette: statusPalette)
            let active = sceneColor(for: arc.color, foreground: foreground, statusPalette: statusPalette)
            if regions.contains(.footerTrack) {
                context.setLineWidth(7 * CGFloat(arc.strokeScale))
                context.setLineCap(shape == .square ? .butt : .round)
                context.setStrokeColor(hidden)
                context.addPath(StatusIconGeometry.volumeArcTrack(
                    shape: shape,
                    strokeScale: CGFloat(arc.strokeScale)
                ))
                context.strokePath()
            }
            guard regions.contains(.footerFill), arc.progress > 0 else { return }
            context.setLineWidth(7 * CGFloat(arc.strokeScale))
            context.setLineCap(shape == .square ? .butt : .round)
            context.setStrokeColor(active)
            context.addPath(StatusIconGeometry.volumeArcFill(
                progress: arc.progress,
                shape: shape,
                strokeScale: CGFloat(arc.strokeScale)
            ))
            context.strokePath()
        }
    }

    private static func sceneColor(
        for role: IconColorRole,
        foreground: CGColor,
        statusPalette: BatteryStatusColorPalette
    ) -> CGColor {
        switch role {
        case .primary:
            foreground
        case .discharging:
            statusPalette.dischargingIsSystem ? foreground : statusPalette.discharging
        case .inactive:
            foreground.copy(alpha: inactiveTrackAlpha) ?? foreground
        case .critical:
            statusPalette.critical
        case .lowPower:
            statusPalette.lowPower
        case .highPower:
            statusPalette.highPower
        case .powered:
            statusPalette.charging
        case .connected:
            statusPalette.connected
        case .bluetooth:
            bluetoothColor(foreground: foreground)
        case .bluetoothIcon:
            statusPalette.bluetoothIcon
        case .custom(let rgba):
            CGColor(
                red: rgba.normalized().red,
                green: rgba.normalized().green,
                blue: rgba.normalized().blue,
                alpha: rgba.normalized().alpha
            )
        }
    }

    private static func drawSceneText(
        _ text: String,
        color: CGColor,
        fontSize: CGFloat,
        baseline: CGPoint,
        in context: CGContext
    ) {
        let line = sceneTextLine(text, color: color, fontSize: fontSize)
        // Centre the *visible ink*, not the typographic advance box. The advance
        // width includes the first glyph's left bearing and the last glyph's
        // trailing bearing plus the negative `.kern`, so centring on it made each
        // percentage value drift by its own amount — "50" further than "8" and
        // "100" (measurements in RingAccessoryAlignmentTests). The glyph-path
        // bounds give the actual ink extent, so 1/2/3 digit values share one
        // centre on the artwork axis.
        let inkBounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        context.setFillColor(color)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: baseline.x - inkBounds.midX, y: baseline.y)
        CTLineDraw(line, context)
    }

    /// Draws a top-gap accessory value. A trailing degree glyph is split off so
    /// the numeric part stays optically centred on the artwork axis and the "°"
    /// sits to its right (it may run slightly toward the gap edge by design).
    /// Any other string falls back to the ordinary centred draw.
    private static func drawSceneAccessoryText(
        _ text: String,
        color: CGColor,
        fontSize: CGFloat,
        baseline: CGPoint,
        degreeLift: CGFloat = 0,
        in context: CGContext
    ) {
        if text.count > 2, text.hasSuffix("°C") {
            drawTemperatureUnitText(text, color: color, fontSize: fontSize,
                                    baseline: baseline, degreeLift: degreeLift, in: context)
            return
        }
        guard text.count > 1, text.hasSuffix("°") else {
            drawSceneText(text, color: color, fontSize: fontSize, baseline: baseline, in: context)
            return
        }
        let number = String(text.dropLast())
        let numberLine = sceneTextLine(number, color: color, fontSize: fontSize)
        let numberInk = CTLineGetBoundsWithOptions(numberLine, [.useGlyphPathBounds])
        context.setFillColor(color)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let numberX = baseline.x - numberInk.midX
        context.textPosition = CGPoint(x: numberX, y: baseline.y)
        CTLineDraw(numberLine, context)

        let degreeLine = sceneTextLine("°", color: color, fontSize: accessoryUnitFontSize(fontSize))
        let degreeInk = CTLineGetBoundsWithOptions(degreeLine, [.useGlyphPathBounds])
        let degreeX = numberX + numberInk.maxX + accessoryNumberToUnitGap(fontSize) - degreeInk.minX
        context.textPosition = CGPoint(x: degreeX, y: baseline.y + degreeLift)
        CTLineDraw(degreeLine, context)
    }

    /// Draws a full "50°C" temperature readout as one centred group: the number
    /// keeps the normal text size and the small "°C" unit follows it, matching
    /// the compact form's degree treatment. The gap width is measured by
    /// `accessoryTemperatureGroupInkWidth`, which mirrors this layout.
    private static func drawTemperatureUnitText(
        _ text: String,
        color: CGColor,
        fontSize: CGFloat,
        baseline: CGPoint,
        degreeLift: CGFloat,
        in context: CGContext
    ) {
        let number = String(text.dropLast(2))
        let numberLine = sceneTextLine(number, color: color, fontSize: fontSize)
        let numberInk = CTLineGetBoundsWithOptions(numberLine, [.useGlyphPathBounds])

        let unitFontSize = accessoryUnitFontSize(fontSize)
        let degreeLine = sceneTextLine("°", color: color, fontSize: unitFontSize)
        let degreeInk = CTLineGetBoundsWithOptions(degreeLine, [.useGlyphPathBounds])
        let unitLetterLine = sceneTextLine("C", color: color, fontSize: unitFontSize)
        let unitLetterInk = CTLineGetBoundsWithOptions(unitLetterLine, [.useGlyphPathBounds])

        let numberToUnitGap = accessoryNumberToUnitGap(fontSize)
        let unitGlyphGap = accessoryUnitGlyphGap(fontSize)
        let totalWidth = numberInk.width + numberToUnitGap
            + degreeInk.width + unitGlyphGap + unitLetterInk.width
        let startX = baseline.x - totalWidth / 2

        context.setFillColor(color)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)

        context.textPosition = CGPoint(x: startX - numberInk.minX, y: baseline.y)
        CTLineDraw(numberLine, context)

        let degreeX = startX + numberInk.width + numberToUnitGap
        context.textPosition = CGPoint(x: degreeX - degreeInk.minX, y: baseline.y + degreeLift)
        CTLineDraw(degreeLine, context)

        let unitLetterX = degreeX + degreeInk.width + unitGlyphGap
        context.textPosition = CGPoint(x: unitLetterX - unitLetterInk.minX, y: baseline.y + degreeLift)
        CTLineDraw(unitLetterLine, context)
    }

    private static func sceneTextLine(
        _ text: String,
        color: CGColor,
        fontSize: CGFloat,
        font resolvedFont: NSFont? = nil
    ) -> CTLine {
        let font = resolvedFont ?? batteryValueFont(size: fontSize)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .kern: -fontSize * 0.04,
            .foregroundColor: NSColor(cgColor: color) ?? .white
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }
}
