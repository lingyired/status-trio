import Combine
import SwiftUI

/// Settings → 数据采集. Hardware rows expose a foreground and a background
/// cadence; both are preferences and neither starts sampling by itself. The
/// dots report structural ownership, not whether a control is running now.
struct CollectionSettingsSectionView: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    @ObservedObject var hardware: HardwareMetricsService
    @EnvironmentObject private var localization: Localization
    @State private var presetChangeSummary: String?
    /// Power-source presence is the only live store value this page reads.
    @State private var isConnectedToPowerSlice: Bool?

    private var registry: CollectionJobRegistry { CollectionBuiltInCatalog.registry }

    private var settingsBindings: CollectionJobSettingsBindingRegistry { .builtIn }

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
            VStack(alignment: .leading, spacing: SettingsMetrics.groupSpacing) {
                // The UI refresh interval caps every visible surface, so it sits
                // first: switching it changes what the frequency rows below can
                // actually show.
                interfaceGroup
                presetGroup
                hardwareGroup
                systemGroup
                appsGroup
                onDemandGroup
                historyGroup
                footnote
            }
            // A single settings column reads better than a table stretched
            // across a very wide window. The menu-bar instance page keeps its
            // full width because it carries a master-detail split.
            .frame(maxWidth: HardwareTableLayout.maxPageWidth)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .onReceive(statusStore.$snapshot.map { $0.battery.isConnectedToPower }.removeDuplicates()) {
            isConnectedToPowerSlice = $0
        }
    }

    private var presetGroup: some View {
        SettingsGroup(
            localization.string(.collectionGroupPresets),
            footnote: localization.string(.collectionPageSubtitle),
            revealID: "collection.group.presets"
        ) {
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
        let jobs = registry.hardwareJobs
        let leftCount = (jobs.count + 1) / 2
        let leftJobs = Array(jobs.prefix(leftCount))
        let rightJobs = Array(jobs.suffix(from: leftCount))

        return VStack(alignment: .leading, spacing: 7) {
            hardwareSectionHeader

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    hardwareCard(leftJobs, fractions: HardwareTableLayout.twoColumnFractions, showsUsageSummary: false)
                    hardwareCard(rightJobs, fractions: HardwareTableLayout.twoColumnFractions, showsUsageSummary: false)
                }
                .frame(minWidth: HardwareTableLayout.twoColumnMinimumWidth, maxWidth: .infinity)

                hardwareCard(jobs, fractions: HardwareTableLayout.singleColumnFractions, showsUsageSummary: true)
            }

            Text(localization.string(.collectionDualCadenceNote))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 2)
                .padding(.top, 1)
        }
    }

    private var hardwareSectionHeader: some View {
        HStack(spacing: 14) {
            Text(localization.string(.collectionGroupHardware))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                CollectionUsageDot(used: true)
                    .frame(width: 8, height: 8)
                Text(localization.string(.collectionUsageLegendUsed))
                    .lineLimit(1)
            }
            HStack(spacing: 5) {
                CollectionUsageDot(used: false)
                    .frame(width: 8, height: 8)
                Text(localization.string(.collectionUsageLegendUnused))
                    .lineLimit(1)
            }
            Text(localization.format(
                .collectionUsageSummaryFormat,
                foregroundUsedCount,
                backgroundUsedCount))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private func hardwareCard(
        _ jobs: [CollectionJobDescriptor],
        fractions: [CGFloat],
        showsUsageSummary: Bool
    ) -> some View {
        SettingsGroup {
            VStack(spacing: 0) {
                hardwareHeader(fractions: fractions)
                Divider()
                    .opacity(0.5)

                ForEach(Array(jobs.enumerated()), id: \.element.id) { index, job in
                    let collector = job.collector
                    HardwareCadenceRowView(
                        store: store,
                        job: job,
                        foregroundUsed: foregroundUsed(collector),
                        foregroundPlaces: foregroundPlaces(collector),
                        backgroundLabels: backgroundLabels(collector),
                        isTemperatureOff: collector == .temperature
                            && !store.hardwareTemperatureMonitoringEnabled,
                        fractions: fractions,
                        showsUsageSummary: showsUsageSummary
                    )
                    if index < jobs.count - 1 {
                        SettingsDivider()
                    }
                }
            }
        }
    }

    private func hardwareHeader(fractions: [CGFloat]) -> some View {
        HardwareCadenceColumns(fractions: fractions) {
            Text(localization.string(.collectionHardwareSourceColumn))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 36)
                .frame(maxWidth: .infinity, alignment: .leading)
            cadenceHeader(
                title: .collectionForegroundFrequency,
                subtitle: .collectionForegroundFrequencyHint)
            cadenceHeader(
                title: .collectionBackgroundFrequency,
                subtitle: .collectionBackgroundFrequencyHint)
        }
        .padding(.horizontal, 14)
        .padding(.top, 7)
        .padding(.bottom, 8)
    }

    private func cadenceHeader(title: LocalizationKey, subtitle: LocalizationKey) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(localization.string(title))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(localization.string(subtitle))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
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
        width: CGFloat = SettingsMetrics.compactMenuPickerWidth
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
        let systemFootnote = [
            localization.string(.collectionNoteSystem),
            localization.string(.settingsRefreshIntervalDescription),
        ].joined(separator: "\n")

        return SettingsGroup(
            localization.string(job?.titleKey ?? .collectionGroupSystem),
            footnote: systemFootnote,
            revealID: "collection.group.system"
        ) {
            systemRow(
                title: localization.string(.settingsRefreshIntervalOnBattery),
                subtitle: nil,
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
        isConnectedToPowerSlice ?? statusStore.snapshot.battery.isConnectedToPower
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
        return SettingsGroup(localization.string(.collectionGroupApps), revealID: "collection.group.apps") {
            ForEach(Array(jobs.enumerated()), id: \.element.id) { index, job in
                singleJobRow(job)
                if index < jobs.count - 1 {
                    SettingsDivider()
                }
            }
        }
    }

    @ViewBuilder
    private func singleJobRow(_ job: CollectionJobDescriptor) -> some View {
        if let binding = settingsBindings.binding(for: job.id) {
            SettingsRow(
                job.symbolName,
                tint: job.collector == .appEnergy ? .orange : .purple,
                title: localization.string(job.titleKey),
                subtitle: job.subtitleKey.map { localization.string($0) }
            ) {
                HStack(spacing: 8) {
                    statusBadge(binding.status(in: store))
                    cadencePicker(
                        value: Binding(
                            get: { binding.value(in: store) },
                            set: { binding.setValue($0, in: store) }
                        ),
                        range: job.collector.cadenceRange,
                        label: localization.string(job.titleKey),
                        step: job.collector == .appEnergy ? 5 : 1,
                        disabled: !binding.isEnabled(in: store)
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func statusBadge(_ status: CollectionJobRowStatus) -> some View {
        switch status {
        case .onDemand:
            badgeView(.collectionBadgeOnDemand, tint: .blue)
        case .background:
            badgeView(.collectionBadgeBackground, tint: .teal)
        case .closed:
            badgeView(.collectionBadgeClosed, tint: .secondary)
        case .fixed:
            badgeView(.collectionBadgeOnDemand, tint: .blue)
        }
    }

    private var interfaceGroup: some View {
        SettingsGroup(
            localization.string(.collectionGroupInterface),
            footnote: localization.string(.collectionNoteUIRefresh),
            revealID: "collection.group.interface"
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
        return SettingsGroup(localization.string(.collectionGroupOnDemand), revealID: "collection.group.onDemand") {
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
            footnote: localization.string(.collectionNoteHistoryDensity),
            revealID: "collection.group.history"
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
    var width: CGFloat = SettingsMetrics.compactMenuPickerWidth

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
        .settingsMenuPickerWidth(width, alignment: .trailing)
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
    static let dotSize: CGFloat = 8
    static let dotHitSize: CGFloat = 20
}

/// Page-specific geometry for the hardware monitor table. It is deliberately
/// separate from `SettingsMetrics`: the table owns two cards at wide widths,
/// while ordinary settings rows keep the shared control column.
private enum HardwareTableLayout {
    static let maxPageWidth: CGFloat = 860
    static let twoColumnMinimumWidth: CGFloat = 800
    static let singleColumnFractions: [CGFloat] = [0.42, 0.29, 0.29]
    static let twoColumnFractions: [CGFloat] = [0.30, 0.35, 0.35]
}

/// A three-column table row. The single-column table uses 42/29/29; the two
/// side-by-side cards use 30/35/35. Using one layout for the header and every
/// row keeps the column edges aligned at any window width.
private struct HardwareCadenceColumns: Layout {
    private let fractions: [CGFloat]

    init(fractions: [CGFloat] = HardwareTableLayout.singleColumnFractions) {
        self.fractions = fractions
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let width = proposal.width ?? 0
        let heights = subviews.enumerated().map { index, subview in
            subview.sizeThatFits(ProposedViewSize(
                width: width * fractions[index],
                height: proposal.height
            )).height
        }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            let width = bounds.width * fractions[index]
            subview.place(
                at: CGPoint(x: x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
            x += width
        }
    }
}

private struct HardwareCadenceRowView: View {
    @ObservedObject var store: SettingsStore
    let job: CollectionJobDescriptor
    let foregroundUsed: Bool
    let foregroundPlaces: [String]
    let backgroundLabels: [CollectionConsumer]
    let isTemperatureOff: Bool
    let fractions: [CGFloat]
    var showsUsageSummary = true

    private var collector: CollectionCollector { job.collector }
    private var cadenceStore: CollectionCadenceStore {
        CollectionCadenceStore(settings: store)
    }

    @EnvironmentObject private var localization: Localization
    @State private var showForegroundUsage = false
    @State private var showBackgroundUsage = false

    var body: some View {
        HardwareCadenceColumns(fractions: fractions) {
            HStack(spacing: 10) {
                SettingsIcon(symbol: job.symbolName, tint: collector.tint.color)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(localization.string(job.titleKey))
                        .font(.system(size: 13))
                        .lineLimit(1)

                    if showsUsageSummary {
                        Text(usageSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            cadenceCell(.foreground)
            cadenceCell(.background)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    /// At-a-glance consumer list for the row. The dots' popovers still carry
    /// the full breakdown; this line keeps the wide source column useful.
    private var usageSummary: String {
        let foreground = foregroundPlaces.isEmpty
            ? []
            : [foregroundPlaces.joined(separator: " · ")]
        let background = backgroundLabels.isEmpty
            ? []
            : [backgroundLabels
                .map { localization.string($0.titleKey) }
                .joined(separator: " · ")]
        let parts = foreground + background
        return parts.isEmpty
            ? localization.string(.collectionUsageUnused)
            : parts.joined(separator: " · ")
    }

    private func cadenceCell(_ context: CollectionSamplingContext) -> some View {
        let isForeground = context == .foreground
        let range = isForeground
            ? (job.foregroundRange ?? collector.foregroundRange)
            : (job.backgroundRange ?? collector.backgroundRange)
        let key: CollectionCadenceKey = isForeground ? .foreground : .background
        let seconds = cadenceStore.value(for: job.id, key: key)
            ?? store.hardwareCadenceSeconds(for: collector, context: context)
        let used = isForeground ? foregroundUsed : !backgroundLabels.isEmpty
        return HStack(spacing: 4) {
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
                    set: { cadenceStore.setValue($0, for: job.id, key: key) }
                ),
                range: range,
                label: "\(localization.string(collector.titleKey)) · "
                    + localization.string(isForeground
                        ? .collectionForegroundFrequency
                        : .collectionBackgroundFrequency),
                unit: .settingsRefreshIntervalValue,
                disabled: isTemperatureOff,
                width: SettingsMetrics.compactMenuPickerWidth
            )
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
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
                VStack(alignment: .leading, spacing: 4) {
                    if backgroundLabels.contains(.background) {
                        Text(localization.string(.collectionBackgroundUsageHistoryDetail))
                    }
                    if backgroundLabels != [.background] {
                        Text(localization.string(.collectionBackgroundUsageDetail))
                    }
                }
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
