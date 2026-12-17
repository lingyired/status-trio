import AppKit
import SwiftUI

/// One helper state vocabulary for both Settings surfaces. The battery page
/// already reports an unusable helper as "无法连接或尚未验证"; the quick-actions
/// page must not keep showing a healthy lock and an install hint in that case.
enum KeepAwakeHelperStatus {
    static func textKey(isAvailable: Bool, isReady: Bool) -> LocalizationKey {
        guard isAvailable else { return .lowPowerModeHelperUnavailable }
        return isReady ? .settingsKeepAwakeHelperReady : .settingsKeepAwakeHelperHint
    }

    static func symbolName(isAvailable: Bool) -> String {
        isAvailable ? "lock.shield" : "exclamationmark.triangle.fill"
    }
}

/// Settings → 快捷操作 (#395).
///
/// The page is the single management surface for the status panel's grid: the
/// panel section master switch and one checkable, reorderable list of every
/// action. The actual behaviour still belongs to `SleepControlController` and
/// the two power-mode controllers, so this page only writes the user's
/// arrangement.
struct QuickActionsSectionView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject private var helper: PrivilegedHelperManager = .shared
    @ObservedObject private var personal = PersonalActions.shared
    @EnvironmentObject private var localization: Localization

    private var sectionEnabled: Bool {
        store.enabledPopupSections.contains(.quickActions)
    }

    /// Keyboard cleaning is the one action whose tile needs a system grant.
    /// The notice only matters while it is checked in the list.
    private var needsAccessibilityNotice: Bool {
        store.isQuickActionEnabled(.cleanKeyboard) && !personal.accessibilityGranted
    }

    var body: some View {
        SettingsPage {
            if needsAccessibilityNotice { accessibilityNotice }
            panelGroup
            actionsGroup
            keyboardCleaningGroup
            lidOptionsGroup
        }
        .onAppear {
            helper.refreshForApprovalSettings()
            personal.refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The grant is toggled in System Settings; re-read on return.
            personal.refreshPermissions()
        }
    }

    private var accessibilityNotice: some View {
        SettingsPermissionNotice(
            title: localization.string(.personalPermissionTitle),
            description: .personalPermission,
            buttonKey: .personalPermissionOpen,
            action: { AccessibilityPermission.openSettings() }
        )
    }

    // MARK: - Panel section

    private var panelGroup: some View {
        SettingsGroup(
            localization.string(.settingsPopupOrderQuickActions),
            revealID: "keepAwake.group.panel"
        ) {
            SettingsToggleRow(
                symbol: "square.grid.2x2",
                tint: .indigo,
                title: localization.string(.settingsKeepAwakeShowInPanel),
                subtitle: localization.string(.settingsQuickActionsCaption),
                isOn: Binding(
                    get: { sectionEnabled },
                    set: { store.setPopupSection(.quickActions, enabled: $0) }
                )
            )

            SettingsDivider()

            SettingsRow(
                "square.grid.3x2",
                tint: .indigo,
                title: localization.string(.settingsQuickActionsColumns),
                subtitle: localization.string(.settingsQuickActionsColumnsDescription)
            ) {
                Picker("", selection: $store.quickActionColumns) {
                    ForEach(QuickActionColumns.allCases) { columns in
                        Text(localization.string(columns.titleKey)).tag(columns)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .settingsMenuPickerWidth()
                .accessibilityIdentifier("quickActions.columns")
            }

            SettingsDivider()

            SettingsRow(
                "rectangle.split.1x2",
                tint: .indigo,
                title: localization.string(.settingsQuickActionsHeight),
                subtitle: localization.string(.settingsQuickActionsHeightDescription)
            ) {
                Picker("", selection: $store.quickActionTileHeight) {
                    ForEach(QuickActionTileHeight.allCases) { height in
                        Text(localization.string(height.titleKey)).tag(height)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .settingsMenuPickerWidth()
                .accessibilityIdentifier("quickActions.tileHeight")
            }

            SettingsDivider()

            SettingsToggleRow(
                symbol: "circle.lefthalf.filled",
                tint: .indigo,
                title: localization.string(.settingsQuickActionsAppearanceKeepsAutomatic),
                subtitle: localization.string(.settingsQuickActionsAppearanceKeepsAutomaticDescription),
                isOn: $store.appearanceToggleKeepsAutomatic
            )
        }
    }

    // MARK: - The single action list

    /// One list of every quick action: the checkbox decides whether the panel
    /// shows it, dragging rearranges the list. There is no separate "library"
    /// and no second list to keep in sync.
    private var actionsGroup: some View {
        SettingsGroup(localization.string(.settingsQuickActionsList),
            titleHint: localization.string(.settingsReorderHint),
            footnote: localization.string(.settingsQuickActionsListHint),
            revealID: "keepAwake.group.actions"
        ) {
            SettingsCustomRow {
                List {
                    ForEach(store.quickActionOrder) { action in
                        actionRow(action)
                    }
                    .onMove { source, destination in
                        store.moveQuickActions(fromOffsets: source, toOffset: destination)
                    }
                }
                .listStyle(.inset)
                .frame(height: actionListHeight)
            }
        }
    }

    private func actionRow(_ action: QuickActionID) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Toggle(
                "",
                isOn: Binding(
                    get: { store.isQuickActionEnabled(action) },
                    set: { store.setQuickAction(action, enabled: $0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.checkbox)
            .accessibilityLabel(localization.string(action.titleKey))

            Image(systemName: action.symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(action.tintColor)
                .frame(width: 18, height: 18, alignment: .center)
                .accessibilityHidden(true)

            Text(localization.string(action.titleKey))
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)

            PanelActionGlyph(
                systemName: "line.3.horizontal",
                font: .caption,
                size: 18
            )
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 3)
    }

    private var actionListHeight: CGFloat {
        min(max(CGFloat(store.quickActionOrder.count) * 32 + 12, 48), 280)
    }

    // MARK: - Lid-sleep options and helper

    /// Keyboard cleaning has one optional extra: swallowing pointer input as
    /// well, so wiping the keyboard or trackpad cannot click or scroll (#449).
    private var keyboardCleaningGroup: some View {
        SettingsGroup(
            localization.string(.settingsQuickActionsKeyboardCleaning),
            footnote: localization.string(.settingsQuickActionsKeyboardCleaningFootnote),
            revealID: "keepAwake.group.keyboardCleaning"
        ) {
            SettingsToggleRow(
                symbol: "hand.tap",
                tint: .indigo,
                title: localization.string(.settingsQuickActionsKeyboardCleaningBlocksPointer),
                subtitle: localization.format(
                    .settingsQuickActionsKeyboardCleaningBlocksPointerDescription,
                    ScreenExitHotKey.label
                ),
                isOn: $store.cleanKeyboardBlocksPointer
            )
        }
    }

    private var lidOptionsGroup: some View {
        SettingsGroup(
            localization.string(.quickActionsLidSleep),
            footnote: localization.string(.settingsKeepAwakeOnlyLid),
            revealID: "keepAwake.group.lid"
        ) {
            SettingsToggleRow(
                symbol: "powerplug",
                tint: .green,
                title: localization.string(.settingsKeepAwakeAllowBattery),
                isOn: $store.allowLidSleepOnBattery
            )
            SettingsToggleRow(
                symbol: "laptopcomputer",
                tint: .blue,
                title: localization.string(.settingsKeepAwakeTurnOffBuiltinDisplay),
                subtitle: localization.string(.settingsKeepAwakeTurnOffBuiltinDisplayDescription),
                isOn: $store.turnsOffBuiltinDisplayOnLidClose
            )
            SettingsToggleRow(
                symbol: "battery.25",
                tint: .orange,
                title: localization.string(.settingsKeepAwakeAutoOff),
                subtitle: localization.string(.settingsKeepAwakeAutoOffDescription),
                isOn: $store.autoDisableLidSleepOnLowBattery
            )
            SettingsDivider()
            helperStatus
        }
    }

    @ViewBuilder
    private var helperStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: KeepAwakeHelperStatus.symbolName(isAvailable: helper.isAvailable))
                    .foregroundStyle(helper.isAvailable ? Color.green : Color.orange)
                Text(localization.string(.settingsKeepAwakeHelper))
                    .font(.callout)
            }
            Text(localization.string(
                KeepAwakeHelperStatus.textKey(isAvailable: helper.isAvailable, isReady: helper.isReady)
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            if helper.requiresApproval {
                Button {
                    helper.openLoginItemsSettings()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(localization.string(.lowPowerModeRequiresApproval))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, 10)
    }
}
