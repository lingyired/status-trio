import AppKit

/// Why a quick-action tile cannot act right now. The short text fits inside a
/// square tile; the full sentence stays in the tooltip and in Settings.
enum QuickActionUnavailableReason: Equatable, Sendable {
    case requiresPower
    case helperUnavailable
    case helperNeedsUpdate
    case unsupported
    /// Another app already holds the system state (only the lid toggle can hit
    /// this). It is guidance, not a block: the tile can still be clicked.
    case externalOwner

    var shortKey: LocalizationKey {
        switch self {
        case .requiresPower: .quickActionsTileRequiresPower
        case .helperUnavailable: .quickActionsTileHelperUnavailable
        case .helperNeedsUpdate: .quickActionsTileHelperNeedsUpdate
        case .unsupported: .quickActionsTileUnsupported
        case .externalOwner: .quickActionsTileExternal
        }
    }

    var blocksInteraction: Bool {
        switch self {
        case .externalOwner: false
        case .requiresPower, .helperUnavailable, .helperNeedsUpdate, .unsupported: true
        }
    }
}

/// Everything one square quick-action tile draws, resolved outside SwiftUI so
/// the status text and availability rules are testable without a window. Main
/// actor isolated because it reads the controllers and the localized strings.
@MainActor
struct QuickActionTilePresentation: Equatable {
    let action: QuickActionID
    let title: String
    /// The compact name drawn inside the tile.
    let shortTitle: String
    let subtitle: String
    let isOn: Bool
    let isEnabled: Bool
    let isApplying: Bool
    let unavailableReason: QuickActionUnavailableReason?
    let help: String
    let accessibilityValue: String

    /// Actions with a secondary choice show the menu hint: timed actions open
    /// their duration menu, the appearance action opens Light/Dark/Automatic.
    var showsMenuHint: Bool { action.interaction.hasContextMenu }

    /// Whether the tile can be drawn at all. Capability gating belongs here so
    /// the panel can drop a section whose every action is unavailable instead
    /// of leaving an empty card behind; unavailable-but-offered actions still
    /// render with an explanation instead of a dead click.
    static func isVisible(
        action: QuickActionID,
        control: SleepControlController,
        lowPowerMode: LowPowerModeController,
        highPowerMode: HighPowerModeController,
        controlsLowPowerMode: Bool
    ) -> Bool {
        switch action {
        case .keepScreenAwake, .keepSystemAwake, .lidSleepOff:
            return true
        case .lowPowerMode:
            return controlsLowPowerMode
        case .highPowerMode:
            return highPowerMode.isSupported || highPowerMode.needsHelperUpdate
        case .appearanceMode, .nightShift, .lockScreen, .screenSaver, .phoneCapture,
             .cleanScreen, .cleanKeyboard, .dockMinimize, .keyDisplay:
            // Offered actions always render; when the private entry points are
            // missing the tile explains that the Mac cannot act instead of
            // silently disappearing from a user-arranged grid.
            return true
        }
    }

    /// Whether the grid has at least one tile to draw. The panel uses this to
    /// drop the section (and its separator) instead of leaving an empty card.
    static func hasVisibleAction(
        actions: [QuickActionID],
        control: SleepControlController,
        lowPowerMode: LowPowerModeController,
        highPowerMode: HighPowerModeController,
        controlsLowPowerMode: Bool
    ) -> Bool {
        actions.contains { action in
            isVisible(
                action: action,
                control: control,
                lowPowerMode: lowPowerMode,
                highPowerMode: highPowerMode,
                controlsLowPowerMode: controlsLowPowerMode
            )
        }
    }

