import AppKit

/// Battery state a custom menu-bar instance needs to resolve the battery
/// data-source colour. The icon ring and the instance both read this, so
/// "跟随数据源" paints exactly the arc's status colour instead of a second,
/// simplified palette.
struct MenuBarBatteryContext: Equatable {
    var battery: BatteryStatus
    var isHighPowerMode: Bool
    var options: BatteryIconOptions

    static let placeholder = MenuBarBatteryContext(
        battery: .placeholder,
        isHighPowerMode: false,
        options: .standard
    )

    /// The editor's preview state: the same level the sample readings show, on
    /// battery, so the inherited colour matches what an enabled instance shows.
    static func preview(options: BatteryIconOptions = .standard) -> MenuBarBatteryContext {
        let level = MenuBarPreviewReadings.sampleValue(for: .batteryLevel)
        return MenuBarBatteryContext(
            battery: BatteryStatus(
                rawPercentage: Int(level.rounded()),
                isPresent: true,
                isCharging: false,
                isLowPowerMode: false,
                isConnectedToPower: false
            ),
            isHighPowerMode: false,
            options: options
        )
    }
}

struct MenuBarRenderInput: Equatable {
    var instance: MenuBarInstance
    var readings: [MenuBarMetricID: MenuBarMetricReading]
    var colorOverrides: [HardwareMonitorMetric: IconRGBA] = [:]
    var batteryContext: MenuBarBatteryContext = .placeholder
}

struct MenuBarInstanceMeasurement: Equatable {
    var lineWidths: [Double]
    var contentWidth: Double
    var totalWidth: Double
    var lineHeights: [Double]
    var totalHeight: Double
}

/// The two compositing layers of a custom menu-bar item. Default ink is a
/// template mask so the system re-tints it for the actual menu-bar background;
/// explicit colours are a separate non-template overlay.
struct MenuBarRenderedLayers {
    var system: NSImage?
    var custom: NSImage?
    var size: NSSize
}

private enum MenuBarInkLayer {
    case all
    case system
    case custom

    func includes(isSystem: Bool) -> Bool {
        switch self {
        case .all: true
        case .system: isSystem
        case .custom: !isSystem
        }
    }
}

enum MenuBarInstanceRenderer {
    static let columnGap: CGFloat = 3
    static let elementIconGap: CGFloat = 2
    /// The scale used when no caller resolves the display's own scale.
    ///
    /// The runtime passes the status button's backing scale, and the presenter
    /// writes that same value to the layer, so a raster maps onto the display's
    /// device pixels 1:1 instead of being resampled by the compositor.
    static let rasterScale: CGFloat = 2

    struct LineStyle: Equatable {
        var font: NSFont
        var height: CGFloat
    }

    /// Rounds a length up to the next device pixel.
    ///
    /// A raster whose width is a whole number of device pixels can be shown
    /// without the compositor stretching it by a fraction of a pixel, which is
    /// what made every glyph look soft before it reached the menu bar.
    static func pixelAligned(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        guard value.isFinite, scale.isFinite, scale > 0 else { return value }
        return (value * scale).rounded(.up) / scale
    }

    static func style(for line: MenuBarLine?, twoLine: Bool) -> LineStyle {
        style(for: line, baseSize: twoLine ? 9 : 12)
    }

    static func style(for line: MenuBarLine?, baseSize: CGFloat) -> LineStyle {
        let size = CGFloat(line?.fontSize ?? Double(baseSize))
        let weight: NSFont.Weight = (line?.isBold ?? false) ? .bold : .regular
        let font = MenuBarFontCatalog.font(
            family: line?.fontFamily,
            size: size,
            bold: weight == .bold,
            monospacedDigits: line?.usesMonospacedDigits ?? true
        )
        return LineStyle(font: font, height: ceil(font.ascender - font.descender + font.leading) + 1)
    }

    // MARK: - Measurement

