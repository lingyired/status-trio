import AppKit
import Combine
import SwiftUI

/// Settings for how the battery indicator is drawn in the status icon.
struct BatterySectionView: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    @Binding var previewIsDark: Bool
    var chargeToFullNow: ChargeToFullNowController? = nil
    /// Legacy macOS 13-15 charge limit.
    var legacyChargeLimit: LegacyChargeLimitController? = nil
    @EnvironmentObject private var localization: Localization
    @ObservedObject private var helper: PrivilegedHelperManager = .shared
    @State private var showsCancelEnableConfirmation = false
    /// Only the battery value is read directly; folding its subscription in
    /// keeps volume and Wi-Fi publishes from re-rendering the whole pane.
    @State private var batterySlice: BatteryStatus?
    /// The icon this page's shared battery groups edit. The battery page always
    /// edits the main icon, so the box is built from the observed store and
    /// cannot be injected.
    @StateObject private var iconEditor: IconEditorContextBox

    init(
        store: SettingsStore,
        statusStore: SystemStatusStore,
        previewIsDark: Binding<Bool>,
        chargeToFullNow: ChargeToFullNowController? = nil,
        legacyChargeLimit: LegacyChargeLimitController? = nil
    ) {
        self.store = store
        self.statusStore = statusStore
        self._previewIsDark = previewIsDark
        self.chargeToFullNow = chargeToFullNow
        self.legacyChargeLimit = legacyChargeLimit
        _iconEditor = StateObject(
            wrappedValue: IconEditorContextBox(SettingsIconEditorContext(store: store))
        )
    }

    var body: some View {
        // Battery is a single pane now: icon appearance lives under App Icon,
        // and the behaviour controls are grouped by card on one page. The live
        // status-icon preview stays pinned at the top like the other icon pages.
        SettingsPage(pinnedHeader: {
            StatusIconPreviewCard(
                store: store,
                statusStore: statusStore,
                isDarkBackground: $previewIsDark
            )
        }) {
            fullBatteryContent
        }
        .onAppear { helper.refreshForApprovalSettings() }
        .onReceive(statusStore.$snapshot.map { $0.battery }.removeDuplicates()) {
            batterySlice = $0
        }
    }

    private var battery: BatteryStatus {
        batterySlice ?? statusStore.snapshot.battery
    }

    @ViewBuilder
    private var fullBatteryContent: some View {
        // Any notice comes first, then the panel show/hide group.
        if !battery.isPresent {
            noBatteryNoticeGroup
        }
        panelVisibilityGroup
        // The "Charging" group (native charge-to-full) belongs to macOS 26.4+.
        // macOS 13–15 get their own limiter group; 16–26.3 show neither.
        if ChargeLimitSystemVersionGate.showsNativeChargingGroup() {
            chargeManagementGroup
        }
        chargeLimitGroup
        if helper.isAvailable {
            powerModesGroup
        } else {
            SettingsGroup(localization.string(.settingsBatteryGroupPowerModes)) {
                SettingsHintRow(text: localization.string(.lowPowerModeHelperUnavailable))
            }
        }
        powerFlowGroup
        BatteryStatusColorsGroup(
            context: iconEditor,
            hasBattery: battery.isPresent && !store.isNoBatterySimulationActive
        )
        // #362: the top-marker choices mirror the App Icon page's group. Both
        // edit the same layered fields through the main icon's store-backed
        // context, so editing either updates both.
        BatteryTopMarkersGroup(
            context: iconEditor,
            hasBattery: battery.isPresent && !store.isNoBatterySimulationActive
        )
    }

    /// Quick show/hide of the battery module in the status panel.
    private var panelVisibilityGroup: some View {
        SettingsGroup(
            localization.string(.settingsNetworkPanelGroup),
            revealID: "battery.group.panel"
        ) {
            SettingsToggleRow(
                symbol: PopupSection.battery.systemImage,
                tint: .green,
                title: localization.string(.settingsPanelShowBattery),
                subtitle: localization.string(.settingsPanelShowItemDescription),
                isOn: popupSectionBinding(.battery)
            )
        }
    }

    private func popupSectionBinding(_ section: PopupSection) -> Binding<Bool> {
        Binding(
            get: { store.enabledPopupSections.contains(section) },
            set: { store.setPopupSection(section, enabled: $0) }
        )
    }

    /// Explain why a Mac without a battery does not display a battery percentage.
    private var noBatteryNoticeGroup: some View {
        SettingsGroup {
            SettingsHintRow(text: localization.string(.settingsBatteryNoBatteryNotice))
        }
    }

    /// Charge limit: PR #207's managed native cap on 26.4+, otherwise the
    /// legacy macOS 13-15 cap. Both are separate from the charging actions
    /// above, so the native "charge to full now" stays independent.
    @ViewBuilder
    private var chargeLimitGroup: some View {
        if let legacyChargeLimit,
                  LegacyChargeLimitPlatformEligibility.isEligibleCurrent(
                      hasInternalBattery: statusStore.snapshot.battery.isPresent
                  ) {
            LegacyChargeLimitSettingsView(
                controller: legacyChargeLimit,
                requestHelperApproval: { helper.ensureSharedHelperRegistered() },
                showsPanelButton: $store.showsLegacyChargeToFullButton,
                sleepPolicy: $store.legacySleepPolicy,
                openBatterySettings: {
                    for url in StatusBarController.batterySettingsURLs
                    where NSWorkspace.shared.open(url) {
                        return
                    }
                }
            )
        }
    }

    /// Confirming an off->on transition keeps the system-limit write explicit.
    private var chargeCancelToggle: Binding<Bool> {
        Binding(
            get: { store.enablesChargeToFullCancel },
            set: { newValue in
                if newValue, !store.enablesChargeToFullCancel {
                    showsCancelEnableConfirmation = true
                } else {
                    store.enablesChargeToFullCancel = newValue
                }
            }
        )
    }

    /// "Charging" group: the temporary full-charge action, its restore-limit
    /// control, and the explanatory note.
    private var chargeManagementGroup: some View {
        SettingsGroup(
            localization.string(.settingsBatteryGroupCharging),
            revealID: "battery.group.charging"
        ) {
            chargeManagementContent
        }
    }

    @ViewBuilder
    private var chargeManagementContent: some View {
        SettingsToggleRow(
            symbol: "bolt.badge.clock.fill",
            tint: .green,
            title: localization.string(.settingsBatteryShowChargeToFullNow),
            subtitle: localization.string(.settingsBatteryShowChargeToFullNowDescription)
                + "\n"
                + localization.string(.settingsBatteryChargeToFullNowOptimizedNote),
            isOn: $store.showsChargeToFullNowButton
        )

        if let chargeToFullNow {
            ChargeToFullNowDiagnosticsView(
                controller: chargeToFullNow,
                battery: battery,
                batterySectionVisible: store.enabledPopupSections.contains(.battery)
                    && store.popupSectionOrder.contains(.battery),
                enabled: store.showsChargeToFullNowButton
            )
        } else if store.showsChargeToFullNowButton {
            Text(localization.string(.settingsBatteryChargeHiddenControllerUnavailable))
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.bottom, 8)
        }

        SettingsDivider()

        SettingsToggleRow(
            symbol: "arrow.uturn.backward.circle.fill",
            tint: .green,
            title: localization.string(.settingsBatteryEnableChargeToFullCancel),
            subtitle: localization.string(
                .settingsBatteryEnableChargeToFullCancelDescription
            ),
            isOn: chargeCancelToggle
        )
        .alert(
            localization.string(
                .settingsBatteryEnableChargeToFullCancelConfirmTitle
            ),
            isPresented: $showsCancelEnableConfirmation
        ) {
            Button(
                localization.string(
                    .settingsBatteryEnableChargeToFullCancelConfirmAction
                )
            ) {
                store.enablesChargeToFullCancel = true
            }
            Button(
                localization.string(
                    .settingsBatteryEnableChargeToFullCancelConfirmDecline
                ),
                role: .cancel
            ) {}
        } message: {
            Text(
                localization.string(
                    .settingsBatteryEnableChargeToFullCancelConfirmMessage
                )
            )
        }

        if store.enablesChargeToFullCancel {
            SettingsDivider()

            // Cancelling writes this value back explicitly. macOS removes the
            // persisted charge limit while its temporary override runs, so the
            // user chooses the restore target instead of the app guessing it.
            SettingsRow(
                "arrow.uturn.backward.circle",
                tint: .green,
                title: localization.string(.settingsBatteryRestoreLimit),
                subtitle: localization.string(
                    .settingsBatteryRestoreLimitDescription
                ),
                trailing: {
                    HStack(spacing: 8) {
                        Slider(
                            value: Binding(
                                get: { store.chargeToFullRestoreLimit },
                                set: {
                                    store.chargeToFullRestoreLimit =
                                        $0.rounded()
                                }
                            ),
                            in: SettingsStore.chargeToFullRestoreLimitRange,
                            step: 5
                        )
                        .controlSize(.small)
                        .frame(width: 90)
                        .accessibilityLabel(
                            localization.string(.settingsBatteryRestoreLimit)
                        )
                        .accessibilityValue(
                            "\(Int(store.chargeToFullRestoreLimit))%"
                        )

                        Text("\(Int(store.chargeToFullRestoreLimit))%")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            )
        }

    }

    /// The privileged power-mode control and the low-battery automation.
    private var powerModesGroup: some View {
        SettingsGroup(
            localization.string(.settingsBatteryGroupPowerModes),
            revealID: "battery.group.powerModes"
        ) {
            lowPowerModeGroup
        }
    }

    /// Power flow and energy rankings.
    private var powerFlowGroup: some View {
        SettingsGroup(
            localization.string(.settingsBatteryGroupPower),
            revealID: "battery.group.powerFlow"
        ) {
            powerFlowContent
        }
    }

    @ViewBuilder
    private var powerFlowContent: some View {
        SettingsToggleRow(
            symbol: "chart.bar.fill",
            tint: .teal,
            title: localization.string(.settingsBatteryPowerInfoBar),
            subtitle: localization.string(.settingsBatteryPowerInfoBarDescription),
            isOn: $store.showsBatteryPowerInfoBar
        )

            SettingsDivider()

            SettingsToggleRow(symbol: "arrow.triangle.branch", tint: .orange,
                title: localization.string(.settingsBatteryPowerFlowDiagram),
                subtitle: localization.string(.settingsBatteryPowerFlowDiagramDescription),
                isOn: $store.showsBatteryPowerFlow)
            SettingsDivider()
            SettingsToggleRow(symbol: "app", tint: .purple,
                title: localization.string(.batteryHighEnergyApps),
                subtitle: localization.string(.batteryEnergyMonitoringDescription),
                isOn: $store.showsHighEnergyApps)
            SettingsDivider()
            SettingsHintRow(text: localization.string(.collectionNoteAppEnergy))
            SettingsDivider()
            Text(localization.string(.settingsBatteryPowerFlowDescription))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Give the trailing note its own row padding so it is never
                // clipped by the card's bottom edge.
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.vertical, SettingsMetrics.rowPaddingV)
    }

    /// The feature opt-in registers the helper if needed. Turning it off stops
    /// helper contact but keeps registration and system approval intact.
    private var lowPowerModeGroup: some View {
        let needsApproval = helper.requiresApproval && !helper.isReady

        return VStack(alignment: .leading, spacing: 6) {
            SettingsToggleRow(
                symbol: "leaf.fill",
                tint: .green,
                title: localization.string(.lowPowerModeControl),
                subtitle: localization.string(.lowPowerModeControlDescription),
                // Reported on the description's own line: one short state, not
                // a block of rows under the switch.
                subtitleStatus: helper.isEnabled ? lowPowerModeHelperStatus : nil,
                isOn: $store.controlsLowPowerMode
            )
            .disabled(!helper.isAvailable)

            // Native approval and verified helper access can differ. Keep the
            // pane accessible; only warn when approval is pending and access
            // is unverified.
            if helper.isAvailable {
                Button {
                    helper.openLoginItemsSettings()
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: needsApproval
                            ? "exclamationmark.triangle.fill"
                            : "info.circle")
                            .foregroundStyle(needsApproval ? Color.orange : Color.secondary)
                        Text(localization.string(
                            needsApproval
                                ? .lowPowerModeRequiresApproval
                                : (helper.isReady ? .lowPowerModeOpenLoginItems : .lowPowerModeApprovalHint)
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.string(.lowPowerModeOpenLoginItems))
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.bottom, 6)
            }

            if helper.didFailLastOperation {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localization.string(.lowPowerModeFailure))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let message = helper.lastErrorMessage {
                            Text(message)
                                .font(.caption2)
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, SettingsMetrics.rowPaddingH)
                .padding(.bottom, 6)
            }

            SettingsDivider()
            SettingsToggleRow(
                symbol: "switch.2",
                tint: .teal,
                title: localization.string(.settingsBatteryPowerModeButtons),
                subtitle: localization.string(.settingsBatteryPowerModeButtonsDescription),
                isOn: $store.showsBatteryPowerModeButtons
            )

            // #246: the automation needs the helper-backed switch, so it stays
            // visible only while the helper can run, and disabled until the
            // user has turned the Low Power Mode control on.
            if helper.isAvailable, HighPowerModeController.supportsCurrentPlatform,
               battery.isPresent {
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "battery.25",
                    tint: .green,
                    title: localization.string(.lowPowerModeAutoEnable),
                    subtitle: localization.string(.lowPowerModeAutoEnableDescription),
                    isOn: $store.autoEnablesLowPowerMode
                )
                .disabled(!helper.isEnabled)

                // Its own threshold, separate from the critical colour level:
                // a 90% automation threshold must not paint the icon red at 90%.
                if store.autoEnablesLowPowerMode {
                    SettingsDivider()
                    SettingsRow(
                        "slider.horizontal.3",
                        tint: .green,
                        title: localization.string(.autoLowPowerThreshold),
                        subtitle: localization.string(.autoLowPowerThresholdDescription)
                    ) {
                        HStack(spacing: 8) {
                            Slider(
                                value: Binding(
                                    get: { store.autoLowPowerThreshold },
                                    set: { store.autoLowPowerThreshold = $0.rounded() }
                                ),
                                in: SettingsStore.autoLowPowerThresholdRange
                            )
                            .frame(width: 130)
                            .controlSize(.small)
                            .accessibilityLabel(
                                localization.string(.autoLowPowerThreshold)
                            )
                            .accessibilityValue("\(Int(store.autoLowPowerThreshold))%")

                            Text("\(Int(store.autoLowPowerThreshold))%")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }

                // #423: the opposite direction of the automation above, with
                // its own switch and threshold so either one can run alone.
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "battery.100",
                    tint: .green,
                    title: localization.string(.lowPowerModeAutoDisable),
                    subtitle: localization.string(.lowPowerModeAutoDisableDescription),
                    isOn: $store.autoDisablesLowPowerModeAtThreshold
                )
                .disabled(!helper.isEnabled)

                if store.autoDisablesLowPowerModeAtThreshold {
                    SettingsDivider()
                    SettingsRow(
                        "slider.horizontal.3",
                        tint: .green,
                        title: localization.string(.autoLowPowerDisableThreshold),
                        subtitle: localization.string(.autoLowPowerDisableThresholdDescription)
                    ) {
                        HStack(spacing: 8) {
                            Slider(
                                value: Binding(
                                    get: { store.lowPowerAutoDisableThreshold },
                                    set: { store.lowPowerAutoDisableThreshold = $0.rounded() }
                                ),
                                in: SettingsStore.lowPowerAutoDisableThresholdRange
                            )
                            .frame(width: 130)
                            .controlSize(.small)
                            .accessibilityLabel(
                                localization.string(.autoLowPowerDisableThreshold)
                            )
                            .accessibilityValue("\(Int(store.lowPowerAutoDisableThreshold))%")

                            Text("\(Int(store.lowPowerAutoDisableThreshold))%")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }


    /// One state, carried by the description instead of a line of its own.
    ///
    /// The native approval value is deliberately not repeated here: it can stay
    /// "pending" on a system where the helper already answers, and the approval
    /// hint below the row already asks for the one thing the user can do about
    /// it.
    private var lowPowerModeHelperStatus: Text {
        Text(localization.string(
            helper.isReady ? .lowPowerModeHelperReady : .lowPowerModeHelperUnavailable
        ))
        .foregroundColor(helper.isReady ? Color.green : Color.secondary)
    }

}