    static func make(
        action: QuickActionID,
        control: SleepControlController,
        lowPowerMode: LowPowerModeController,
        highPowerMode: HighPowerModeController,
        helperIsReady: Bool,
        controlsLowPowerMode: Bool,
        isConnectedToPower: Bool,
        suppressedPowerMode: PowerModeSelection?,
        appearanceController: SystemAppearanceController,
        nightShiftController: NightShiftController,
        sessionActions: SessionActionController,
        localization: Localization,
        now: Date,
        personal: PersonalActions = .shared
    ) -> QuickActionTilePresentation? {
        guard isVisible(
            action: action,
            control: control,
            lowPowerMode: lowPowerMode,
            highPowerMode: highPowerMode,
            controlsLowPowerMode: controlsLowPowerMode
        ) else { return nil }
        switch action {
        case .keepScreenAwake:
            return timed(
                action: action,
                isOn: control.isPreventingDisplaySleep,
                expiry: control.displayExpiry,
                timer: control.displayTimer,
                isApplying: false,
                isEnabled: true,
                reason: nil,
                external: false,
                localization: localization,
                now: now
            )
        case .keepSystemAwake:
            return timed(
                action: action,
                isOn: control.isPreventingSystemSleep,
                expiry: control.systemExpiry,
                timer: control.systemTimer,
                isApplying: false,
                isEnabled: true,
                reason: nil,
                external: false,
                localization: localization,
                now: now
            )
        case .lidSleepOff:
            // Show the tile with its reason instead of a disappearing control:
            // an unavailable lid toggle explains why it cannot act, which is
            // more useful than a silently shorter grid.
            let reason: QuickActionUnavailableReason?
            if control.isPreventingLidSleep {
                reason = nil
            } else {
                switch control.lidUnavailableReason {
                case .helperUnavailable: reason = .helperUnavailable
                case .helperNeedsUpdate: reason = .helperNeedsUpdate
                case .requiresPower: reason = .requiresPower
                case .none: reason = nil
                }
            }
            let external = !control.isPreventingLidSleep
                && control.lidSleepExternalState == .managedExternally
            return timed(
                action: action,
                isOn: control.isPreventingLidSleep,
                expiry: control.lidExpiry,
                timer: control.lidTimer,
                isApplying: control.isApplyingLidSleep,
                isEnabled: control.isPreventingLidSleep || control.canEnableLidSleep,
                reason: reason,
                external: external,
                localization: localization,
                now: now
            )
        case .lowPowerMode:
            // Visibility follows the power-control authorization; a missing
            // helper is explained on the tile rather than removing it.
            let reason: QuickActionUnavailableReason? = helperIsReady ? nil : .helperUnavailable
            let isOn = lowPowerMode.isLowPowerMode && suppressedPowerMode != .low
            return powerMode(
                action: action,
                isOn: isOn,
                isApplying: lowPowerMode.isApplying,
                isEnabled: helperIsReady && !lowPowerMode.isApplying,
                reason: reason,
                failed: lowPowerMode.lastError != nil && !lowPowerMode.isApplying,
                localization: localization
            )
        case .highPowerMode:
            // High Power Mode is only meaningful on a Mac that reports support;
            // a helper that needs an update still shows the tile with the
            // explanation instead of hiding the capability entirely.
            let reason: QuickActionUnavailableReason?
            if highPowerMode.needsHelperUpdate {
                reason = .helperNeedsUpdate
            } else if !highPowerMode.isSupported {
                reason = .unsupported
            } else if !helperIsReady {
                reason = .helperUnavailable
            } else if !isConnectedToPower {
                reason = .requiresPower
            } else {
                reason = nil
            }
            let isOn = highPowerMode.isHighPowerMode && suppressedPowerMode != .high
            let isEnabled = reason == nil && !highPowerMode.isApplying
            return powerMode(
                action: action,
                isOn: isOn,
                isApplying: highPowerMode.isApplying,
                isEnabled: isEnabled,
                reason: reason,
                failed: highPowerMode.lastError != nil && !highPowerMode.isApplying,
                localization: localization
            )
        case .appearanceMode:
            return appearance(
                action: action,
                isDark: appearanceController.isDark,
                isAutomatic: appearanceController.isAutomatic,
                isAvailable: appearanceController.isAvailable,
                isApplying: appearanceController.isApplying,
                failed: appearanceController.lastError != nil,
                localization: localization
            )
        case .nightShift:
            return systemToggle(
                action: action,
                isOn: nightShiftController.isEnabled,
                isSupported: nightShiftController.isSupported,
                isApplying: nightShiftController.isApplying,
                failed: nightShiftController.lastError != nil,
                localization: localization
            )
        case .lockScreen:
            return momentary(
                action: action,
                isAvailable: sessionActions.isLockAvailable,
                isRunning: sessionActions.isRunning,
                failed: sessionActions.lastError != nil,
                localization: localization
            )
        case .cleanScreen, .cleanKeyboard, .dockMinimize, .keyDisplay:
            let enabled = personal.isOn(action)
            return systemToggle(action: action, isOn: enabled,
                                isSupported: action != .cleanScreen || NSScreen.builtIn != nil,
                                isApplying: false, failed: false, localization: localization)
        case .phoneCapture:
            return momentary(action: action, isAvailable: true, isRunning: false,
                             failed: false, localization: localization)
        case .screenSaver:
            return momentary(
                action: action,
                isAvailable: sessionActions.isScreenSaverAvailable,
                isRunning: sessionActions.isRunning,
                failed: sessionActions.lastError != nil,
                localization: localization
            )
        }
    }

