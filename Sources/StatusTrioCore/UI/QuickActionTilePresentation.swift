import SwiftUI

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
        case .appearanceMode, .nightShift, .lockScreen, .screenSaver, .cleanScreen, .cleanKeyboard:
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
        case .screenSaver:
            return momentary(
                action: action,
                isAvailable: sessionActions.isScreenSaverAvailable,
                isRunning: sessionActions.isRunning,
                failed: sessionActions.lastError != nil,
                localization: localization
            )
        case .cleanScreen:
            return systemToggle(
                action: action,
                isOn: personal.isOn(action),
                isSupported: true,
                isApplying: false,
                failed: false,
                localization: localization
            )
        case .cleanKeyboard:
            guard personal.accessibilityGranted else {
                return permissionNeeded(action: action, localization: localization)
            }
            return systemToggle(
                action: action,
                isOn: personal.isOn(action),
                isSupported: true,
                isApplying: false,
                failed: false,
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

    /// The action is offered but its system grant is missing. The tile stays
    /// clickable: clicking raises the system prompt (or points at Settings),
    /// so a disabled tile would hide the only way to fix it.
    static func permissionNeeded(
        action: QuickActionID,
        localization: Localization
    ) -> QuickActionTilePresentation {
        let title = localization.string(action.titleKey)
        let subtitle = localization.string(.personalPermissionShort)
        return QuickActionTilePresentation(
            action: action,
            title: title,
            shortTitle: localization.string(action.shortTitleKey),
            subtitle: subtitle,
            isOn: false,
            isEnabled: true,
            isApplying: false,
            unavailableReason: nil,
            help: [title, localization.string(.personalPermission)]
                .filter { !$0.isEmpty }.joined(separator: "\n"),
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
        let description = action == .cleanKeyboard
            ? localization.format(.personalCleanKeyboardHelp, ScreenExitHotKey.label)
            : localization.string(action.descriptionKey)
        return [
            title,
            description,
            localization.string(hintKey)
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// The quick-action grid (#295, #395, #419).
///
/// Tiles are equal-width; the column count sets the width and
/// `QuickActionTileHeight` sets one shared height for every count, so switching
/// from two to five columns never changes how tall the row is. When the user
/// enables *fewer* actions than the configured count, the grid draws one column
/// per visible action so the row fills the panel instead of leaving the trailing
/// columns blank, still at the shared height. A short last row (for example five
/// actions in four columns) keeps the normal width — the rule is about the
/// total, not the last row.
///
/// The arithmetic is kept pure and static so the 330 pt panel width can be
/// asserted without a window, and the `Layout` itself is the real grid: a
/// custom layout is used because `LazyVGrid`'s adaptive columns depend only on
/// the available width and would leave those trailing columns empty.
struct QuickActionGridLayout: Layout {
    /// The configured maximum tiles per row (`SettingsStore.quickActionColumns`).
    let columns: QuickActionColumns
    /// The shared row height (`SettingsStore.quickActionTileHeight`).
    let tileHeight: QuickActionTileHeight

    init(
        columns: QuickActionColumns = .four,
        tileHeight: QuickActionTileHeight = .standard
    ) {
        self.columns = columns
        self.tileHeight = tileHeight
    }

    /// The narrowest a tile may get before the grid drops a column. Four
    /// columns match the hardware ring row at the shipped panel width with its
    /// 6 pt gutter; five need a smaller minimum to fit inside the same width.
    static func minimumTileWidth(for columns: QuickActionColumns) -> CGFloat {
        switch columns {
        case .two, .three, .four: 64
        case .five: 55
        }
    }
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

    /// The columns the grid actually draws. Fewer visible actions than the
    /// configured count stretch to one column each; otherwise the configured
    /// count stays, capped by what fits in the available width.
    static func columnCount(
        itemCount: Int,
        forWidth width: CGFloat,
        columns: QuickActionColumns = .four
    ) -> Int {
        let capacity = columnCount(forWidth: width, columns: columns)
        guard itemCount > 0, itemCount < columns.count else { return capacity }
        return max(1, min(itemCount, capacity))
    }

    /// The width of a tile in a full row at `width`. The height is independent
    /// and comes from `QuickActionTileHeight.points`.
    static func tileWidth(
        forWidth width: CGFloat,
        columns: QuickActionColumns = .four
    ) -> CGFloat {
        equalTileWidth(
            forWidth: width,
            columnCount: columnCount(forWidth: width, columns: columns)
        )
    }

    /// The width of one tile when `columnCount` tiles share one row.
    static func equalTileWidth(forWidth width: CGFloat, columnCount: Int) -> CGFloat {
        let count = max(1, columnCount)
        let totalSpacing = spacing * CGFloat(count - 1)
        return max(0, (width - totalSpacing) / CGFloat(count))
    }

    /// The unconstrained fallback: the configured columns at their minimum.
    static func minimumGridWidth(for columns: QuickActionColumns) -> CGFloat {
        minimumTileWidth(for: columns) * CGFloat(columns.count)
            + spacing * CGFloat(columns.count - 1)
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width.flatMap { $0 > 0 ? $0 : nil }
            ?? Self.minimumGridWidth(for: columns)
        let count = Self.columnCount(
            itemCount: subviews.count,
            forWidth: width,
            columns: columns
        )
        let rows = (subviews.count + count - 1) / count
        let height = CGFloat(rows) * tileHeight.points
            + CGFloat(max(0, rows - 1)) * Self.spacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard !subviews.isEmpty else { return }
        let count = Self.columnCount(
            itemCount: subviews.count,
            forWidth: bounds.width,
            columns: columns
        )
        let side = tileHeight.points
        let tileWidth = Self.equalTileWidth(forWidth: bounds.width, columnCount: count)
        for (index, subview) in subviews.enumerated() {
            let row = index / count
            let column = index % count
            let origin = CGPoint(
                x: bounds.minX + CGFloat(column) * (tileWidth + Self.spacing),
                y: bounds.minY + CGFloat(row) * (side + Self.spacing)
            )
            subview.place(
                at: origin,
                anchor: .topLeading,
                proposal: ProposedViewSize(width: tileWidth, height: side)
            )
        }
    }
}
