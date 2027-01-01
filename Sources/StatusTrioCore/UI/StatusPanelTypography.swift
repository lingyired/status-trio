import AppKit
import SwiftUI

enum StatusPanelAllTextWeight: String, CaseIterable, Codable, Equatable, Hashable, Sendable, Identifiable {
    case medium
    case semibold
    case bold
    case heavy

    static let defaultWeight: Self = .semibold

    var id: String { rawValue }

    var fontWeight: Font.Weight {
        switch self {
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }

    var stackedTitleWeight: Font.Weight {
        switch self {
        case .medium: return .bold
        case .semibold: return .heavy
        case .bold: return .black
        case .heavy: return .black
        }
    }

    var stackedMediumWeight: Font.Weight {
        switch self {
        case .medium: return .semibold
        case .semibold: return .bold
        case .bold: return .heavy
        case .heavy: return .black
        }
    }

    var promotedSemiboldWeight: Font.Weight {
        switch self {
        case .medium: return .semibold
        case .semibold: return .bold
        case .bold: return .heavy
        case .heavy: return .black
        }
    }

    var sliderLabelNSFontWeight: NSFont.Weight {
        switch self {
        case .medium: return .semibold
        case .semibold: return .bold
        case .bold: return .heavy
        case .heavy: return .black
        }
    }
}

enum StatusPanelTypography {
    static func titleWeight(
        boldTitles: Bool,
        allTextWeight: StatusPanelAllTextWeight?
    ) -> Font.Weight {
        if let allTextWeight {
            return boldTitles ? allTextWeight.stackedTitleWeight : allTextWeight.fontWeight
        }
        return boldTitles ? .semibold : .regular
    }

    static func mediumWeight(
        mediumCaptions: Bool,
        allTextWeight: StatusPanelAllTextWeight?
    ) -> Font.Weight {
        if let allTextWeight {
            return mediumCaptions ? allTextWeight.stackedMediumWeight : allTextWeight.fontWeight
        }
        return mediumCaptions ? .medium : .regular
    }

    static func promotedSemiboldWeight(
        allTextWeight: StatusPanelAllTextWeight?
    ) -> Font.Weight {
        allTextWeight?.promotedSemiboldWeight ?? .semibold
    }

    static func sliderLabelNSFontWeight(
        allTextWeight: StatusPanelAllTextWeight?
    ) -> NSFont.Weight {
        allTextWeight?.sliderLabelNSFontWeight ?? .medium
    }
}

/// When false, the status panel drops every semibold/bold title and value so the
/// user can compare a "no bold" look. Defaults to true (current design).
private struct StatusPanelBoldTextEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

private struct StatusPanelMediumTextEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

private struct StatusPanelAllTextWeightKey: EnvironmentKey {
    static let defaultValue: StatusPanelAllTextWeight? = nil
}

extension EnvironmentValues {
    var statusPanelBoldTextEnabled: Bool {
        get { self[StatusPanelBoldTextEnabledKey.self] }
        set { self[StatusPanelBoldTextEnabledKey.self] = newValue }
    }

    /// When false, medium-weight text also drops to regular (on top of the bold
    /// switch). Lets the user compare a fully flat panel.
    var statusPanelMediumTextEnabled: Bool {
        get { self[StatusPanelMediumTextEnabledKey.self] }
        set { self[StatusPanelMediumTextEnabledKey.self] = newValue }
    }

    var statusPanelAllTextWeight: StatusPanelAllTextWeight? {
        get { self[StatusPanelAllTextWeightKey.self] }
        set { self[StatusPanelAllTextWeightKey.self] = newValue }
    }
}

private struct StatusPanelTitleWeightModifier: ViewModifier {
    let active: Bool
    @Environment(\.statusPanelBoldTextEnabled) private var boldTitles
    @Environment(\.statusPanelAllTextWeight) private var allTextWeight

    func body(content: Content) -> some View {
        content.fontWeight(
            StatusPanelTypography.titleWeight(
                boldTitles: active && boldTitles,
                allTextWeight: allTextWeight
            )
        )
    }
}

private struct StatusPanelMediumWeightModifier: ViewModifier {
    @Environment(\.statusPanelMediumTextEnabled) private var mediumCaptions
    @Environment(\.statusPanelAllTextWeight) private var allTextWeight

    func body(content: Content) -> some View {
        content.fontWeight(
            StatusPanelTypography.mediumWeight(
                mediumCaptions: mediumCaptions,
                allTextWeight: allTextWeight
            )
        )
    }
}

private struct StatusPanelSemiboldWeightModifier: ViewModifier {
    @Environment(\.statusPanelAllTextWeight) private var allTextWeight

    func body(content: Content) -> some View {
        content.fontWeight(StatusPanelTypography.promotedSemiboldWeight(allTextWeight: allTextWeight))
    }
}

extension View {
    func statusPanelTitleWeight(active: Bool = true) -> some View {
        modifier(StatusPanelTitleWeightModifier(active: active))
    }

    func statusPanelMediumWeight() -> some View {
        modifier(StatusPanelMediumWeightModifier())
    }

    func statusPanelSemiboldWeight() -> some View {
        modifier(StatusPanelSemiboldWeightModifier())
    }
}