    static func measure(
        _ input: MenuBarRenderInput,
        appearance: NSAppearance,
        scale: CGFloat = rasterScale
    ) -> MenuBarInstanceMeasurement {
        let instance = input.instance
        guard let lineContent = instance.content.lines else {
            // This renderer draws `.lines` instances only; a ring instance is
            // measured by its own renderer. Measuring it as empty keeps the
            // text path inert instead of crashing on a ring payload.
            return MenuBarInstanceMeasurement(
                lineWidths: [],
                contentWidth: 0,
                totalWidth: 0,
                lineHeights: [],
                totalHeight: 0
            )
        }
        let twoLine = lineContent.layoutMode.isDoubleLine && lineContent.top != nil && lineContent.bottom != nil
        let lines: [MenuBarLine?] = twoLine ? [lineContent.top, lineContent.bottom] : [lineContent.top, nil]
        var lineWidths: [Double] = []
        var lineHeights: [Double] = []

        for (index, line) in lines.enumerated() {
            guard let line else {
                lineWidths.append(0)
                lineHeights.append(0)
                continue
            }
            if line.isEmpty && line.leadingIcon == nil {
                lineWidths.append(0)
                lineHeights.append(0)
                continue
            }
            guard lineHasVisibleContent(line, readings: input.readings) else {
                lineWidths.append(0)
                lineHeights.append(0)
                continue
            }
            let defaultSize = lineContent.layoutMode.defaultFontSize(isTopRow: index == 0)
            let style = style(for: line, baseSize: CGFloat(defaultSize))
            let fonts = elementFonts(line: line, style: style)
            let iconHeight = line.leadingIcon == nil ? 0 : CGFloat(line.leadingIconSize)
            let elementsWidth = elementWidths(
                line: line, style: style, fonts: fonts, readings: input.readings
            ).reduce(0, +)
            lineWidths.append(Double(elementsWidth))
            let textHeight = fonts.map(height(of:)).max() ?? style.height
            // Row heights and the raster width stay on the device pixel grid so
            // the item's height, its rows and its bitmap all share one grid.
            lineHeights.append(Double(pixelAligned(max(max(style.height, textHeight), iconHeight), scale: scale)))
        }

        let columnWidth = leadingColumnWidth(for: lines)
        let contentWidth = (lineWidths.max() ?? 0).cgFloat + columnWidth
        // `outerMargin` is no longer exposed in the editor: at render time it
        // only widened the item asymmetrically instead of separating it from
        // neighbouring status items. Keep the stored field for compatibility,
        // but do not let it inflate the measured width.
        let naturalWidth = contentWidth + CGFloat(lineContent.innerPadding * 2)
        let minimumWidth = lineContent.minimumWidth.map { CGFloat($0) } ?? 0
        // A configured width is a lower bound: longer readings grow the item
        // instead of being clipped.
        let totalWidth = pixelAligned(max(naturalWidth, minimumWidth), scale: scale)
        let spacing = pixelAligned(
            CGFloat(MenuBarLineContent.clampedLineSpacing(lineContent.lineSpacing)),
            scale: scale
        )
        let visibleRows = lineHeights.filter { $0 > 0 }.count
        let gaps = spacing * CGFloat(max(0, visibleRows - 1))
        let totalHeight = max(1, pixelAligned(lineHeights.reduce(0, +) + gaps, scale: scale))
        return MenuBarInstanceMeasurement(
            lineWidths: lineWidths,
            contentWidth: Double(contentWidth),
            totalWidth: Double(totalWidth),
            lineHeights: lineHeights,
            totalHeight: Double(totalHeight)
        )
    }

    private static func leadingColumnWidth(for lines: [MenuBarLine?]) -> CGFloat {
        guard let largestIcon = lines.compactMap({ $0?.leadingIcon == nil ? nil : $0?.leadingIconSize }).max() else { return 0 }
        return CGFloat(max(8, largestIcon)) + columnGap
    }

