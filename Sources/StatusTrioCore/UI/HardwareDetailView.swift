import SwiftUI

/// One unified system-monitor detail page for CPU / GPU / memory / network / disk.
/// All five share the header, card, trend chart and history buffer; only the
/// per-kind bodies differ.
struct HardwareDetailView: View {
    let kind: HardwareDetailKind
    @ObservedObject var hardware: HardwareMonitorObservable
    let onBack: () -> Void
    /// Static history for an offscreen render; nil in the live app.
    var previewHistory: [HardwareDetailHistoryPoint]? = nil
    /// Ring/card colours from settings; the chart uses the matching metric colour.
    var metricColors: [HardwareMonitorMetric: IconRGBA] = [:]
    /// SSD ring colour; the disk page's usage bar and accent read this (SSD is
    /// not a sampled metric, so it is not in `metricColors`).
    var diskRingColor: IconRGBA = HardwareRingColorConfiguration.solidStateDriveColor
    /// The visible page's ranked list; nil keeps offscreen previews static.
    var topApps: TopAppsObservable? = nil
    /// User-editable broadband caps, used as the network chart's full scale.
    var downloadCapMbps: Double = SettingsStore.defaultHardwareDownloadCapMbps
    var uploadCapMbps: Double = SettingsStore.defaultHardwareUploadCapMbps
    /// When true the network chart scales to the caps instead of the window peak.
    var networkChartFixedScale: Bool = false
    /// Detail-chart history window from the user's 1–5 minute setting.
    var historyWindowSeconds: TimeInterval = HardwareDetailHistoryStore.window
    /// Opens the system Activity Monitor from the header shortcut. Injectable so
    /// tests can observe the tap without launching the app.
    var openActivityMonitor: () -> Void = { ActivityMonitorShortcut.open() }
    /// The instance deep-link mode hides the back/title row; the page is the
    /// only surface and is dismissed by closing the menu-bar panel.
    var showsHeader: Bool = true

    @EnvironmentObject private var localization: Localization
    @StateObject private var history: HardwareDetailHistoryStore

    init(kind: HardwareDetailKind, hardware: HardwareMonitorObservable,
         onBack: @escaping () -> Void,
         metricColors: [HardwareMonitorMetric: IconRGBA] = [:],
         diskRingColor: IconRGBA = HardwareRingColorConfiguration.solidStateDriveColor,
         topApps: TopAppsObservable? = nil,
         downloadCapMbps: Double = SettingsStore.defaultHardwareDownloadCapMbps,
         uploadCapMbps: Double = SettingsStore.defaultHardwareUploadCapMbps,
         networkChartFixedScale: Bool = false,
         historyWindowSeconds: TimeInterval = HardwareDetailHistoryStore.window,
         previewHistory: [HardwareDetailHistoryPoint]? = nil,
         openActivityMonitor: @escaping () -> Void = { ActivityMonitorShortcut.open() },
         showsHeader: Bool = true) {
        self.kind = kind
        _hardware = ObservedObject(wrappedValue: hardware)
        self.onBack = onBack
        self.metricColors = metricColors
        self.diskRingColor = diskRingColor
        self.topApps = topApps
        self.downloadCapMbps = downloadCapMbps
        self.uploadCapMbps = uploadCapMbps
        self.networkChartFixedScale = networkChartFixedScale
        self.historyWindowSeconds = historyWindowSeconds
        self.previewHistory = previewHistory
        self.openActivityMonitor = openActivityMonitor
        self.showsHeader = showsHeader
        _history = StateObject(wrappedValue: HardwareDetailHistoryStore(seriesCount: kind.historySeriesCount,
                                                                        seeded: previewHistory,
                                                                        historyWindow: historyWindowSeconds))
    }

