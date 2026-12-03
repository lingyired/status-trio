import SwiftUI

/// Shared metrics for the compact AirPods capsule controls. The capsule height is
/// fixed so a shrunken (long-language) label never changes the pill's height, and
/// the Adaptive strength bar matches it exactly.
enum AirPodsControlMetrics {
    static let capsuleHeight: CGFloat = 20
    /// The listening-mode track: one rounded bar holding every mode's icon, with
    /// the selection drawn as a sliding pill inset inside it.
    static let listeningTrackHeight: CGFloat = 28
    static let listeningPillInset: CGFloat = 2
    static let listeningIconSize: CGFloat = 16
    /// The mode names sit under the track. The row height is fixed so a long
    /// (scaled-down) label never changes the control's height.
    static let listeningLabelHeight: CGFloat = 15
    static let listeningLabelSpacing: CGFloat = 3
    /// The Adaptive strength knob that replaces the pill while the Adaptive
    /// segment is open as a slider, and how much it lifts while dragged.
    static let adaptiveKnobWidth: CGFloat = 40
    static let adaptiveKnobDragScale: CGFloat = 1.22
    /// Total height of the listening-mode control; the discovery placeholder
    /// reserves exactly this much.
    static var listeningControlHeight: CGFloat {
        listeningTrackHeight + listeningLabelSpacing + listeningLabelHeight
    }
}

/// The listening-mode quick switch: one track with a segment per supported mode,
/// the mode names underneath, and an accent pill that slides to the chosen segment
/// with a springy, elastic motion.
///
/// When Adaptive is the confirmed mode and the row has an Adaptive strength model,
/// the Adaptive segment opens up into a strength slider inside the same track: the
/// other segments narrow, the pill gives way to a Liquid Glass knob, and the knob
/// lifts while it is dragged. There is no separate strength bar any more.
///
/// Mode selection is a pure function of the `BluetoothListeningModePresentation` the
/// controller publishes — it never reads a device or calls CoreAudio. The strength
/// slider only talks to the row's `AirPodsSystemControlsModel`, which still opens
/// the AACP channel only when the user moves the knob (#323).
///
/// The pill moves to a tapped mode as soon as the write starts, so the tap reads as
/// answered; if the read-back settles elsewhere (a failure) the pill springs back to
/// the observed mode. Selection is carried by the `.isSelected` trait as well as
/// the pill, so it is never colour alone, and Reduce Motion moves the pill without
/// the slide.
struct BluetoothListeningModeControl: View {
    let presentation: BluetoothListeningModePresentation
    let onSelect: (BluetoothListeningMode) -> Void
    /// The row's Adaptive strength model, when the Adaptive segment may open as a
    /// slider. `nil` keeps Adaptive a plain segment.
    var adaptiveModel: AirPodsSystemControlsModel? = nil

    @EnvironmentObject private var localization: Localization
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @Environment(\.colorScheme) private var colorScheme

    init(
        presentation: BluetoothListeningModePresentation,
        onSelect: @escaping (BluetoothListeningMode) -> Void,
        adaptiveModel: AirPodsSystemControlsModel? = nil
    ) {
        self.presentation = presentation
        self.onSelect = onSelect
        self.adaptiveModel = adaptiveModel
    }