    // MARK: - Builders

    private static func timed(
        action: QuickActionID,
        isOn: Bool,
        expiry: Date?,
        timer: SleepTimerDuration,
        isApplying: Bool,
        isEnabled: Bool,
        reason: QuickActionUnavailableReason?,
        external: Bool,
        localization: Localization,
        now: Date
    ) -> QuickActionTilePresentation {
        let subtitle: String
        if isApplying {
            subtitle = localization.string(.quickActionsTileApplying)
        } else if isOn {
            subtitle = remainingText(
                timer: timer,
                expiry: expiry,
                now: now,
                localization: localization
            )
        } else if let reason {
            subtitle = localization.string(reason.shortKey)
        } else if external {
            subtitle = localization.string(QuickActionUnavailableReason.externalOwner.shortKey)
        } else if timer != .unlimited {
            subtitle = String(
                format: localization.string(.quickActionsTileDefaultDuration),
                locale: localization.resolvedLanguage.locale,
                arguments: [timer.shortLabel]
            )
        } else {
            subtitle = localization.string(.quickActionsStatusOff)
        }

        let title = localization.string(action.titleKey)
        let help = helpText(
            action: action,
            title: title,
            localization: localization
        )
        let accessibilityValue: String
        if isApplying {
            accessibilityValue = localization.string(.quickActionsTileApplying)
        } else if !isEnabled, let reason {
            accessibilityValue = localization.string(reason.shortKey)
        } else if isOn {
            accessibilityValue = subtitle
        } else {
            accessibilityValue = localization.string(.quickActionsStatusOff)
        }
        return QuickActionTilePresentation(
            action: action,
            title: title,
            shortTitle: localization.string(action.shortTitleKey),
            subtitle: subtitle,
            isOn: isOn,
            isEnabled: isEnabled && !isApplying,
            isApplying: isApplying,
            unavailableReason: reason,
            help: help,
            accessibilityValue: accessibilityValue
        )
    }

