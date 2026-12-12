import SwiftUI

struct BatteryStatusView: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @EnvironmentObject private var localization: Localization
    let state: PanelSummaryState
    var cautionColor: Color = .yellow
    let onOpenBatteryDetails: () -> Void
    let onOpenBatterySettings: () -> Void
    /// The Low Power Mode write path for the row's quick button. Nil in
    /// previews and layout tests, where the row stays read-only.
    var lowPowerMode: LowPowerModeController?
    /// Whether the row draws the Low/High Power quick buttons. The same
    /// actions remain available in the Quick Actions grid either way.
    var showsLowPowerToggle: Bool = false
    /// Shows the High Power Mode state on the battery row. Nil in previews and
    /// layout tests, where the row stays on the plain read-only summary.
    var highPowerMode: HighPowerModeController?
    /// High Power Mode only takes effect on a power adapter.
    var isConnectedToPower: Bool = true
    var chargeToFullNow: ChargeToFullNowPresentation = .hidden
    var onChargeToFullNow: () -> Void = {}
    /// Legacy macOS 13-15 systems get the same one-tap full charge/cancel on
    /// the card. Only the action is shown here, never the charge ceiling.
    var legacyChargeAction: LegacyChargeLimitController? = nil
    /// Low versions: whether the panel should surface the legacy full-charge button.
    var showsLegacyChargeFullButton = false

    private var hasDetails: Bool { state.intent == .batteryDetails }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            summaryRow

            if let infoBar = state.powerInfoBar, !infoBar.isEmpty {
                PowerInfoBarView(state: infoBar)
            }

            if (showsLegacyChargeFullButton || LegacyChargeLimitController.isDemoPreviewForced),
               isConnectedToPower,
               (!chargeToFullNow.showsActionArea || LegacyChargeLimitController.isDemoPreviewForced),
               hasDetails, let legacyChargeAction {
                LegacyChargeLimitPanelRow(controller: legacyChargeAction, style: .actionOnly)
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
            .buttonStyle(.panelHover)
            .disabled(!hasDetails)
            .accessibilityLabel(state.accessibilityLabel)
            .accessibilityValue(state.accessibilityValue)

            if showsLowPowerToggle, let lowPowerMode {
                PowerModeQuickButtons(
                    lowController: lowPowerMode,
                    highController: highPowerMode,
                    showsHighPower: highPowerMode.map {
                        $0.isSupported || $0.needsHelperUpdate
                    } ?? false,
                    isConnectedToPower: isConnectedToPower,
                    localization: localization
                )
            }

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
                .buttonStyle(.panelHover)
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
                .buttonStyle(.panelHover)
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


/// The summary row's two mode shortcuts: High Power on the left, Low Power on
/// the right. They are mutually exclusive states of one system switch, so
/// enabling one clears the other's highlight immediately instead of waiting for
/// the next helper read; the delayed refresh then reconciles both controllers.
private struct PowerModeQuickButtons: View {
    let lowController: LowPowerModeController
    let highController: HighPowerModeController?
    let showsHighPower: Bool
    let isConnectedToPower: Bool
    let localization: Localization

    /// The mode the user just replaced. It keeps the stale controller value
    /// from drawing the replaced mode as still on while the daemon catches up.
    @State private var suppressed: PowerModeSelection?

    var body: some View {
        HStack(spacing: PanelSummaryActionMetrics.actionSpacing) {
            if showsHighPower, let highController {
                HighPowerQuickButton(
                    controller: highController,
                    suppressed: suppressed,
                    isEnabled: isConnectedToPower,
                    localization: localization,
                    action: { toggleHigh(highController) }
                )
            }
            LowPowerQuickButton(
                controller: lowController,
                suppressed: suppressed,
                localization: localization,
                action: { toggleLow() }
            )
        }
    }

    private func toggleHigh(_ controller: HighPowerModeController) {
        if controller.isHighPowerMode {
            controller.setHighPowerMode(false)
            return
        }
        suppressed = .low
        controller.setHighPowerMode(true)
        refreshAfterWrite()
    }

    private func toggleLow() {
        if lowController.isLowPowerMode {
            lowController.setLowPowerMode(false)
            return
        }
        suppressed = .high
        lowController.setLowPowerMode(true)
        refreshAfterWrite()
    }

    private func refreshAfterWrite() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            lowController.refresh()
            highController?.refresh()
            try? await Task.sleep(for: .milliseconds(300))
            suppressed = nil
        }
    }
}

private struct HighPowerQuickButton: View {
    @ObservedObject var controller: HighPowerModeController
    /// The mode the container just replaced; it keeps the stale read from
    /// drawing the replaced mode as still on.
    let suppressed: PowerModeSelection?
    let isEnabled: Bool
    let localization: Localization
    let action: () -> Void

    /// Derived here, not passed in: this view observes the controller, so a
    /// write redraws it immediately. A value computed by the parent would stay
    /// stale until the parent itself re-rendered (the popover reopening).
    private var isSelected: Bool {
        controller.isHighPowerMode && suppressed != .high
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "bolt.batteryblock.fill")
                .foregroundStyle(isSelected ? Color.blue : Color.secondary)
                .frame(
                    width: PanelSummaryActionMetrics.actionSlot,
                    height: PanelSummaryActionMetrics.hitTarget
                )
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.panelHover)
        .foregroundStyle(isSelected ? Color.blue : Color.secondary)
        .help(
            localization.string(
                isEnabled ? .highPowerModeToggle : .powerModeHighRequiresPower
            )
        )
        .disabled(controller.isApplying || controller.needsHelperUpdate || !isEnabled)
        .accessibilityLabel(localization.string(.highPowerModeToggle))
        .accessibilityValue(
            localization.string(isSelected ? .batteryDetailsOn : .batteryDetailsOff)
        )
        .frame(height: PanelSummaryActionMetrics.hitTarget)
        .contentShape(Rectangle())
    }
}

private struct LowPowerQuickButton: View {
    @ObservedObject var controller: LowPowerModeController
    let suppressed: PowerModeSelection?
    let localization: Localization
    let action: () -> Void

    /// Derived here for the same reason as the High Power button.
    private var isSelected: Bool {
        controller.isLowPowerMode && suppressed != .low
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: isSelected ? "leaf.fill" : "leaf")
                .foregroundStyle(isSelected ? Color.green : Color.secondary)
                .frame(
                    width: PanelSummaryActionMetrics.actionSlot,
                    height: PanelSummaryActionMetrics.hitTarget
                )
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.panelHover)
        .foregroundStyle(isSelected ? Color.green : Color.secondary)
        .help(localization.string(.lowPowerModeToggle))
        .disabled(controller.isApplying)
        .accessibilityLabel(localization.string(.lowPowerModeToggle))
        .accessibilityValue(
            localization.string(isSelected ? .batteryDetailsOn : .batteryDetailsOff)
        )
        .frame(height: PanelSummaryActionMetrics.hitTarget)
        .contentShape(Rectangle())
    }
}