    private static func alignedOffset(_ alignment: LineAlignment, available: CGFloat, occupied: CGFloat) -> CGFloat {
        let extra = max(0, available - occupied)
        switch alignment {
        case .leading: return 0
        case .center: return extra / 2
        case .trailing: return extra
        }
    }

    static func elementWidths(line: MenuBarLine, style: LineStyle, readings: [MenuBarMetricID: MenuBarMetricReading]) -> [CGFloat] {
        let attributes: [NSAttributedString.Key: Any] = [.font: style.font]
        return line.elements.map { element in
            switch element.content {
            case .metric, .text:
                let text = displayText(for: element.content, readings: readings)
                guard !text.isEmpty else { return 0 }
                return (text as NSString).size(withAttributes: attributes).width
            case .icon:
                return style.height + elementIconGap
            }
        }
    }

    private static func elementWidths(
        line: MenuBarLine,
        style: LineStyle,
        fonts: [NSFont],
        readings: [MenuBarMetricID: MenuBarMetricReading]
    ) -> [CGFloat] {
        line.elements.enumerated().map { index, element in
            switch element.content {
            case .metric, .text:
                let text = displayText(for: element.content, readings: readings)
                guard !text.isEmpty else { return 0 }
                let attributes: [NSAttributedString.Key: Any] = [.font: fonts[index]]
                return (text as NSString).size(withAttributes: attributes).width
            case .icon:
                return style.height + elementIconGap
            }
        }
    }

    private static func height(of font: NSFont) -> CGFloat {
        ceil(font.ascender - font.descender + font.leading) + 1
    }

    /// One font per element. Each element's own size / bold / monospaced-digit
    /// overrides win over the row style; a metric's data-source family wins over
    /// the row family, and text and inline icons follow the row family.
    private static func elementFonts(
        line: MenuBarLine,
        style: LineStyle
    ) -> [NSFont] {
        line.elements.map { element in
            elementFont(element, line: line, style: style)
        }
    }

    /// Resolves the font for one element: element overrides first, then the row
    /// style, then the data-source / row family fallbacks.
    private static func elementFont(
        _ element: MenuBarElement,
        line: MenuBarLine,
        style: LineStyle
    ) -> NSFont {
        let size = CGFloat(element.fontSize ?? Double(style.font.pointSize))
        let bold = element.isBold ?? line.isBold
        let mono = element.usesMonospacedDigits ?? line.usesMonospacedDigits
        let family: String?
        if let elementFamily = element.fontFamily, !elementFamily.isEmpty {
            family = elementFamily
        } else {
            family = line.fontFamily
        }
        return MenuBarFontCatalog.font(
            family: family, size: size, bold: bold, monospacedDigits: mono
        )
    }

    static func lineHasVisibleContent(
        _ line: MenuBarLine,
        readings: [MenuBarMetricID: MenuBarMetricReading]
    ) -> Bool {
        if line.leadingIcon != nil { return true }
        return line.elements.contains { element in
            switch element.content {
            case .text(let text): return !text.isEmpty
            case .metric(let metric):
                return !displayText(for: .metric(metric), readings: readings).isEmpty
            case .icon: return true
            }
        }
    }

    static func displayText(
        for content: MenuBarElementContent,
        readings: [MenuBarMetricID: MenuBarMetricReading]
    ) -> String {
        switch content {
        case .text(let text): return text
        case .metric(let metric): return readings[metric]?.text ?? "--"
        case .icon: return ""
        }
    }

    // MARK: - Drawing

    static func render(
        _ input: MenuBarRenderInput,
        appearance: NSAppearance,
        scale: CGFloat,
        measurement measurementOverride: MenuBarInstanceMeasurement? = nil
    ) -> NSImage? {
        renderImage(
            input,
            appearance: appearance,
            scale: scale,
            layer: .all,
            measurement: measurementOverride
        )
    }