    private static func powerMode(
        action: QuickActionID,
        isOn: Bool,
        isApplying: Bool,
        isEnabled: Bool,
        reason: QuickActionUnavailableReason?,
        failed: Bool,
        localization: Localization
    ) -> QuickActionTilePresentation {
        let subtitle: String
        if isApplying {
            subtitle = localization.string(.quickActionsTileApplying)
        } else if let reason, reason.blocksInteraction {
            subtitle = localization.string(reason.shortKey)
        } else if failed {
            subtitle = localization.string(.quickActionsTileError)
        } else if isOn {
            subtitle = localization.string(.quickActionsTileOn)
        } else {
            subtitle = localization.string(.quickActionsStatusOff)
        }
        let title = localization.string(action.titleKey)
        let accessibilityValue: String
        if isApplying {
            accessibilityValue = localization.string(.quickActionsTileApplying)
        } else if let reason, reason.blocksInteraction {
            accessibilityValue = localization.string(reason.shortKey)
        } else if isOn {
            accessibilityValue = localization.string(.quickActionsTileOn)
        } else {
            accessibilityValue = localization.string(.quickActionsStatusOff)
        }
        return QuickActionTilePresentation(
            action: action,
            title: title,
            shortTitle: localization.string(action.shortTitleKey),
            subtitle: subtitle,
            isOn: isOn,
            isEnabled: isEnabled && reason?.blocksInteraction != true,
            isApplying: isApplying,
            unavailableReason: reason,
            help: helpText(action: action, title: title, localization: localization),
            accessibilityValue: accessibilityValue
        )
    }

    // MARK: - Text helpers

    private static func remainingText(
        timer: SleepTimerDuration,
        expiry: Date?,
        now: Date,
        localization: Localization
    ) -> String {
        guard timer != .unlimited, let expiry else {
            return localization.string(.quickActionsTileUnlimited)
        }
        let remaining = SleepProgress.remaining(until: expiry, now: now)
        guard remaining > 0 else { return localization.string(.quickActionsStatusOff) }
        let minutes = SleepProgress.displayMinutes(remaining: remaining)
        if minutes >= 60 {
            let hours = minutes / 60
            let rest = minutes % 60
            return String(
                format: localization.string(.quickActionsRemainingHoursMinutes),
                locale: localization.resolvedLanguage.locale,
                arguments: [Int32(hours), Int32(rest)]
            )
        }
        return String(
            format: localization.string(.quickActionsRemainingMinutes),
            locale: localization.resolvedLanguage.locale,
            arguments: [Int32(minutes)]
        )
    }

    private static func appearance(
        action: QuickActionID,
        isDark: Bool,
        isAutomatic: Bool,
        isAvailable: Bool,
        isApplying: Bool,
        failed: Bool,
        localization: Localization
    ) -> QuickActionTilePresentation {
        let subtitle: String
        if isApplying {
            subtitle = localization.string(.quickActionsTileApplying)
        } else if !isAvailable {
            subtitle = localization.string(.quickActionsTileUnsupported)
        } else if failed {
            subtitle = localization.string(.quickActionsTileError)
        } else if isAutomatic {
            subtitle = localization.string(.quickActionsAppearanceAutomatic)
        } else if isDark {
            subtitle = localization.string(.quickActionsAppearanceDark)
        } else {
            subtitle = localization.string(.quickActionsAppearanceLight)
        }
        let title = localization.string(action.titleKey)
        return QuickActionTilePresentation(
            action: action,
            title: title,
            shortTitle: localization.string(action.shortTitleKey),
            subtitle: subtitle,
            isOn: isDark,
            isEnabled: isAvailable && !isApplying,
            isApplying: isApplying,
            unavailableReason: isAvailable ? nil : .unsupported,
            help: helpText(action: action, title: title, localization: localization),
            accessibilityValue: subtitle
        )
    }

