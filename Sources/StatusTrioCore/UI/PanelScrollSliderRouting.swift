import Foundation

/// What a wheel event over a registered panel level slider should do.
enum PanelScrollSliderDecision: Equatable {
    /// The wheel changes the level of the slider under the pointer.
    case adjust(PanelLevelScrollTarget)
    /// Leave the event to the panel's scroll view instead of changing a level.
    case scrollPanel
    /// The pointer is not over a level slider; later routing applies.
    case notOverSlider
}

/// Decides whether the wheel over a panel level slider (volume, brightness,
/// audio input) adjusts that slider or scrolls the panel.
///
/// A long panel often puts a slider under the pointer while the user scrolls to
/// reach content below it. Turning the preference off makes the wheel scroll
/// the panel there, so the level cannot change by accident (issue #417).
@MainActor
enum PanelScrollSliderRouting {
    static func decision(
        target: PanelLevelScrollTarget?,
        wheelAdjustsSliders: Bool
    ) -> PanelScrollSliderDecision {
        guard let target else { return .notOverSlider }
        return wheelAdjustsSliders ? .adjust(target) : .scrollPanel
    }
}
