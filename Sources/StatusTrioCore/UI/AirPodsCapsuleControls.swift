import SwiftUI

/// Spatial Audio as a track in the listening-mode language: one segment per mode
/// with its artwork inside the track, the mode names underneath, and the same
/// elastic accent pill marking the current mode.
///
/// The pill moves to a tapped mode as soon as the write starts and the tapped
/// segment shows a spinner; when the write settles the pill follows whatever the
/// model then reports, so a failed write springs back. It never reads the
/// device itself.
struct AirPodsSpatialTrack: View {
    let options: [AirPodsSystemOption]
    let isWriting: Bool
    let disabled: Bool
    let onSelect: (AirPodsSystemOption) -> Void

    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The mode tapped while its write is in flight. Only honoured while the
    /// model reports a write, so a stale value can never hold the pill.
    @State private var pendingTitle: String?

    private var pending: String? { isWriting ? pendingTitle : nil }

    private var highlightedIndex: Int? {
        if let pending, let index = options.firstIndex(where: { $0.title == pending }) { return index }
        return options.firstIndex(where: \.selected)
    }

    var body: some View {
        let trackHeight = AirPodsControlMetrics.listeningTrackHeight
        ZStack(alignment: .top) {
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.07))
                .frame(height: trackHeight)
            ElasticPill(span: highlightedIndex.map { .segment($0, of: options.count) })
                .frame(height: trackHeight)
            HStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    segment(option, highlighted: index == highlightedIndex)
                }
            }
        }
        .frame(height: AirPodsControlMetrics.listeningControlHeight, alignment: .top)
        .accessibilityElement(children: .contain)
    }

    private func segment(_ option: AirPodsSystemOption, highlighted: Bool) -> some View {
        Button {
            guard !option.selected, pending == nil else { return }
            pendingTitle = option.title
            onSelect(option)
        } label: {
            VStack(spacing: AirPodsControlMetrics.listeningLabelSpacing) {
                Group {
                    if pending == option.title {
                        busyMark
                    } else {
                        AirPodsTrackIcon(symbol: option.symbol ?? "person.spatialaudio.stereo.fill",
                                         dimWaves: option.dimWaves)
                    }
                }
                .frame(width: AirPodsControlMetrics.listeningIconSize,
                       height: AirPodsControlMetrics.listeningIconSize)
                .frame(maxWidth: .infinity)
                .frame(height: AirPodsControlMetrics.listeningTrackHeight)

                Text(option.title)
                    .font(.caption.weight(panelBoldText ? .semibold : .regular))
                    .foregroundStyle(highlighted ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .allowsTightening(true)
                    .padding(.horizontal, 1)
                    .frame(maxWidth: .infinity)
                    .frame(height: AirPodsControlMetrics.listeningLabelHeight)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(option.selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var busyMark: some View {
        if reduceMotion {
            Circle().fill(Color.accentColor).frame(width: 5, height: 5)
        } else {
            ProgressView().controlSize(.mini).progressViewStyle(.circular)
        }
    }
}

/// Conversation Awareness as one toggle capsule with the track's height and
/// rounding: filled with the pill's accent when on, the track's clear wash when
/// off. The current state is named underneath, where the tracks put their mode
/// names. A tap flips it at once while the write runs; the model's read-back
/// then decides.
struct AirPodsConversationToggle: View {
    let options: [AirPodsSystemOption]
    let title: String
    let isBusy: Bool
    let disabled: Bool
    let onSelect: (AirPodsSystemOption) -> Void

    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pendingOn: Bool?

    /// The off option is the one drawn with dimmed waves; the other is on.
    private var onOption: AirPodsSystemOption? { options.first { !$0.dimWaves } }
    private var offOption: AirPodsSystemOption? { options.first { $0.dimWaves } }

    private var pending: Bool? { isBusy ? pendingOn : nil }
    private var isOn: Bool { pending ?? (onOption?.selected == true) }

    var body: some View {
        let on = isOn
        let stateTitle = (on ? onOption : offOption)?.title ?? ""
        Button {
            guard pending == nil, let target = on ? offOption : onOption else { return }
            pendingOn = !on
            onSelect(target)
        } label: {
            VStack(spacing: AirPodsControlMetrics.listeningLabelSpacing) {
                ZStack {
                    Capsule(style: .continuous)
                        .fill(on ? ElasticPill.fill(colorScheme) : Color.primary.opacity(0.07))
                    if pending != nil {
                        if reduceMotion {
                            Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                        } else {
                            ProgressView().controlSize(.mini).progressViewStyle(.circular)
                        }
                    } else {
                        AirPodsTrackIcon(symbol: "person.wave.2.fill", dimWaves: !on)
                            .frame(width: AirPodsControlMetrics.listeningIconSize,
                                   height: AirPodsControlMetrics.listeningIconSize)
                    }
                }
                .frame(height: AirPodsControlMetrics.listeningTrackHeight)

                Text(stateTitle)
                    .font(.caption.weight(panelBoldText ? .semibold : .regular))
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                    .frame(height: AirPodsControlMetrics.listeningLabelHeight)
            }
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: on)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(title)
        .accessibilityValue(stateTitle)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// Control Center artwork for a track segment: the person solid in the label
/// colour, with the waves dimmed for an "off" state.
struct AirPodsTrackIcon: View {
    let symbol: String
    let dimWaves: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if dimWaves {
            Image(nsImage: AirPodsControlSymbols.offImage(symbol, dark: colorScheme == .dark))
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .accessibilityHidden(true)
        } else {
            Image(nsImage: AirPodsControlSymbols.image(symbol))
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                .accessibilityHidden(true)
        }
    }
}

/// Columns that split the offered width by fixed fractions (after spacing),
/// top-aligned, as tall as the tallest column.
struct AirPodsColumnsLayout: Layout {
    let fractions: [CGFloat]
    var spacing: CGFloat = 12

    private func widths(for total: CGFloat, count: Int) -> [CGFloat] {
        let available = max(total - spacing * CGFloat(max(count - 1, 0)), 0)
        let parts = (0..<count).map { $0 < fractions.count ? fractions[$0] : 0 }
        let sum = parts.reduce(0, +)
        return parts.map { sum > 0 ? available * $0 / sum : available / CGFloat(max(count, 1)) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width } + spacing * CGFloat(max(subviews.count - 1, 0))
        let columns = widths(for: width, count: subviews.count)
        let height = zip(subviews, columns)
            .map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
            .max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(for: bounds.width, count: subviews.count)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: nil))
            x += width + spacing
        }
    }
}

/// The heading row above `AirPodsColumnsLayout`: the first heading starts at
/// the left edge, the second at its column's left edge. A second heading too
/// long for its column moves left into whatever the first heading leaves free;
/// only when both together cannot fit does each get a share of the row in
/// proportion to its length (and shrink or truncate inside it).
struct AirPodsHeadingRowLayout: Layout {
    let fractions: [CGFloat]
    var spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? ideals.reduce(0) { $0 + $1.width } + spacing
        return CGSize(width: width, height: ideals.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else {
            for subview in subviews {
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
            }
            return
        }
        let total = bounds.width
        let sum = fractions.prefix(2).reduce(0, +)
        let first = fractions.first ?? 0.5
        let columnStart = max(total - spacing, 0) * (sum > 0 ? first / sum : 0.5) + spacing
        let lead = subviews[0].sizeThatFits(.unspecified).width
        let trail = subviews[1].sizeThatFits(.unspecified).width

        let leadWidth: CGFloat, trailX: CGFloat, trailWidth: CGFloat
        if lead + spacing + trail <= total {
            leadWidth = lead
            trailWidth = trail
            trailX = min(columnStart, total - trail)
        } else {
            let available = max(total - spacing, 0)
            let share = lead + trail > 0 ? lead / (lead + trail) : 0.5
            leadWidth = available * share
            trailWidth = available - leadWidth
            trailX = total - trailWidth
        }
        let height = bounds.height
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: leadWidth, height: height))
        subviews[1].place(at: CGPoint(x: bounds.minX + trailX, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: trailWidth, height: height))
    }
}