    var body: some View {
        let modes = presentation.availableModes
        let sliderIndex = Self.sliderIndex(in: presentation, hasAdaptiveModel: adaptiveModel != nil)
        let span = Self.pillSpan(in: presentation, sliderIndex: sliderIndex)
        let trackHeight = AirPodsControlMetrics.listeningTrackHeight

        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.07))
                    .frame(width: width, height: trackHeight)

                // Hidden while the Adaptive slider is open: its knob takes over.
                ElasticPill(span: span, isHidden: sliderIndex != nil)
                    .frame(width: width, height: trackHeight)

                HStack(spacing: 0) {
                    ForEach(Array(modes.enumerated()), id: \.element) { index, mode in
                        segment(mode, hidesIcon: index == sliderIndex)
                            .frame(width: width * Self.share(of: index, count: modes.count, sliderIndex: sliderIndex))
                    }
                }

                if let adaptiveModel, let adaptiveIndex = modes.firstIndex(of: .adaptive) {
                    // Laid out at the Adaptive segment's bounds at all times so it
                    // grows with the segment instead of popping in at full size.
                    let bounds = Self.segmentBounds(of: adaptiveIndex, count: modes.count, sliderIndex: sliderIndex)
                    ListeningAdaptiveSliderLayer(model: adaptiveModel, isActive: sliderIndex != nil)
                        .frame(width: width * (bounds.upper - bounds.lower), height: trackHeight)
                        .offset(x: width * bounds.lower)
                }
            }
        }
        .frame(height: AirPodsControlMetrics.listeningControlHeight)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78), value: sliderIndex)
        .overlay(alignment: .topTrailing) {
            if presentation.isFailed {
                failureMark.offset(x: 4, y: -4)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localization.string(.bluetoothListeningModeGroup))
    }

    @ViewBuilder
    private func segment(_ mode: BluetoothListeningMode, hidesIcon: Bool) -> some View {
        let isSelected = presentation.selectedMode == mode
        // A re-tap of the selected segment asks the device to turn off. On a row
        // without an explicit "off" segment the spinner for that request belongs
        // on the selected segment, not a phantom "off" button.
        let isTurningOff = isSelected && presentation.isChanging(to: .off)
        let isTarget = presentation.isChanging(to: mode) || isTurningOff
        // Only a change in flight locks the group: the write is per device, so
        // tapping a second segment while the first is settling would stack a
        // request the controller already refuses. The selected segment stays
        // enabled — a re-tap requests `off`, turning the active mode back off —
        // so it never renders with SwiftUI's dimmed disabled opacity.
        let isDisabled = presentation.isChanging

        Button {
            onSelect(mode)
        } label: {
            VStack(spacing: AirPodsControlMetrics.listeningLabelSpacing) {
                // The busy spinner takes over the icon slot instead of sitting
                // beside it, so tapping a segment never moves anything. While the
                // segment is open as the Adaptive slider, the knob carries the icon.
                Group {
                    if isTarget {
                        busyMark
                    } else {
                        icon(for: mode)
                    }
                }
                .frame(
                    width: AirPodsControlMetrics.listeningIconSize,
                    height: AirPodsControlMetrics.listeningIconSize
                )
                .opacity(hidesIcon ? 0 : 1)
                .frame(maxWidth: .infinity)
                .frame(height: AirPodsControlMetrics.listeningTrackHeight)

                Text(localization.string(mode.titleKey))
                    .font(.caption.weight(panelBoldText ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .allowsTightening(true)
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity)
                    .frame(height: AirPodsControlMetrics.listeningLabelHeight)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(localization.string(mode.titleKey))
        // VoiceOver says "selected" from the trait, so the highlight is not carried
        // by colour alone.
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Control Center's private listening-mode artwork. "Off" is the closed
    /// person with dimmed waves, the same artwork Control Center draws for it.
    @ViewBuilder
    private func icon(for mode: BluetoothListeningMode) -> some View {
        if mode == .off {
            Image(nsImage: AirPodsControlSymbols.offImage("person.closed.fill", dark: colorScheme == .dark))
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .accessibilityHidden(true)
        } else {
            Image(nsImage: AirPodsControlSymbols.image(Self.symbol(for: mode)))
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                .accessibilityHidden(true)
        }
    }

    /// The segment the pill marks: the in-flight target as soon as a write
    /// starts, otherwise the confirmed mode. A turn-off request for a row with
    /// no "off" segment has nowhere to go, so the pill fades instead.
    static func highlightIndex(in presentation: BluetoothListeningModePresentation) -> Int? {
        let modes = presentation.availableModes
        if case .changing(let target) = presentation.actionState {
            return modes.firstIndex(of: target)
        }
        return presentation.selectedMode.flatMap { modes.firstIndex(of: $0) }
    }

    /// The Adaptive segment's index while it is open as the strength slider: only
    /// once Adaptive is the confirmed mode, nothing is in flight, and the row has
    /// a strength model to drive.
    static func sliderIndex(
        in presentation: BluetoothListeningModePresentation,
        hasAdaptiveModel: Bool
    ) -> Int? {
        guard hasAdaptiveModel,
              presentation.selectedMode == .adaptive,
              !presentation.isChanging else { return nil }
        return presentation.availableModes.firstIndex(of: .adaptive)
    }

    /// The share of the track the open slider takes; the remaining segments split
    /// the rest evenly and keep room for their icon and label.
    static func sliderShare(count: Int) -> CGFloat {
        switch count {
        case ...2: return 0.64
        case 3: return 0.56
        default: return 0.5
        }
    }

    static func share(of index: Int, count: Int, sliderIndex: Int?) -> CGFloat {
        guard count > 0 else { return 0 }
        guard let sliderIndex, count > 1 else { return 1 / CGFloat(count) }
        let open = sliderShare(count: count)
        return index == sliderIndex ? open : (1 - open) / CGFloat(count - 1)
    }

    static func segmentBounds(of index: Int, count: Int, sliderIndex: Int?) -> ListeningPillSpan {
        let lower = (0..<index).reduce(CGFloat(0)) { $0 + share(of: $1, count: count, sliderIndex: sliderIndex) }
        return ListeningPillSpan(lower: lower, upper: lower + share(of: index, count: count, sliderIndex: sliderIndex))
    }

    static func pillSpan(
        in presentation: BluetoothListeningModePresentation,
        sliderIndex: Int?
    ) -> ListeningPillSpan? {
        highlightIndex(in: presentation).map {
            segmentBounds(of: $0, count: presentation.availableModes.count, sliderIndex: sliderIndex)
        }
    }

    /// A failed switch is marked on the control without a word stealing the row's
    /// space: a small warning badge on the track, with the reason as its label.
    /// The failure clears itself shortly after, per the controller.
    private var failureMark: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.caption2)
            .foregroundStyle(.red)
            .accessibilityLabel(localization.string(.bluetoothListeningModeChangeFailed))
    }

    /// The in-flight marker on the segment the user tapped. It animates normally,
    /// but honours the system's Reduce Motion with a static dot so a change is
    /// still marked busy without spinning.
    @ViewBuilder
    private var busyMark: some View {
        if reduceMotion {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 5, height: 5)
        } else {
            ProgressView()
                .controlSize(.mini)
                .progressViewStyle(.circular)
        }
    }

    static func symbol(for mode: BluetoothListeningMode) -> String {
        switch mode {
        case .transparency: return "person.open.fill"
        case .adaptive: return "person.and.sparkles.fill"
        case .noiseCancellation: return "person.closed.fill"
        case .off: return "person.closed.fill"
        }
    }
}

