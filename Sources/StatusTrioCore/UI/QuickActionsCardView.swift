import SwiftUI

/// The status panel's Quick Actions grid (#295, #395).
///
/// Replaces the old pair of split keep-awake capsules with one adaptive grid of
/// square, liquid-glass tiles. Every tile follows the same interaction contract:
///
///   left click  → run the action (toggle, or switch the exclusive power mode)
///   right click → the action's own context menu (duration for timed actions)
///
/// Only actions with real extra options advertise the `…` corner mark. The grid
/// reuses the controllers for all behaviour: `SleepControlController` owns the
/// three keep-awake assertions/timers/cleanup, and the two power-mode controllers
/// own the system Power Mode switch and its helper gating.
struct QuickActionsCardView: View {
    @ObservedObject var control: SleepControlController
    @ObservedObject var lowPowerMode: LowPowerModeController
    @ObservedObject var highPowerMode: HighPowerModeController
    @ObservedObject var appearance: SystemAppearanceController
    @ObservedObject var nightShift: NightShiftController
    @ObservedObject var sessionActions: SessionActionController
    @ObservedObject var personal = PersonalActions.shared
    /// The enabled actions in the user's order (`SettingsStore.quickActionIDs`).
    let actions: [QuickActionID]
    /// Tiles per row (`SettingsStore.quickActionColumns`). The count changes
    /// each tile's width only; the height comes from `tileHeight`.
    var columns: QuickActionColumns = .four
    /// The shared tile height (`SettingsStore.quickActionTileHeight`), the same
    /// at every column count.
    var tileHeight: QuickActionTileHeight = .standard
    /// Keep the system's Automatic appearance policy when the dark-mode tile is
    /// toggled (#439). Off pins an explicit light/dark choice.
    var appearanceToggleKeepsAutomatic: Bool = true
    /// Also swallow trackpad/mouse input while keyboard cleaning is on (#449).
    var cleanKeyboardBlocksPointer: Bool = false
    /// Settings → Battery power-mode authorization and helper readiness, used
    /// to present (not hide) an action that cannot act right now.
    let controlsLowPowerMode: Bool
    let helperIsReady: Bool
    let isConnectedToPower: Bool
    @EnvironmentObject private var localization: Localization

