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
    case lockScreen
    case screenSaver
    case phoneCapture
    case cleanScreen
    case cleanKeyboard
    case dockMinimize
    case keyDisplay

    var id: Self { self }

    /// The list order a fresh install starts with: the three timed keep-awake
    /// switches first, then the two mutually exclusive system power modes.
    static let defaultOrder: [QuickActionID] = [
        .keepScreenAwake, .keepSystemAwake, .lidSleepOff, .lowPowerMode, .highPowerMode
    ]

    /// The actions a fresh install checks. `keepSystemAwake` is deliberately
    /// absent: it is a newer local assertion with no legacy counterpart, so it
    /// starts unchecked like the optional system controls below and only
    /// appears once the user asks for it.
    static let defaultEnabledOrder: [QuickActionID] = [
        .keepScreenAwake, .lidSleepOff, .lowPowerMode, .highPowerMode
    ]

    /// Optional system controls. They are visible in the Settings list but
    /// unchecked by default, so an existing panel does not grow new tiles until
    /// the user asks for them.
    static let optionalOrder: [QuickActionID] = [
        .appearanceMode, .nightShift, .lockScreen, .screenSaver,
        .phoneCapture, .cleanScreen, .cleanKeyboard, .dockMinimize, .keyDisplay
    ]

    /// Every registered action in list order: defaults first, then optionals.
    static let catalogOrder: [QuickActionID] = defaultOrder + optionalOrder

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
        case .lockScreen: .quickActionsActionLockScreen
        case .screenSaver: .quickActionsActionScreenSaver
        case .phoneCapture: .personalPhoneCapture
        case .cleanScreen: .personalCleanScreen
        case .cleanKeyboard: .personalCleanKeyboard
        case .dockMinimize: .personalDockMinimizeTitle
        case .keyDisplay: .keyDisplayTitle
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
        case .appearanceMode: .quickActionsActionAppearanceModeShort
        case .nightShift: .quickActionsActionNightShiftShort
        case .lockScreen: .quickActionsActionLockScreenShort
        case .screenSaver: .quickActionsActionScreenSaverShort
        case .phoneCapture: .personalPhoneCapture
        case .cleanScreen: .personalCleanScreen
        case .cleanKeyboard: .personalCleanKeyboard
        case .dockMinimize: .personalDockMinimize
        case .keyDisplay: .keyDisplayTitle
        }
    }

    var descriptionKey: LocalizationKey {
        switch self {
        case .keepScreenAwake: .quickActionsDisplaySleepDescription
        case .keepSystemAwake: .quickActionsActionKeepSystemAwakeDescription
        case .lidSleepOff: .quickActionsLidSleepDescription
        case .lowPowerMode: .quickActionsActionLowPowerModeDescription
        case .highPowerMode: .quickActionsActionHighPowerModeDescription
        case .appearanceMode: .quickActionsActionAppearanceModeDescription
        case .nightShift: .quickActionsActionNightShiftDescription
        case .lockScreen: .quickActionsActionLockScreenDescription
        case .screenSaver: .quickActionsActionScreenSaverDescription
        case .phoneCapture: .personalPhoneCaptureHelp
        case .cleanScreen: .personalCleanScreenHelp
        case .cleanKeyboard: .personalCleanKeyboardHelp
        case .dockMinimize: .personalDockMinimizeHelp
        case .keyDisplay: .keyDisplayHelp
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
        case .nightShift: "moon.stars.fill"
        case .lockScreen: "lock.fill"
        case .screenSaver: "sparkles"
        case .phoneCapture: "camera"
        case .cleanScreen: "display"
        case .cleanKeyboard: "keyboard"
        case .dockMinimize: "dock.rectangle"
        case .keyDisplay: "command"
        }
    }

    var category: QuickActionCategory {
        switch self {
        case .keepScreenAwake, .keepSystemAwake, .lidSleepOff: .keepAwake
        case .lowPowerMode, .highPowerMode: .powerMode
        case .appearanceMode, .nightShift, .lockScreen, .screenSaver, .phoneCapture,
             .cleanScreen, .cleanKeyboard, .dockMinimize, .keyDisplay: .system
        }
    }

    var interaction: QuickActionInteraction {
        switch self {
        case .keepScreenAwake, .keepSystemAwake, .lidSleepOff: .timedToggle
        case .lowPowerMode, .highPowerMode: .exclusivePowerMode
        case .appearanceMode: .appearanceToggle
        case .nightShift, .cleanScreen, .cleanKeyboard, .dockMinimize, .keyDisplay: .instantToggle
        case .lockScreen, .screenSaver, .phoneCapture: .momentaryCommand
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
    /// System light/dark appearance. Left click toggles, right click chooses
    /// Light / Dark / Automatic.
    case appearanceToggle
    /// A plain system switch with no extra options (Night Shift).
    case instantToggle
    /// A one-shot command with no persisted on/off state (lock screen, start
    /// screen saver).
    case momentaryCommand

    /// Whether the tile offers a context menu beyond its primary click.
    var hasContextMenu: Bool {
        switch self {
        case .timedToggle, .appearanceToggle: true
        case .exclusivePowerMode, .instantToggle, .momentaryCommand: false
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
    /// grid does not grow `keepSystemAwake` on its own: that action is opt-in,
    /// like the appearance and session controls. The power-mode entries keep
    /// their old capability-based visibility; the user's capability gates are
    /// applied by the panel, not by this list.
    static func initialList(showsScreen: Bool, showsLid: Bool) -> [QuickActionID] {
        QuickActionID.defaultEnabledOrder.filter { action in
            switch action {
            case .keepScreenAwake: showsScreen
            case .lidSleepOff: showsLid
            default: true
            }
        }
    }

    /// The Settings page's single ordered list: the stored order first, then
    /// any action the stored list has never seen (a newer build's action)
    /// appended in default order. Unknown values and duplicates are dropped.
    static func normalizedOrder(_ rawValues: [String]?) -> [QuickActionID] {
        var order = rawValues.map { sanitized($0) } ?? []
        order += QuickActionID.catalogOrder.filter { !order.contains($0) }
        return order
    }
}