/// The accent pill that marks the selected segment of a track and slides to a
/// new one with an elastic spring.
///
/// It is the intersection of two half-open bars, each owning one edge, so each
/// edge is its own animatable value with its own spring: the edge facing the
/// destination leads and the far edge lags, which stretches the pill while it
/// travels and lets it snap back into shape, with a slight overshoot, on
/// arrival. A pill that reappears snaps into place instead of sliding in from
/// wherever it was last seen, and Reduce Motion moves it without the slide.
struct ElasticPill: View {
    /// The segment to mark, or `nil` to fade the pill out.
    let span: ListeningPillSpan?
    var isHidden = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var leadingEdge: CGFloat
    @State private var trailingEdge: CGFloat
    @State private var leadingAnimation: Animation?
    @State private var trailingAnimation: Animation?
    @State private var wasVisible: Bool

    init(span: ListeningPillSpan?, isHidden: Bool = false) {
        self.span = span
        self.isHidden = isHidden
        _leadingEdge = State(initialValue: span?.lower ?? 0)
        _trailingEdge = State(initialValue: span?.upper ?? 0)
        _wasVisible = State(initialValue: span != nil)
    }

    /// The pill's accent, shared with controls that mark "on" the same way.
    static func fill(_ colorScheme: ColorScheme) -> Color {
        Color.accentColor.opacity(colorScheme == .dark ? 0.75 : 0.62)
    }

