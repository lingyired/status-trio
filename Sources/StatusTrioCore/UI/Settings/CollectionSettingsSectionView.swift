import SwiftUI

/// Settings → 数据采集. Hardware rows expose a foreground and a background
/// cadence; both are preferences and neither starts sampling by itself. The
/// dots report structural ownership, not whether a control is running now.
struct CollectionSettingsSectionView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var statusStore: SystemStatusStore
    @ObservedObject var hardware: HardwareMetricsService
    @EnvironmentObject private var localization: Localization
    @State private var presetChangeSummary: String?

    private var foregroundUsedCount: Int {
        CollectionCollector.hardwareCollectors.filter(foregroundUsed).count
    }
    private var backgroundUsedCount: Int {
        CollectionCollector.hardwareCollectors.filter { !backgroundLabels($0).isEmpty }.count
    }

    /// Structural foreground ownership. A panel feature may use this collector
    /// even while the panel is closed; that is what the dot reports.
    private func foregroundUsed(_ collector: CollectionCollector) -> Bool {
        guard store.enabledPopupSections.contains(.hardwareMonitor) else { return false }
        return collector != .temperature || store.hardwareTemperatureMonitoringEnabled
    }

    /// Structural background ownership: menu bar, Dock, app icon, and the
    /// history store that feeds detail charts.
    private func backgroundLabels(_ collector: CollectionCollector) -> [CollectionConsumer] {
        var labels = hardware.consumerLabels(for: collector).filter { $0 != .panel }
        if store.hardwareBackgroundHistoryEnabled,
           !Set(collector.hardwareMetrics)
            .isDisjoint(with: Set(HardwareMonitorObservable.historyMetricIDs)),
           !labels.contains(.background) {
            labels.append(.background)
        }
        return labels
    }

    var body: some View {
        SettingsPage {
            usageSummary
            Text(localization.string(.collectionPageSubtitle))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
            Text(localization.string(.collectionDualCadenceNote))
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

    private var usageSummary: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.accentColor.opacity(0.85))
                .frame(width: 7, height: 7)
            Text(localization.format(
                .collectionUsageSummaryFormat,
                foregroundUsedCount,
                backgroundUsedCount))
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
                ($0, CollectionCadencePair(
                    foreground: store.hardwareCadenceSeconds(for: $0, context: .foreground),
                    background: store.hardwareCadenceSeconds(for: $0, context: .background)))
            })
        let oldBattery = store.refreshIntervalOnBatterySeconds
        let oldPower = store.refreshIntervalOnPowerSeconds
        let oldTopApps = store.hardwareTopAppsRefreshSeconds
        let oldAppEnergy = store.highEnergyAppsRefreshIntervalSeconds

        store.applySamplingProfile(preset)

        var changed: [String] = []
        for collector in CollectionCollector.hardwareCollectors {
            let current = CollectionCadencePair(
                foreground: store.hardwareCadenceSeconds(for: collector, context: .foreground),
                background: store.hardwareCadenceSeconds(for: collector, context: .background))
            if oldHardware[collector] != current {
                changed.append(localization.string(collector.titleKey))
            }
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
            hardwareLegend
            hardwareHeader
            SettingsDivider()
            ForEach(Array(CollectionCollector.hardwareCollectors.enumerated()), id: \.element) { index, collector in
                HardwareCadenceRowView(
                    store: store,
                    hardware: hardware,
                    collector: collector,
                    foregroundUsed: foregroundUsed(collector),
                    backgroundLabels: backgroundLabels(collector),
                    isTemperatureOff: collector == .temperature
                        && !store.hardwareTemperatureMonitoringEnabled
                )
                if index < CollectionCollector.hardwareCollectors.count - 1 {
                    SettingsDivider()
                }
            }
        }
    }

    private var hardwareLegend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                CollectionUsageDot(used: true)
                    .frame(width: 8, height: 8)
                Text(localization.string(.collectionUsageLegendUsed))
            }
            HStack(spacing: 5) {
                CollectionUsageDot(used: false)
                    .frame(width: 8, height: 8)
                Text(localization.string(.collectionUsageLegendUnused))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.top, 9)
    }

    private var hardwareHeader: some View {
        HStack(spacing: 10) {
            Text(localization.string(.collectionHardwareSourceColumn))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 38)
            cadenceHeader(
                title: .collectionForegroundFrequency,
                subtitle: .collectionForegroundFrequencyHint)
            cadenceHeader(
                title: .collectionBackgroundFrequency,
                subtitle: .collectionBackgroundFrequencyHint)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 7)
    }

    private func cadenceHeader(title: LocalizationKey, subtitle: LocalizationKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(localization.string(title))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(localization.string(subtitle))
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: HardwareCadenceLayout.columnWidth, alignment: .leading)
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

    /// Shared slider + value label for every non-hardware cadence row.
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