    private static func systemToggle(
        action: QuickActionID,
        isOn: Bool,
        isSupported: Bool,
        isApplying: Bool,
        failed: Bool,
        localization: Localization
    ) -> QuickActionTilePresentation {
        let subtitle: String
        if isApplying {
            subtitle = localization.string(.quickActionsTileApplying)
        } else if !isSupported {
            subtitle = localization.string(.quickActionsTileUnsupported)
        } else if failed {
            subtitle = localization.string(.quickActionsTileError)
        } else if isOn {
            subtitle = localization.string(.quickActionsTileOn)
        } else {
            subtitle = localization.string(.quickActionsStatusOff)
        }
        let title = localization.string(action.titleKey)
        return QuickActionTilePresentation(
            action: action,
            title: title,
            shortTitle: localization.string(action.shortTitleKey),
            subtitle: subtitle,
            isOn: isOn,
            isEnabled: isSupported && !isApplying,
            isApplying: isApplying,
            unavailableReason: isSupported ? nil : .unsupported,
            help: helpText(action: action, title: title, localization: localization),
            accessibilityValue: subtitle
        )
    }

    private static func momentary(
        action: QuickActionID,
        isAvailable: Bool,
        isRunning: Bool,
        failed: Bool,
        localization: Localization
    ) -> QuickActionTilePresentation {
        let subtitle: String
        if isRunning {
            subtitle = localization.string(.quickActionsTileApplying)
        } else if !isAvailable {
            subtitle = localization.string(.quickActionsTileUnsupported)
        } else if failed {
            subtitle = localization.string(.quickActionsTileError)
        } else {
            subtitle = localization.string(.quickActionsTileMomentary)
        }
        let title = localization.string(action.titleKey)
        return QuickActionTilePresentation(
            action: action,
            title: title,
            shortTitle: localization.string(action.shortTitleKey),
            subtitle: subtitle,
            isOn: false,
            isEnabled: isAvailable && !isRunning,
            isApplying: isRunning,
            unavailableReason: isAvailable ? nil : .unsupported,
            help: helpText(action: action, title: title, localization: localization),
            accessibilityValue: subtitle
        )
    }

    private static func helpText(
        action: QuickActionID,
        title: String,
        localization: Localization
    ) -> String {
        let hintKey: LocalizationKey
        switch action.interaction {
        case .timedToggle: hintKey = .quickActionsTileHelpTimed
        case .exclusivePowerMode: hintKey = .quickActionsTileHelpPowerMode
        case .appearanceToggle: hintKey = .quickActionsTileHelpAppearance
        case .instantToggle: hintKey = .quickActionsTileHelpNightShift
        case .momentaryCommand: hintKey = .quickActionsTileHelpMomentary
        }
        return [
            title,
            localization.string(action.descriptionKey),
            localization.string(hintKey)
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// The square grid's column rules. Kept pure so the 330 pt panel width can be
/// asserted without a window: four columns by default, five when the user picks
/// the denser layout, and never a fixed count that overflows a narrower panel.
enum QuickActionGridLayout {
    /// Matches the hardware ring row: four equal square columns at the shipped
    /// panel width, with the ring row's 6 pt gutter, so a quick-action tile is
    /// the same size as a hardware-monitor ring card. Five columns need a
    /// smaller minimum to fit inside the same width.
    static func minimumTileWidth(for columns: QuickActionColumns) -> CGFloat {
        switch columns {
        case .four: 64
        case .five: 55
        }
    }
    static let maximumTileWidth: CGFloat = 130
    static let spacing: CGFloat = 6

    /// How many tiles fit in `width` at the configured minimum size.
    static func columnCount(
        forWidth width: CGFloat,
        columns: QuickActionColumns = .four
    ) -> Int {
        guard width > 0 else { return 1 }
        let usable = max(0, width)
        let minimum = minimumTileWidth(for: columns)
        let count = Int(((usable + spacing) / (minimum + spacing)).rounded(.down))
        return max(1, min(count, columns.count))
    }

    /// The grid uses adaptive columns; this is the same arithmetic SwiftUI
    /// applies, exposed for the layout test.
    static func tileWidth(
        forWidth width: CGFloat,
        columns: QuickActionColumns = .four
    ) -> CGFloat {
        let count = columnCount(forWidth: width, columns: columns)
        let totalSpacing = spacing * CGFloat(count - 1)
        return max(0, (width - totalSpacing) / CGFloat(count))
    }
}