    static func renderLayers(
        _ input: MenuBarRenderInput,
        appearance: NSAppearance,
        scale: CGFloat,
        measurement measurementOverride: MenuBarInstanceMeasurement? = nil
    ) -> MenuBarRenderedLayers {
        let measurement = measurementOverride ?? measure(input, appearance: appearance, scale: scale)
        let size = NSSize(
            width: CGFloat(measurement.totalWidth),
            height: CGFloat(measurement.totalHeight)
        )
        let system = renderImage(
            input,
            appearance: appearance,
            scale: scale,
            layer: .system,
            measurement: measurement
        )
        system?.isTemplate = true
        let custom = renderImage(
            input,
            appearance: appearance,
            scale: scale,
            layer: .custom,
            measurement: measurement
        )
        return MenuBarRenderedLayers(system: system, custom: custom, size: size)
    }

    /// Rasterizes both ink layers straight to `CGImage`s for callers that
    /// composite or present pixels directly (merged menu-bar groups). Avoids
    /// wrapping each bitmap in `NSImage` and converting it back on presentation.
    static func renderLayerCGImages(
        _ input: MenuBarRenderInput,
        appearance: NSAppearance,
        scale: CGFloat,
        measurement: MenuBarInstanceMeasurement
    ) -> (system: CGImage?, custom: CGImage?) {
        let system = renderCGImage(
            input,
            appearance: appearance,
            scale: scale,
            layer: .system,
            measurement: measurement
        )
        let custom = renderCGImage(
            input,
            appearance: appearance,
            scale: scale,
            layer: .custom,
            measurement: measurement
        )
        return (system, custom)
    }

    private static func renderImage(
        _ input: MenuBarRenderInput,
        appearance: NSAppearance,
        scale: CGFloat,
        layer: MenuBarInkLayer,
        measurement measurementOverride: MenuBarInstanceMeasurement?
    ) -> NSImage? {
        let measurement = measurementOverride ?? measure(input, appearance: appearance, scale: scale)
        let size = NSSize(width: CGFloat(measurement.totalWidth), height: CGFloat(measurement.totalHeight))
        guard let cgImage = renderCGImage(
            input,
            appearance: appearance,
            scale: scale,
            layer: layer,
            measurement: measurement
        ) else { return nil }
        // Point size stays `size` so callers keep using it as the item's
        // measurement; at `scale` it maps onto whole device pixels.
        return NSImage(cgImage: cgImage, size: size)
    }

    private static func renderCGImage(
        _ input: MenuBarRenderInput,
        appearance: NSAppearance,
        scale: CGFloat,
        layer: MenuBarInkLayer,
        measurement measurementOverride: MenuBarInstanceMeasurement?
    ) -> CGImage? {
        let measurement = measurementOverride ?? measure(input, appearance: appearance, scale: scale)
        let size = NSSize(width: CGFloat(measurement.totalWidth), height: CGFloat(measurement.totalHeight))
        guard size.width > 0, size.height > 0, scale.isFinite, scale > 0 else { return nil }
        guard input.instance.content.lines != nil else { return nil }

        // Draw into a bitmap whose pixel size is exactly `size * scale`.
        //
        // `NSImage.lockFocus` applies AppKit's font smoothing to every glyph,
        // which adds a grey fringe that the menu bar composites as-is. An
        // explicit bitmap context keeps the plain grayscale antialiasing the
        // system's own menu-bar text has.
        let pixelWidth = Int((size.width * scale).rounded())
        let pixelHeight = Int((size.height * scale).rounded())
        guard pixelWidth > 0, pixelHeight > 0,
              pixelWidth <= Int.max / 4,
              let context = CGContext(
                  data: nil,
                  width: pixelWidth,
                  height: pixelHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: pixelWidth * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setShouldAntialias(true)
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        var didDraw = false
        // The battery data-source colour uses the same status palette as the
        // icon ring, which resolves its roles against the drawing appearance.
        let darkAppearance = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphicsContext
            defer { NSGraphicsContext.restoreGraphicsState() }
            didDraw = drawContent(
                input,
                size: size,
                layer: layer,
                scale: scale,
                darkAppearance: darkAppearance
            )
        }
        guard didDraw else { return nil }
        return context.makeImage()
    }


