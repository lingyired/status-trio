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

    private var registry: CollectionJobRegistry { CollectionBuiltInCatalog.registry }

    private var usageSnapshot: CollectionUsageSnapshot {
        LegacyCollectionUsageSnapshotProvider(store: store, hardware: hardware).snapshot()
    }

    private var foregroundUsedCount: Int {
        registry.hardwareJobs.filter {
            registry.foregroundUsed(for: $0.id, snapshot: usageSnapshot)
        }.count
    }

    private var backgroundUsedCount: Int {
        registry.hardwareJobs.filter {
            !registry.backgroundConsumers(for: $0.id, snapshot: usageSnapshot).isEmpty
        }.count
    }

    private func foregroundUsed(_ collector: CollectionCollector) -> Bool {
        registry.foregroundUsed(for: .builtin(collector), snapshot: usageSnapshot)
    }

    private func backgroundLabels(_ collector: CollectionCollector) -> [CollectionConsumer] {
        registry.backgroundConsumers(for: .builtin(collector), snapshot: usageSnapshot)
    }

    private func foregroundPlaces(_ collector: CollectionCollector) -> [String] {
        registry.foregroundPlaceTitles(
            for: .builtin(collector),
            snapshot: usageSnapshot,
            localization: localization)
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
            let jobs = registry.hardwareJobs
            ForEach(Array(jobs.enumerated()), id: \.element.id) { index, job in
                let collector = job.collector
                HardwareCadenceRowView(
                    store: store,
                    job: job,
                    foregroundUsed: foregroundUsed(collector),
                    foregroundPlaces: foregroundPlaces(collector),
                    backgroundLabels: backgroundLabels(collector),
                    isTemperatureOff: collector == .temperature
                        && !store.hardwareTemperatureMonitoringEnabled
                )
                if index < jobs.count - 1 {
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

    /// Shared menu picker for every non-hardware cadence row. A menu makes
    /// the selected value explicit even though the ranges differ per job.
    private func cadencePicker(
        value: Binding<Int>,
        range: ClosedRange<Int>,
        label: String,
        unit: LocalizationKey = .settingsRefreshIntervalValue,
        step: Int = 1,
        disabled: Bool = false,
        width: CGFloat = 120
    ) -> some View {
        CollectionCadenceMenuPicker(
            value: value,
            range: range,
            label: label,
            unit: unit,
            step: step,
            disabled: disabled,
            width: width
        )
    }

    private var systemGroup: some View {
        let job = registry.job(for: .systemStatus)
        let systemCollector = job?.collector ?? .systemStatus
        let range = systemCollector.cadenceRange
        return SettingsGroup(
            localization.string(job?.titleKey ?? .collectionGroupSystem),
            footnote: localization.string(.collectionNoteSystem)
        ) {
            systemRow(
                title: localization.string(.settingsRefreshIntervalOnBattery),
                subtitle: localization.string(.settingsRefreshIntervalDescription),
                value: Binding(
                    get: { Int(store.refreshIntervalOnBatterySeconds.rounded()) },
                    set: { store.refreshIntervalOnBatterySeconds = Double($0) }
                ),
                range: range,
                isActive: !isConnectedToPower
            )
            SettingsDivider()
            systemRow(
                title: localization.string(.settingsRefreshIntervalOnPower),
                subtitle: nil,
                value: Binding(
                    get: { Int(store.refreshIntervalOnPowerSeconds.rounded()) },
                    set: { store.refreshIntervalOnPowerSeconds = Double($0) }
                ),
                range: range,
                isActive: isConnectedToPower
            )
        }
    }

    private var isConnectedToPower: Bool {
        statusStore.snapshot.battery.isConnectedToPower
    }

    private func systemRow(title: String,
                           subtitle: String?,
                           value: Binding<Int>,
                           range: ClosedRange<Int>,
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
                cadencePicker(
                    value: value,
                    range: range,
                    label: title
                )
            }
        }
    }

    private var appsGroup: some View {
        let jobs = registry.jobs.filter { $0.group == .apps }
        return SettingsGroup(localization.string(.collectionGroupApps)) {
            ForEach(Array(jobs.enumerated()), id: \.element.id) { index, job in
                appJobRow(job)
                if index < jobs.count - 1 {
                    SettingsDivider()
                }
            }
        }
    }

    @ViewBuilder
    private func appJobRow(_ job: CollectionJobDescriptor) -> some View {
        switch job.collector {
        case .topApps:
            SettingsRow(
                job.symbolName,
                tint: .purple,
                title: localization.string(job.titleKey),
                subtitle: localization.string(job.subtitleKey ?? .collectionNoteTopApps)
            ) {
                HStack(spacing: 8) {
                    if !store.showsHardwareTopApps {
                        badgeView(.collectionBadgeClosed, tint: .secondary)
                    } else {
                        badgeView(.collectionBadgeOnDemand, tint: .blue)
                    }
                    cadencePicker(
                        value: $store.hardwareTopAppsRefreshSeconds,
                        range: job.collector.cadenceRange,
                        label: localization.string(job.titleKey),
                        disabled: !store.showsHardwareTopApps
                    )
                }
            }
        case .appEnergy:
            SettingsRow(
                job.symbolName,
                tint: .orange,
                title: localization.string(job.titleKey),
                subtitle: localization.string(job.subtitleKey ?? .collectionNoteAppEnergy)
            ) {
                HStack(spacing: 8) {
                    if !store.showsHighEnergyApps {
                        badgeView(.collectionBadgeClosed, tint: .secondary)
                    } else if store.hardwareBackgroundHistoryEnabled {
                        badgeView(.collectionBadgeBackground, tint: .teal)
                    } else {
                        badgeView(.collectionBadgeOnDemand, tint: .blue)
                    }
                    cadencePicker(
                        value: Binding(
                            get: { Int(store.highEnergyAppsRefreshIntervalSeconds.rounded()) },
                            set: { store.highEnergyAppsRefreshIntervalSeconds = Double($0) }
                        ),
                        range: job.collector.cadenceRange,
                        label: localization.string(job.titleKey),
                        step: 5,
                        disabled: !store.showsHighEnergyApps
                    )
                }
            }
        default:
            EmptyView()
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
                cadencePicker(
                    value: $store.hardwareUIRefreshIntervalSeconds,
                    range: SettingsStore.hardwareUIRefreshIntervalRange,
                    label: localization.string(.collectionRowUIRefresh)
                )
            }
        }
    }

    private var onDemandGroup: some View {
        let jobs = registry.jobs.filter { $0.group == .onDemand }
        return SettingsGroup(localization.string(.collectionGroupOnDemand)) {
            ForEach(Array(jobs.enumerated()), id: \.element.id) { index, job in
                SettingsRow(
                    job.symbolName,
                    tint: .orange,
                    title: localization.string(job.titleKey),
                    subtitle: localization.string(job.subtitleKey ?? .collectionNoteBatteryDetails)
                ) {
                    badgeView(.collectionBadgeOnDemand, tint: .blue)
                }
                if index < jobs.count - 1 {
                    SettingsDivider()
                }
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
                cadencePicker(
                    value: $store.hardwareHistoryWindowMinutes,
                    range: (SettingsStore.hardwareHistoryWindowOptions.first ?? 1)
                        ... (SettingsStore.hardwareHistoryWindowOptions.last ?? 5),
                    label: localization.string(.hardwareMonitorSettingsHistoryWindow),
                    unit: .hardwareMonitorHistoryWindowMinutes
                )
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

private struct CollectionCadenceMenuPicker: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let label: String
    let unit: LocalizationKey
    var step: Int = 1
    var disabled: Bool = false
    var width: CGFloat = 120

    @EnvironmentObject private var localization: Localization

    var body: some View {
        Picker("", selection: $value) {
            ForEach(Self.options(in: range, current: value, step: step), id: \.self) { seconds in
                Text(localization.format(unit, seconds))
                    .tag(seconds)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .frame(width: width, alignment: .leading)
        .disabled(disabled)
        .help(localization.format(
            .collectionSliderRangeFormat,
            range.lowerBound,
            range.upperBound
        ))
        .accessibilityLabel(label)
        .accessibilityValue(localization.format(unit, value))
    }

    /// Narrow ranges list every second; wide ranges use a readable stride and
    /// always include the current value so an old setting never disappears.
    private static func options(
        in range: ClosedRange<Int>,
        current: Int,
        step: Int
    ) -> [Int] {
        let count = range.upperBound - range.lowerBound + 1
        var values: [Int] = []
        if step > 1 {
            var value = range.lowerBound
            while value <= range.upperBound {
                values.append(value)
                value += step
            }
        } else if count <= 60 {
            values = Array(range)
        } else {
            var value = range.lowerBound
            while value <= range.upperBound {
                values.append(value)
                value += 10
            }
        }
        if values.last != range.upperBound {
            values.append(range.upperBound)
        }
        if !values.contains(current) {
            values.append(current)
        }
        return Array(Set(values)).sorted()
    }
}

private enum HardwareCadenceLayout {
    static let columnWidth: CGFloat = 154
    static let pickerWidth: CGFloat = 118
    static let dotSize: CGFloat = 8
    static let dotHitSize: CGFloat = 20
}

private struct HardwareCadenceRowView: View {
    @ObservedObject var store: SettingsStore
    let job: CollectionJobDescriptor
    let foregroundUsed: Bool
    let foregroundPlaces: [String]
    let backgroundLabels: [CollectionConsumer]
    let isTemperatureOff: Bool

    private var collector: CollectionCollector { job.collector }

    @EnvironmentObject private var localization: Localization
    @State private var showForegroundUsage = false
    @State private var showBackgroundUsage = false

    var body: some View {
        HStack(spacing: 10) {
            SettingsIcon(symbol: job.symbolName, tint: collector.tint.color)
                .accessibilityHidden(true)
            Text(localization.string(job.titleKey))
                .font(.system(size: 13))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            cadenceCell(.foreground)
            cadenceCell(.background)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func cadenceCell(_ context: CollectionSamplingContext) -> some View {
        let isForeground = context == .foreground
        let range = isForeground
            ? (job.foregroundRange ?? collector.foregroundRange)
            : (job.backgroundRange ?? collector.backgroundRange)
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

            CollectionCadenceMenuPicker(
                value: Binding(
                    get: { seconds },
                    set: { store.setHardwareCadenceSeconds(
                        $0, for: collector, context: context) }
                ),
                range: range,
                label: "\(localization.string(collector.titleKey)) · "
                    + localization.string(isForeground
                        ? .collectionForegroundFrequency
                        : .collectionBackgroundFrequency),
                unit: .settingsRefreshIntervalValue,
                disabled: isTemperatureOff,
                width: HardwareCadenceLayout.pickerWidth
            )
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