    private var snapshot: HardwareMetricsSnapshot { hardware.panelSnapshot }
    private var now: Date { Date() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsHeader {
                NavigationBackRow(accessibilityLabel: localization.string(.hardwareDetailBack),
                                  title: localization.string(kind.titleKey),
                                  action: onBack) {
                    activityMonitorButton
                }
            }
            content
            if let topApps, let metric = kind.topAppMetric {
                TopAppsListView(metric: metric, observable: topApps)
            }
        }
        .onAppear {
            guard previewHistory == nil, kind.hasTrendChart else { return }
            history.start(observable: hardware,
                          timestamp: kind.sampleDate,
                          values: kind.sampleValues,
                          seedRows: hardware.historyRowsForDetail,
                          seedMetricIDs: kind.historyMetricIDs)
        }
        .onDisappear { history.stop() }
    }

    /// Header shortcut that opens the system Activity Monitor. Only the hardware
    /// pages carry it; battery, Wi-Fi and other detail pages do not.
    private var activityMonitorButton: some View {
        Button(action: openActivityMonitor) {
            PanelActionGlyph(systemName: "waveform.path.ecg", size: PanelSummaryActionMetrics.actionSlot)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.panelHover)
        .help(localization.string(.hardwareDetailOpenActivityMonitor))
        .accessibilityLabel(localization.string(.hardwareDetailOpenActivityMonitor))
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .cpu: cpuContent
        case .gpu: gpuContent
        case .memory: memoryContent
        case .network: networkContent
        case .disk: diskContent
        case .fan: fanContent
        }
    }

    // MARK: - CPU

    private var cpuContent: some View {
        let detail = snapshot.cpuDetail
        let usage = snapshot[.cpuUsage].value ?? detail?.usage
        let temperature = snapshot[.cpuTemperature].value
        return VStack(alignment: .leading, spacing: 12) {
            HardwareDetailCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(localization.string(.hardwareDetailTotalUsage))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(HardwareDetailFormat.percent(usage))
                            .font(.system(size: 22, design: .rounded))
                            .statusPanelSemiboldWeight()
                            .monospacedDigit()
                    }
                    HardwareDetailProgressBar(fraction: (usage ?? 0) / 100, tint: accentColor)
                    HStack(spacing: 0) {
                        topMetric(localization.string(.hardwareDetailTemperature),
                                  HardwareDetailFormat.temperature(temperature))
                        verticalDivider
                        topMetric(localization.string(.hardwareMonitorHottestCPU),
                                  HardwareDetailFormat.temperature(
                                    snapshot[.cpuTemperature].metadata.hottest))
                        verticalDivider
                        topMetric(localization.string(.hardwareDetailLogicalCores),
                                  HardwareDetailFormat.integer(detail?.coreCount))
                    }
                }
            }
            HardwareCPUCoreGroupRow(groups: coreGroups(detail),
                                    coresLabel: localization.string(.hardwareDetailCores),
                                    frequencyLabel: localization.string(.hardwareDetailEstimatedFrequency))
            #if DEBUG
            if showsCoreLayoutSamples { coreLayoutSamples }
            #endif
            trendCard(title: localization.string(.hardwareDetailUsageTrend),
                      scale: .percent)
            HardwareDetailCard {
                VStack(alignment: .leading, spacing: 6) {
                    HardwareDetailRow(label: localization.string(.hardwareDetailUser),
                                      value: HardwareDetailFormat.percent(detail?.breakdown.user))
                    HardwareDetailRow(label: localization.string(.hardwareDetailSystem),
                                      value: HardwareDetailFormat.percent(detail?.breakdown.system))
                    HardwareDetailRow(label: localization.string(.hardwareDetailIdle),
                                      value: HardwareDetailFormat.percent(detail?.breakdown.idle))
                    divider
                    HardwareDetailRow(label: localization.string(.hardwareDetailComposition),
                                      value: coreComposition(detail?.topology))
                }
            }
        }
    }

    /// One group per core class the topology actually reports. A machine with
    /// only efficiency cores shows one card, M1–M4 show two, and a topology
    /// with super cores shows three.
    private func coreGroups(_ detail: CPUDetailReading?) -> [HardwareCPUCoreGroup] {
        guard let topology = detail?.topology, topology.isRecognized else { return [] }
        var groups: [HardwareCPUCoreGroup] = []
        if topology.superCoreCount > 0 {
            groups.append(HardwareCPUCoreGroup(
                id: "super",
                title: localization.string(.hardwareDetailSuperCores),
                average: detail?.groupUsage?.superAverage,
                count: topology.superCoreCount,
                frequency: detail?.frequency?.superGHz,
                tint: HardwareCPUCorePalette.superCore))
        }
        if topology.performanceCoreCount > 0 {
            groups.append(HardwareCPUCoreGroup(
                id: "performance",
                title: localization.string(.hardwareDetailPerformanceCores),
                average: detail?.groupUsage?.performanceAverage,
                count: topology.performanceCoreCount,
                frequency: detail?.frequency?.performanceGHz,
                tint: HardwareCPUCorePalette.performance))
        }
        if topology.efficiencyCoreCount > 0 {
            groups.append(HardwareCPUCoreGroup(
                id: "efficiency",
                title: localization.string(.hardwareDetailEfficiencyCores),
                average: detail?.groupUsage?.efficiencyAverage,
                count: topology.efficiencyCoreCount,
                frequency: detail?.frequency?.efficiencyGHz,
                tint: HardwareCPUCorePalette.efficiency))
        }
        if topology.otherCoreCount > 0 {
            groups.append(HardwareCPUCoreGroup(
                id: "other",
                title: localization.string(.hardwareDetailOtherCores),
                average: detail?.groupUsage?.otherAverage,
                count: topology.otherCoreCount,
                frequency: nil,
                tint: HardwareCPUCorePalette.other))
        }
        return groups
    }

    #if DEBUG
    private var showsCoreLayoutSamples: Bool {
        ProcessInfo.processInfo.arguments.contains("--test-show-cpu-core-layouts")
    }

    /// Debug-only layout preview: renders the one/two/three-group rows at once
    /// so their widths can be compared in the real panel.
    private var coreLayoutSamples: some View {
        let cores = localization.string(.hardwareDetailCores)
        let frequency = localization.string(.hardwareDetailEstimatedFrequency)
        func group(_ id: String, _ title: String, _ average: Double?, _ count: Int?,
                   _ ghz: Double?, _ tint: Color) -> HardwareCPUCoreGroup {
            HardwareCPUCoreGroup(id: id, title: title, average: average, count: count,
                                 frequency: ghz, tint: tint)
        }
        let efficiency = localization.string(.hardwareDetailEfficiencyCores)
        let performance = localization.string(.hardwareDetailPerformanceCores)
        let superCore = localization.string(.hardwareDetailSuperCores)
        return VStack(alignment: .leading, spacing: 10) {
            Text("1").font(.caption).foregroundStyle(.secondary)
            HardwareCPUCoreGroupRow(
                groups: [group("e", efficiency, 42, 4, 1.79, HardwareCPUCorePalette.efficiency)],
                coresLabel: cores, frequencyLabel: frequency)
            Text("2").font(.caption).foregroundStyle(.secondary)
            HardwareCPUCoreGroupRow(
                groups: [group("p", performance, 24, 12, 4.01, HardwareCPUCorePalette.performance),
                         group("e", efficiency, 42, 4, 1.79, HardwareCPUCorePalette.efficiency)],
                coresLabel: cores, frequencyLabel: frequency)
            Text("3").font(.caption).foregroundStyle(.secondary)
            HardwareCPUCoreGroupRow(
                groups: [group("s", superCore, 65, 4, nil, HardwareCPUCorePalette.superCore),
                         group("p", performance, 24, 12, 4.01, HardwareCPUCorePalette.performance),
                         group("e", efficiency, 42, 4, 1.79, HardwareCPUCorePalette.efficiency)],
                coresLabel: cores, frequencyLabel: frequency)
            Text("4").font(.caption).foregroundStyle(.secondary)
            HardwareCPUCoreGroupRow(
                groups: [group("s", superCore, 65, 4, nil, HardwareCPUCorePalette.superCore),
                         group("p", performance, 24, 12, 4.01, HardwareCPUCorePalette.performance),
                         group("e", efficiency, 42, 4, 1.79, HardwareCPUCorePalette.efficiency),
                         group("o", localization.string(.hardwareDetailOtherCores), 18, 2, nil, HardwareCPUCorePalette.other)],
                coresLabel: cores, frequencyLabel: frequency)
        }
    }
    #endif

    private func coreComposition(_ topology: CPUCoreTopology?) -> String {
        guard let topology, topology.isRecognized else { return HardwareDetailFormat.dash }
        var parts: [String] = []
        if topology.performanceCoreCount > 0 { parts.append("\(topology.performanceCoreCount)P") }
        if topology.efficiencyCoreCount > 0 { parts.append("\(topology.efficiencyCoreCount)E") }
        if topology.superCoreCount > 0 { parts.append("\(topology.superCoreCount)S") }
        if topology.otherCoreCount > 0 { parts.append("\(topology.otherCoreCount)O") }
        return parts.isEmpty ? HardwareDetailFormat.dash : parts.joined(separator: " + ")
    }

    // MARK: - GPU

    private var gpuContent: some View {
        let detail = snapshot.gpuDetail
        let usage = snapshot[.gpuUsage].value ?? detail?.usage
        let temperature = snapshot[.gpuTemperature].value
        return VStack(alignment: .leading, spacing: 12) {
            HardwareDetailCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(localization.string(.hardwareDetailUsage))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(HardwareDetailFormat.percent(usage))
                            .font(.system(size: 22, design: .rounded))
                            .statusPanelSemiboldWeight()
                            .monospacedDigit()
                    }
                    HardwareDetailProgressBar(fraction: (usage ?? 0) / 100, tint: accentColor)
                    HStack(spacing: 0) {
                        topMetric(localization.string(.hardwareDetailTemperature),
                                  HardwareDetailFormat.temperature(temperature))
                        verticalDivider
                        topMetric(localization.string(.hardwareMonitorHottestGPU),
                                  HardwareDetailFormat.temperature(
                                    snapshot[.gpuTemperature].metadata.hottest))
                        verticalDivider
                        topMetric(localization.string(.hardwareDetailDevice),
                                  detail?.deviceName ?? snapshot[.gpuUsage].sensorLabel ?? HardwareDetailFormat.dash)
                    }
                }
            }
            trendCard(title: localization.string(.hardwareDetailUsageTrend),
                      scale: .percent)
            HardwareDetailCard {
                VStack(alignment: .leading, spacing: 6) {
                    HardwareDetailRow(label: localization.string(.hardwareDetailRenderer),
                                      value: HardwareDetailFormat.percent(detail?.rendererUtilization))
                    HardwareDetailRow(label: localization.string(.hardwareDetailTiler),
                                      value: HardwareDetailFormat.percent(detail?.tilerUtilization))
                    HardwareDetailRow(label: localization.string(.hardwareDetailGPUMemory),
                                      value: HardwareDetailFormat.memoryBytes(detail?.inUseSystemMemoryBytes))
                    divider
                    HardwareDetailRow(label: localization.string(.hardwareDetailDevice),
                                      value: detail?.deviceName ?? HardwareDetailFormat.dash)
                }
            }
        }
    }

    // MARK: - Memory

    private var memoryContent: some View {
        let detail = snapshot.memoryDetail
        let percent = snapshot[.memoryUsage].value ?? detail?.percent
        return VStack(alignment: .leading, spacing: 12) {
            HardwareDetailCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(localization.string(.hardwareDetailUsage))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(HardwareDetailFormat.percent(percent))
                            .font(.system(size: 22, design: .rounded))
                            .statusPanelSemiboldWeight()
                            .monospacedDigit()
                    }
                    HardwareDetailProgressBar(fraction: (percent ?? 0) / 100, tint: accentColor)
                    HStack(spacing: 0) {
                        // Prefer the live sample so "Used" cannot disagree with
                        // the percentage above while a restored payload is shown.
                        let liveUsedBytes = snapshot[.memoryUsedBytes].value
                            .flatMap { $0 >= 0 ? UInt64($0) : nil }
                        topMetric(localization.string(.hardwareDetailUsed),
                                  HardwareDetailFormat.memoryBytes(liveUsedBytes ?? detail?.usedBytes))
                        verticalDivider
                        topMetric(localization.string(.hardwareDetailTotal),
                                  HardwareDetailFormat.memoryBytes(detail?.totalBytes))
                    }
                }
            }
            trendCard(title: localization.string(.hardwareDetailUsageTrend),
                      scale: .percent)
            HardwareDetailCard {
                VStack(alignment: .leading, spacing: 6) {
                    HardwareDetailRow(label: localization.string(.hardwareDetailAppMemory),
                                      value: HardwareDetailFormat.memoryBytes(detail?.appBytes))
                    HardwareDetailRow(label: localization.string(.hardwareDetailWired),
                                      value: HardwareDetailFormat.memoryBytes(detail?.wiredBytes))
                    HardwareDetailRow(label: localization.string(.hardwareDetailCompressed),
                                      value: HardwareDetailFormat.memoryBytes(detail?.compressedBytes))
                    HardwareDetailRow(label: localization.string(.hardwareDetailCached),
                                      value: HardwareDetailFormat.memoryBytes(detail?.cachedBytes))
                    HardwareDetailRow(label: localization.string(.hardwareDetailSwapUsed),
                                      value: HardwareDetailFormat.memoryBytes(detail?.swapUsedBytes))
                    divider
                    HardwareDetailRow(label: localization.string(.hardwareDetailPressure),
                                      value: pressureText(detail?.pressure,
                                                          percent: snapshot.memoryPressure?.percent))
                }
            }
        }
    }

    private func pressureText(_ pressure: MemoryPressureLevel?, percent: Int?) -> String {
        let status: String
        switch pressure {
        case .normal: status = localization.string(.hardwareDetailPressureNormal)
        case .warning: status = localization.string(.hardwareDetailPressureWarning)
        case .critical: status = localization.string(.hardwareDetailPressureCritical)
        case .unknown, .none: return HardwareDetailFormat.dash
        }
        guard let percent else { return status }
        return localization.format(.hardwareDetailPressureValue, status, percent)
    }

    // MARK: - Network

    private var networkContent: some View {
        let detail = snapshot.networkDetail
        let download = snapshot[.networkDownload].value ?? detail?.downloadBytesPerSecond
        let upload = snapshot[.networkUpload].value ?? detail?.uploadBytesPerSecond
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                coloredMetricCard(title: localization.string(.hardwareDetailDownload),
                                  value: HardwareDetailFormat.rate(download),
                                  color: metricColor(.downloadSpeed))
                coloredMetricCard(title: localization.string(.hardwareDetailUpload),
                                  value: HardwareDetailFormat.rate(upload),
                                  color: metricColor(.uploadSpeed))
            }
            trendCard(title: localization.string(.hardwareDetailSpeedTrend),
                      scale: .auto)
            HardwareDetailCard {
                VStack(alignment: .leading, spacing: 6) {
                    HardwareDetailRow(label: localization.string(.hardwareDetailInterfaces),
                                      value: interfaceText(detail?.interfaces))
                    divider
                    HardwareDetailRow(label: localization.string(.hardwareDetailDownload),
                                      value: HardwareDetailFormat.rate(download))
                    HardwareDetailRow(label: localization.string(.hardwareDetailUpload),
                                      value: HardwareDetailFormat.rate(upload))
                    divider
                    HardwareDetailRow(label: localization.string(.hardwareDetailSessionDownload),
                                      value: HardwareDetailFormat.bytes(detail?.sessionReceivedBytes))
                    HardwareDetailRow(label: localization.string(.hardwareDetailSessionUpload),
                                      value: HardwareDetailFormat.bytes(detail?.sessionSentBytes))
                }
            }
        }
    }

    private func interfaceText(_ interfaces: [String]?) -> String {
        guard let interfaces, !interfaces.isEmpty else { return HardwareDetailFormat.dash }
        return interfaces.joined(separator: ", ")
    }

    // MARK: - Fan

    private struct FanItem {
        let index: Int
        let title: String
        let rpm: Double?
        let maxRPM: Double?
        let availability: HardwareMetricAvailability
    }

    private var fanContent: some View {
        let fan = FanDetailPresentation(snapshot: snapshot)
        return VStack(alignment: .leading, spacing: 12) {
            HardwareDetailCard {
                HStack(spacing: 0) {
                    topMetric(localization.string(.hardwareDetailFanCount),
                              fan.fanCount.map { HardwareDetailFormat.integer($0) }
                                  ?? HardwareDetailFormat.dash)
                    verticalDivider
                    topMetric(localization.string(.hardwareMonitorFanAverage),
                              HardwareDetailFormat.rpm(fan.averageRPM))
                }
            }
            if fan.rows.isEmpty {
                HardwareDetailCard {
                    Text(localization.string(fan.isFanless ? .hardwareMonitorFanless : .hardwareDetailFanUnavailable))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                fanCards(fan.rows.map { row in
                    FanItem(index: row.index,
                            title: row.sensorLabel
                                ?? String(format: localization.string(.hardwareDetailFanIndex), row.index + 1),
                            rpm: row.rpm,
                            maxRPM: row.maxRPM,
                            availability: row.availability)
                })
            }
            temperatureCard
        }
    }

    @ViewBuilder
    private func fanCards(_ fans: [FanItem]) -> some View {
        if fans.count == 1 {
            fanCard(fans[0], valueSize: 26)
        } else if fans.count == 2 {
            HStack(alignment: .top, spacing: 8) {
                ForEach(fans.indices, id: \.self) { fanCard(fans[$0]) }
            }
        } else {
            let rows: [[FanItem]] = stride(from: 0, to: fans.count, by: 2).map {
                Array(fans[$0..<min($0 + 2, fans.count)])
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(row.indices, id: \.self) { fanCard(row[$0]) }
                        if row.count == 1 { Spacer(minLength: 0) }
                    }
                }
            }
        }
    }

    private func fanCard(_ fan: FanItem, valueSize: CGFloat = 22) -> some View {
        HardwareDetailCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(fan.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(HardwareDetailFormat.rpm(fan.rpm))
                    .font(.system(size: valueSize, design: .rounded))
                    .statusPanelSemiboldWeight()
                    .monospacedDigit()
                    .opacity(fan.availability == .stale ? 0.5 : 1)
                if let maxRPM = fan.maxRPM, maxRPM > 0 {
                    HardwareDetailProgressBar(fraction: (fan.rpm ?? 0) / maxRPM, tint: metricColor(.fan))
                    Text("0 – \(Int(maxRPM.rounded())) RPM")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }

    private var temperatureCard: some View {
        HardwareDetailCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(localization.string(.hardwareDetailTemperatures))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HardwareDetailRow(label: localization.string(.hardwareMonitorTemperature),
                                  value: HardwareDetailFormat.temperature(snapshot[.cpuTemperature].value))
                HardwareDetailRow(label: localization.string(.hardwareMonitorHottestCPU),
                                  value: HardwareDetailFormat.temperature(snapshot[.cpuTemperature].metadata.hottest))
                divider
                HardwareDetailRow(label: localization.string(.hardwareMonitorGPUTemperature),
                                  value: HardwareDetailFormat.temperature(snapshot[.gpuTemperature].value))
                HardwareDetailRow(label: localization.string(.hardwareMonitorHottestGPU),
                                  value: HardwareDetailFormat.temperature(snapshot[.gpuTemperature].metadata.hottest))
                divider
                HardwareDetailRow(label: localization.string(.hardwareMonitorBatteryTemperature),
                                  value: HardwareDetailFormat.temperature(snapshot[.batteryTemperature].value))
            }
        }
    }

    // MARK: - Disk

    private var diskContent: some View {
        let detail = snapshot.diskDetail
        let capacity = detail?.capacity
        let volumes = detail?.volumes ?? []
        let speeds = detail?.volumeSpeeds ?? [:]
        return VStack(alignment: .leading, spacing: 12) {
            if volumes.isEmpty {
                capacitySummaryCard(capacity)
            } else {
                volumeList(volumes, speeds: speeds)
            }
        }
    }

    /// Fallback summary for hosts (and offscreen previews) where per-volume data
    /// is unavailable; mirrors the old single-volume card.
    private func capacitySummaryCard(_ capacity: DiskCapacityReading?) -> some View {
        HardwareDetailCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(localization.string(.hardwareDetailFreeSpace))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(HardwareDetailFormat.bytes(capacity?.freeBytes))
                        .font(.system(size: 22, design: .rounded))
                        .statusPanelSemiboldWeight()
                        .monospacedDigit()
                }
                HardwareDetailProgressBar(fraction: capacity?.usedFraction ?? 0, tint: accentColor)
                HStack(spacing: 0) {
                    topMetric(localization.string(.hardwareDetailTotal),
                              HardwareDetailFormat.bytes(capacity?.totalBytes))
                    verticalDivider
                    topMetric(localization.string(.hardwareDetailUsage),
                              HardwareDetailFormat.fractionPercent(capacity?.usedFraction))
                }
            }
        }
    }

    /// Every mounted volume, one row each: name plus an external badge, the
    /// available/total on the right, and a used-space bar tinted by free space.
    private func volumeList(_ volumes: [DiskVolumeReading],
                            speeds: [String: DiskThroughputReading]) -> some View {
        HardwareDetailCard {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(volumes.enumerated()), id: \.element.id) { index, volume in
                    volumeRow(volume, speed: speeds[volume.mountPath])
                    if index < volumes.count - 1 { divider }
                }
            }
        }
    }

    private func volumeRow(_ volume: DiskVolumeReading, speed: DiskThroughputReading?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(volume.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if volume.isExternal {
                    Text(localization.string(.hardwareDetailDiskExternal))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(localization.format(.hardwareDetailDiskAvailable,
                                         HardwareDetailFormat.bytes(volume.freeBytes),
                                         HardwareDetailFormat.bytes(volume.totalBytes)))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(volume.freeFraction <= 0.10 ? Color.red : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            HardwareDetailProgressBar(fraction: volume.usedFraction, tint: volumeTint(volume))
            if let speed {
                HStack(spacing: 10) {
                    Label(HardwareDetailFormat.rate(speed.readBytesPerSecond), systemImage: "arrow.down")
                        .labelStyle(.titleAndIcon)
                    Label(HardwareDetailFormat.rate(speed.writeBytesPerSecond), systemImage: "arrow.up")
                        .labelStyle(.titleAndIcon)
                }
                .font(.system(size: 10, weight: .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .accessibilityLabel(
                    localization.string(.hardwareDetailReadSpeed) + " "
                    + HardwareDetailFormat.rate(speed.readBytesPerSecond) + ", "
                    + localization.string(.hardwareDetailWriteSpeed) + " "
                    + HardwareDetailFormat.rate(speed.writeBytesPerSecond))
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Free-space severity tint: red at 10% free or less, orange at 20% or less,
    /// otherwise the user's disk accent colour so it matches the ring.
    private func volumeTint(_ volume: DiskVolumeReading) -> Color {
        if volume.freeFraction <= 0.10 { return .red }
        if volume.freeFraction <= 0.20 { return .orange }
        return accentColor
    }

    // MARK: - Shared pieces

    private func topMetric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 2)
    }

    private func coloredMetricCard(title: String, value: String, color: Color) -> some View {
        HardwareDetailCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 16, design: .rounded))
                    .statusPanelSemiboldWeight()
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1).padding(.vertical, 1)
    }

    private var verticalDivider: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1, height: 26)
    }

    /// Colour(s) for the trend chart, taken from the user's hardware-metric
    /// colours so the CPU page uses the CPU colour (green by default).
    private var trendColors: [Color] {
        switch kind {
        case .cpu: return [metricColor(.cpuUsage)]
        case .gpu: return [metricColor(.gpuUsage)]
        case .memory: return [metricColor(.memoryUsage)]
        case .network: return [metricColor(.downloadSpeed), metricColor(.uploadSpeed)]
        case .disk: return [IconAppearanceColorConversion.resolvedColor(from: diskRingColor)]
        case .fan: return [metricColor(.fan)]
        }
    }

    /// Page accent taken from the same hardware-metric colour as the trend.
    private var accentColor: Color { trendColors.first ?? .accentColor }

    private func metricColor(_ metric: HardwareMonitorMetric) -> Color {
        let rgba = metricColors[metric] ?? HardwareRingColorConfiguration.recommendedBaseColor(for: metric)
        return IconAppearanceColorConversion.resolvedColor(from: rgba)
    }

    /// The trend card removes the inner content padding so the chart runs to the
    /// card edges; the title keeps its own inset and the fill is clipped to the
    /// rounded card shape.
    private func trendCard(title: String, scale: HardwareDetailChartScale) -> some View {
        // The chart fills the whole card and the title floats over it, so a
        // 100% sample reaches the card's top edge instead of stopping under a
        // separate title row.
        ZStack(alignment: .topLeading) {
            HardwareDetailHistoryChart(
                points: history.points, colors: trendColors, scale: scale, now: now,
                seriesLabels: kind == .network
                    ? [localization.string(.hardwareDetailDownload),
                       localization.string(.hardwareDetailUpload)]
                    : [],
                valueFormatter: { value in
                    switch scale {
                    case .percent: return HardwareDetailFormat.percent(value)
                    case .auto: return HardwareDetailFormat.rate(value)
                    }
                },
                seriesMaximums: kind == .network && networkChartFixedScale
                    ? [downloadCapMbps * 125_000, uploadCapMbps * 125_000]
                    : [],
                historyWindow: history.historyWindow)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 78, alignment: .topLeading)
        .hardwareMonitorCardSurface(.silver(.connected), cornerRadius: 13)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

extension HardwareDetailKind {
    var titleKey: LocalizationKey {
        switch self {
        case .cpu: return .hardwareDetailTitleCPU
        case .gpu: return .hardwareDetailTitleGPU
        case .memory: return .hardwareDetailTitleMemory
        case .network: return .hardwareDetailTitleNetwork
        case .disk: return .hardwareDetailTitleDisk
        case .fan: return .hardwareMonitorFan
        }
    }

    var historySeriesCount: Int {
        switch self {
        case .network, .disk: return 2
        case .cpu, .gpu, .memory, .fan: return 1
        }
    }

    /// Disk and fan pages have cards only, no trend chart, so they neither read
    /// nor record a history series.
    var hasTrendChart: Bool {
        switch self {
        case .disk, .fan: return false
        case .cpu, .gpu, .memory, .network: return true
        }
    }

    /// Primary metrics the summary already samples, used to prefill the chart.
    var historyMetricIDs: [HardwareMetricID] {
        switch self {
        case .cpu: return [.cpuUsage]
        case .gpu: return [.gpuUsage]
        case .memory: return [.memoryUsage]
        case .network: return [.networkDownload, .networkUpload]
        case .disk, .fan: return []
        }
    }

    /// A restored payload was captured when the page was last open and can be
    /// up to five minutes old. The live sample is the value the summary keeps
    /// refreshing, so it always wins; the cached payload only fills gaps the
    /// live sample cannot (structured breakdown, per-core, volumes).
    private func liveDate(_ sample: HardwareMetricSample, cached: Date?) -> Date? {
        sample.value == nil ? cached : sample.sampledAt
    }

    func sampleDate(_ snapshot: HardwareMetricsSnapshot) -> Date? {
        switch self {
        case .cpu:
            return liveDate(snapshot[.cpuUsage], cached: snapshot.cpuDetail?.sampledAt)
        case .gpu:
            return liveDate(snapshot[.gpuUsage], cached: snapshot.gpuDetail?.sampledAt)
        case .memory:
            return liveDate(snapshot[.memoryUsage], cached: snapshot.memoryDetail?.sampledAt)
        case .network:
            return liveDate(snapshot[.networkDownload], cached: snapshot.networkDetail?.sampledAt)
        case .disk:
            return liveDate(snapshot[.diskRead], cached: snapshot.diskDetail?.sampledAt)
        case .fan:
            return snapshot[.cpuTemperature].sampledAt
        }
    }

    func sampleValues(_ snapshot: HardwareMetricsSnapshot) -> [Double?] {
        switch self {
        case .cpu:
            return [snapshot[.cpuUsage].value ?? snapshot.cpuDetail?.usage]
        case .gpu:
            return [snapshot[.gpuUsage].value ?? snapshot.gpuDetail?.usage]
        case .memory:
            return [snapshot[.memoryUsage].value ?? snapshot.memoryDetail?.percent]
        case .network:
            return [snapshot[.networkDownload].value ?? snapshot.networkDetail?.downloadBytesPerSecond,
                    snapshot[.networkUpload].value ?? snapshot.networkDetail?.uploadBytesPerSecond]
        case .disk:
            return [snapshot[.diskRead].value ?? snapshot.diskDetail?.readBytesPerSecond,
                    snapshot[.diskWrite].value ?? snapshot.diskDetail?.writeBytesPerSecond]
        case .fan:
            return [snapshot[.cpuTemperature].value]
        }
    }
}
