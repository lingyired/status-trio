import AppKit

struct MenuBarRenderInput: Equatable {
    var instance: MenuBarInstance
    var readings: [MenuBarMetricID: MenuBarMetricReading]
    var colorOverrides: [HardwareMonitorMetric: IconRGBA] = [:]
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
    private static let networkIconGap: CGFloat = 1
    private static let networkBorderInset: CGFloat = 3

    struct LineStyle: Equatable {
        var font: NSFont
        var height: CGFloat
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

    static func measure(_ input: MenuBarRenderInput, appearance: NSAppearance) -> MenuBarInstanceMeasurement {
        let instance = input.instance
        let usesNetworkBadge = instance.usesNetworkSpeedBadge
        let twoLine = instance.layoutMode.isDoubleLine && instance.top != nil && instance.bottom != nil
        let lines: [MenuBarLine?] = twoLine ? [instance.top, instance.bottom] : [instance.top, nil]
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
            let defaultSize = instance.layoutMode.defaultFontSize(isTopRow: index == 0)
            let style = style(for: line, baseSize: CGFloat(defaultSize))
            let fonts = elementFonts(line: line, style: style, input: input)
            let iconHeight = line.leadingIcon == nil ? 0 : CGFloat(line.leadingIconSize)
            let elementsWidth = elementWidths(
                line: line, style: style, fonts: fonts, readings: input.readings
            ).reduce(0, +)
            let iconWidth = usesNetworkBadge ? networkIconWidth(for: line) : 0
            lineWidths.append(Double(elementsWidth + iconWidth))
            let textHeight = fonts.map(height(of:)).max() ?? style.height
            lineHeights.append(Double(max(max(style.height, textHeight), iconHeight)))
        }

        let columnWidth = usesNetworkBadge ? 0 : leadingColumnWidth(for: lines)
        let contentWidth = (lineWidths.max() ?? 0).cgFloat + columnWidth
        // `outerMargin` is no longer exposed in the editor: at render time it
        // only widened the item asymmetrically instead of separating it from
        // neighbouring status items. Keep the stored field for compatibility,
        // but do not let it inflate the measured width.
        let naturalWidth = contentWidth + 2 * innerPadding(for: instance, usesNetworkBadge: usesNetworkBadge)
        let totalWidth = usesNetworkBadge
            ? ceil(max(naturalWidth, CGFloat(instance.minimumWidth ?? 0)))
            : instance.minimumWidth.map { CGFloat($0) } ?? naturalWidth
        let totalHeight = max(1, lineHeights.reduce(0, +))
        return MenuBarInstanceMeasurement(
            lineWidths: lineWidths,
            contentWidth: Double(contentWidth),
            totalWidth: Double(totalWidth),
            lineHeights: lineHeights,
            totalHeight: Double(totalHeight)
        )
    }

    private static func networkIconWidth(for line: MenuBarLine) -> CGFloat {
        line.leadingIcon == nil ? 0 : CGFloat(line.leadingIconSize) + networkIconGap
    }

    private static func leadingColumnWidth(for lines: [MenuBarLine?]) -> CGFloat {
        guard let largestIcon = lines.compactMap({ $0?.leadingIcon == nil ? nil : $0?.leadingIconSize }).max() else { return 0 }
        return CGFloat(max(8, largestIcon)) + columnGap
    }