    /// Draws the instance's ink into the current graphics context.
    ///
    /// Shared by the cached bitmap path (settings previews, thumbnails) and the
    /// live menu-bar view, so both put every element in the same place.
    private static func drawContent(
        _ input: MenuBarRenderInput,
        size: NSSize,
        layer: MenuBarInkLayer,
        scale: CGFloat,
        darkAppearance: Bool
    ) -> Bool {
        let instance = input.instance
        guard let lineContent = instance.content.lines else { return false }
        let twoLine = lineContent.layoutMode.isDoubleLine && lineContent.top != nil && lineContent.bottom != nil
        let lines: [MenuBarLine?] = twoLine ? [lineContent.top, lineContent.bottom] : [lineContent.top, nil]
        var didDraw = false
            let columnWidth = leadingColumnWidth(for: lines)
            let inner = CGFloat(lineContent.innerPadding)
            let contentWidth = size.width - inner * 2 - columnWidth
            let spacing = pixelAligned(
                CGFloat(MenuBarLineContent.clampedLineSpacing(lineContent.lineSpacing)),
                scale: scale
            )
            var y = size.height
            var drewRow = false
            for (index, line) in lines.enumerated() {
                guard let line else { continue }
                if line.isEmpty && line.leadingIcon == nil { continue }
                guard lineHasVisibleContent(line, readings: input.readings) else { continue }
                let defaultSize = lineContent.layoutMode.defaultFontSize(isTopRow: index == 0)
                let style = style(for: line, baseSize: CGFloat(defaultSize))
                let fonts = elementFonts(line: line, style: style)
                let iconSize = line.leadingIcon == nil ? 0 : CGFloat(line.leadingIconSize)
                let textHeight = fonts.map(height(of:)).max() ?? style.height
                let rowHeight = pixelAligned(max(max(style.height, textHeight), iconSize), scale: scale)
                if drewRow { y -= spacing }
                y -= rowHeight
                drewRow = true

                // One origin on the device pixel grid; the elements inside the
                // row keep their measured advances, exactly like system text.
                let rowX = snap(inner, scale: scale)
                let iconColumn = columnWidth

                if let leading = line.leadingIcon {
                    let rect = NSRect(
                        x: rowX,
                        y: snap(y + (rowHeight - iconSize) / 2, scale: scale),
                        width: iconSize,
                        height: iconSize
                    )
                    let tint = leadingIconColor(line: line)
                    if layer.includes(isSystem: tint.isDefault && iconUsesTint(leading)) {
                        drawIcon(leading, in: rect, tintColor: tint.color)
                        didDraw = true
                    }
                }

                let lineRect = NSRect(
                    x: rowX + iconColumn,
                    y: y,
                    width: contentWidth,
                    height: rowHeight
                )
                if draw(line: line, in: lineRect, style: style, fonts: fonts,
                        input: input, layer: layer, darkAppearance: darkAppearance,
                        scale: scale) {
                    didDraw = true
                }
            }
        
        return didDraw
    }

