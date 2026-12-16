import Foundation
import SwiftUI

/// Stable search-reveal anchors for the App Icon page.
///
/// The anchors are shared by the search index and the controls that own them so
/// a renamed row cannot silently break the sidebar search.
enum SettingsRevealAnchor {
    static let appIconRingContent = "appIcon.ringContent"
    static let appIconChargingEffects = "appIcon.chargingEffects"
    static let appIconChargingEffectsMenuBar = "appIcon.chargingEffects.menuBar"
    static let appIconChargingEffectsDock = "appIcon.chargingEffects.dock"
    static let appIconChargingEffectsBoltHeartbeat = "appIcon.chargingEffects.boltHeartbeat"
}

/// A main-icon-only search destination.
///
/// Ring instances do not own the main icon's shared appearance controls, so a
/// search match for those rows must select the main icon before scrolling.
/// `anchor` names the control when the main icon shows system battery;
/// `sourceAnchor` names the outer-ring source selector that hides the control
/// for every other source. The search never changes the source on the user's
/// behalf.
struct SettingsMainIconTarget: Equatable, Sendable {
    let segment: String
    let anchor: String
    let sourceAnchor: String

    func resolvedAnchor(for outerRingContent: OuterRingContent) -> String {
        outerRingContent == .systemBattery ? anchor : sourceAnchor
    }
}

/// A scroll-to-anchor request produced by the sidebar search.
///
/// The sidebar search entry maps to a concrete page row (for example
/// `battery.group.powerModes` or `appIcon.segment.ring`). Selecting a result
/// publishes a new request; pages observe it and scroll to the anchor.
///
/// A value type travelling through `EnvironmentValues`: `token` increments on
/// every request, so pages can react even when the target does not change.
struct SettingsSearchRevealRequest: Equatable, Sendable {
    var target: String?
    /// Set when the matched row belongs to the main icon only. The App Icon
    /// page must select the main icon and its segment before scrolling.
    var mainIcon: SettingsMainIconTarget?
    var token: Int

    static func == (lhs: SettingsSearchRevealRequest, rhs: SettingsSearchRevealRequest) -> Bool {
        lhs.target == rhs.target
            && lhs.mainIcon == rhs.mainIcon
            && lhs.token == rhs.token
    }
}

/// Window-local model that owns the reveal request. The view reads the current
/// request into the environment; the detail pages only observe that value.
@MainActor
final class SettingsSearchReveal: ObservableObject {
    @Published private(set) var current = SettingsSearchRevealRequest(
        target: nil,
        mainIcon: nil,
        token: 0
    )

    func post(_ target: String?, mainIcon: SettingsMainIconTarget? = nil) {
        let nextToken = current.token &+ 1
        current = SettingsSearchRevealRequest(
            target: target,
            mainIcon: mainIcon,
            token: nextToken
        )
    }

    func clear() {
        let nextToken = current.token &+ 1
        current = SettingsSearchRevealRequest(
            target: nil,
            mainIcon: nil,
            token: nextToken
        )
    }
}

private struct SettingsSearchRevealKey: EnvironmentKey {
    /// `nil` outside the Settings window (previews, tests): pages simply do not
    /// scroll, so `SettingsPage` never requires callers to inject the model.
    static let defaultValue = SettingsSearchRevealRequest(
        target: nil,
        mainIcon: nil,
        token: 0
    )
}

extension EnvironmentValues {
    var settingsSearchReveal: SettingsSearchRevealRequest {
        get { self[SettingsSearchRevealKey.self] }
        set { self[SettingsSearchRevealKey.self] = newValue }
    }
}
