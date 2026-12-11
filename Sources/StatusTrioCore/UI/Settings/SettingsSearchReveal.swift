import Foundation
import SwiftUI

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
    var token: Int

    static func == (lhs: SettingsSearchRevealRequest, rhs: SettingsSearchRevealRequest) -> Bool {
        lhs.target == rhs.target && lhs.token == rhs.token
    }
}

/// Window-local model that owns the reveal request. The view reads the current
/// request into the environment; the detail pages only observe that value.
@MainActor
final class SettingsSearchReveal: ObservableObject {
    @Published private(set) var current = SettingsSearchRevealRequest(target: nil, token: 0)

    func post(_ target: String?) {
        let nextToken = current.token &+ 1
        current = SettingsSearchRevealRequest(target: target, token: nextToken)
    }

    func clear() {
        let nextToken = current.token &+ 1
        current = SettingsSearchRevealRequest(target: nil, token: nextToken)
    }
}

private struct SettingsSearchRevealKey: EnvironmentKey {
    /// `nil` outside the Settings window (previews, tests): pages simply do not
    /// scroll, so `SettingsPage` never requires callers to inject the model.
    static let defaultValue = SettingsSearchRevealRequest(target: nil, token: 0)
}

extension EnvironmentValues {
    var settingsSearchReveal: SettingsSearchRevealRequest {
        get { self[SettingsSearchRevealKey.self] }
        set { self[SettingsSearchRevealKey.self] = newValue }
    }
}