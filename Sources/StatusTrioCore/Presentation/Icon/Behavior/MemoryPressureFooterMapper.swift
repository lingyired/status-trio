import Foundation

/// Maps the system memory-pressure percentage to the footer dots/arc, keeping
/// the shared three-level colours. The fill is continuous from the percentage
/// (not the old fixed 2/3/4-step mapping); `unknown` or a missing percentage
/// draws an inactive/empty track instead of inventing a level.
enum MemoryPressureFooterMapper {
    static func state(reading: MemoryPressureReading?, now: Date,
                      style: VolumeDisplayStyle, strokeScale: Double,
                      colors: HardwareRingColorConfiguration = HardwareRingColorConfiguration()) -> FooterState {
        let fresh = reading.flatMap { $0.isFresh(at: now) ? $0 : nil }
        return state(level: fresh?.level ?? .unknown, percent: fresh?.percent,
                     style: style, strokeScale: strokeScale, colors: colors)
    }

    /// Continuous fill from the 0–100 pressure percentage. Colour still comes
    /// from the level so the three档 colours stay identical to the top marker.
    static func state(level: MemoryPressureLevel, percent: Int?, style: VolumeDisplayStyle,
                      strokeScale: Double,
                      colors: HardwareRingColorConfiguration = HardwareRingColorConfiguration()) -> FooterState {
        let color = color(for: level, colors: colors).map { rgba in
            rgba.isPrimaryAdaptive ? IconColorRole.primary : IconColorRole.custom(rgba)
        } ?? .inactive
        guard let percent, (0...100).contains(percent) else {
            switch style {
            case .dots: return .dots(DotsState(count: 4, activeCount: 0, color: .inactive,
                                               strokeScale: strokeScale))
            case .arc: return .arc(ArcState(progress: 0, color: .inactive, strokeScale: strokeScale))
            }
        }
        let fraction = Double(percent) / 100
        switch style {
        case .dots:
            let active = Int((fraction * 4).rounded())
            return .dots(DotsState(count: 4, activeCount: active, color: color,
                                   strokeScale: strokeScale))
        case .arc:
            return .arc(ArcState(progress: fraction, color: color, strokeScale: strokeScale))
        }
    }

    /// The configured colour for a pressure level, or `nil` for `unknown`.
    static func color(for level: MemoryPressureLevel,
                      colors: HardwareRingColorConfiguration = HardwareRingColorConfiguration()) -> IconRGBA? {
        switch level {
        case .normal: return colors.memoryPressureNormalColor
        case .warning: return colors.memoryPressureWarningColor
        case .critical: return colors.memoryPressureCriticalColor
        case .unknown: return nil
        }
    }
}
