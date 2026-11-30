import AppKit

struct MenuBarRenderInput: Equatable {
    var instance: MenuBarInstance
    var readings: [MenuBarMetricID: MenuBarMetricReading]
    var colorOverrides: [HardwareMonitorMetric: IconRGBA] = [:]
    /// True when the menu bar behind this item was detected as dark. Only the
    /// system-default ink uses it; explicit colours stay unchanged.
    var menuBarBackgroundIsDark: Bool? = nil
}

struct MenuBarInstanceMeasurement: Equatable {
    var lineWidths: [Double]
    var contentWidth: Double
    var totalWidth: Double
    var lineHeights: [Double]
    var totalHeight: Double
}

enum MenuBarInstanceRenderer {
    static let columnGap: CGFloat = 3
    static let elementIconGap: CGFloat = 2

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
            lineWidths.append(Double(elementWidths(
                line: line, style: style, fonts: fonts, readings: input.readings
            ).reduce(0, +)))
            let textHeight = fonts.map(height(of:)).max() ?? style.height
            lineHeights.append(Double(max(max(style.height, textHeight), iconHeight)))
        }

        let hasLeadingIcon = lines.contains { $0?.leadingIcon != nil }
        let maxIconSize = lines.compactMap { $0?.leadingIcon == nil ? nil : $0?.leadingIconSize }.max() ?? 16
        let columnWidth: CGFloat = hasLeadingIcon ? CGFloat(max(8, maxIconSize)) + columnGap : 0
        let contentWidth = (lineWidths.max() ?? 0).cgFloat + columnWidth
        // `outerMargin` is no longer exposed in the editor: at render time it
        // only widened the item asymmetrically instead of separating it from
        // neighbouring status items. Keep the stored field for compatibility,
        // but do not let it inflate the measured width.
        var totalWidth = contentWidth + CGFloat(instance.innerPadding * 2)
        if let fixed = instance.minimumWidth {
            // The editor labels this "固定宽度": use it verbatim so a changing
            // memory/reading string cannot resize the status item.
            totalWidth = CGFloat(fixed)
        }
        let totalHeight = max(1, lineHeights.reduce(0, +))
        return MenuBarInstanceMeasurement(
            lineWidths: lineWidths,
            contentWidth: Double(contentWidth),
            totalWidth: Double(totalWidth),
            lineHeights: lineHeights,
            totalHeight: Double(totalHeight)
        )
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
        let measurement = measurementOverride ?? measure(input, appearance: appearance)
        let size = NSSize(width: CGFloat(measurement.totalWidth), height: CGFloat(measurement.totalHeight))
        guard size.width > 0, size.height > 0 else { return nil }
        let instance = input.instance
        let twoLine = instance.layoutMode.isDoubleLine && instance.top != nil && instance.bottom != nil
        let lines: [MenuBarLine?] = twoLine ? [instance.top, instance.bottom] : [instance.top, nil]

        let image = NSImage(size: size)
        image.lockFocusFlipped(false)
        defer { image.unlockFocus() }
        appearance.performAsCurrentDrawingAppearance {
            guard let context = NSGraphicsContext.current else { return }
            context.imageInterpolation = .high
            let hasLeadingIcon = lines.contains { $0?.leadingIcon != nil }
            let maxIconSize = lines.compactMap { $0?.leadingIcon == nil ? nil : $0?.leadingIconSize }.max() ?? 16
            let columnWidth: CGFloat = hasLeadingIcon ? CGFloat(max(8, maxIconSize)) + columnGap : 0
            let inner = CGFloat(instance.innerPadding)
            let contentX = inner + columnWidth
            let contentWidth = size.width - inner * 2 - columnWidth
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

                if let leading = line.leadingIcon {
                    let rect = NSRect(
                        x: inner,
                        y: y + (rowHeight - iconSize) / 2,
                        width: iconSize,
                        height: iconSize
                    )
                    let tint: NSColor
                    if let fixed = line.leadingIconColor {
                        tint = NSColor(
                            srgbRed: CGFloat(fixed.red),
                            green: CGFloat(fixed.green),
                            blue: CGFloat(fixed.blue),
                            alpha: CGFloat(fixed.alpha)
                        )
                    } else {
                        tint = nsColor(for: MenuBarMetricColorResolver.appliedColor(line: line.color, source: nil))
                            ?? labelColor(for: input)
                    }
                    drawIcon(leading, in: rect, tintColor: tint)
                }

                let lineRect = NSRect(
                    x: contentX,
                    y: y,
                    width: contentWidth,
                    height: rowHeight
                )
                draw(line: line, in: lineRect, style: style, fonts: fonts, input: input)
            }
        }
        return image
    }

    private static func draw(
        line: MenuBarLine,
        in rect: NSRect,
        style: LineStyle,
        fonts: [NSFont],
        input: MenuBarRenderInput
    ) {
        let widths = elementWidths(line: line, style: style, fonts: fonts, readings: input.readings)
        let totalWidth = widths.reduce(0, +)
        var cursor = rect.minX
        switch line.alignment {
        case .leading: break
        case .center: cursor += max(0, (rect.width - totalWidth) / 2)
        case .trailing: cursor += max(0, rect.width - totalWidth)
        }
        for (index, element) in line.elements.enumerated() {
            let width = widths[index]
            switch element.content {
            case .metric, .text:
                let text = displayText(for: element.content, readings: input.readings)
                guard !text.isEmpty else { continue }
                let color = color(for: element, line: line, input: input)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: fonts[index],
                    .foregroundColor: color,
                ]
                let attributed = NSAttributedString(string: text, attributes: attributes)
                let textSize = attributed.size()
                attributed.draw(at: NSPoint(x: cursor, y: rect.minY + (rect.height - textSize.height) / 2))
            case .icon(let icon):
                let iconRect = NSRect(
                    x: cursor,
                    y: rect.minY + (rect.height - style.height) / 2,
                    width: style.height,
                    height: style.height
                )
                drawIcon(icon, in: iconRect, tintColor: color(for: element, line: line, input: input))
            }
            cursor += width
        }
    }

    private static func color(for element: MenuBarElement, line: MenuBarLine, input: MenuBarRenderInput) -> NSColor {
        let lineColor = element.color ?? line.color
        switch element.content {
        case .text, .icon:
            return nsColor(for: MenuBarMetricColorResolver.appliedColor(line: lineColor, source: nil))
                ?? labelColor(for: input)
        case .metric(let metric):
            let level = input.readings[.batteryLevel]?.value
            let source = MenuBarMetricColorResolver.sourceColor(for: metric, overrides: input.colorOverrides, batteryLevel: level)
            return nsColor(for: MenuBarMetricColorResolver.appliedColor(line: lineColor, source: source))
                ?? labelColor(for: input)
        }
    }

    private static func labelColor(for input: MenuBarRenderInput) -> NSColor {
        guard let dark = input.menuBarBackgroundIsDark else { return .labelColor }
        return dark ? .white : .black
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