    /// Draws the instance's ink straight into the current graphics context.
    ///
    /// The menu-bar text view uses this instead of a cached bitmap: the ink is
    /// then rasterized once, into the button's own backing store, with the
    /// appearance that is current at draw time. That is the model Stats uses and
    /// why its text keeps up with a Space swipe — a cached bitmap keeps the
    /// colour it was drawn with.
    @discardableResult
    static func drawLive(
        _ input: MenuBarRenderInput,
        measurement: MenuBarInstanceMeasurement,
        appearance: NSAppearance,
        scale: CGFloat
    ) -> Bool {
        let size = NSSize(
            width: CGFloat(measurement.totalWidth),
            height: CGFloat(measurement.totalHeight)
        )
        guard size.width > 0, size.height > 0, scale.isFinite, scale > 0 else { return false }
        let darkAppearance = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        // No `performAsCurrentDrawingAppearance` here: the live view draws inside
        // AppKit's own display pass, where the current appearance already is the
        // view's. Pushing another appearance there made AppKit keep the status
        // item dirty, which rebuilt its menu-bar snapshot on every pass.
        return drawContent(
            input,
            size: size,
            layer: .all,
            scale: scale,
            darkAppearance: darkAppearance
        )
    }

    @discardableResult
    private static func draw(
        line: MenuBarLine,
        in rect: NSRect,
        style: LineStyle,
        fonts: [NSFont],
        input: MenuBarRenderInput,
        layer: MenuBarInkLayer,
        darkAppearance: Bool,
        scale: CGFloat
    ) -> Bool {
        let widths = elementWidths(line: line, style: style, fonts: fonts, readings: input.readings)
        let totalWidth = widths.reduce(0, +)
        var cursor = snap(
            rect.minX + alignedOffset(line.alignment, available: rect.width, occupied: totalWidth),
            scale: scale
        )
        var didDraw = false
        for (index, element) in line.elements.enumerated() {
            let width = widths[index]
            let ink = ink(for: element, line: line, input: input, darkAppearance: darkAppearance)
            if layer.includes(isSystem: ink.isDefault) {
                switch element.content {
                case .metric, .text:
                    let text = displayText(for: element.content, readings: input.readings)
                    if !text.isEmpty {
                        let attributes: [NSAttributedString.Key: Any] = [
                            .font: fonts[index],
                            .foregroundColor: ink.color,
                        ]
                        let attributed = NSAttributedString(string: text, attributes: attributes)
                        let textSize = attributed.size()
                        attributed.draw(at: NSPoint(
                            x: cursor,
                            y: snap(rect.minY + (rect.height - textSize.height) / 2, scale: scale)
                        ))
                        didDraw = true
                    }
                case .icon(let icon):
                    let iconRect = NSRect(
                        x: cursor,
                        y: snap(rect.minY + (rect.height - style.height) / 2, scale: scale),
                        width: style.height,
                        height: style.height
                    )
                    drawIcon(icon, in: iconRect, tintColor: ink.color)
                    didDraw = true
                }
            }
            cursor += width
        }
        return didDraw
    }

    /// Rounds a coordinate onto the device pixel grid.
    static func snap(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        guard value.isFinite, scale.isFinite, scale > 0 else { return value }
        return (value * scale).rounded() / scale
    }

    private static func leadingIconColor(line: MenuBarLine) -> (color: NSColor, isDefault: Bool) {
        if let fixed = line.leadingIconColor {
            return (NSColor(
                srgbRed: CGFloat(fixed.red),
                green: CGFloat(fixed.green),
                blue: CGFloat(fixed.blue),
                alpha: CGFloat(fixed.alpha)
            ), false)
        }
        let rgba = MenuBarMetricColorResolver.appliedColor(line: line.color, source: nil)
        return (nsColor(for: rgba) ?? systemInkColor(), rgba == nil)
    }

    /// The system menu-bar ink at full opacity.
    ///
    /// `NSColor.labelColor` carries alpha 0.847, which is meant for text drawn
    /// straight into a window. A menu-bar raster is a mask the system re-tints,
    /// so that alpha becomes 85% opacity and reads as hazy grey next to the
    /// system's own full-opacity items. The colour stays dynamic, so light and
    /// dark menu bars still resolve to black or white at draw time.
    static func systemInkColor() -> NSColor {
        NSColor.labelColor.withAlphaComponent(1)
    }