private struct CollectionUsageDot: View {
    let used: Bool

    var body: some View {
        Circle()
            .fill(used ? Color.green : Color.secondary.opacity(0.28))
            .overlay {
                if used {
                    Circle()
                        .stroke(Color.white.opacity(0.32), lineWidth: 0.5)
                }
            }
            .shadow(
                color: used ? Color.green.opacity(0.55) : .clear,
                radius: used ? 2.5 : 0,
                x: 0,
                y: 0
            )
    }
}

private enum HardwareCadenceLayout {
    static let columnWidth: CGFloat = 154
    static let sliderWidth: CGFloat = 84
    static let valueWidth: CGFloat = 40
    static let dotSize: CGFloat = 8
    static let dotHitSize: CGFloat = 20
}

private struct HardwareCadenceRowView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var hardware: HardwareMetricsService
    let collector: CollectionCollector
    let foregroundUsed: Bool
    let backgroundLabels: [CollectionConsumer]
    let isTemperatureOff: Bool

    @EnvironmentObject private var localization: Localization
    @State private var showForegroundUsage = false
    @State private var showBackgroundUsage = false

    var body: some View {
        HStack(spacing: 10) {
            SettingsIcon(symbol: collector.symbolName, tint: collector.tint.color)
                .accessibilityHidden(true)
            Text(localization.string(collector.titleKey))
                .font(.system(size: 13))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            cadenceCell(.foreground)
            cadenceCell(.background)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    /// Actual places in the panel/detail UI that own this collector. Computed
    /// from the user's ring/summary configuration so the popover answers
    /// "where?" instead of only "yes".
    private var foregroundPlaces: [String] {
        guard foregroundUsed else { return [] }
        var places: [String] = []
        func add(_ text: String) {
            if !places.contains(text) { places.append(text) }
        }
        func place(_ format: LocalizationKey, _ title: LocalizationKey) -> String {
            localization.format(format, localization.string(title))
        }
        let rings = store.showsHardwareRings
        let slots = store.enabledHardwareRingSlots
        let summary = store.showsHardwareSummaryRow
        let summaryMetrics = store.enabledHardwareSummaryMetrics

        func addRing(_ slot: HardwareRingSlot, title: LocalizationKey) {
            guard rings, slots.contains(slot) else { return }
            add(place(.collectionUsagePlaceRingFormat, title))
        }
        func addRingCenter(_ title: LocalizationKey) {
            add(place(.collectionUsagePlaceRingCenterFormat, title))
        }
        func addSummary(_ metric: HardwareSummaryMetric, title: LocalizationKey) {
            guard summary, summaryMetrics.contains(metric) else { return }
            add(place(.collectionUsagePlaceSummaryFormat, title))
        }

        switch collector {
        case .cpuUsage:
            addRing(.cpu, title: .hardwareDetailTitleCPU)
            add(place(.collectionUsagePlaceDetailFormat, .hardwareDetailTitleCPU))
        case .cpuFrequency:
            if rings, slots.contains(.cpu), store.cpuRingCenterContent == .frequency {
                addRingCenter(.hardwareDetailTitleCPU)
            }
            add(place(.collectionUsagePlaceDetailFormat, .hardwareDetailTitleCPU))
        case .gpuUsage:
            addRing(.gpu, title: .hardwareDetailTitleGPU)
            add(place(.collectionUsagePlaceDetailFormat, .hardwareDetailTitleGPU))
        case .memory:
            addRing(.ram, title: .hardwareDetailTitleMemory)
            add(place(.collectionUsagePlaceDetailFormat, .hardwareDetailTitleMemory))
        case .network:
            addSummary(.download, title: .hardwareMonitorDownload)
            addSummary(.upload, title: .hardwareMonitorUpload)
            add(place(.collectionUsagePlaceDetailFormat, .hardwareDetailTitleNetwork))
        case .diskThroughput:
            addSummary(.disk, title: .hardwareMonitorDisk)
            add(place(.collectionUsagePlaceDetailFormat, .hardwareDetailTitleDisk))
        case .diskCapacity:
            addRing(.ssd, title: .hardwareMonitorSettingsItemDiskCapacity)
            add(place(.collectionUsagePlaceDetailFormat, .hardwareDetailTitleDisk))
        case .temperature:
            if rings, slots.contains(.cpu), store.cpuRingCenterContent == .temperature {
                addRingCenter(.hardwareDetailTitleCPU)
            }
            if rings, slots.contains(.gpu), store.gpuRingCenterContent == .temperature {
                addRingCenter(.hardwareDetailTitleGPU)
            }
            addSummary(.fan, title: .hardwareMonitorFan)
            add(place(.collectionUsagePlaceDetailFormat, .hardwareDetailTitleCPU))
            add(place(.collectionUsagePlaceDetailFormat, .hardwareDetailTitleGPU))
            add(place(.collectionUsagePlaceDetailFormat, .hardwareMonitorFan))
        default:
            break
        }
        return places
    }

    private func cadenceCell(_ context: CollectionSamplingContext) -> some View {
        let isForeground = context == .foreground
        let range = isForeground ? collector.foregroundRange : collector.backgroundRange
        let seconds = store.hardwareCadenceSeconds(for: collector, context: context)
        let used = isForeground ? foregroundUsed : !backgroundLabels.isEmpty
        return HStack(spacing: 6) {
            Button {
                if isForeground {
                    showForegroundUsage.toggle()
                } else {
                    showBackgroundUsage.toggle()
                }
            } label: {
                CollectionUsageDot(used: used)
                    .frame(width: HardwareCadenceLayout.dotSize,
                           height: HardwareCadenceLayout.dotSize)
                    .frame(width: HardwareCadenceLayout.dotHitSize,
                           height: HardwareCadenceLayout.dotHitSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(localization.string(
                isForeground ? .collectionForegroundFrequency : .collectionBackgroundFrequency))
            .accessibilityValue(localization.string(
                used ? .collectionUsageConfigured : .collectionUsageUnused))
            .popover(isPresented: isForeground ? $showForegroundUsage : $showBackgroundUsage,
                     arrowEdge: .bottom) {
                usagePopover(isForeground: isForeground)
            }

            Slider(
                value: Binding(
                    get: { Double(seconds) },
                    set: { store.setHardwareCadenceSeconds(
                        Int($0.rounded()), for: collector, context: context) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
            .frame(width: HardwareCadenceLayout.sliderWidth)
            .controlSize(.small)
            .disabled(isTemperatureOff)
            .accessibilityLabel(
                "\(localization.string(collector.titleKey)) · "
                + localization.string(isForeground
                    ? .collectionForegroundFrequency
                    : .collectionBackgroundFrequency))
            .accessibilityValue(localization.format(.settingsRefreshIntervalValue, seconds))
            .help(localization.format(
                .collectionSliderRangeFormat,
                range.lowerBound,
                range.upperBound))

            Text(localization.format(.settingsRefreshIntervalValue, seconds))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: HardwareCadenceLayout.valueWidth, alignment: .trailing)
        }
        .frame(width: HardwareCadenceLayout.columnWidth, alignment: .leading)
    }

    @ViewBuilder
    private func usagePopover(isForeground: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(localization.string(
                isForeground ? .collectionForegroundUsageTitle : .collectionBackgroundUsageTitle))
                .font(.system(size: 12, weight: .semibold))
            Text(localization.string(
                (isForeground ? foregroundUsed : !backgroundLabels.isEmpty)
                    ? .collectionUsageConfigured : .collectionUsageUnused))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle((isForeground ? foregroundUsed : !backgroundLabels.isEmpty)
                    ? Color.green : Color.secondary)
            if isForeground {
                if foregroundUsed, !foregroundPlaces.isEmpty {
                    Text(localization.string(.collectionUsagePlacesTitle))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(foregroundPlaces, id: \.self) { place in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 4, height: 4)
                                Text(place)
                                    .font(.system(size: 10.5))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                Text(localization.string(foregroundUsed
                    ? .collectionForegroundUsageDetail
                    : .collectionForegroundUnusedDetail))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if backgroundLabels.isEmpty {
                Text(localization.string(.collectionBackgroundUnusedDetail))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(backgroundLabels) { consumer in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 5, height: 5)
                            Text(localization.string(
                                consumer == .background
                                    ? .collectionConsumerHistory
                                    : consumer.titleKey))
                                .font(.system(size: 11))
                        }
                    }
                }
                Text(localization.string(.collectionBackgroundUsageDetail))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isTemperatureOff {
                Text(localization.string(.collectionTemperatureMonitoringOff))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 260, alignment: .leading)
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
