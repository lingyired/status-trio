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
    @EnvironmentObject private var localization: Localization

    var body: some View {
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
                    get: { context.context.monochromeChargingRing ?? !hasBattery },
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

            BatteryStatusColorsView(context: context)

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
        }
    }
}
