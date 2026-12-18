import SwiftUI

/// Shared "Status & Colors" group for the system battery ring.
///
/// Rendered by both App Icon -> This Mac's Battery and Battery -> Status & Colors.
/// Both copies edit the same layered fields through the context they are given,
/// so editing either one updates the other (they are a mirror, not two
/// settings). The context is what keeps an instance editor from writing the
/// main icon's copies.
struct BatteryStatusColorsGroup: View {
    @ObservedObject var context: IconEditorContextBox
    let hasBattery: Bool
    /// Shows the per-row light/dark ring previews and contrast note. The colours
    /// overview page turns this off so every row keeps one consistent height.
    var showsReferenceDetails: Bool = true
    @EnvironmentObject private var localization: Localization

    var body: some View {
        let monochromeCharging = context.context.monochromeChargingRing ?? !hasBattery
        SettingsGroup(
            localization.string(.settingsBatteryGroupColors),
            revealID: "battery.group.colors"
        ) {
            // #309: use black/white for the charging / connected state, while
            // Low/High Power Mode and critical keep their own colours. nil means
            // automatic — on by default on a battery-less Mac, off otherwise.
            SettingsToggleRow(
                symbol: "circle.lefthalf.filled",
                tint: .gray,
                title: localization.string(.settingsBatteryMonochromeCharging),
                subtitle: localization.string(.settingsBatteryMonochromeChargingDescription),
                isOn: Binding(
                    get: { monochromeCharging },
                    set: { context.context.monochromeChargingRing = $0 }
                )
            )

            SettingsDivider()

            SettingsToggleRow(
                symbol: "paintpalette.fill",
                tint: .orange,
                title: localization.string(.settingsBatteryStatusColors),
                subtitle: localization.string(.settingsBatteryStatusColorsDescription),
                isOn: Binding(
                    get: { context.context.usesBatteryStatusColors },
                    set: { context.context.usesBatteryStatusColors = $0 }
                )
            )

            BatteryStatusColorsView(
                context: context,
                monochromeCharging: monochromeCharging,
                showsReferenceDetails: showsReferenceDetails,
                showsFooter: false
            )

            if context.context.usesBatteryStatusColors {
                SettingsDivider()

                SettingsRow(
                    "exclamationmark.triangle.fill",
                    tint: .red,
                    title: localization.string(.settingsBatteryCriticalThreshold),
                    subtitle:
                        localization.string(.settingsBatteryCriticalThresholdDescription)
                ) {
                    HStack(spacing: 8) {
                        Slider(
                            value: Binding(
                                get: { context.context.batteryCriticalThreshold },
                                set: { context.context.batteryCriticalThreshold = $0.rounded() }
                            ),
                            in: SettingsStore.batteryCriticalThresholdRange
                        )
                        .frame(width: 130)
                        .controlSize(.small)
                        .accessibilityLabel(
                            localization.string(.settingsBatteryCriticalThreshold)
                        )
                        .accessibilityValue("\(Int(context.context.batteryCriticalThreshold))%")

                        Text("\(Int(context.context.batteryCriticalThreshold))%")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }

            // Reset action at the very bottom of the card, below the critical
            // row, matching the monitor colour group's reset row.
            SettingsDivider()
            HStack {
                Button(localization.string(.hardwareMonitorSettingsResetColors)) {
                    context.context.batteryStatusColors = .standard
                }
                .disabled(!context.context.batteryStatusColors.hasOverrides)
                Spacer()
            }
            .padding(.leading, SettingsMetrics.dividerInset)
            .padding(.trailing, SettingsMetrics.rowPaddingH)
            .padding(.vertical, SettingsMetrics.rowPaddingV)
        }
    }
}
