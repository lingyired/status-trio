import Foundation

/// A stable identifier for one control in the status panel's Quick Actions grid.
///
/// The raw value is persisted (`SettingsStore.quickActionIDs`) and written by
/// the one-time migration from the old keep-awake switches, so renaming a case
/// needs a migration. Everything the panel, the Settings page and the tests need
/// to describe an action lives here; the executable behaviour stays with the
/// owning controller (`SleepControlController`,
/// `LowPowerModeController`, `HighPowerModeController`).
enum QuickActionID: String, CaseIterable, Identifiable, Codable, Sendable {
    case keepScreenAwake
    case keepSystemAwake
    case lidSleepOff
    case lowPowerMode
    case highPowerMode
    case appearanceMode
    case nightShift
    case focusMode

    var id: Self { self }

    /// System settings without third-party public write APIs are dispatched
    /// through user-created macOS Shortcuts.
    static let shortcutActions: [QuickActionID] = [
        .appearanceMode, .nightShift, .focusMode
    ]

    /// Catalog includes optional actions without enabling them by default.
    static let catalogOrder: [QuickActionID] = defaultOrder + shortcutActions

    var shortcutName: String? {
        switch self {
        case .appearanceMode: "Status Trio Appearance"
        case .nightShift: "Status Trio Night Shift"
        case .focusMode: "Status Trio Focus"
        default: nil
        }
    }

    /// The order a fresh install starts with: the three timed keep-awake
    /// switches first, then the two mutually exclusive system power modes.
    static let defaultOrder: [QuickActionID] = [
        .keepScreenAwake, .keepSystemAwake, .lidSleepOff, .lowPowerMode, .highPowerMode
    ]

    /// The full name, used by Settings, tooltips and accessibility labels.
    var titleKey: LocalizationKey {
        switch self {
        case .keepScreenAwake: .quickActionsActionKeepScreenAwake
        case .keepSystemAwake: .quickActionsActionKeepSystemAwake
        case .lidSleepOff: .quickActionsActionLidSleepOff
        case .lowPowerMode: .quickActionsActionLowPowerMode
        case .highPowerMode: .quickActionsActionHighPowerMode
        case .appearanceMode: .quickActionsActionAppearanceMode
        case .nightShift: .quickActionsActionNightShift
        case .focusMode: .quickActionsActionFocusMode
        }
    }

    /// The compact name drawn inside a square tile, where the full name wraps.
    var shortTitleKey: LocalizationKey {
        switch self {
        case .keepScreenAwake: .quickActionsActionKeepScreenAwakeShort
        case .keepSystemAwake: .quickActionsActionKeepSystemAwakeShort
        case .lidSleepOff: .quickActionsActionLidSleepOffShort
        case .lowPowerMode: .quickActionsActionLowPowerModeShort
        case .highPowerMode: .quickActionsActionHighPowerModeShort
        case .appearanceMode: .quickActionsActionAppearanceMode
        case .nightShift: .quickActionsActionNightShift
        case .focusMode: .quickActionsActionFocusMode
        }
    }

    var descriptionKey: LocalizationKey {
        switch self {
        case .keepScreenAwake: .quickActionsDisplaySleepDescription
        case .keepSystemAwake: .quickActionsActionKeepSystemAwakeDescription
        case .lidSleepOff: .quickActionsLidSleepDescription
        case .lowPowerMode: .quickActionsActionLowPowerModeDescription
        case .highPowerMode: .quickActionsActionHighPowerModeDescription
        case .appearanceMode, .nightShift, .focusMode: .quickActionsShortcutDescription
        }
    }

    /// SF Symbol drawn in the tile. Every symbol exists on macOS 13.
    var symbolName: String {
        switch self {
        case .keepScreenAwake: "lightbulb.fill"
        case .keepSystemAwake: "desktopcomputer"
        case .lidSleepOff: "moon.zzz.fill"
        case .lowPowerMode: "leaf.fill"
        case .highPowerMode: "bolt.batteryblock.fill"
        case .appearanceMode: "circle.lefthalf.filled"
        case .nightShift: "sun.horizon.fill"
        case .focusMode: "moon.stars.fill"
        }
    }

    var category: QuickActionCategory {
        switch self {
        case .keepScreenAwake, .keepSystemAwake, .lidSleepOff: .keepAwake
        case .lowPowerMode, .highPowerMode: .powerMode
        case .appearanceMode, .nightShift, .focusMode: .system
        }
    }