    var body: some View {
        let inset = AirPodsControlMetrics.listeningPillInset
        let hidden = span == nil || isHidden
        ListeningPillEdge(edge: trailingEdge, side: .trailing, inset: inset)
            .fill(Self.fill(colorScheme))
            .animation(trailingAnimation, value: trailingEdge)
            .mask(
                ListeningPillEdge(edge: leadingEdge, side: .leading, inset: inset)
                    .fill(Color.black)
                    .animation(leadingAnimation, value: leadingEdge)
            )
            .opacity(hidden ? 0 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hidden)
            .onChange(of: span) { newSpan in
                defer { wasVisible = newSpan != nil }
                guard let newSpan else { return }
                move(to: newSpan, animated: wasVisible)
            }
            .accessibilityHidden(true)
    }

    private func move(to span: ListeningPillSpan, animated: Bool) {
        guard span.lower != leadingEdge || span.upper != trailingEdge else { return }
        if reduceMotion || !animated {
            leadingAnimation = nil
            trailingAnimation = nil
        } else {
            let lead = Animation.spring(response: 0.30, dampingFraction: 0.66)
            let follow = Animation.spring(response: 0.44, dampingFraction: 0.78)
            let movingTowardTrailing = span.lower + span.upper > leadingEdge + trailingEdge
            leadingAnimation = movingTowardTrailing ? follow : lead
            trailingAnimation = movingTowardTrailing ? lead : follow
        }
        leadingEdge = span.lower
        trailingEdge = span.upper
    }
}

/// A stretch of the track, as fractions of its width.
struct ListeningPillSpan: Equatable {
    var lower: CGFloat
    var upper: CGFloat

    /// Segment `index` of `count` equal segments.
    static func segment(_ index: Int, of count: Int) -> ListeningPillSpan {
        let width = 1 / CGFloat(max(count, 1))
        return ListeningPillSpan(lower: CGFloat(index) * width, upper: CGFloat(index + 1) * width)
    }
}

/// The Adaptive segment opened up as a strength slider: a recessed groove with
/// the less/more marks at its ends and a Liquid Glass knob that lifts while it
/// is dragged.
///
/// The visible knob is SwiftUI; a transparent native `NSSlider` on top owns the
/// pointer, keyboard, scroll wheel and VoiceOver adjustment with the same 10%
/// steps the old strength bar had. The knob follows the drag live, and the value
/// is written once, on release — keyboard, scroll and accessibility steps write
/// immediately. Nothing is read or written until the user moves it, so a passive
/// panel open never touches the Bluetooth control plane (#323).
private struct ListeningAdaptiveSliderLayer: View {
    @ObservedObject var model: AirPodsSystemControlsModel
    let isActive: Bool

    @EnvironmentObject private var localization: Localization
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var draft: Double
    @State private var isDragging = false

    init(model: AirPodsSystemControlsModel, isActive: Bool) {
        self.model = model
        self.isActive = isActive
        // Start on the last confirmed strength so the knob is drawn in place on
        // its first frame; with nothing confirmed yet it rests mid-way.
        _draft = State(initialValue: Double(model.snapshot.adaptive ?? 50))
    }

