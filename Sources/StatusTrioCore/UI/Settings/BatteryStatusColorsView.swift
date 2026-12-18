import AppKit
import SwiftUI

/// Per-state choices are disabled while state colouring is off, with a note that
/// the saved palette is reused once state colouring is turned back on.
struct BatteryStatusColorsView: View {
    /// Per-role colours are layered fields; the box resolves the icon being
    /// edited (the main icon, or one instance).
    @ObservedObject var context: IconEditorContextBox
    /// Effective value of the shared "black & white when charging or on power"
    /// option. While state colouring is on and this is on, charging and connected
    /// draw the foreground colour, so those rows are disabled and explained.
    let monochromeCharging: Bool
    /// See `BatteryStatusColorsGroup.showsReferenceDetails`.
    var showsReferenceDetails: Bool = true
    /// The trailing description + "reset all" block. The shared group renders
    /// its own copy at the bottom of the card, below the critical-threshold row,
    /// so it passes `false` here; standalone users keep it.
    var showsFooter: Bool = true
    @EnvironmentObject private var localization: Localization

    var body: some View {
        let statusColorsEnabled = context.context.usesBatteryStatusColors
        ForEach(BatteryStatusColorRole.allCases, id: \.self) { role in
            let reasonKey = role.disabledExplanationKey(
                statusColorsEnabled: statusColorsEnabled,
                monochromeCharging: monochromeCharging
            )
            let isDimmed = reasonKey != nil
            SettingsDivider()
            BatteryStatusColorRow(
                role: role,
                selection: selectionBinding(for: role),
                showsReferenceDetails: showsReferenceDetails,
                isDimmed: isDimmed
            )
            .disabled(isDimmed)
            // A disabled row no longer reacts to its own controls, so keep a
            // transparent layer above it to explain the disabled state on click
            // (and as a hover tooltip) instead of silently swallowing the click.
            .overlay {
                if let reasonKey {
                    DisabledRowExplanation(reason: localization.string(reasonKey))
                }
            }
            if statusColorsEnabled && monochromeCharging && role == .connected {
                SettingsHintRow(text: localization.string(.settingsBatteryColorsMonochromeOverride))
            }
        }
        if !statusColorsEnabled {
            SettingsHintRow(text: localization.string(.settingsBatteryColorsInactive))
        }

        if showsFooter {
        SettingsDivider()
        VStack(alignment: .leading, spacing: 8) {
            Text(localization.string(.settingsBatteryColorsReferenceDescription))
                .foregroundStyle(.secondary)
            Button(localization.string(.settingsBatteryColorsResetAll)) {
                context.context.batteryStatusColors = .standard
            }
            .disabled(!context.context.batteryStatusColors.hasOverrides)
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, SettingsMetrics.dividerInset)
        .padding(.trailing, SettingsMetrics.rowPaddingH)
        .padding(.vertical, SettingsMetrics.rowPaddingV)
        }
    }

    private func selectionBinding(for role: BatteryStatusColorRole) -> Binding<BatteryStatusColorSelection> {
        Binding(
            get: { context.context.batteryStatusColors.selection(for: role) },
            set: {
                var colors = context.context.batteryStatusColors
                colors.setSelection($0, for: role)
                context.context.batteryStatusColors = colors
            }
        )
    }
}

extension BatteryStatusColorRole {
    /// The roles whose drawn colour is replaced by the foreground when the
    /// black-and-white charging option is on.
    var isCoveredByMonochromeCharging: Bool {
        self == .charging || self == .connected
    }

    /// Why this colour row cannot be edited right now, or nil when it is active.
    /// Turning off all state colouring is the wider reason, so it wins over the
    /// monochrome-charging lock on the charging and connected rows.
    func disabledExplanationKey(
        statusColorsEnabled: Bool,
        monochromeCharging: Bool
    ) -> LocalizationKey? {
        if !statusColorsEnabled { return .settingsBatteryColorsInactive }
        if monochromeCharging && isCoveredByMonochromeCharging {
            return .settingsBatteryColorsMonochromeOverride
        }
        return nil
    }
}

/// Transparent hit area over a disabled colour row. SwiftUI disables the row's
/// controls without explaining why, so a click opens a native popover with the
/// same message shown under the colour list; hovering shows it as a tooltip.
private struct DisabledRowExplanation: View {
    let reason: String
    @State private var isPresented = false

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { isPresented = true }
            .popover(isPresented: $isPresented) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(reason)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(width: 320, alignment: .leading)
            }
            .help(reason)
    }
}

