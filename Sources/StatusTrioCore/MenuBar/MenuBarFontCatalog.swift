import AppKit

/// Resolves menu-bar text fonts. The stored values use the same small design
/// sentinels as character icons (`rounded`, `serif`, `monospaced`); any other
/// non-empty value is treated as an installed font family.
enum MenuBarFontCatalog {
    static let designFamilies = ["rounded", "serif", "monospaced"]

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
        let weight: NSFont.Weight = bold ? .bold : .regular
        let system = monospacedDigits
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        guard let family, !family.isEmpty else { return system }

        switch family {
        case "rounded", "serif", "monospaced":
            let design: NSFontDescriptor.SystemDesign = switch family {
            case "rounded": .rounded
            case "serif": .serif
            default: .monospaced
            }
            guard let descriptor = system.fontDescriptor.withDesign(design),
                  let font = NSFont(descriptor: descriptor, size: size) else {
                return system
            }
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
}
