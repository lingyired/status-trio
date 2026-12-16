import AppKit
import SwiftUI

/// The one colour control every colour row uses: an optional 主色 (adaptive ink)
/// choice, optional other semantic choices, the shared preset palette (which
/// includes white), a compact colour picker, and a reset arrow.
struct PaletteColorControl: View {
    /// A semantic choice that is not a concrete palette colour, such as the
    /// Bluetooth blue, the battery "system" colour or the panel "automatic".
    struct SemanticOption {
        let fill: Color
        let label: LocalizationKey
        let isSelected: Bool
        let action: () -> Void
        /// Draw the diagonal white/black 主色 swatch instead of `fill`.
        var isPrimarySwatch: Bool = false
    }

    @Binding var selection: IconRGBA
    /// The value the reset arrow restores when `onReset` is nil.
    let defaultColor: IconRGBA
    var presets: [BatteryStatusColorPreset] = BatteryStatusColorPreset.allCases
    var showsDefaultSwatch: Bool = true
    var semanticOptions: [SemanticOption] = []
    /// Leading 主色 swatch: adaptive ink, resolved by the renderer.
    var showsPrimary: Bool = false
    var primarySelected: Bool = false
    var onPrimary: (() -> Void)? = nil
    var onReset: (() -> Void)? = nil
    var resetDisabled: Bool? = nil
    var presetSelected: ((IconRGBA) -> Bool)? = nil
    @EnvironmentObject private var localization: Localization

    var body: some View {
        HStack(spacing: 6) {
            if showsPrimary, let onPrimary {
                Button {
                    onPrimary()
                } label: {
                    AdaptiveInkSwatch(isSelected: primarySelected)
                }
                .buttonStyle(.plain)
                .help(localization.string(.settingsColorsPrimaryHint))
                .accessibilityLabel(localization.string(.settingsColorsPrimary))
                .accessibilityAddTraits(primarySelected ? [.isSelected] : [])
            }
            ForEach(Array(semanticOptions.enumerated()), id: \.offset) { _, option in
                Button {
                    option.action()
                } label: {
                    if option.isPrimarySwatch {
                        AdaptiveInkSwatch(isSelected: option.isSelected)
                    } else {
                        circle(fill: option.fill, isSelected: option.isSelected)
                    }
                }
                .buttonStyle(.plain)
                .help(localization.string(option.isPrimarySwatch ? .settingsColorsPrimaryHint : option.label))
                .accessibilityLabel(localization.string(option.isPrimarySwatch ? .settingsColorsPrimary : option.label))
                .accessibilityAddTraits(option.isSelected ? [.isSelected] : [])
            }
            if showsDefaultSwatch {
                Button {
                    selection = defaultColor
                } label: {
                    circle(
                        fill: IconAppearanceColorConversion.color(from: defaultColor),
                        isSelected: selection == defaultColor
                    )
                }
                .buttonStyle(.plain)
                .help(localization.string(.settingsColorsDefaultSwatch))
                .accessibilityLabel(localization.string(.settingsColorsDefaultSwatch))
                .accessibilityAddTraits(selection == defaultColor ? [.isSelected] : [])
            }
            ForEach(presets, id: \.self) { preset in
                presetSwatch(preset)
            }
            CompactColorPicker(
                label: localization.string(.settingsBatteryColorsCustom),
                selection: customBinding,
                width: 40,
                height: 22
            )
            Button {
                if let onReset { onReset() } else { selection = defaultColor }
            } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(resetDisabled ?? (selection == defaultColor))
            .help(localization.string(.hardwareMonitorSettingsResetColors))
            .accessibilityLabel(localization.string(.hardwareMonitorSettingsResetColors))
        }
    }

    private func presetRGBA(_ preset: BatteryStatusColorPreset) -> IconRGBA {
        IconAppearanceColorConversion.iconRGBA(
            from: Color(cgColor: BatteryStatusColorResolver.presetColor(preset, darkAppearance: true))
        )
    }

    private func presetSwatch(_ preset: BatteryStatusColorPreset) -> some View {
        let rgba = presetRGBA(preset)
        let isSelected = presetSelected?(rgba) ?? (selection == rgba)
        return Button {
            selection = rgba
        } label: {
            circle(fill: IconAppearanceColorConversion.color(from: rgba), isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .help(preset.rawValue)
        .accessibilityLabel(preset.rawValue)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func circle(fill: Color, isSelected: Bool) -> some View {
        Circle()
            .fill(fill)
            .frame(width: 16, height: 16)
            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
            .overlay(
                Circle().strokeBorder(
                    isSelected ? Color.accentColor : Color.secondary.opacity(0.3),
                    lineWidth: isSelected ? 2 : 1
                )
            )
            .padding(3)
            .contentShape(Circle())
    }

    private var customBinding: Binding<Color> {
        Binding(
            get: {
                selection.isPrimaryAdaptive
                    ? Color.white
                    : IconAppearanceColorConversion.color(from: selection)
            },
            set: { selection = IconAppearanceColorConversion.iconRGBA(from: $0) }
        )
    }
}

/// The 主色 swatch: a diagonal split, top-left white and bottom-right black, so
/// it reads as "adapts to the appearance" instead of a plain white colour.
struct AdaptiveInkSwatch: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            Circle().fill(Color.white)
            LowerRightTriangle().fill(Color.black)
        }
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
        .overlay(
            Circle().strokeBorder(
                isSelected ? Color.accentColor : Color.secondary.opacity(0.3),
                lineWidth: isSelected ? 2 : 1
            )
        )
        .frame(width: 16, height: 16)
        .padding(3)
        .contentShape(Circle())
    }
}

private struct LowerRightTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