    var interaction: QuickActionInteraction {
        switch self {
        case .keepScreenAwake, .keepSystemAwake, .lidSleepOff: .timedToggle
        case .lowPowerMode, .highPowerMode: .exclusivePowerMode
        case .appearanceMode, .nightShift, .focusMode: .shortcutCommand
        }
    }

    /// Timed keep-awake actions share `SleepTimerDuration`, so they share one
    /// context menu and one countdown presentation.
    var isTimed: Bool { interaction == .timedToggle }

    /// The two power modes are mutually exclusive states of one system switch;
    /// the grid still shows them as two independent tiles.
    var powerModeSelection: PowerModeSelection? {
        switch self {
        case .lowPowerMode: .low
        case .highPowerMode: .high
        default: nil
        }
    }
}

/// The groups the Settings page uses to organize the action library. The panel
/// itself draws one undivided grid.
enum QuickActionCategory: String, CaseIterable, Identifiable, Sendable {
    case keepAwake
    case powerMode
    case system

    var id: Self { self }

    var titleKey: LocalizationKey {
        switch self {
        case .keepAwake: .quickActionsCategoryKeepAwake
        case .powerMode: .quickActionsCategoryPowerMode
        case .system: .quickActionsCategorySystem
        }
    }

    var symbolName: String {
        switch self {
        case .keepAwake: "moon.zzz.fill"
        case .powerMode: SymbolFallback.name("battery.100percent", "battery.100")
        case .system: "switch.2"
        }
    }

    var actions: [QuickActionID] {
        QuickActionID.catalogOrder.filter { $0.category == self }
    }
}

enum QuickActionInteraction: Equatable, Sendable {
    /// A local or helper-backed switch with a selectable duration. Left click
    /// toggles, right click opens the duration menu.
    case timedToggle
    /// One selection of the system's mutually exclusive Power Mode switch.
    /// Left click selects, clicking the selected mode returns to Automatic.
    case exclusivePowerMode
    /// Runs a user-created macOS Shortcut; it may provide its own chooser UI.
    case shortcutCommand

    /// Whether the tile offers a context menu beyond its primary click.
    var hasContextMenu: Bool {
        switch self {
        case .timedToggle, .shortcutCommand: true
        case .exclusivePowerMode: false
        }
    }
}

/// Pure configuration helpers shared by the store and its migration tests.
enum QuickActionConfiguration {
    /// Drop unknown raw values, duplicates and any non-enumerated identifier
    /// while preserving the stored order.
    static func sanitized(_ rawValues: [String]) -> [QuickActionID] {
        var seen = Set<QuickActionID>()
        var result: [QuickActionID] = []
        for rawValue in rawValues {
            guard let action = QuickActionID(rawValue: rawValue),
                  seen.insert(action).inserted else { continue }
            result.append(action)
        }
        return result
    }

    /// The list a first launch after this feature ships starts with.
    ///
    /// It honours the two legacy keep-awake visibility switches so an existing
    /// installation keeps showing exactly the controls it showed before. The
    /// power-mode entries keep their old capability-based visibility; the
    /// user's capability gates are applied by the panel, not by this list.
    static func initialList(showsScreen: Bool, showsLid: Bool) -> [QuickActionID] {
        QuickActionID.defaultOrder.filter { action in
            switch action {
            case .keepScreenAwake: showsScreen
            case .lidSleepOff: showsLid
            default: true
            }
        }
    }

    /// Insert a newly enabled action at its default-order position among the
    /// already enabled actions, so re-enabling does not silently push a tile to
    /// the end after the user has arranged the grid.
    static func inserting(_ action: QuickActionID, into enabled: [QuickActionID]) -> [QuickActionID] {
        guard !enabled.contains(action) else { return enabled }
        guard let defaultIndex = QuickActionID.catalogOrder.firstIndex(of: action) else {
            return enabled + [action]
        }
        var result = enabled
        let insertion = result.firstIndex { existing in
            guard let existingIndex = QuickActionID.catalogOrder.firstIndex(of: existing) else {
                return true
            }
            return existingIndex > defaultIndex
        } ?? result.endIndex
        result.insert(action, at: insertion)
        return result
    }
}
