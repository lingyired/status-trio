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
/// panel section master switch, the enabled actions in their order, and the
/// remaining library grouped by category. The actual behaviour still belongs to
/// `SleepControlController` and the two power-mode controllers, so this page
/// never writes system state — only the user's arrangement.
struct QuickActionsSectionView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var sleepControl: SleepControlController
    @ObservedObject var lowPowerMode: LowPowerModeController
    @ObservedObject var highPowerMode: HighPowerModeController
    @ObservedObject private var helper: PrivilegedHelperManager = .shared
    @EnvironmentObject private var localization: Localization

    /// All categories start expanded; a category only appears while it has
    /// something left to add.
    @State private var collapsedCategories: Set<QuickActionCategory> = []

    private var sectionEnabled: Bool {
        store.enabledPopupSections.contains(.quickActions)
    }

    var body: some View {
        SettingsPage {
            panelGroup
            enabledGroup
            libraryGroup
            systemShortcutsGroup
            lidOptionsGroup
        }
        .onAppear { helper.refreshForApprovalSettings() }
    }

    // MARK: - Panel section

    private var panelGroup: some View {
        SettingsGroup(localization.string(.settingsPopupOrderQuickActions)) {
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
        }
    }

    // MARK: - Enabled actions

    private var enabledGroup: some View {
        SettingsGroup(
            localization.string(.settingsQuickActionsEnabled),
            footnote: localization.string(.settingsQuickActionsEnabledHint)
        ) {
            if store.quickActionIDs.isEmpty {
                SettingsHintRow(text: localization.string(.settingsQuickActionsEmpty))
            } else {
                SettingsCustomRow {
                    List {
                        ForEach(store.quickActionIDs) { action in
                            enabledRow(action)
                        }
                        .onMove { source, destination in
                            store.moveQuickActions(fromOffsets: source, toOffset: destination)
                        }
                    }
                    .listStyle(.inset)
                    .frame(height: enabledListHeight)
                }
            }
        }
    }

    private func enabledRow(_ action: QuickActionID) -> some View {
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

    private var enabledListHeight: CGFloat {
        min(max(CGFloat(store.quickActionIDs.count) * 32 + 12, 48), 200)
    }

    // MARK: - Library

    private var libraryGroup: some View {
        SettingsGroup(
            localization.string(.settingsQuickActionsLibrary),
            footnote: localization.string(.settingsQuickActionsLibraryHint)
        ) {
            let categories = QuickActionCategory.allCases
            if categories.allSatisfy({ libraryActions(in: $0).isEmpty }) {
                SettingsHintRow(text: localization.string(.settingsQuickActionsLibraryEmpty))
            } else {
                ForEach(Array(categories.enumerated()), id: \.element) { index, category in
                    if index > 0 { SettingsDivider() }
                    categorySection(category)
                }
            }
        }
    }

    @ViewBuilder
    private func categorySection(_ category: QuickActionCategory) -> some View {
        let actions = libraryActions(in: category)
        Button {
            toggleCategory(category)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: category.symbolName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18, alignment: .center)
                Text(localization.string(category.titleKey))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if actions.isEmpty {
                    Text(localization.string(.settingsQuickActionsLibraryEmpty))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                } else {
                    Image(systemName: isCollapsed(category) ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
            .padding(.horizontal, SettingsMetrics.rowPaddingH)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .disabled(actions.isEmpty)
        .accessibilityLabel(localization.string(category.titleKey))
        .accessibilityHint(localization.string(.settingsQuickActionsLibraryHint))

        if !isCollapsed(category) {
            ForEach(actions) { action in
                libraryRow(action)
            }
        }
    }

    private func libraryRow(_ action: QuickActionID) -> some View {
        let unavailableReason = libraryUnavailableReason(action)
        return SettingsToggleRow(
            symbol: action.symbolName,
            tint: action.tintColor,
            title: localization.string(action.titleKey),
            subtitle: unavailableReason.map { localization.string($0) }
                ?? localization.string(action.descriptionKey),
            isOn: Binding(
                get: { store.isQuickActionEnabled(action) },
                set: { store.setQuickAction(action, enabled: $0) }
            )
        )
        .disabled(unavailableReason != nil)
    }

    private func libraryActions(in category: QuickActionCategory) -> [QuickActionID] {
        category.actions.filter { !store.isQuickActionEnabled($0) }
    }

    /// Capability explanations for actions that cannot work on this Mac or in
    /// this permission state. `nil` means the action can be added.
    private func libraryUnavailableReason(_ action: QuickActionID) -> LocalizationKey? {
        switch action {
        case .lowPowerMode:
            guard !store.controlsLowPowerMode else { return nil }
            return .settingsQuickActionsRequiresPowerControl
        case .highPowerMode:
            guard highPowerMode.isSupported || highPowerMode.needsHelperUpdate else {
                return .quickActionsTileUnsupported
            }
            guard store.controlsLowPowerMode else {
                return .settingsQuickActionsRequiresPowerControl
            }
            return nil
        case .nightShift:
            return QuickActionShortcutSupport.isSupported(
                action,
                osVersion: ProcessInfo.processInfo.operatingSystemVersion
            ) ? nil : .quickActionsShortcutNeedsNewerOS
        case .keepScreenAwake, .keepSystemAwake, .lidSleepOff,
             .appearanceMode, .focusMode:
            return nil
        }
    }

    private func isCollapsed(_ category: QuickActionCategory) -> Bool {
        collapsedCategories.contains(category)
    }

    private func toggleCategory(_ category: QuickActionCategory) {
        if collapsedCategories.contains(category) {
            collapsedCategories.remove(category)
        } else {
            collapsedCategories.insert(category)
        }
    }

    // MARK: - Shortcuts-backed system controls

    private var systemShortcutsGroup: some View {
        SettingsGroup(localization.string(.settingsQuickActionsSystemShortcutsTitle)) {
            SettingsHintRow(
                text: localization.string(.settingsQuickActionsSystemShortcutsDescription)
            )
            SettingsCustomRow {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(QuickActionID.shortcutActions) { action in
                        HStack(spacing: 8) {
                            Image(systemName: action.symbolName)
                                .foregroundStyle(action.tintColor)
                                .frame(width: 18)
                            Text(localization.string(action.titleKey))
                                .font(.system(size: 12))
                            Spacer(minLength: 6)
                            Text(action.shortcutName ?? "")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Lid-sleep options and helper

    private var lidOptionsGroup: some View {
        SettingsGroup(
            localization.string(.quickActionsLidSleep),
            footnote: localization.string(.settingsKeepAwakeOnlyLid)
        ) {
            SettingsToggleRow(
                symbol: "powerplug",
                tint: .green,
                title: localization.string(.settingsKeepAwakeAllowBattery),
                isOn: $store.allowLidSleepOnBattery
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