    /// The mode the user just replaced. It keeps a stale controller value from
    /// drawing the replaced mode as still on while the daemon catches up.
    @State private var suppressedPowerMode: PowerModeSelection?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if needsTicker {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    grid(now: context.date)
                }
            } else {
                grid(now: Date())
            }
            if showsAccessibilityHint {
                accessibilityHint
            }
            if let status = statusLine {
                Text(status.text)
                    .font(.system(size: 10.5))
                    .foregroundStyle(status.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: control.notice)
        .onAppear {
            // System appearance and Night Shift can change outside the app
            // (schedule, Control Center); re-read when the panel opens.
            appearance.refresh()
            nightShift.refresh()
            // The Accessibility grant is changed in System Settings, outside
            // the app, so the panel re-reads it every time it opens.
            personal.refreshPermissions()
        }
        .onChange(of: actions) { updatedActions in
            personal.quickActionsVisibilityChanged(updatedActions)
        }
        .onDisappear {
            personal.quickActionsDidDisappear()
        }
    }

    // MARK: - Grid

    /// A low-frequency timeline only exists while a finite countdown runs; an
    /// idle panel creates nothing to redraw.
    private var needsTicker: Bool {
        (control.isPreventingDisplaySleep && control.displayExpiry != nil)
            || (control.isPreventingSystemSleep && control.systemExpiry != nil)
            || (control.isPreventingLidSleep && control.lidExpiry != nil)
    }

    private func grid(now: Date) -> some View {
        QuickActionGridLayout(columns: columns, tileHeight: tileHeight) {
            ForEach(visiblePresentations(now: now), id: \.action) { presentation in
                QuickActionTileView(
                    presentation: presentation,
                    tint: presentation.action.tintColor,
                    duration: duration(for: presentation.action),
                    appearanceMode: appearance.mode,
                    isCompact: columns.usesCompactTile || tileHeight.usesCompactMetrics,
                    onSelectDuration: { select($0, for: presentation.action) },
                    onSelectAppearanceMode: { appearance.setMode($0) },
                    onActivate: { activate(presentation.action) }
                )
            }
        }
    }

    private func visiblePresentations(now: Date) -> [QuickActionTilePresentation] {
        actions.compactMap { action in
            QuickActionTilePresentation.make(
                action: action,
                control: control,
                lowPowerMode: lowPowerMode,
                highPowerMode: highPowerMode,
                helperIsReady: helperIsReady,
                controlsLowPowerMode: controlsLowPowerMode,
                isConnectedToPower: isConnectedToPower,
                suppressedPowerMode: suppressedPowerMode,
                appearanceController: appearance,
                nightShiftController: nightShift,
                sessionActions: sessionActions,
                localization: localization,
                now: now,
                personal: personal
            )
        }
    }

    // MARK: - Interaction

    private func duration(for action: QuickActionID) -> SleepTimerDuration {
        switch action {
        case .keepScreenAwake: control.displayTimer
        case .keepSystemAwake: control.systemTimer
        case .lidSleepOff: control.lidTimer
        default: .unlimited
        }
    }

    /// Right-click chose a duration. It only updates the preset (and restarts a
    /// running countdown); it never starts an action the user has not started.
    private func select(_ duration: SleepTimerDuration, for action: QuickActionID) {
        switch action {
        case .keepScreenAwake: control.setDisplayTimer(duration)
        case .keepSystemAwake: control.setSystemTimer(duration)
        case .lidSleepOff: control.setLidTimer(duration)
        default: break
        }
    }

    private func activate(_ action: QuickActionID) {
        personal.clearMessage()
        switch action {
        case .keepScreenAwake:
            control.setDisplaySleep(!control.isPreventingDisplaySleep)
        case .keepSystemAwake:
            control.setSystemSleep(!control.isPreventingSystemSleep)
        case .lidSleepOff:
            control.setLidSleep(!control.isPreventingLidSleep)
        case .lowPowerMode:
            toggleLowPower()
        case .highPowerMode:
            toggleHighPower()
        case .appearanceMode:
            appearance.toggle(keepingAutomatic: appearanceToggleKeepsAutomatic)
        case .nightShift:
            nightShift.toggle()
        case .lockScreen:
            sessionActions.lockScreen()
        case .screenSaver:
            sessionActions.startScreenSaver()
        case .cleanScreen, .cleanKeyboard:
            personal.toggle(
                action,
                localization: localization,
                blocksPointer: cleanKeyboardBlocksPointer
            )
        }
    }

    private func toggleLowPower() {
        if lowPowerMode.isLowPowerMode {
            lowPowerMode.setLowPowerMode(false)
            return
        }
        // Suppress the mode being replaced, never the one being switched on.
        suppressedPowerMode = .high
        lowPowerMode.setLowPowerMode(true)
        refreshPowerModeControllers()
    }

    private func toggleHighPower() {
        if highPowerMode.isHighPowerMode {
            highPowerMode.setHighPowerMode(false)
            return
        }
        // Suppress the mode being replaced, never the one being switched on.
        suppressedPowerMode = .low
        highPowerMode.setHighPowerMode(true)
        refreshPowerModeControllers()
    }

    /// The daemon clears the other mode itself; re-read both so the suppressed
    /// tile and the other controller settle on the observed state instead of
    /// flashing both modes on.
    private func refreshPowerModeControllers() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            lowPowerMode.refresh()
            highPowerMode.refresh()
            try? await Task.sleep(for: .milliseconds(350))
            suppressedPowerMode = nil
        }
    }

    // MARK: - Status line

    /// The keyboard filter needs the Accessibility grant. The hint stays up
    /// while a shown action lacks it, with the only route that can restore it.
    private var showsAccessibilityHint: Bool {
        actions.contains(.cleanKeyboard) && !personal.accessibilityGranted
    }

    private var accessibilityHint: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(localization.string(.personalPermission))
            Spacer(minLength: 0)
            Button(localization.string(.personalPermissionOpen)) {
                AccessibilityPermission.openSettings()
            }
            .controlSize(.mini)
        }
        .font(.system(size: 10.5))
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One compact line under the grid: a write error wins over the auto-off
    /// notice. Per-tile subtitles carry the per-action state, so this never
    /// grows into a paragraph.
    private var statusLine: (text: String, color: Color)? {
        if let message = personal.message,
           !(showsAccessibilityHint && message == .personalPermission) {
            return (localization.string(message), .secondary)
        }
        if control.lidProtectionLost {
            return (localization.string(.quickActionsLidSleepProtectionLost), .red)
        }
        if let error = control.lastError {
            return (
                String(
                    format: localization.string(.quickActionsError),
                    locale: localization.resolvedLanguage.locale,
                    arguments: [error]
                ),
                .red
            )
        }
        if let notice = control.notice {
            return (localization.string(notice.localizationKey), .secondary)
        }
        return nil
    }
}

