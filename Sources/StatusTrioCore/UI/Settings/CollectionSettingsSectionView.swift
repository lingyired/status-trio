import SwiftUI

/// Settings → 数据采集. One row per collector; hardware rows expose the one
/// cadence every consumer shares. The page never registers a demand, so opening
/// it cannot start sampling.
struct CollectionSettingsSectionView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var statusStore: SystemStatusStore
    @ObservedObject var hardware: HardwareMetricsService
    @EnvironmentObject private var localization: Localization
    @State private var presetChangeSummary: String?

    private var runningCount: Int { hardware.activeCollectors.count }
    private var pausedCount: Int {
        CollectionCollector.hardwareCollectors.count - runningCount
    }
    private var fastestSeconds: Int? {
        let values = CollectionCollector.hardwareCollectors
            .filter { hardware.activeCollectors.contains($0) }
            .map { store.hardwareCadenceSeconds(for: $0) }
        return values.min()
    }

    var body: some View {
        SettingsPage {
            statusLine
            Text(localization.string(.collectionPageSubtitle))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
            Text(localization.string(.collectionNoteTargetCadence))
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
            interfaceGroup
            presetGroup
            hardwareGroup
            systemGroup
            appsGroup
            onDemandGroup
            historyGroup
            footnote
        }
    }

    private var statusLine: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(runningCount > 0 ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 7, height: 7)
            Text(localization.format(.collectionStatusSummaryFormat, runningCount, pausedCount))
            if let fastestSeconds {
                Text("·").foregroundStyle(.tertiary)
                Text(localization.format(.collectionStatusFastestFormat, fastestSeconds))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 2)
    }

    private var presetGroup: some View {
        SettingsGroup(localization.string(.collectionGroupPresets)) {
            SettingsRow(
                "slider.horizontal.3",
                tint: .purple,
                title: localization.string(.collectionRowPreset),
                subtitle: presetSubtitle
            ) {
                Picker("", selection: Binding<CollectionPreset?>(
                    get: { store.currentSamplingPreset },
                    set: { preset in
                        guard let preset else { return }
                        applyPreset(preset)
                    })) {
                    ForEach(CollectionPreset.allCases) { preset in
                        Text(localization.string(preset.titleKey))
                            .tag(Optional(preset))
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            if let presetChangeSummary {
                SettingsDivider()
                SettingsHintRow(text: presetChangeSummary)
            }
        }
    }

    private func applyPreset(_ preset: CollectionPreset) {
        let oldHardware = Dictionary(
            uniqueKeysWithValues: CollectionCollector.hardwareCollectors.map {
                ($0, store.hardwareCadenceSeconds(for: $0))
            })
        let oldBattery = store.refreshIntervalOnBatterySeconds
        let oldPower = store.refreshIntervalOnPowerSeconds
        let oldTopApps = store.hardwareTopAppsRefreshSeconds
        let oldAppEnergy = store.highEnergyAppsRefreshIntervalSeconds

        store.applySamplingProfile(preset)

        var changed: [String] = []
        for collector in CollectionCollector.hardwareCollectors
        where oldHardware[collector] != store.hardwareCadenceSeconds(for: collector) {
            changed.append(localization.string(collector.titleKey))
        }
        if oldBattery != store.refreshIntervalOnBatterySeconds
            || oldPower != store.refreshIntervalOnPowerSeconds {
            changed.append(localization.string(.collectionGroupSystem))
        }
        if oldTopApps != store.hardwareTopAppsRefreshSeconds {
            changed.append(localization.string(.collectionRowTopApps))
        }
        if oldAppEnergy != store.highEnergyAppsRefreshIntervalSeconds {
            changed.append(localization.string(.collectionRowAppEnergy))
        }
        if changed.isEmpty {
            presetChangeSummary = localization.string(.collectionPresetNoChange)
        } else {
            presetChangeSummary = localization.format(
                .collectionPresetChangedFormat,
                changed.count,
                changed.joined(separator: ", ")
            )
        }
    }

    private var presetSubtitle: String {
        if let preset = store.currentSamplingPreset {
            return localization.format(
                .collectionPresetCurrentFormat,
                localization.string(preset.titleKey)
            )
        }
        return localization.string(.collectionPresetCustom)
    }

    private var hardwareGroup: some View {
        SettingsGroup(
            localization.string(.collectionGroupHardware),
            footnote: localization.string(.collectionNoteShared)
        ) {
            ForEach(Array(CollectionCollector.hardwareCollectors.enumerated()), id: \.element) { index, collector in
                hardwareRow(collector)
                if index < CollectionCollector.hardwareCollectors.count - 1 {
                    SettingsDivider()
                }
            }
        }
    }

    private func hardwareRow(_ collector: CollectionCollector) -> some View {
        let isTemperatureOff = collector == .temperature
            && !store.hardwareTemperatureMonitoringEnabled
        let isActive = hardware.activeCollectors.contains(collector)
        let labels = hardware.consumerLabels(for: collector)
        let seconds = store.hardwareCadenceSeconds(for: collector)
        let subtitle = labels.isEmpty
            ? localization.format(.collectionNoteIdleFormat, seconds)
            : labels.map { localization.string($0.titleKey) }.joined(separator: " · ")
        return SettingsRow(
            collector.symbolName,
            tint: collector.tint.color,
            title: localization.string(collector.titleKey),
            subtitle: subtitle
        ) {
            HStack(spacing: 8) {
                badge(for: collector, isActive: isActive, isTemperatureOff: isTemperatureOff)
                cadenceSlider(
                    value: Binding(
                        get: { Double(store.hardwareCadenceSeconds(for: collector)) },
                        set: { store.setHardwareCadenceSeconds(Int($0.rounded()), for: collector) }
                    ),
                    range: Double(collector.cadenceRange.lowerBound)...Double(collector.cadenceRange.upperBound),
                    label: localization.string(collector.titleKey),
                    disabled: isTemperatureOff
                )
            }
        }
    }

    private func badge(for collector: CollectionCollector,
                       isActive: Bool,
                       isTemperatureOff: Bool) -> some View {
        if isTemperatureOff {
            return AnyView(badgeView(.collectionBadgeClosed, tint: .secondary))
        }
        if isActive {
            return AnyView(badgeView(.collectionBadgeRunning, tint: .green))
        }
        return AnyView(badgeView(.collectionBadgePaused, tint: .secondary))
    }

    private func badgeView(_ key: LocalizationKey, tint: Color) -> some View {
        Text(localization.string(key))
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    /// Shared slider + value label for every cadence row. Seconds stay whole
    /// numbers; `step` is 5 only for the app-energy slider.
    private func cadenceSlider(
        value: Binding<Double>,
        range: ClosedRange<Double>,
        label: String,
        step: Double = 1,
        disabled: Bool = false
    ) -> some View {
        HStack(spacing: 8) {
            // No `step:` here: discrete steps draw the dotted tick track on
            // macOS. Quantize in the setter instead so the track stays clean.
            Slider(
                value: Binding(
                    get: { value.wrappedValue },
                    set: { value.wrappedValue = ($0 / step).rounded() * step }
                ),
                in: range
            )
            .frame(width: 120)
            .controlSize(.small)
            .disabled(disabled)
            .help(localization.format(
                .collectionSliderRangeFormat,
                Int(range.lowerBound),
                Int(range.upperBound)
            ))
            .accessibilityLabel(label)
            .accessibilityValue(
                localization.format(
                    .settingsRefreshIntervalValue,
                    Int(value.wrappedValue.rounded())
                )
            )

            Text(localization.format(
                .settingsRefreshIntervalValue,
                Int(value.wrappedValue.rounded())
            ))
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(.secondary)
            .frame(width: 46, alignment: .trailing)
        }
    }

    private var systemGroup: some View {
        SettingsGroup(
            localization.string(.collectionGroupSystem),
            footnote: localization.string(.collectionNoteSystem)
        ) {
            systemRow(
                title: localization.string(.settingsRefreshIntervalOnBattery),
                subtitle: localization.string(.settingsRefreshIntervalDescription),
                value: $store.refreshIntervalOnBatterySeconds,
                isActive: !isConnectedToPower
            )
            SettingsDivider()
            systemRow(
                title: localization.string(.settingsRefreshIntervalOnPower),
                subtitle: nil,
                value: $store.refreshIntervalOnPowerSeconds,
                isActive: isConnectedToPower
            )
        }
    }

    private var isConnectedToPower: Bool {
        statusStore.snapshot.battery.isConnectedToPower
    }

    private func systemRow(title: String,
                           subtitle: String?,
                           value: Binding<Double>,
                           isActive: Bool) -> some View {
        SettingsRow(
            "arrow.clockwise",
            tint: .orange,
            title: title,
            subtitle: subtitle
        ) {
            HStack(spacing: 8) {
                if isActive {
                    badgeView(.collectionSystemCurrent, tint: .green)
                }
                cadenceSlider(
                    value: Binding(
                        get: { value.wrappedValue },
                        set: { value.wrappedValue = $0.rounded() }
                    ),
                    range: SettingsStore.refreshIntervalRange,
                    label: title
                )
            }
        }
    }

    private var appsGroup: some View {
        SettingsGroup(localization.string(.collectionGroupApps)) {
            SettingsRow(
                "list.number",
                tint: .purple,
                title: localization.string(.collectionRowTopApps),
                subtitle: localization.string(.collectionNoteTopApps)
            ) {
                HStack(spacing: 8) {
                    if !store.showsHardwareTopApps {
                        badgeView(.collectionBadgeClosed, tint: .secondary)
                    } else {
                        badgeView(.collectionBadgeOnDemand, tint: .blue)
                    }
                    cadenceSlider(
                        value: Binding(
                            get: { Double(store.hardwareTopAppsRefreshSeconds) },
                            set: { store.hardwareTopAppsRefreshSeconds = Int($0.rounded()) }
                        ),
                        range: Double(CollectionCollector.topApps.cadenceRange.lowerBound)...Double(CollectionCollector.topApps.cadenceRange.upperBound),
                        label: localization.string(.collectionRowTopApps),
                        disabled: !store.showsHardwareTopApps
                    )
                }
            }
            SettingsDivider()
            SettingsRow(
                "bolt.fill",
                tint: .orange,
                title: localization.string(.collectionRowAppEnergy),
                subtitle: localization.string(.collectionNoteAppEnergy)
            ) {
                HStack(spacing: 8) {
                    if !store.showsHighEnergyApps {
                        badgeView(.collectionBadgeClosed, tint: .secondary)
                    } else {
                        badgeView(.collectionBadgeBackground, tint: .teal)
                    }
                    cadenceSlider(
                        value: $store.highEnergyAppsRefreshIntervalSeconds,
                        range: SettingsStore.highEnergyAppsRefreshIntervalRange,
                        label: localization.string(.collectionRowAppEnergy),
                        step: 5,
                        disabled: !store.showsHighEnergyApps
                    )
                }
            }
        }
    }

    private var interfaceGroup: some View {
        SettingsGroup(
            localization.string(.collectionGroupInterface),
            footnote: localization.string(.collectionNoteUIRefresh)
        ) {
            SettingsRow(
                "display",
                tint: .blue,
                title: localization.string(.collectionRowUIRefresh)
            ) {
                cadenceSlider(
                    value: Binding(
                        get: { Double(store.hardwareUIRefreshIntervalSeconds) },
                        set: { store.hardwareUIRefreshIntervalSeconds = Int($0.rounded()) }
                    ),
                    range: Double(SettingsStore.hardwareUIRefreshIntervalRange.lowerBound)...Double(SettingsStore.hardwareUIRefreshIntervalRange.upperBound),
                    label: localization.string(.collectionRowUIRefresh)
                )
            }
        }
    }

    private var onDemandGroup: some View {
        SettingsGroup(localization.string(.collectionGroupOnDemand)) {
            SettingsRow(
                "battery.75",
                tint: .orange,
                title: localization.string(.collectionRowBatteryDetails),
                subtitle: localization.string(.collectionNoteBatteryDetails)
            ) {
                badgeView(.collectionBadgeOnDemand, tint: .blue)
            }
        }
    }

    private var historyGroup: some View {
        SettingsGroup(
            localization.string(.collectionGroupHistory),
            footnote: localization.string(.collectionNoteHistoryDensity)
        ) {
            SettingsRow(
                "clock",
                tint: .brown,
                title: localization.string(.hardwareMonitorSettingsHistoryWindow),
                subtitle: localization.string(.hardwareMonitorSettingsHistoryWindowDescription)
            ) {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { Double(store.hardwareHistoryWindowMinutes) },
                            set: { store.hardwareHistoryWindowMinutes = Int($0.rounded()) }
                        ),
                        in: Double(SettingsStore.hardwareHistoryWindowOptions.first ?? 1)...Double(SettingsStore.hardwareHistoryWindowOptions.last ?? 5)
                    )
                    .frame(width: 120)
                    .controlSize(.small)
                    .accessibilityLabel(localization.string(.hardwareMonitorSettingsHistoryWindow))
                    .accessibilityValue(localization.format(
                        .hardwareMonitorHistoryWindowMinutes,
                        store.hardwareHistoryWindowMinutes
                    ))

                    Text(localization.format(
                        .hardwareMonitorHistoryWindowMinutes,
                        store.hardwareHistoryWindowMinutes
                    ))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
                }
            }
            SettingsDivider()
            SettingsToggleRow(
                symbol: "clock.arrow.circlepath",
                tint: .teal,
                title: localization.string(.hardwareMonitorSettingsBackground),
                subtitle: localization.string(.hardwareMonitorSettingsBackgroundDescription),
                isOn: $store.hardwareBackgroundHistoryEnabled
            )
        }
    }

    private var footnote: some View {
        Text(localization.string(.collectionNoteExceptions))
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 2)
    }
}

private extension CollectionTint {
    var color: Color {
        switch self {
        case .blue: return .blue
        case .cyan: return .cyan
        case .indigo: return .indigo
        case .green: return .green
        case .orange: return .orange
        case .pink: return .pink
        case .purple: return .purple
        case .teal: return .teal
        }
    }
}
