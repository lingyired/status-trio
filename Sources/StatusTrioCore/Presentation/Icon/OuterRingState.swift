enum RingLayout: Equatable, Hashable, Sendable {
    case standard
    case leftRight
}

enum RingSegmentPosition: Equatable, Hashable, Sendable {
    case left
    case right
}

enum RingGapStyle: Equatable, Hashable, Sendable {
    case closed
    case indicator
    case value
}

/// How a top gap with content treats progress (#205).
enum GapProgressMode: Equatable, Hashable, Sendable {
    /// The historical look: the gap occupies its share of the ring, so progress
    /// falling inside it collapses onto the gap's leading edge.
    case absorbed
    /// The visible arc carries the whole 0–100% scale: the left visible half is
    /// 0–50% and the right visible half is 50–100%, so the gap no longer hides
    /// any progress.
    case split
}

enum RingAccessoryState: Equatable, Hashable, Sendable {
    case symbol(IconSymbolState)
    case text(IconTextState)
}

struct RingSegmentState: Equatable, Hashable, Sendable {
    let progress: Double
    let color: IconColorRole
    let position: RingSegmentPosition?

    init(progress: Double, color: IconColorRole, position: RingSegmentPosition? = nil) {
        self.progress = Self.normalizedProgress(progress)
        self.color = color
        self.position = position
    }

    static func normalizedProgress(_ progress: Double) -> Double {
        guard progress.isFinite else { return 0 }
        return min(1, max(0, progress))
    }
}

struct RingEffectState: Equatable, Hashable, Sendable {
    let pulsesAccessory: Bool
    let tintsAccessory: Bool
}

struct OuterRingState: Equatable, Hashable, Sendable {
    let segments: [RingSegmentState]
    let layout: RingLayout
    let isPartial: Bool
    let gap: RingGapStyle
    let accessory: RingAccessoryState?
    let effect: RingEffectState?
    let strokeScale: Double
    let inactiveColor: IconColorRole
    /// Whether a top gap absorbs progress or the visible arc is split across it.
    let gapProgressMode: GapProgressMode
    /// The outline every path in this ring is drawn as. Defaults to the
    /// historical circle so scenes built before the option existed are
    /// unchanged.
    let shape: IconRingShape

    init(
        segments: [RingSegmentState],
        gap: RingGapStyle,
        layout: RingLayout = .standard,
        isPartial: Bool = false,
        accessory: RingAccessoryState? = nil,
        effect: RingEffectState? = nil,
        strokeScale: Double = 1.25,
        inactiveColor: IconColorRole = .inactive,
        gapProgressMode: GapProgressMode = .absorbed,
        shape: IconRingShape = .circle
    ) {
        self.segments = segments
        self.layout = layout
        self.isPartial = isPartial
        self.gap = gap
        self.accessory = accessory
        self.effect = effect
        self.strokeScale = Self.normalizedStrokeScale(strokeScale)
        self.inactiveColor = inactiveColor
        self.gapProgressMode = gapProgressMode
        self.shape = shape
    }

    /// A copy with the outline replaced. The shape is decided once by the
    /// presentation configuration and applied after any ring mapper, so all
    /// ring sources (battery, AirPods, hardware, plugins) follow it.
    func withShape(_ shape: IconRingShape) -> OuterRingState {
        guard shape != self.shape else { return self }
        return OuterRingState(
            segments: segments,
            gap: gap,
            layout: layout,
            isPartial: isPartial,
            accessory: accessory,
            effect: effect,
            strokeScale: strokeScale,
            inactiveColor: inactiveColor,
            gapProgressMode: gapProgressMode,
            shape: shape
        )
    }

    static func normalizedStrokeScale(_ scale: Double) -> Double {
        guard scale.isFinite else { return 1.25 }
        return min(2.5, max(0.5, scale))
    }
}
