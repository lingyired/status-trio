import AppKit
import SwiftUI

/// Height policy for a panel volume-output row, mirroring the layout in
/// `OutputDeviceRow`: a 24-point icon column with 3 points of vertical padding,
/// plus whatever the listening area draws under it. Kept next to the skeleton so
/// the placeholder row and the real row cannot drift apart.
///
/// The estimate is a bootstrap for the first publish of a row, before SwiftUI
/// has laid it out. Once the row renders, `OutputDeviceRowHeightKey` reports its
/// real collapsed height and the snapshot prefers that measurement.
enum VolumeDeviceRowMetrics {
    /// The row without a listening-mode control: the icon column plus the row's
    /// own top and bottom padding.
    static let singleLineHeight: CGFloat = 30

    /// The extra height a controllable listening-mode control adds under the
    /// name: the parent stack's 2-point gap plus the capsule's line and padding.
    static let listeningModeExtraHeight: CGFloat = 22

    /// The width a row's own content gets inside the 330-point panel: the panel
    /// width minus its 14-point horizontal inset on each side. The hosting
    /// tests render at this width, so the estimate and the measured row are
    /// compared under the same constraint.
    static let contentWidth: CGFloat = 302

    /// The inline Spatial / Conversation block's top and bottom padding.
    static let inlineGroupsVerticalPadding: CGFloat = 12
    /// The space between a group's title and its capsule row.
    static let groupTitleSpacing: CGFloat = 4
    /// The space between the one-row and two-row variants of the block.
    static let groupRowSpacing: CGFloat = 6
    /// The caption's top padding above the unavailable line.
    static let unavailableCaptionTopPadding: CGFloat = 2

    static func estimatedHeight(for row: PanelAudioDeviceRow) -> CGFloat {
        // Mirror the row's own decision so the skeleton and the real row cannot
        // disagree about the one-line listening layout (#354 follow-up). A
        // vendor row draws the same capsule once its control arrives, so a
        // controllable presentation counts too, not just an AirPods row.
        let layout = OutputDeviceRow.ListeningLayout.resolve(for: row)
        var height = singleLineHeight
        if layout.showsCapsuleLine { height += listeningModeExtraHeight }
        if layout.showsInlineExtraGroups { height += inlineExtraGroupsHeight(for: row) }
        if layout.showsUnavailableCaption {
            height += unavailableCaptionHeight(for: row.listeningModeUnavailableText ?? "")
        }
        return ceil(height)
    }

    /// The inline groups stack: a title and capsule row per visible group,
    /// stacked when both are shown. `ViewThatFits` falls back to the stacked
    /// variant at the panel's content width for two groups; a hosting test in
    /// `OutputDeviceListeningModeRowTests` pins that at the real width.
    static func inlineExtraGroupsHeight(for row: PanelAudioDeviceRow) -> CGFloat {
        let groupCount = (row.airPodsSpatialSupported ? 1 : 0)
            + (row.airPodsConversationSupported ? 1 : 0)
        guard groupCount > 0 else { return 0 }
        let groupHeight = ceil(titleLineHeight) + groupTitleSpacing
            + AirPodsControlMetrics.capsuleHeight
        let content = groupCount >= 2
            ? groupHeight * 2 + groupRowSpacing
            : groupHeight
        return inlineGroupsVerticalPadding + content
    }

    /// The unavailable caption wraps at the row width, so its height is the
    /// measured text height, not one fixed line.
    static func unavailableCaptionHeight(for text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return unavailableCaptionTopPadding + measuredTextHeight(text, font: captionFont)
    }

    private static var titleLineHeight: CGFloat {
        NSFont.preferredFont(forTextStyle: .caption2).boundingRectForFont.height
    }

    private static var captionFont: NSFont {
        NSFont.preferredFont(forTextStyle: .caption1)
    }

    private static func measuredTextHeight(_ text: String, font: NSFont) -> CGFloat {
        let bounds = (text as NSString).boundingRect(
            with: NSSize(width: contentWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return ceil(bounds.height)
    }

    static func rowHeights(
        for rows: [PanelAudioDeviceRow],
        measured: [PanelAudioDeviceID: CGFloat] = [:]
    ) -> [Double] {
        rows.map { row in
            if let height = measured[row.key], height.isFinite, height > 0 {
                return Double(ceil(height))
            }
            return Double(estimatedHeight(for: row))
        }
    }
}

/// Static grey bars sized to the rows they stand in for. Drawn only while a
/// device list re-reads its data after the panel reopens, so the panel height
/// does not jump; it is deliberately non-interactive and never animated.
struct PanelListSkeleton: View {
    let rowHeights: [CGFloat]
    var rowSpacing: CGFloat = 2
    /// A row at or above this height is drawn with a second bar (the two-line
    /// or listening-mode rows) so the skeleton reads like the real list.
    var twoLineThreshold: CGFloat = 30

    private static let barColor = Color.secondary.opacity(0.16)

    var body: some View {
        VStack(spacing: rowSpacing) {
            ForEach(Array(rowHeights.enumerated()), id: \.offset) { _, height in
                row(height: height)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// Extra secondary bars a tall placeholder row draws.
    ///
    /// A settled AirPods fallback is a block of content (inline groups, a
    /// wrapped caption), not one line stretched out. One extra bar per 30
    /// points above the two-line row, capped at two, keeps the placeholder
    /// proportional without claiming to know the exact layout. Rows up to
    /// 20 points above the threshold keep the original two-bar look, so the
    /// Bluetooth list's 30-point rows are unchanged.
    static func extraBarCount(for height: CGFloat, twoLineThreshold: CGFloat) -> Int {
        let tallThreshold = twoLineThreshold + 20
        guard height > tallThreshold else { return 0 }
        return min(2, Int((height - tallThreshold) / 30) + 1)
    }

    private func row(height: CGFloat) -> some View {
        let extraBars = Self.extraBarCount(for: height, twoLineThreshold: twoLineThreshold)
        let isTall = extraBars > 0
        return HStack(alignment: isTall ? .top : .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Self.barColor)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 4) {
                bar(width: 128, height: 9)
                if height >= twoLineThreshold {
                    bar(width: 76, height: 8)
                }
                ForEach(0..<extraBars, id: \.self) { index in
                    bar(width: index == 0 ? 54 : 40, height: 8)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.top, isTall ? 3 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height, alignment: isTall ? .topLeading : .leading)
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(Self.barColor)
            .frame(width: width, height: height)
    }
}

/// Stands in for the real expand/collapse control so its height is identical,
/// but is not interactive while the list is still loading.
struct PanelDeviceListExpansionPlaceholder: View {
    @State private var isExpanded = false
    let expandLabel: String
    let collapseLabel: String

    var body: some View {
        DeviceListExpansionButton(
            isExpanded: $isExpanded,
            expandLabel: expandLabel,
            collapseLabel: collapseLabel
        )
        .allowsHitTesting(false)
        .opacity(0.4)
        .accessibilityHidden(true)
    }
}