// MARK: - Tile

private struct QuickActionTileView: View {
    let presentation: QuickActionTilePresentation
    let tint: Color
    let duration: SleepTimerDuration
    let appearanceMode: SystemAppearanceMode
    /// Five columns shrink the square by about 15 pt; the compact metrics keep
    /// the glyph, two-line title and status legible in that smaller tile.
    let isCompact: Bool
    let onSelectDuration: (SleepTimerDuration) -> Void
    let onSelectAppearanceMode: (SystemAppearanceMode) -> Void
    let onActivate: () -> Void

    @EnvironmentObject private var localization: Localization
    @Environment(\.panelCardSurfaceStyle) private var cardStyle
    @Environment(\.panelFloatingGlassAppearance) private var floatingGlassAppearance
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    /// The wash used for the "on" state. Most actions carry a semantic colour;
    /// the appearance action is the exception. It describes light/dark itself,
    /// so a coloured wash — the old indigo especially — fights the theme being
    /// switched and muddies the glass. It gets a neutral contrast wash instead:
    /// bright on a dark panel, dark on a light one.
    private var effectiveTint: Color {
        guard presentation.action == .appearanceMode else { return tint }
        return colorScheme == .dark ? Color(white: 0.92) : Color(white: 0.12)
    }

    /// Compact metrics for the five-column square. The four-column tile keeps
    /// the shipped sizes that match a hardware ring card.
    private var tileCornerRadius: CGFloat {
        if floatingGlassAppearance != nil {
            return isCompact ? 14 : 18
        }
        return isCompact ? 9 : 11
    }
    private var iconSize: CGFloat { isCompact ? 13 : 16 }
    private var iconHeight: CGFloat { isCompact ? 14 : 19 }
    private var titleSize: CGFloat { isCompact ? 9 : 10 }
    private var subtitleSize: CGFloat { isCompact ? 8 : 8.5 }
    private var contentSpacing: CGFloat { isCompact ? 1 : 3 }
    private var contentHorizontalPadding: CGFloat { isCompact ? 3 : 4 }
    private var contentVerticalPadding: CGFloat { isCompact ? 3 : 5 }

