import AppKit

/// Resolves menu-bar text fonts. The stored values use the same small design
/// sentinels as character icons (`rounded`, `serif`, `monospaced`); any other
/// non-empty value is treated as an installed font family.
enum MenuBarFontCatalog {
    static let designFamilies = ["rounded", "serif", "monospaced"]
    private struct Key: Hashable {
        var family: String?
        var size: CGFloat
        var bold: Bool
        var monospacedDigits: Bool
    }
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [Key: Face] = [:]
    private static let cacheLimit = 64

    struct Face {
        let font: NSFont
        /// Only installed families need a separate digit run. The system
        /// designs already support tabular figures natively.
        var digitFont: NSFont?

        func attributed(_ text: String, color: NSColor? = nil) -> NSAttributedString {
            var attributes: [NSAttributedString.Key: Any] = [.font: font]
            if let color { attributes[.foregroundColor] = color }
            guard let digitFont else {
                return NSAttributedString(string: text, attributes: attributes)
            }
            let result = NSMutableAttributedString(string: text, attributes: attributes)
            // Keep punctuation, units and labels in their original typeface
            // and spacing. Some fonts kern pairs such as "11" even with a
            // fixed advance, so disable kerning on the digits themselves.
            // Walk whole characters so a digit inside a keycap emoji stays
            // with its variation selector and combining mark.
            var index = text.startIndex
            while index < text.endIndex {
                let start = index
                while index < text.endIndex, text[index].isASCII, text[index].isNumber {
                    text.formIndex(after: &index)
                }
                if start < index {
                    result.addAttributes([.font: digitFont, .kern: 0], range: NSRange(start..<index, in: text))
                } else {
                    text.formIndex(after: &index)
                }
            }
            return result
        }
    }

    static var installedFamilies: [String] {
        NSFontManager.shared.availableFontFamilies
            .filter { !$0.isEmpty && !designFamilies.contains($0) }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func font(
        family: String?,
        size: CGFloat,
        bold: Bool,
        monospacedDigits: Bool
    ) -> NSFont {
        face(family: family, size: size, bold: bold, monospacedDigits: monospacedDigits).font
    }

    static func face(
        family: String?,
        size: CGFloat,
        bold: Bool,
        monospacedDigits: Bool
    ) -> Face {
        let key = Key(family: family, size: size, bold: bold, monospacedDigits: monospacedDigits)
        cacheLock.lock()
        if let cached = cache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        let font = makeFace(
            family: family,
            size: size,
            bold: bold,
            monospacedDigits: monospacedDigits
        )
        cacheLock.lock()
        if cache.count >= cacheLimit {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = font
        cacheLock.unlock()
        return font
    }

    private static func makeFace(
        family: String?,
        size: CGFloat,
        bold: Bool,
        monospacedDigits: Bool
    ) -> Face {
        let weight: NSFont.Weight = bold ? .bold : .regular
        let system = monospacedDigits
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        guard let family, !family.isEmpty else { return Face(font: system) }

        switch family {
        case "rounded", "serif", "monospaced":
            let design: NSFontDescriptor.SystemDesign = switch family {
            case "rounded": .rounded
            case "serif": .serif
            default: .monospaced
            }
            guard let descriptor = system.fontDescriptor.withDesign(design),
                  let font = NSFont(descriptor: descriptor, size: size) else {
                return Face(font: system)
            }
            return Face(font: font)
        default:
            guard let font = NSFontManager.shared.font(
                withFamily: family,
                traits: bold ? .boldFontMask : [],
                weight: bold ? 9 : 5,
                size: size
            ) else { return Face(font: system) }
            guard monospacedDigits else { return Face(font: font) }
            return Face(font: font, digitFont: tabularDigits(in: font, weight: weight))
        }
    }

    /// Prefer the family's own tabular glyphs. Verify that a requested advance
    /// is actually honored before using it; some fonts ignore the descriptor
    /// override, so those fall back to the system's tabular digits.
    private static func tabularDigits(in font: NSFont, weight: NSFont.Weight) -> NSFont {
        let descriptor = font.fontDescriptor.addingAttributes([
            .featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                .selectorIdentifier: kMonospacedNumbersSelector,
            ]],
        ])
        let digits = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
        if digitsHaveEqualWidths(in: Face(font: font, digitFont: digits)) {
            return digits
        }
        let widths = (0...9).map {
            (String($0) as NSString).size(withAttributes: [.font: digits, .kern: 0]).width
        }
        if let widest = widths.max(),
           let fixed = NSFont(
               descriptor: digits.fontDescriptor.addingAttributes([.fixedAdvance: widest]),
               size: font.pointSize
           ),
           digitsHaveEqualWidths(in: Face(font: font, digitFont: fixed)) {
            return fixed
        }
        return NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: weight)
    }

    private static func digitsHaveEqualWidths(in face: Face) -> Bool {
        let widths = (0...9).map {
            face.attributed("\($0)\($0).\($0) W").size().width
        }
        guard let widest = widths.max(), let narrowest = widths.min() else {
            return false
        }
        return widest - narrowest <= 0.001
    }
}