/// The disclosure content behind the chevron: Spatial Audio and Conversation
/// Awareness side by side, as two columns under the listening track. Each
/// column keeps its place even when the other group is unsupported, so the
/// layout never shifts. Spatial Audio is a track with a sliding pill like the
/// listening modes; Conversation Awareness is a single on/off capsule. Both
/// columns are the listening control's height in every state — loading and
/// unavailable included — so nothing jumps when a read lands.
struct AirPodsSpatialConversationView: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @ObservedObject var model: AirPodsSystemControlsModel
    @EnvironmentObject private var localization: Localization

    /// A supported model keeps its group visible even when no options can be
    /// read (no active media client, or a failed HAL read). The group then shows
    /// the disabled "unavailable" placeholder instead of disappearing, matching
    /// both the native Sound menu and the original direct-control design.
    static func showsSpatial(_ snapshot: AirPodsSystemSnapshot) -> Bool {
        snapshot.supportsSpatial != false
    }

    static func showsConversation(_ snapshot: AirPodsSystemSnapshot) -> Bool {
        snapshot.supportsConversation != false
    }

    private var showSpatial: Bool { Self.showsSpatial(model.snapshot) }

    private var showConversation: Bool { Self.showsConversation(model.snapshot) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showSpatial || showConversation {
                VStack(alignment: .leading, spacing: 4) {
                    // The headings share one row so the narrow Conversation
                    // Awareness column can borrow the room the Spatial Audio
                    // heading leaves unused instead of shrinking to fit its column.
                    AirPodsHeadingRowLayout(fractions: Self.columnFractions, spacing: Self.columnSpacing) {
                        heading(.airPodsSpatial, visible: showSpatial)
                        heading(.airPodsConversation, visible: showConversation)
                    }
                    .frame(height: 14)
                    // Spatial Audio's three segments get most of the row; the single
                    // Conversation Awareness capsule only needs room for its icon.
                    AirPodsColumnsLayout(fractions: Self.columnFractions, spacing: Self.columnSpacing) {
                        column(.spatial, visible: showSpatial, options: model.snapshot.spatial,
                               loaded: model.snapshot.spatialLoaded)
                        column(.conversation, visible: showConversation, options: model.snapshot.conversation,
                               loaded: model.snapshot.conversationLoaded)
                    }
                }
            }
            if let key = model.errorKey {
                Button { model.refresh() } label: {
                    Label(localization.string(.airPodsRetry), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .disabled(model.busy || model.spatialWriting)
                .font(.caption)
                VStack(alignment: .leading) {
                    Text(localization.string(key))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onDisappear { model.stop() }
    }

    static let columnFractions: [CGFloat] = [0.69, 0.31]
    static let columnSpacing: CGFloat = 10

    private func heading(_ key: LocalizationKey, visible: Bool) -> some View {
        Text(visible ? localization.string(key) : "")
            .font(.caption2.weight(panelBoldText ? .semibold : .regular))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityAddTraits(.isHeader)
    }

    /// One column of the row. A hidden group still holds its column, empty, so
    /// the visible one stays the same width and in the same place.
    @ViewBuilder
    private func column(
        _ group: AirPodsSystemControls.Group,
        visible: Bool,
        options: [AirPodsSystemOption],
        loaded: Bool
    ) -> some View {
        if visible {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if options.isEmpty {
                        if loaded {
                            unavailableCapsule(for: group)
                        } else {
                            ProgressView().controlSize(.mini)
                                .frame(height: AirPodsControlMetrics.listeningTrackHeight)
                                .accessibilityLabel(localization.string(.batteryDetailsLoading))
                        }
                    } else if group == .spatial {
                        AirPodsSpatialTrack(
                            options: options,
                            isWriting: model.spatialWriting,
                            disabled: model.spatialDisabled
                        ) { option in
                            model.select(option.title, group: .spatial)
                        }
                    } else {
                        AirPodsConversationToggle(
                            options: options,
                            title: localization.string(.airPodsConversation),
                            isBusy: model.busy,
                            disabled: model.busy || model.spatialWriting
                        ) { option in
                            model.select(option.title, group: .conversation)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: AirPodsControlMetrics.listeningControlHeight, alignment: .top)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: 0)
                .accessibilityHidden(true)
        }
    }

    /// The "unavailable" stand-in an unsupported read leaves behind: a single
    /// disabled capsule in the same shape as a real option, never a Button, so
    /// it cannot be activated. This is what keeps a supported model's group
    /// visible (as "not available") when no media client is playing.
    private func unavailableCapsule(for group: AirPodsSystemControls.Group) -> some View {
        let symbol = group == .spatial ? "person.spatialaudio.stereo.fill" : "person.wave.2.fill"
        let title = Text(localization.string(.airPodsNotAvailable))
            .lineLimit(1)
            .allowsTightening(true)
        // The narrow Conversation Awareness column drops the icon before the
        // word has to shrink or truncate.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Image(nsImage: AirPodsControlSymbols.image(symbol))
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 13, height: 13)
                    .accessibilityHidden(true)
                title
            }
            title.minimumScaleFactor(0.7)
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: AirPodsControlMetrics.listeningTrackHeight)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.07)))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localization.string(.airPodsNotAvailable))
    }
}
