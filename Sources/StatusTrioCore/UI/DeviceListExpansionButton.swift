import SwiftUI

/// The Expand / Collapse control under a device list that has more rows than
/// its visible limit. Shared by the output and input lists.
struct DeviceListExpansionButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isExpanded: Bool
    let expandLabel: String
    let collapseLabel: String

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                isExpanded.toggle()
            }
        } label: {
            HStack(alignment: .center, spacing: 8) {
                PanelActionGlyph(
                    systemName: "chevron.down",
                    font: .caption.weight(.semibold),
                    size: 16
                )
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                Text(isExpanded ? collapseLabel : expandLabel)
                    .font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .foregroundStyle(.secondary)
            // One standard item height, like the device rows above it. The
            // old 5pt vertical padding plus the hover wash made this wide
            // control read taller than a row; a fixed hit target keeps the
            // list rhythm even (#432).
            .frame(height: PanelSummaryActionMetrics.hitTarget)
            .contentShape(Rectangle())
        }
        // No wash inset: the 24pt frame already leaves room above and below
        // the text, and the highlight should match a row's height exactly.
        .buttonStyle(PanelHoverButtonStyle(washInset: 0))
    }
}