    private static func innerPadding(for instance: MenuBarInstance, usesNetworkBadge: Bool) -> CGFloat {
        max(CGFloat(instance.innerPadding), usesNetworkBadge ? networkBorderInset : 0)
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

    /// One font per element. A metric's data-source family wins over the row
    /// family; text and inline icons follow the row family.
    private static func elementFonts(
        line: MenuBarLine,
        style: LineStyle,
        input: MenuBarRenderInput
    ) -> [NSFont] {
        let size = style.font.pointSize
        let bold = line.isBold
        let mono = line.usesMonospacedDigits
        return line.elements.map { element in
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
        let measurement = measurementOverride ?? measure(input, appearance: appearance)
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

    private static func renderImage(
        _ input: MenuBarRenderInput,
        appearance: NSAppearance,
        scale: CGFloat,
        layer: MenuBarInkLayer,
        measurement measurementOverride: MenuBarInstanceMeasurement?
    ) -> NSImage? {
        let measurement = measurementOverride ?? measure(input, appearance: appearance)
        let size = NSSize(width: CGFloat(measurement.totalWidth), height: CGFloat(measurement.totalHeight))
        guard size.width > 0, size.height > 0 else { return nil }
        let instance = input.instance
        let usesNetworkBadge = instance.usesNetworkSpeedBadge
        let twoLine = instance.layoutMode.isDoubleLine && instance.top != nil && instance.bottom != nil
        let lines: [MenuBarLine?] = twoLine ? [instance.top, instance.bottom] : [instance.top, nil]

        let image = NSImage(size: size)
        image.lockFocusFlipped(false)
        defer { image.unlockFocus() }
        var didDraw = false
        appearance.performAsCurrentDrawingAppearance {
            guard let context = NSGraphicsContext.current else { return }
            context.imageInterpolation = .high
            let columnWidth = usesNetworkBadge ? 0 : leadingColumnWidth(for: lines)
            let inner = innerPadding(for: instance, usesNetworkBadge: usesNetworkBadge)
            let contentWidth = size.width - inner * 2 - columnWidth
            if usesNetworkBadge, instance.showsNetworkBorder, layer.includes(isSystem: true),
               measurement.lineHeights.contains(where: { $0 > 0 }) {
                let outline = NSBezierPath(
                    roundedRect: NSRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 1),
                    xRadius: 4, yRadius: 4
                )
                NSColor.labelColor.withAlphaComponent(0.38).setStroke()
                outline.lineWidth = 1
                outline.stroke()
                didDraw = true
            }
            var y = size.height
            for (index, line) in lines.enumerated() {
                guard let line else { continue }
                if line.isEmpty && line.leadingIcon == nil { continue }
                guard lineHasVisibleContent(line, readings: input.readings) else { continue }
                let defaultSize = instance.layoutMode.defaultFontSize(isTopRow: index == 0)
                let style = style(for: line, baseSize: CGFloat(defaultSize))
                let fonts = elementFonts(line: line, style: style, input: input)
                let iconSize = line.leadingIcon == nil ? 0 : CGFloat(line.leadingIconSize)
                let textHeight = fonts.map(height(of:)).max() ?? style.height
                let rowHeight = max(max(style.height, textHeight), iconSize)
                y -= rowHeight

                let rowWidth = usesNetworkBadge ? CGFloat(measurement.lineWidths[index]) : contentWidth
                let rowX = usesNetworkBadge
                    ? inner + alignedOffset(line.alignment, available: contentWidth, occupied: rowWidth)
                    : inner
                let iconColumn = usesNetworkBadge ? networkIconWidth(for: line) : columnWidth

                if let leading = line.leadingIcon {
                    let rect = NSRect(
                        x: rowX,
                        y: y + (rowHeight - iconSize) / 2,
                        width: iconSize,
                        height: iconSize
                    )
                    let tint = leadingIconColor(line: line)
                    if layer.includes(isSystem: tint.isDefault) {
                        drawIcon(leading, in: rect, tintColor: tint.color)
                        didDraw = true
                    }
                }

                let lineRect = NSRect(
                    x: rowX + iconColumn,
                    y: y,
                    width: usesNetworkBadge ? max(0, rowWidth - iconColumn) : contentWidth,
                    height: rowHeight
                )
                if draw(line: line, in: lineRect, style: style, fonts: fonts,
                        input: input, layer: layer) {
                    didDraw = true
                }
            }
        }
        return didDraw ? image : nil
    }

    @discardableResult
    private static func draw(
        line: MenuBarLine,
        in rect: NSRect,
        style: LineStyle,
        fonts: [NSFont],
        input: MenuBarRenderInput,
        layer: MenuBarInkLayer
    ) -> Bool {
        let widths = elementWidths(line: line, style: style, fonts: fonts, readings: input.readings)
        let totalWidth = widths.reduce(0, +)
        var cursor = rect.minX + alignedOffset(line.alignment, available: rect.width, occupied: totalWidth)
        var didDraw = false
        for (index, element) in line.elements.enumerated() {
            let width = widths[index]
            let ink = ink(for: element, line: line, input: input)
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
                            y: rect.minY + (rect.height - textSize.height) / 2
                        ))
                        didDraw = true
                    }
                case .icon(let icon):
                    let iconRect = NSRect(
                        x: cursor,
                        y: rect.minY + (rect.height - style.height) / 2,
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
        return (nsColor(for: rgba) ?? .labelColor, rgba == nil)
    }

    private static func ink(
        for element: MenuBarElement,
        line: MenuBarLine,
        input: MenuBarRenderInput
    ) -> (color: NSColor, isDefault: Bool) {
        let lineColor = element.color ?? line.color
        switch element.content {
        case .text:
            let rgba = MenuBarMetricColorResolver.appliedColor(line: lineColor, source: nil)
            return (nsColor(for: rgba) ?? .labelColor, rgba == nil)
        case .icon(let spec):
            guard iconUsesTint(spec) else {
                return (.labelColor, false)
            }
            let rgba = MenuBarMetricColorResolver.appliedColor(line: lineColor, source: nil)
            return (nsColor(for: rgba) ?? .labelColor, rgba == nil)
        case .metric(let metric):
            let level = input.readings[.batteryLevel]?.value
            let source = MenuBarMetricColorResolver.sourceColor(
                for: metric,
                overrides: input.colorOverrides,
                batteryLevel: level
            )
            let rgba = MenuBarMetricColorResolver.appliedColor(line: lineColor, source: source)
            return (nsColor(for: rgba) ?? .labelColor, rgba == nil)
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

    private static func characterFont(for spec: MenuBarIconSpec, size: CGFloat) -> NSFont {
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
