import SwiftUI

/// The status panel's input-source row.
///
/// The row reports the current source and opens the switching list, the same
/// shape as the battery and network rows: the panel stays a list of rows, and
/// the input sources only appear once the user asks for them.
struct InputSourceStatusView: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @EnvironmentObject private var localization: Localization

    let state: InputSourcePanelState
    let onOpen: () -> Void
    let onOpenKeyboardSettings: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: PanelSummaryActionMetrics.actionSpacing) {
            Button(action: onOpen) {
                HStack(alignment: .center, spacing: 10) {
                    PanelSymbolView(
                        source: .symbol(name: "keyboard", variableValue: nil, fallback: nil)
                    )
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.title)
                            .font(.headline.weight(panelBoldText ? .semibold : .regular))
                            .lineLimit(1)
                        subtitle
                    }

                    Spacer(minLength: 0)

                    PanelActionGlyph(
                        systemName: "chevron.right",
                        font: .caption.weight(.semibold),
                        size: PanelSummaryActionMetrics.actionSlot
                    )
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.panelHover)
            .accessibilityLabel(state.title)
            .accessibilityValue(state.currentName ?? "")

            Button(action: onOpenKeyboardSettings) {
                PanelActionGlyph(systemName: "gearshape", size: PanelSummaryActionMetrics.actionSlot)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.panelHover)
            .help(state.openSettingsLabel)
            .accessibilityLabel(state.openSettingsLabel)
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        if let currentName = state.currentName {
            Text(currentName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(currentName)
        } else {
            Text(verbatim: " ")
                .font(.caption)
                .accessibilityHidden(true)
        }
    }
}
