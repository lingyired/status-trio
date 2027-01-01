import Foundation

/// How the scroll wheel activates adjustment on a panel level slider when
/// `popupPanelScrollWheelAdjustsSliders` is enabled.
enum PopupSliderScrollTrigger: String, CaseIterable, Identifiable, Sendable {
    /// Rolling the wheel directly while hovering over a slider adjusts it.
    case hover
    /// Clicking an unselected slider adjusts its value normally and selects it
    /// so the scroll wheel can fine-tune it afterward.
    case clickToSelectAndAdjust
    /// First click on an unselected slider selects it without changing its
    /// value; rolling the wheel or dragging afterward adjusts it.
    case clickToSelectOnly

    var id: String { rawValue }

    var requiresClickToSelect: Bool {
        self != .hover
    }
}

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
        wheelAdjustsSliders: Bool,
        trigger: PopupSliderScrollTrigger = .hover,
        selectedTarget: PanelLevelScrollTarget? = nil
    ) -> PanelScrollSliderDecision {
        guard let target else { return .notOverSlider }
        guard wheelAdjustsSliders else { return .scrollPanel }
        switch trigger {
        case .hover:
            return .adjust(target)
        case .clickToSelectAndAdjust, .clickToSelectOnly:
            return selectedTarget == target ? .adjust(target) : .scrollPanel
        }
    }
}
