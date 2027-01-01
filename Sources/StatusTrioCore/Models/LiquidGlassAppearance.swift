import AppKit
import SwiftUI

enum LiquidGlassLayout: String, CaseIterable, Identifiable, Sendable {
    case unified
    case floatingCards

    var id: String { rawValue }
}

enum LiquidGlassPreset: String, CaseIterable, Identifiable, Sendable {
    case system
    case frosted
    case standard
    case clear
    case custom

    var id: String { rawValue }

    var translucencyValue: Double? {
        switch self {
        case .system: return nil
        case .frosted: return 25
        case .standard: return 50
        case .clear: return 85
        case .custom: return nil
        }
    }

    static func matching(translucency: Double) -> LiquidGlassPreset {
        let normalized = LiquidGlassAppearance.clampedTranslucency(translucency)
        if normalized == 25 { return .frosted }
        if normalized == 50 { return .standard }
        if normalized == 85 { return .clear }
        return .custom
    }
}

struct LiquidGlassAppearance: Equatable, Sendable {
    static let systemTintAmountDefaultsKey = "NSGlassTintAmount"
    static let translucencyRange: ClosedRange<Double> = 0...100
    static let defaultTranslucency: Double = 50
    static let defaultCustomTranslucency: Double = 70
    static let standard = LiquidGlassAppearance(
        translucency: defaultTranslucency,
        usesAccentTint: false,
        layout: .unified
    )

    enum GlassStyleKind: Equatable, Sendable {
        case regular
        case clear
    }

    struct RenderSpec: Equatable, Sendable {
        let glassStyle: GlassStyleKind
        let neutralTintAlpha: Double
        let accentTintAlpha: Double
    }

    let translucency: Double
    let usesAccentTint: Bool
    let layout: LiquidGlassLayout

    init(
        translucency: Double = defaultTranslucency,
        usesAccentTint: Bool = false,
        layout: LiquidGlassLayout = .unified
    ) {
        self.translucency = Self.clampedTranslucency(translucency)
        self.usesAccentTint = usesAccentTint
        self.layout = layout
    }

    var preset: LiquidGlassPreset {
        LiquidGlassPreset.matching(translucency: translucency)
    }

    static func clampedTranslucency(_ value: Double) -> Double {
        guard value.isFinite else { return defaultTranslucency }
        let clamped = min(max(value, translucencyRange.lowerBound), translucencyRange.upperBound)
        return clamped.rounded()
    }

    static func systemTranslucency(defaults: UserDefaults = .standard) -> Double {
        systemTranslucency(
            tintAmount: defaults.object(forKey: systemTintAmountDefaultsKey) as? Double
        )
    }

    static func systemTranslucency(tintAmount: Double?) -> Double {
        guard let tintAmount, tintAmount.isFinite else { return defaultTranslucency }
        return clampedTranslucency((1 - min(max(tintAmount, 0), 1)) * 100)
    }

    func resolvedRenderSpec() -> RenderSpec {
        let level = Self.clampedTranslucency(translucency)
        if level == 50 {
            return RenderSpec(
                glassStyle: .regular,
                neutralTintAlpha: 0,
                accentTintAlpha: usesAccentTint ? 0.12 : 0
            )
        }
        if level < 50 {
            let frostFraction = (50 - level) / 50
            return RenderSpec(
                glassStyle: .regular,
                neutralTintAlpha: frostFraction * 0.68,
                accentTintAlpha: usesAccentTint ? 0.12 : 0
            )
        }
        let clarityFraction = (level - 50) / 50
        return RenderSpec(
            glassStyle: .clear,
            neutralTintAlpha: (1 - clarityFraction) * 0.26,
            accentTintAlpha: usesAccentTint ? (0.10 - clarityFraction * 0.03) : 0
        )
    }

    func resolvedTintColor(for appearance: NSAppearance) -> NSColor? {
        let spec = resolvedRenderSpec()
        let isLightAppearance = appearance.bestMatch(from: [.aqua, .darkAqua]) != .darkAqua
        let lightNeutralFloor: Double = isLightAppearance ? 0.055 : 0
        let neutralAlpha = max(spec.neutralTintAlpha, lightNeutralFloor)
        guard neutralAlpha > 0 || spec.accentTintAlpha > 0 else {
            return nil
        }

        var resolved: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            let neutralBase = isLightAppearance
                ? (NSColor(white: 0.91, alpha: 1).usingColorSpace(.sRGB) ?? NSColor(white: 0.91, alpha: 1))
                : (NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? NSColor.windowBackgroundColor)
            let accentBase = NSColor.controlAccentColor.usingColorSpace(.sRGB)
                ?? NSColor.controlAccentColor

            if neutralAlpha > 0 && spec.accentTintAlpha > 0 {
                let combinedAlpha = min(
                    0.76,
                    neutralAlpha + spec.accentTintAlpha * (1 - neutralAlpha)
                )
                let accentRatio = min(
                    0.38,
                    spec.accentTintAlpha / (neutralAlpha + spec.accentTintAlpha)
                )
                let blended = neutralBase.blended(withFraction: accentRatio, of: accentBase)
                    ?? neutralBase
                resolved = blended.withAlphaComponent(combinedAlpha)
            } else if neutralAlpha > 0 {
                resolved = neutralBase.withAlphaComponent(neutralAlpha)
            } else {
                resolved = accentBase.withAlphaComponent(spec.accentTintAlpha)
            }
        }
        return resolved
    }
}
