import Foundation

/// Structured byte-rate display: the number and the unit kept apart so SwiftUI
/// can render/align them independently, with the suffix optionally omitted.
struct ByteRateDisplay: Equatable, Sendable {
    let valueText: String
    let unitText: String
    /// A compact unit is a suffix glued to the number ("12.5M"); the standard
    /// unit keeps the conventional space ("12.5 MB/s").
    let unitIsSuffix: Bool

    var combined: String { unitIsSuffix ? valueText + unitText : "\(valueText) \(unitText)" }
}

/// One shared "Stats Auto" style formatter for byte rates (always bytes/second).
/// Decimal (1000-based) units KB/s → TB/s with precision chosen by magnitude.
/// Pure and free of SwiftUI/localization so every surface (status panel, legacy
/// card, menu-bar top) forms the same number from the same input.
enum ByteRateFormatter {
    /// nil means "not a displayable rate" (negative/NaN/infinite); callers show
    /// an em dash rather than faking 0.
    static func format(bytesPerSecond: Double,
                       style: SpeedUnitStyle = .standard,
                       showsBytesBelowKilobyte: Bool = false) -> ByteRateDisplay? {
        guard bytesPerSecond.isFinite, bytesPerSecond >= 0 else { return nil }
        let bytes = bytesPerSecond

        // By default, 0–999 B/s reads as 0 KB/s.
        if bytes < 1_000 {
            if showsBytesBelowKilobyte {
                let rounded = Int(bytes.rounded())
                if rounded < 1_000 {
                    return display(valueText: String(rounded), baseUnit: "B", style: style)
                }
                return display(valueText: "1", baseUnit: "KB", style: style)
            }
            return display(valueText: "0", baseUnit: "KB", style: style)
        }
        // 1 KB/s – just under 1 MB/s: whole KB/s (rounding up to 1000 KB → 1.0 MB).
        let kilobytes = bytes / 1_000
        if kilobytes < 1_000 {
            let rounded = Int(kilobytes.rounded())
            if rounded >= 1_000 {
                return display(valueText: "1.0", baseUnit: "MB", style: style)
            }
            return display(valueText: String(rounded), baseUnit: "KB", style: style)
        }
        // 1 – under 100 MB/s: one decimal.
        let megabytes = bytes / 1_000_000
        if megabytes < 100 {
            let text = oneDecimal(megabytes)
            if let value = Double(text), value >= 100 {
                return display(valueText: "100", baseUnit: "MB", style: style)
            }
            return display(valueText: text, baseUnit: "MB", style: style)
        }
        // 100 – under 1000 MB/s: whole MB/s.
        if megabytes < 1_000 {
            let rounded = Int(megabytes.rounded())
            if rounded >= 1_000 {
                return display(valueText: "1.0", baseUnit: "GB", style: style)
            }
            return display(valueText: String(rounded), baseUnit: "MB", style: style)
        }
        // 1 – under 1000 GB/s: one decimal GB/s (rounding up to 1000 GB → TB).
        let gigabytes = bytes / 1_000_000_000
        if gigabytes < 1_000 {
            let text = oneDecimal(gigabytes)
            if let value = Double(text), value >= 1_000 {
                return display(valueText: oneDecimal(gigabytes / 1_000), baseUnit: "TB", style: style)
            }
            return display(valueText: text, baseUnit: "GB", style: style)
        }
        return display(valueText: oneDecimal(gigabytes / 1_000), baseUnit: "TB", style: style)
    }

    /// "12.5 MB/s", or nil for an undisplayable rate.
    static func text(bytesPerSecond: Double, style: SpeedUnitStyle = .standard,
                     showsBytesBelowKilobyte: Bool = false) -> String? {
        format(bytesPerSecond: bytesPerSecond, style: style,
               showsBytesBelowKilobyte: showsBytesBelowKilobyte)?.combined
    }

    /// Always the full "12.5 MB/s" form, for accessibility and help text that
    /// must stay readable whatever unit style the user picked.
    static func spokenText(bytesPerSecond: Double) -> String? {
        text(bytesPerSecond: bytesPerSecond, style: .standard)
    }

    /// Tight glyph for the menu-bar top gap: "456K" / "12.5M" / "1.3G" / "2.0T".
    static func minimal(bytesPerSecond: Double) -> String? {
        text(bytesPerSecond: bytesPerSecond, style: .minimal)
    }

    /// Builds the value/unit pair and spells the unit for the chosen style.
    /// Compact styles are suffixes so "12.5M/s" and "12.5M" read as one token.
    private static func display(valueText: String, baseUnit: String,
                                style: SpeedUnitStyle) -> ByteRateDisplay {
        let prefix = String(baseUnit.prefix(1))
        switch style {
        case .standard:
            return ByteRateDisplay(valueText: valueText, unitText: baseUnit + "/s",
                                   unitIsSuffix: false)
        case .compact:
            return ByteRateDisplay(valueText: valueText, unitText: prefix + "/s",
                                   unitIsSuffix: true)
        case .minimal:
            return ByteRateDisplay(valueText: valueText, unitText: prefix,
                                   unitIsSuffix: true)
        }
    }

    private static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}
