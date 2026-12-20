import SwiftUI

/// One row of the menu-bar instance list.
///
/// Left to right: the enable check, the instance's name over its layout and
/// element count, the rendered menu-bar strip, and the row's menu. Keeping the
/// row its own view lets a preview/measurement harness render it outside the
/// list without duplicating the layout.
struct MenuBarInstanceRowContent<Actions: View>: View {
    let instance: MenuBarInstance
    @ObservedObject var store: SettingsStore
    let localization: Localization
    @Binding var isEnabled: Bool
    var nameLineLimit: Int? = 2
    /// Set only on the menu-bar groups page so mixed instance kinds remain
    /// distinguishable before the name without changing other lists.
    var kindLabel: String? = nil
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 7) {
            // A checkbox, not a switch: the row already has selection and a
            // menu, and the compact control leaves room for the preview.
            Toggle("", isOn: $isEnabled)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .labelsHidden()
                .help(localization.string(.menuBarEditorShowInMenuBar))
                .accessibilityLabel(localization.string(.menuBarEditorShowInMenuBar))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if let kindLabel {
                        Text(kindLabel)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            )
                            .accessibilityLabel(kindLabel)
                            .settingsRowAnchor("menubar.groups.kindChip")
                    }

                    Text(displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(nameLineLimit)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(displayName)
                }

                // Layout and element count come from the instance's own
                // configuration, never from the preview samples.
                Text(summary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .layoutPriority(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            MenuBarInstanceThumbnail(instance: instance, store: store)

            actions()
        }
        .padding(.vertical, SettingsMetrics.listRowPaddingV)
    }

    private var displayName: String {
        MenuBarInstanceNaming.displayName(for: instance, localization: localization)
    }

    private var summary: String {
        MenuBarInstanceRowSummary.text(for: instance, localization: localization)
    }
}

/// The row's two-part summary: single or double line, plus the element count
/// from the instance's own configuration (never from the preview samples).
///
/// The large-top/large-bottom variants are still double lines; spelling them
/// out here would truncate in the English sidebar, where the row already has
/// the preview to show the actual shape.
@MainActor
enum MenuBarInstanceRowSummary {
    static func text(
        for instance: MenuBarInstance,
        localization: Localization
    ) -> String {
        // Line instances only for now; the ring row summary arrives with the
        // ring editor. An absent payload reads as the empty default so the row
        // never shows a fabricated count.
        let lines = instance.content.lines
        let layout = localization.string(
            lines?.layoutMode == .singleLine
                ? .menuBarEditorSingleLine
                : .menuBarEditorDoubleLine
        )
        let count = (lines?.top?.elements.count ?? 0)
            + (lines?.bottom?.elements.count ?? 0)
        return "\(layout) · \(count) \(localization.string(.menuBarEditorItems))"
    }
}