    var body: some View {
        GeometryReader { proxy in
            let inset = AirPodsControlMetrics.listeningPillInset
            let groove = CGRect(
                x: inset, y: inset,
                width: max(proxy.size.width - inset * 2, 0),
                height: max(proxy.size.height - inset * 2, 0)
            )
            let knobWidth = min(AirPodsControlMetrics.adaptiveKnobWidth, groove.width)
            let travel = max(groove.width - knobWidth, 0)

            ZStack(alignment: .topLeading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.09))
                    .frame(width: groove.width, height: groove.height)
                    .offset(x: groove.minX, y: groove.minY)

                HStack(spacing: 0) {
                    Image(systemName: "circle.dotted")
                    Spacer(minLength: 0)
                    Image(systemName: "circle")
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, 9)
                .frame(width: groove.width, height: groove.height)
                .offset(x: groove.minX, y: groove.minY)
                .accessibilityHidden(true)

                ListeningAdaptiveKnob()
                    .frame(width: knobWidth, height: groove.height)
                    .scaleEffect(isDragging ? AirPodsControlMetrics.adaptiveKnobDragScale : 1)
                    .offset(x: groove.minX + travel * CGFloat(draft / 100), y: groove.minY)
                    .accessibilityHidden(true)

                AirPodsAdaptiveTrackSlider(
                    value: $draft,
                    label: localization.string(.airPodsAdaptive),
                    knobWidth: knobWidth,
                    onTrackingChange: { tracking in isDragging = tracking },
                    onCommit: { value in commit(value) }
                )
                .frame(width: groove.width, height: groove.height)
                .offset(x: groove.minX, y: groove.minY)
                // Only the input layer is disabled while a write or read is in
                // flight. Disabling the whole layer would also reach the glass
                // knob, which drops its accent tint and turns clear when disabled.
                .disabled(!isActive || model.busy || model.spatialWriting)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.72), value: draft)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.6), value: isDragging)
        .opacity(isActive ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isActive)
        .allowsHitTesting(isActive)
        .accessibilityHidden(!isActive)
        .onAppear { if let value = model.snapshot.adaptive { draft = Double(value) } }
        .onChange(of: model.snapshot.adaptive) { value in
            if let value, !isDragging { draft = Double(value) }
        }
    }

    private func commit(_ value: Int) {
        if let current = model.snapshot.adaptive, value == current { return }
        model.setAdaptive(value)
    }
}

/// The Adaptive strength knob: Liquid Glass tinted with the accent on macOS 26+,
/// a glossy accent capsule before that, carrying the Adaptive artwork.
private struct ListeningAdaptiveKnob: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        surface
            .overlay {
                Image(nsImage: AirPodsControlSymbols.image(BluetoothListeningModeControl.symbol(for: .adaptive)))
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                    .frame(
                        width: AirPodsControlMetrics.listeningIconSize,
                        height: AirPodsControlMetrics.listeningIconSize
                    )
            }
    }

    @ViewBuilder
    private var surface: some View {
        if #available(macOS 26.0, *) {
            Capsule(style: .continuous)
                .fill(.clear)
                // Not `.interactive()`: the native slider above owns the pointer,
                // and the knob's lift while dragging is drawn by the layer, so the
                // tint stays the same in every state.
                .glassEffect(
                    .regular.tint(Color.accentColor.opacity(colorScheme == .dark ? 0.7 : 0.6)),
                    in: Capsule(style: .continuous)
                )
        } else {
            Capsule(style: .continuous)
                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.8 : 0.68))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.18), radius: 2, y: 1)
        }
    }
}

/// One half of the sliding pill: a bar rounded on the `side` it owns, open far
/// past the other side. Two of them intersected (one as a mask) make the pill,
/// and because each carries a single animatable edge, the two edges can follow
/// different springs. The edge is a fraction of the width, so a width change
/// re-lays the pill out without animating it.
private struct ListeningPillEdge: Shape {
    enum Side { case leading, trailing }

    var edge: CGFloat
    let side: Side
    let inset: CGFloat

    var animatableData: CGFloat {
        get { edge }
        set { edge = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let bar = rect.insetBy(dx: 0, dy: inset)
        let radius = bar.height / 2
        // Far enough past the track that the open end's rounding is never seen,
        // even while a spring overshoots.
        let reach = rect.width
        let frame: CGRect
        switch side {
        case .leading:
            let x = rect.minX + edge * rect.width + inset
            let maxX = rect.maxX + reach
            frame = CGRect(x: x, y: bar.minY, width: max(maxX - x, radius * 2), height: bar.height)
        case .trailing:
            let x = rect.minX + edge * rect.width - inset
            let minX = rect.minX - reach
            frame = CGRect(x: minX, y: bar.minY, width: max(x - minX, radius * 2), height: bar.height)
        }
        return Path(roundedRect: frame, cornerRadius: radius, style: .continuous)
    }
}