    private static func ink(
        for element: MenuBarElement,
        line: MenuBarLine,
        input: MenuBarRenderInput,
        darkAppearance: Bool
    ) -> (color: NSColor, isDefault: Bool) {
        let lineColor = element.color ?? line.color
        switch element.content {
        case .text:
            let rgba = MenuBarMetricColorResolver.appliedColor(line: lineColor, source: nil)
            return (nsColor(for: rgba) ?? systemInkColor(), rgba == nil)
        case .icon(let spec):
            guard iconUsesTint(spec) else {
                return (systemInkColor(), false)
            }
            let rgba = MenuBarMetricColorResolver.appliedColor(line: lineColor, source: nil)
            return (nsColor(for: rgba) ?? systemInkColor(), rgba == nil)
        case .metric(let metric):
            let source = MenuBarMetricColorResolver.sourceColor(
                for: metric,
                overrides: input.colorOverrides,
                batteryContext: input.batteryContext,
                darkAppearance: darkAppearance
            )
            let rgba = MenuBarMetricColorResolver.appliedColor(line: lineColor, source: source)
            return (nsColor(for: rgba) ?? systemInkColor(), rgba == nil)
        }
    }

    private static func iconUsesTint(_ spec: MenuBarIconSpec) -> Bool {
        switch spec.source {
        case .sfSymbol, .asset: spec.tint == true
        case .character: true
        case .emoji: false
        }
    }

    static func nsColor(for rgba: IconRGBA?) -> NSColor? {
        guard let rgba else { return nil }
        return NSColor(srgbRed: CGFloat(rgba.red), green: CGFloat(rgba.green), blue: CGFloat(rgba.blue), alpha: CGFloat(rgba.alpha))
    }

    private static func tinted(_ image: NSImage, color: NSColor) -> NSImage {
        let result = NSImage(size: image.size)
        result.lockFocus()
        let rect = NSRect(origin: .zero, size: image.size)
        color.setFill()
        rect.fill()
        image.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1)
        result.unlockFocus()
        result.isTemplate = false
        return result
    }

    static func characterFont(for spec: MenuBarIconSpec, size: CGFloat) -> NSFont {
        let bold = spec.isBold == true
        let system = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        guard let family = spec.fontFamily, !family.isEmpty else { return system }
        switch family {
        case "rounded", "serif", "monospaced":
            let design: NSFontDescriptor.SystemDesign = switch family {
            case "rounded": .rounded
            case "serif": .serif
            default: .monospaced
            }
            guard let descriptor = system.fontDescriptor.withDesign(design),
                  let font = NSFont(descriptor: descriptor, size: size) else { return system }
            return font
        default:
            return NSFontManager.shared.font(
                withFamily: family,
                traits: bold ? .boldFontMask : [],
                weight: bold ? 9 : 5,
                size: size
            ) ?? system
        }
    }

    private static func drawIcon(_ spec: MenuBarIconSpec, in rect: NSRect, tintColor: NSColor) {
        switch spec.source {
        case .sfSymbol(let name):
            guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
            let image: NSImage
            if spec.tint {
                let config = NSImage.SymbolConfiguration(paletteColors: [tintColor])
                image = symbol.withSymbolConfiguration(config) ?? symbol
            } else {
                image = symbol
            }
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        case .asset(let name):
            guard let asset = NSImage(named: name) else { return }
            let image = spec.tint ? tinted(asset, color: tintColor) : asset
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        case .character(let value):
            let font = characterFont(for: spec, size: rect.height)
            let attributed = NSAttributedString(
                string: String(value.prefix(1)),
                attributes: [.font: font, .foregroundColor: tintColor]
            )
            let size = attributed.size()
            attributed.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        case .emoji(let emoji):
            let font = NSFont.systemFont(ofSize: rect.height)
            let attributed = NSAttributedString(string: emoji, attributes: [.font: font])
            let size = attributed.size()
            attributed.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        }
    }
}

private extension Double {
    var cgFloat: CGFloat { CGFloat(self) }
}