private struct BatteryStatusColorRow: View {
    let role: BatteryStatusColorRole
    @Binding var selection: BatteryStatusColorSelection
    let showsReferenceDetails: Bool
    /// `.disabled` dims the controls an AppKit bridge draws, but not this
    /// row's leading glyph tile or title; callers dim those here too.
    let isDimmed: Bool
    @EnvironmentObject private var localization: Localization
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Resolve both appearances exactly once per role: each resolution builds
        // an NSAppearance, so recomputing it for the tint, previews and the
        // adjustment note would multiply the cost.
        let light = resolution(dark: false)
        let dark = resolution(dark: true)
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(
                symbol,
                tint: isDimmed
                    ? .secondary
                    : Color(cgColor: (colorScheme == .dark ? dark : light).color),
                title: title
            ) {
                HStack(spacing: 6) {
                    Button {
                        selection = .primary
                    } label: {
                        AdaptiveInkSwatch(isSelected: {
                            if case .primary = selection { return true }
                            return false
                        }())
                    }
                    .buttonStyle(.plain)
                    .help(localization.string(.settingsColorsPrimaryHint))
                    .accessibilityLabel("\(title), \(localization.string(.settingsColorsPrimary))")
                    systemSwatch
                    ForEach(BatteryStatusColorPreset.allCases, id: \.self) { preset in
                        presetSwatch(preset)
                    }
                    CompactColorPicker(
                        label: "\(title), \(localization.string(.settingsBatteryColorsCustom))",
                        selection: customColorBinding(startingFrom: light),
                        width: 40,
                        height: 22
                    )
                    Button {
                        selection = .system
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .disabled(selection.isSystem)
                    .help(localization.string(.settingsBatteryColorsReset))
                    .accessibilityLabel("\(title), \(localization.string(.settingsBatteryColorsReset))")
                }
            }
            .foregroundStyle(isDimmed ? Color.secondary : Color.primary)

            if showsReferenceDetails {
            HStack(spacing: 14) {
                referencePreview(light, dark: false)
                referencePreview(dark, dark: true)
                if case .custom = selection {
                    Text(localization.format(
                        .settingsBatteryColorsReferenceContrast,
                        min(light.referenceContrast, dark.referenceContrast)
                    ))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    if light.wasAdjusted || dark.wasAdjusted {
                        Text(localization.string(.settingsBatteryColorsAdjusted))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, SettingsMetrics.dividerInset)
            .padding(.trailing, SettingsMetrics.rowPaddingH)
            .padding(.bottom, SettingsMetrics.rowPaddingV)
            }
        }
    }

    /// A swatch for the system semantic colour; selecting it clears any override.
    /// It always shows the semantic baseline, not the current selection, so a
    /// custom colour never changes the "system default" reference swatch.
    private var systemSwatch: some View {
        let color = Color(cgColor: BatteryStatusColorResolver.resolution(
            for: role,
            selection: .system,
            darkAppearance: colorScheme == .dark
        ).color)
        let isSelected = selection.isSystem
        return Button {
            selection = .system
        } label: {
            swatchCircle(fill: color, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .help(localization.string(.settingsBatteryColorsSystem))
        .accessibilityLabel("\(title), \(localization.string(.settingsBatteryColorsSystem))")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func presetSwatch(_ preset: BatteryStatusColorPreset) -> some View {
        let color = Color(cgColor: BatteryStatusColorResolver.presetColor(
            preset,
            darkAppearance: colorScheme == .dark
        ))
        let isSelected = selection == .preset(preset)
        return Button {
            selection = .preset(preset)
        } label: {
            swatchCircle(fill: color, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .help(localization.string(presetKey(preset)))
        .accessibilityLabel("\(title), \(localization.string(presetKey(preset)))")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func swatchCircle(fill: Color, isSelected: Bool) -> some View {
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

    private var title: String {
        let key: LocalizationKey = switch role {
        case .discharging: .settingsBatteryColorsDischarging
        case .charging: .settingsBatteryColorsCharging
        case .connected: .settingsBatteryColorsConnected
        case .lowPower: .settingsBatteryColorsLowPower
        case .highPower: .settingsBatteryColorsHighPower
        case .critical: .settingsBatteryColorsCritical
        }
        return localization.string(key)
    }

    private var symbol: String {
        switch role {
        case .discharging: return "battery.75percent"
        case .charging: return "bolt.fill"
        case .connected: return "powerplug.fill"
        case .lowPower: return "leaf.fill"
        case .highPower: return "bolt.batteryblock.fill"
        case .critical: return "exclamationmark.triangle.fill"
        }
    }

    private func resolution(dark: Bool) -> BatteryStatusColorResolution {
        BatteryStatusColorResolver.resolution(for: role, selection: selection, darkAppearance: dark)
    }

    /// The colour the picker starts from. A stored custom choice is reused; a
    /// system/preset choice seeds the picker from the light-resolved colour so
    /// switching to custom begins at a visible colour rather than an arbitrary
    /// one. Subsequent edits retain the stored HSB value.
    private func customComponents(startingFrom light: BatteryStatusColorResolution) -> BatteryStatusColorComponents {
        if case .custom(let components) = selection { return components }
        let color = NSColor(cgColor: light.color) ?? .systemGreen
        return BatteryStatusColorResolver.customComponents(from: color)
    }

    private func customColorBinding(startingFrom light: BatteryStatusColorResolution) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: BatteryStatusColorResolver.nsColor(from: customComponents(startingFrom: light))) },
            set: { selection = .custom(BatteryStatusColorResolver.customComponents(from: NSColor($0))) }
        )
    }

    private func referencePreview(_ resolved: BatteryStatusColorResolution, dark: Bool) -> some View {
        HStack(spacing: 7) {
            ZStack {
                Circle()
                    .trim(from: 0.08, to: 0.92)
                    .stroke((dark ? Color.white : Color.black).opacity(0.22), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle()
                    .trim(from: 0.08, to: 0.72)
                    .stroke(Color(cgColor: resolved.color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .rotationEffect(.degrees(90))
            .frame(width: 18, height: 18)
            .padding(7)
            .background(dark ? Color.black : Color.white, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.25)))
            .accessibilityHidden(true)
            Text(localization.string(dark ? .settingsPreviewDark : .settingsPreviewLight))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func presetKey(_ preset: BatteryStatusColorPreset) -> LocalizationKey {
        switch preset {
        case .mint: return .settingsBatteryColorsMint
        case .sky: return .settingsBatteryColorsSky
        case .lavender: return .settingsBatteryColorsLavender
        case .amber: return .settingsBatteryColorsAmber
        case .rose: return .settingsBatteryColorsRose
        case .slate: return .settingsBatteryColorsSlate
        case .white: return .settingsPanelLevelSliderColorWhite
        }
    }
}
