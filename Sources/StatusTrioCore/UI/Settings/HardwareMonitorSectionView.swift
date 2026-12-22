import SwiftUI

/// Settings → 监控: whether the module appears and its display groups — the
/// rings and the bottom bar — each with a master switch and per-item toggles.
/// Sampling cadences live in Settings → 数据采集 now.
struct HardwareMonitorSectionView: View {
    @ObservedObject var store: SettingsStore
    @EnvironmentObject private var localization: Localization
    /// External volumes detected when the pane appears, for the SSD external
    /// picker. Loaded once here rather than on every body evaluation.
    @State private var externalVolumes: [DiskVolumeReading]?

    var body: some View {
        SettingsPage {
            panelDisplayGroup
            ringGroup
            if store.showsHardwareRings { externalDiskGroup }
            bottomBarGroup
            speedUnitGroup
            temperatureUnitGroup
            HardwareMonitorColorGroup(store: store)
            advancedThresholdGroup
        }
        .task(id: store.showsHardwareRings) {
            guard store.showsHardwareRings else { return }
            let volumes = await DiskCapacityReader.loadExternalVolumes()
            guard !Task.isCancelled else { return }
            externalVolumes = volumes
        }
    }

    /// SSD external-drive statistics: whether the ring percentage pools the
    /// ticked external volumes, and which external volumes are ticked. Ticked
    /// volumes feed the small external total under the SSD ring.
    private var externalDiskGroup: some View {
        SettingsGroup(
            localization.string(.hardwareMonitorExternalDiskGroup),
            footnote: localization.string(.hardwareMonitorExternalDiskListDescription),
            revealID: "monitor.group.externalDisk"
        ) {
            SettingsToggleRow(
                symbol: "externaldrive",
                tint: .teal,
                title: localization.string(.hardwareMonitorIncludeExternalInPercent),
                subtitle: localization.string(.hardwareMonitorIncludeExternalInPercentDescription),
                isOn: $store.hardwareSSDIncludeExternalInPercent
            )
            if let externalVolumes, externalVolumes.isEmpty {
                SettingsDivider()
                SettingsRow(title: localization.string(.hardwareMonitorExternalDiskEmpty)) {
                    EmptyView()
                }
            } else if let externalVolumes {
                SettingsDivider()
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
                !$0.usesStatusSnapshot && $0 != .memoryPressure && $0 != .cpuFrequency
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
            footnote: localization.string(.hardwareMonitorSettingsShowInPanelDescription),
            revealID: "monitor.group.panel"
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

    /// Rings and everything that changes how they read: which slots are drawn,
    /// the split-gap progress, temperature monitoring and the value shown inside
    /// each ring. One card keeps the master switch and the settings it governs
    /// together. Temperature monitoring stays visible when the rings are off,
    /// because it decides whether temperatures are read at all.
    private var ringGroup: some View {
        SettingsGroup(
            localization.string(.hardwareMonitorSettingsGroupRings),
            revealID: "monitor.group.rings"
        ) {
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
            SettingsDivider()
            SettingsToggleRow(
                symbol: "memorychip",
                tint: .purple,
                title: localization.string(.hardwareMonitorSettingsIncludePurgeable),
                subtitle: nil,
                isOn: $store.includesPurgeableInMemoryUsed
            )
            SettingsHintRow(
                text: localization.string(.hardwareMonitorSettingsIncludePurgeableDescription)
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
        SettingsGroup(
            localization.string(.hardwareMonitorSettingsGroupSpeedUnit),
            revealID: "monitor.group.speedUnit"
        ) {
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

    /// How the icon ring and menu-bar text spell a temperature. The detail
    /// pages keep the full unit, so only the space-constrained readouts follow
    /// this choice. Full widens the ring's top gap to clear the extra glyph.
    private var temperatureUnitGroup: some View {
        SettingsGroup(
            localization.string(.hardwareMonitorSettingsGroupTemperatureUnit),
            revealID: "monitor.group.temperatureUnit"
        ) {
            ringValueRow(title: localization.string(.hardwareMonitorSettingsTemperatureUnit),
                         symbol: "thermometer.medium", tint: .orange,
                         selection: Binding(
                            get: { store.hardwareRingConfiguration.temperatureUnitStyle },
                            set: { store.hardwareRingConfiguration.temperatureUnitStyle = $0 }
                         ),
                         label: { localization.string($0.titleKey) })
            SettingsHintRow(
                text: localization.string(.hardwareMonitorSettingsTemperatureUnitDescription)
            )
        }
    }

    private var bottomBarGroup: some View {
        SettingsGroup(
            localization.string(.hardwareMonitorSettingsGroupBottomBar),
            revealID: "monitor.group.bottomBar"
        ) {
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
                        if metric == .ane, store.enabledHardwareSummaryMetrics.contains(.ane) {
                            SettingsHintRow(text: localization.string(.hardwareMonitorANEHelp))
                        }
                    }
                }
            }
        }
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