    var body: some View {
        Button(action: onActivate) {
            // `.plain` sizes its hit region to the label's drawn content, so a
            // Spacer-heavy square would only react on the icon and text. Fill
            // the proposed square and declare a rectangle shape so the whole
            // tile is clickable and right-clickable.
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The grid proposes the exact tile size: square in a full row, wider
        // but no taller when a short action list stretches the row (#419).
        .background { tileBackground }
        .clipShape(RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous))
        .overlay {
            if floatingGlassAppearance == nil {
                RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(presentation.isOn ? 0.14 : 0.08), lineWidth: 1)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous)
                .fill(Color.white.opacity(isHovering && presentation.isEnabled ? 0.06 : 0))
                .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous))
        .disabled(!presentation.isEnabled)
        .onHover { isHovering = $0 }
        .opacity(presentation.isEnabled ? 1 : 0.65)
        .help(presentation.help)
        .accessibilityLabel(Text(presentation.title))
        .accessibilityValue(Text(presentation.accessibilityValue))
        .accessibilityHint(Text(presentation.help))
        .overlay { rightClickMenu }
    }

    /// A native menu opened by the AppKit overlay. SwiftUI's `.contextMenu`
    /// rebuilds its bridged menu on every tile redraw, and a running countdown
    /// redraws the grid every 15 seconds; rebuilding an open menu used to
    /// middle-truncate its titles (#430). The overlay builds a fresh `NSMenu`
    /// only when the user right-clicks, and nothing resizes it afterwards.
    @ViewBuilder
    private var rightClickMenu: some View {
        if presentation.action.isTimed {
            QuickActionRightClickMenu {
                QuickActionContextMenu.makeMenu(
                    commands: QuickActionContextMenu.durationCommands(
                        current: duration,
                        localization: localization,
                        onSelect: onSelectDuration
                    ),
                    layoutDirection: localization.resolvedLanguage.nsLayoutDirection
                )
            }
        } else if presentation.action == .appearanceMode {
            QuickActionRightClickMenu {
                QuickActionContextMenu.makeMenu(
                    commands: QuickActionContextMenu.appearanceCommands(
                        current: appearanceMode,
                        localization: localization,
                        onSelect: onSelectAppearanceMode
                    ),
                    layoutDirection: localization.resolvedLanguage.nsLayoutDirection
                )
            }
        }
    }

    private var content: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: contentSpacing) {
                Spacer(minLength: 0)

                Image(systemName: presentation.action.symbolName)
                    .font(.system(size: iconSize))
                    .statusPanelSemiboldWeight()
                    .foregroundStyle(presentation.isOn ? effectiveTint : Color.secondary)
                    .frame(height: iconHeight)

                Text(presentation.shortTitle)
                    .font(.system(size: titleSize))
                    .statusPanelSemiboldWeight()
                    .foregroundStyle(presentation.isOn ? Color.primary : Color.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)

                Text(presentation.subtitle)
                    .font(.system(size: subtitleSize))
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, contentHorizontalPadding)
            .padding(.vertical, contentVerticalPadding)

            if presentation.showsMenuHint {
                Image(systemName: "ellipsis")
                    .font(.system(size: isCompact ? 9 : 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, isCompact ? 3 : 4)
                    .padding(.trailing, isCompact ? 4 : 5)
                    .accessibilityHidden(true)
            }
        }
    }

    private var subtitleColor: Color {
        if presentation.isApplying { return .secondary }
        if let reason = presentation.unavailableReason, reason.blocksInteraction {
            return presentation.isOn ? .secondary : .orange
        }
        return presentation.isOn ? Color.primary.opacity(0.72) : Color.secondary
    }

    /// The resting surface for the current panel background. The three branches
    /// match the hardware cards: native glass with a tinted wash when on,
    /// a quiet material wash, or the opaque adaptive base.
    @ViewBuilder
    private var tileBackground: some View {
        switch cardStyle {
        case .glass:
            if #available(macOS 26.0, *), let floatingGlassAppearance {
                ZStack {
                    FloatingGlassBackdropView(
                        appearance: floatingGlassAppearance,
                        cornerRadius: tileCornerRadius,
                        isInteractive: true
                    )
                    RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous)
                        .strokeBorder(Color.black.opacity(colorScheme == .light ? 0.10 : 0), lineWidth: 0.75)
                    if presentation.isOn {
                        effectiveTint.opacity(colorScheme == .dark ? 0.24 : 0.18)
                            .allowsHitTesting(false)
                    }
                }
            } else
            if #available(macOS 26.0, *), PanelCardSurfaceExperiment.useNative {
                if presentation.isOn {
                    Rectangle()
                        .fill(.clear)
                        .glassEffect(
                            .regular.tint(effectiveTint.opacity(colorScheme == .dark ? 0.30 : 0.24)).interactive(),
                            in: .rect(cornerRadius: tileCornerRadius)
                        )
                } else {
                    Rectangle()
                        .fill(.clear)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: tileCornerRadius))
                }
            } else {
                ZStack {
                    Color.primary.opacity(0.06)
                    if presentation.isOn { effectiveTint.opacity(0.18) }
                }
            }
        case .material:
            ZStack {
                Color.primary.opacity(0.08)
                if presentation.isOn { effectiveTint.opacity(colorScheme == .dark ? 0.20 : 0.14) }
            }
        case .solid:
            ZStack {
                PanelCardSurfaceStyle.solidBase(scheme: colorScheme)
                if presentation.isOn { effectiveTint.opacity(colorScheme == .dark ? 0.26 : 0.18) }
            }
        }
    }
}

// MARK: - Shared helpers

extension QuickActionID {
    /// The action's semantic colour. Gold = display, teal = whole system,
    /// blue = lid, green = low power, blue = high power, indigo = appearance,
    /// amber = Night Shift, teal = lock screen, purple = screen saver.
    ///
    /// The panel tile draws the appearance action with a neutral contrast wash
    /// instead (see `QuickActionTileView.effectiveTint`); its indigo is kept for
    /// the Settings list, where the colour identifies the row rather than
    /// describing the theme being switched.
    var tintColor: Color {
        switch self {
        case .keepScreenAwake: Color(red: 1.0, green: 0.745, blue: 0.27)
        case .keepSystemAwake: Color(red: 0.29, green: 0.62, blue: 0.78)
        case .lidSleepOff: Color.blue
        case .lowPowerMode: Color.green
        case .highPowerMode: Color.blue
        case .appearanceMode: .indigo
        case .nightShift: .orange
        case .lockScreen: .teal
        case .screenSaver: .purple
        case .cleanScreen: .teal
        case .cleanKeyboard: .indigo
        }
    }
}
