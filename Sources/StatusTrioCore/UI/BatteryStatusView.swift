import SwiftUI

struct BatteryStatusView: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @EnvironmentObject private var localization: Localization
    let state: PanelSummaryState
    var cautionColor: Color = .yellow
    let onOpenBatteryDetails: () -> Void
    let onOpenBatterySettings: () -> Void
    /// Shows the High Power Mode state on the battery row. Nil in previews and
    /// layout tests, where the row stays on the plain read-only summary. The
    /// mode *buttons* live in the Quick Actions grid, not on this row.
    var highPowerMode: HighPowerModeController?
    var chargeToFullNow: ChargeToFullNowPresentation = .hidden
    var onChargeToFullNow: () -> Void = {}

    private var hasDetails: Bool { state.intent == .batteryDetails }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            summaryRow

            if let infoBar = state.powerInfoBar, !infoBar.isEmpty {
                PowerInfoBarView(state: infoBar)
            }

            if chargeToFullNow.showsActionArea {
                ChargeToFullNowActionView(
                    presentation: chargeToFullNow,
                    onAction: onChargeToFullNow
                )
            }
        }
    }

    private var summaryRow: some View {
        HStack(alignment: .center, spacing: PanelSummaryActionMetrics.actionSpacing) {
            Button(action: onOpenBatteryDetails) {
                HStack(spacing: 10) {
                    PanelSymbolView(source: state.symbol)
                        .foregroundStyle(state.tint.color(caution: cautionColor))
                        .frame(
                            width: PanelSummaryActionMetrics.hitTarget,
                            height: PanelSummaryActionMetrics.hitTarget
                        )
                        .accessibilityHidden(true)

                    if let highPowerMode {
                        BatterySummaryLabel(
                            controller: highPowerMode,
                            title: state.title,
                            subtitle: state.subtitle
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(state.title)
                                .font(.headline.weight(panelBoldText ? .semibold : .regular))
                                .monospacedDigit()
                            Text(state.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!hasDetails)
            .accessibilityLabel(state.accessibilityLabel)
            .accessibilityValue(state.accessibilityValue)

            // The chevron sits immediately left of the gear so its right edge
            // lines up with the same affordance in the rows below. The power-mode
            // shortcuts that used to sit ahead of it moved to the Quick Actions
            // grid (#395), so the row now ends with these two fixed actions.
            if hasDetails {
                Button(action: onOpenBatteryDetails) {
                    PanelActionGlyph(
                        systemName: "chevron.right",
                        font: .caption.weight(.semibold),
                        size: PanelSummaryActionMetrics.actionSlot
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .accessibilityLabel(localization.string(.batteryDetailsTitle))
                .help(localization.string(.batteryDetailsTitle))
            }

            if state.showsSettings {
                Button(action: onOpenBatterySettings) {
                    PanelActionGlyph(
                        systemName: "gearshape",
                        size: PanelSummaryActionMetrics.actionSlot
                    )
                    .contentShape(Rectangle())
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(localization.string(.batteryActionOpenSettings))
                .accessibilityLabel(localization.string(.batteryActionOpenSettings))
            }
        }
    }

    var showsDetailAffordance: Bool { hasDetails }
}

/// The battery row's title and subtitle, with the High Power Mode state folded
/// into the subtitle. Observed through the controller so a state that arrives
/// after the row was built (the helper answers asynchronously) still redraws it.
private struct BatterySummaryLabel: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @EnvironmentObject private var localization: Localization
    @ObservedObject var controller: HighPowerModeController
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline.weight(panelBoldText ? .semibold : .regular))
                .monospacedDigit()
            Text(
                controller.isHighPowerMode
                    ? localization.string(.highPowerModeToggle)
                    : subtitle
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
