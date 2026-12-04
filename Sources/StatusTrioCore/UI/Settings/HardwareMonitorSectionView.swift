import SwiftUI

/// Settings → 监控: whether the module appears and its display groups — the
/// rings and the bottom bar — each with a master switch and per-item toggles.
/// Sampling cadences live in Settings → 数据采集 now.
struct HardwareMonitorSectionView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject private var helper: PrivilegedHelperManager = .shared
    @EnvironmentObject private var localization: Localization
    /// External volumes detected when the pane appears, for the SSD external
    /// picker. Loaded once here rather than on every body evaluation.
    @State private var externalVolumes: [DiskVolumeReading] = []

    var body: some View {
        SettingsPage {
            panelDisplayGroup
            ringGroup
            if store.showsHardwareRings { externalDiskGroup }
            bottomBarGroup
            fanControlGroup
            speedUnitGroup
            colorGroup
            advancedThresholdGroup
        }
        .onAppear {
            externalVolumes = DiskCapacityReader.externalVolumes()
            helper.refreshForApprovalSettings()
        }
    }

    /// SSD external-drive statistics: whether the ring percentage pools the
    /// ticked external volumes, and which external volumes are ticked. Ticked
    /// volumes feed the small external total under the SSD ring.
    private var externalDiskGroup: some View {
        SettingsGroup(
            localization.string(.hardwareMonitorExternalDiskGroup),
            footnote: localization.string(.hardwareMonitorExternalDiskListDescription)
        ) {
            SettingsToggleRow(
                symbol: "externaldrive",
                tint: .teal,
                title: localization.string(.hardwareMonitorIncludeExternalInPercent),
                subtitle: localization.string(.hardwareMonitorIncludeExternalInPercentDescription),
                isOn: $store.hardwareSSDIncludeExternalInPercent
            )
            SettingsDivider()
            if externalVolumes.isEmpty {
                SettingsRow(title: localization.string(.hardwareMonitorExternalDiskEmpty)) {
                    EmptyView()
                }
            } else {
                ForEach(Array(externalVolumes.enumerated()), id: \.element.id) { index, volume in
                    SettingsRow(
                        "externaldrive",
                        tint: .teal,
                        title: volume.name,
                        subtitle: localization.format(.hardwareDetailDiskAvailable,
                                                      HardwareDetailFormat.bytes(volume.freeBytes),
                                                      HardwareDetailFormat.bytes(volume.totalBytes))
                    ) {
                        Toggle("", isOn: Binding(
                            get: { store.hardwareSSDExternalVolumePaths.contains(volume.mountPath) },
                            set: { store.setHardwareSSDExternalVolume(path: volume.mountPath, included: $0) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                    }
                    if index < externalVolumes.count - 1 { SettingsDivider() }
                }
            }
        }
    }

    /// Advanced per-metric settings (warning/critical thresholds, display range,
    /// speed cap) for every hardware metric, mirroring the ring's advanced group.
    /// The network trend scale sits here because it shares the speed caps with
    /// the download/upload metric rows.
    private var advancedThresholdGroup: some View {
        HardwareMetricAdvancedGroup(
            store: store,
            metrics: HardwareMonitorMetric.allCases.filter {
                !$0.usesStatusSnapshot && $0 != .memoryPressure
            },
            title: .settingsHardwareRingGroupAdvanced,
            showsReset: true
        )
    }

    /// The panel card and its Top Apps switch belong together: both decide what
    /// the status panel shows. Sampling cadence stays on the collection page.
    private var panelDisplayGroup: some View {
        SettingsGroup(
            localization.string(.settingsTabPanel),
            footnote: localization.string(.hardwareMonitorSettingsShowInPanelDescription)
        ) {
            SettingsToggleRow(
                symbol: "rectangle.bottomthird.inset.filled",
                tint: .blue,
                title: localization.string(.hardwareMonitorSettingsShowInPanel),
                subtitle: nil,
                isOn: Binding(
                    get: { store.enabledPopupSections.contains(.hardwareMonitor) },
                    set: { store.setPopupSection(.hardwareMonitor, enabled: $0) }
                )
            )
            SettingsDivider()
            SettingsToggleRow(
                symbol: "list.number",
                tint: .orange,
                title: localization.string(.hardwareMonitorSettingsTopApps),
                subtitle: localization.string(.hardwareMonitorSettingsTopAppsDescription),
                isOn: Binding(
                    get: { store.showsHardwareTopApps },
                    set: { store.showsHardwareTopApps = $0 }
                )
            )
        }
    }

    private var colorGroup: some View {
        SettingsGroup(localization.string(.hardwareMonitorSettingsColorTitle)) {
            SettingsCustomRow {
                VStack(spacing: 0) {
                    ForEach(Array(colorGroups.enumerated()), id: \.offset) { groupIndex, group in
                        if groupIndex > 0 { SettingsDivider() }
                        Text(group.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                            .padding(.bottom, 2)
                        ForEach(Array(group.options.enumerated()), id: \.element) { rowIndex, row in
                            if rowIndex > 0 { SettingsDivider() }
                            HStack(alignment: .center, spacing: 8) {
                                HardwareMetricSymbolView(symbol: row.symbol, box: 20, glyph: 14)
                                Text(localization.string(row.titleKey))
                                    .font(.system(size: 13))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                IconDesignerColorWell(
                                    selection: colorBinding(for: row),
                                    onEditingChanged: { _ in }
                                )
                                .frame(width: 40, height: 20)
                                .accessibilityLabel(localization.string(row.titleKey))
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }

            SettingsDivider()
            HStack {
                Button(localization.string(.hardwareMonitorSettingsResetColors)) {
                    store.hardwareMonitorMetricColors = [:]
                    store.hardwareDiskRingColor = HardwareRingColorConfiguration.solidStateDriveColor
                }
                .disabled(store.hardwareMonitorMetricColors.isEmpty
                          && store.hardwareDiskRingColor == HardwareRingColorConfiguration.solidStateDriveColor)
                Spacer()
            }
            .padding(.leading, SettingsMetrics.dividerInset)
            .padding(.trailing, SettingsMetrics.rowPaddingH)
            .padding(.vertical, SettingsMetrics.rowPaddingV)
        }
    }

    /// One colour row in the monitor colour group. SSD (disk capacity) is not a
    /// sampled `HardwareMonitorMetric`, so it is a distinct case alongside the
    /// metric-backed rows.
    private enum ColorRow: Hashable {
        case metric(HardwareMonitorMetric)
        case disk

        var symbol: String {
            switch self {
            case .metric(let metric): metric.systemImage
            case .disk: "internaldrive"
            }
        }

        var titleKey: LocalizationKey {
            switch self {
            case .metric(let metric): metric.titleKey
            case .disk: .hardwareMonitorSettingsItemDiskCapacity
            }
        }
    }

    private var colorGroups: [(title: String, options: [ColorRow])] {
        [
            ("CPU", [.metric(.cpuUsage), .metric(.cpuTemperature)]),
            ("GPU", [.metric(.gpuUsage), .metric(.gpuTemperature)]),
            (localization.string(.settingsHardwareRingGroupOther),
             HardwareMonitorMetric.colorEditableArcMetrics.map { ColorRow.metric($0) } + [.disk])
        ]
    }

    /// The shared metric colour, editable here and in the ring's colour rows.
    private func colorBinding(for row: ColorRow) -> Binding<Color> {
        switch row {
        case .metric(let metric):
            return Binding(
                get: { IconAppearanceColorConversion.color(from: store.hardwareColor(for: metric)) },
                set: { store.setHardwareColor(IconAppearanceColorConversion.iconRGBA(from: $0), for: metric) }
            )
        case .disk:
            return Binding(
                get: { IconAppearanceColorConversion.color(from: store.hardwareDiskRingColor) },
                set: { store.hardwareDiskRingColor = IconAppearanceColorConversion.iconRGBA(from: $0).normalized() }
            )
        }
    }

    /// Rings and everything that changes how they read: which slots are drawn,
    /// the split-gap progress, temperature monitoring and the value shown inside
    /// each ring. One card keeps the master switch and the settings it governs
    /// together. Temperature monitoring stays visible when the rings are off,
    /// because it decides whether temperatures are read at all.
    private var ringGroup: some View {
        SettingsGroup(localization.string(.hardwareMonitorSettingsGroupRings)) {
            SettingsToggleRow(
                symbol: "circle.dashed",
                tint: .blue,
                title: localization.string(.hardwareMonitorSettingsShowRings),
                subtitle: localization.string(.hardwareMonitorSettingsShowRingsDescription),
                isOn: Binding(
                    get: { store.showsHardwareRings },
                    set: { store.showsHardwareRings = $0 }
                )
            )
            if store.showsHardwareRings {
                itemToggleRows {
                    ForEach(Array(HardwareRingSlot.allCases.enumerated()), id: \.element) { index, slot in
                        if index > 0 { SettingsDivider() }
                        perItemToggleRow(
                            title: localization.string(slot.titleKey),
                            isOn: store.enabledHardwareRingSlots.contains(slot),
                            canTurnOff: store.enabledHardwareRingSlots.count > 1,
                            set: { store.setHardwareRingSlot(slot, enabled: $0) }
                        )
                    }
                }
                SettingsDivider()
                SettingsToggleRow(
                    symbol: "circle.lefthalf.filled",
                    tint: .blue,
                    title: localization.string(.hardwareMonitorSettingsSplitGapProgress),
                    subtitle: localization.string(.hardwareMonitorSettingsSplitGapProgressDescription),
                    isOn: $store.hardwareRingSplitGapProgress
                )
            }
            SettingsDivider()
            SettingsToggleRow(
                symbol: "thermometer.medium",
                tint: .orange,
                title: localization.string(.hardwareMonitorSettingsTemperatureMonitoring),
                subtitle: nil,
                isOn: Binding(
                    get: { store.hardwareTemperatureMonitoringEnabled },
                    set: { store.hardwareTemperatureMonitoringEnabled = $0 }
                )
            )
            SettingsHintRow(
                text: localization.string(.hardwareMonitorSettingsTemperatureMonitoringDescription)
            )
            if store.showsHardwareRings {
                SettingsDivider()
                ringCenterRow(title: localization.string(.hardwareMonitorRingCenterCPU),
                              symbol: "cpu", tint: .blue,
                              selection: Binding(
                                get: {
                                    store.hardwareTemperatureMonitoringEnabled
                                        ? store.cpuRingCenterContent : .frequency
                                },
                                set: { store.cpuRingCenterContent = $0 }),
                              options: store.hardwareTemperatureMonitoringEnabled
                                  ? HardwareRingCenterContent.allCases : [.frequency])
                SettingsDivider()
                ringCenterRow(title: localization.string(.hardwareMonitorRingCenterGPU),
                              symbol: "cpu", tint: .purple,
                              selection: Binding(get: { store.gpuRingCenterContent },
                                                 set: { store.gpuRingCenterContent = $0 }),
                              options: [.temperature])
                SettingsDivider()
                ringValueRow(title: localization.string(.hardwareMonitorMemory),
                             symbol: "memorychip", tint: .purple,
                             selection: Binding(get: { store.memoryRingDisplayMode },
                                                set: { store.memoryRingDisplayMode = $0 }),
                             label: { localization.string($0.titleKey) })
                SettingsDivider()
                ringValueRow(title: localization.string(.hardwareMonitorRingValueSSD),
                             symbol: "internaldrive", tint: .teal,
                             selection: Binding(get: { store.ssdRingDisplayMode },
                                                set: { store.ssdRingDisplayMode = $0 }),
                             label: { localization.string($0.titleKey) })
                SettingsHintRow(
                    text: localization.string(.hardwareMonitorRingValueGroupDescription)
                )
            }
        }
    }

    /// What each ring shows in its centre, when the temperature options apply.
    private func ringCenterRow(title: String, symbol: String, tint: Color,
                               selection: Binding<HardwareRingCenterContent>,
                               options: [HardwareRingCenterContent]) -> some View {
        SettingsRow(symbol, tint: tint, title: title, subtitle: nil) {
            Picker(title, selection: selection) {
                ForEach(options) { content in
                    Text(localization.string(content.titleKey)).tag(content)
                }
            }
            .labelsHidden()
            .settingsMenuPickerWidth()
        }
    }

    private func ringValueRow<Mode: RawRepresentable & CaseIterable & Identifiable & Hashable>(
        title: String, symbol: String, tint: Color,
        selection: Binding<Mode>,
        options: [Mode]? = nil,
        label: @escaping (Mode) -> String
    ) -> some View where Mode.RawValue == String {
        let choices = options ?? Array(Mode.allCases)
        return SettingsRow(symbol, tint: tint, title: title, subtitle: nil) {
            Picker(title, selection: selection) {
                ForEach(choices, id: \.id) { mode in
                    Text(label(mode)).tag(mode)
                }
            }
            .labelsHidden()
            .settingsMenuPickerWidth()
        }
    }

    /// How network and disk rates spell their unit. Applies to the summary row
    /// and to menu-bar instances; the fixed icon-ring gap stays compact.
    private var speedUnitGroup: some View {
        SettingsGroup(localization.string(.hardwareMonitorSettingsGroupSpeedUnit)) {
            ringValueRow(title: localization.string(.hardwareMonitorSettingsSpeedUnit),
                         symbol: "speedometer", tint: .indigo,
                         selection: Binding(get: { store.hardwareSpeedUnitStyle },
                                            set: { store.hardwareSpeedUnitStyle = $0 }),
                         label: { localization.string($0.titleKey) })
            SettingsHintRow(
                text: localization.string(.hardwareMonitorSettingsSpeedUnitDescription)
            )
        }
    }

    private var bottomBarGroup: some View {
        SettingsGroup(localization.string(.hardwareMonitorSettingsGroupBottomBar)) {
            SettingsToggleRow(
                symbol: "chart.bar",
                tint: .green,
                title: localization.string(.hardwareMonitorSettingsShowSummaryRow),
                subtitle: localization.string(.hardwareMonitorSettingsShowSummaryRowDescription),
                isOn: Binding(
                    get: { store.showsHardwareSummaryRow },
                    set: { store.showsHardwareSummaryRow = $0 }
                )
            )
            if store.showsHardwareSummaryRow {
                itemToggleRows {
                    ForEach(Array(HardwareSummaryMetric.allCases.enumerated()), id: \.element) { index, metric in
                        if index > 0 { SettingsDivider() }
                        perItemToggleRow(
                            title: localization.string(metric.titleKey),
                            isOn: store.enabledHardwareSummaryMetrics.contains(metric),
                            canTurnOff: store.enabledHardwareSummaryMetrics.count > 1,
                            set: { store.setHardwareSummaryMetric(metric, enabled: $0) }
                        )
                    }
                }
            }
        }
    }

    private var fanControlGroup: some View {
        let needsApproval = helper.requiresApproval && !helper.isReady

        return SettingsGroup(
            localization.string(.fanControlTitle),
            footnote: localization.string(.fanControlFootnote)
        ) {
            if helper.isAvailable {
                SettingsToggleRow(
                    symbol: "fanblades",
                    tint: .cyan,
                    title: localization.string(.fanControlTitle),
                    subtitle: localization.string(.fanControlDescription),
                    subtitleStatus: helper.isEnabled ? fanControlHelperStatus : nil,
                    isOn: $store.controlsFans
                )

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

                if store.controlsFans {
                    SettingsDivider()
                    SettingsToggleRow(
                        symbol: "switch.2",
                        tint: .teal,
                        title: localization.string(.fanControlIndependent),
                        subtitle: localization.string(.fanControlIndependentDescription),
                        isOn: $store.fanControlIndependent
                    )
                }
            } else {
                SettingsHintRow(text: localization.string(.lowPowerModeHelperUnavailable))
            }
        }
    }

    private var fanControlHelperStatus: Text {
        Text(localization.string(
            helper.isReady ? .lowPowerModeHelperReady : .lowPowerModeHelperUnavailable
        ))
        .foregroundColor(helper.isReady ? Color.green : Color.secondary)
    }

    /// The indented list of per-item toggles under an enabled block.
    private func itemToggleRows<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
    }

    /// A compact indented toggle for one item inside an enabled block. Texts sit
    /// in the same column as the parent rows' titles; the switch sits at the
    /// trailing edge. The last remaining item of a block cannot be turned off.
    private func perItemToggleRow(title: String, isOn: Bool, canTurnOff: Bool,
                                  set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("", isOn: Binding(get: { isOn }, set: { set($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(isOn && !canTurnOff)
        }
        .padding(.leading, SettingsMetrics.dividerInset)
        .padding(.trailing, SettingsMetrics.rowPaddingH)
        .padding(.vertical, 7)
    }
}
