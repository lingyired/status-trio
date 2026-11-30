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
        let job = registry.job(for: .systemStatus)
        let systemCollector = job?.collector ?? .systemStatus
        let range = Double(systemCollector.cadenceRange.lowerBound)
            ... Double(systemCollector.cadenceRange.upperBound)
        return SettingsGroup(
            localization.string(job?.titleKey ?? .collectionGroupSystem),
            footnote: localization.string(.collectionNoteSystem)
        ) {
            systemRow(
                title: localization.string(.settingsRefreshIntervalOnBattery),
                subtitle: localization.string(.settingsRefreshIntervalDescription),
                value: $store.refreshIntervalOnBatterySeconds,
                range: range,
                isActive: !isConnectedToPower
            )
            SettingsDivider()
            systemRow(
                title: localization.string(.settingsRefreshIntervalOnPower),
                subtitle: nil,
                value: $store.refreshIntervalOnPowerSeconds,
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
                           value: Binding<Double>,
                           range: ClosedRange<Double>,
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
                    cadenceSlider(
                        value: Binding(
                            get: { Double(store.hardwareTopAppsRefreshSeconds) },
                            set: { store.hardwareTopAppsRefreshSeconds = Int($0.rounded()) }
                        ),
                        range: Double(job.collector.cadenceRange.lowerBound)...Double(job.collector.cadenceRange.upperBound),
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
                    cadenceSlider(
                        value: $store.highEnergyAppsRefreshIntervalSeconds,
                        range: Double(job.collector.cadenceRange.lowerBound)...Double(job.collector.cadenceRange.upperBound),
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
