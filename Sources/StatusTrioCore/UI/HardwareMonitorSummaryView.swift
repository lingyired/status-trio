import SwiftUI

/// The status-panel hardware summary: four independent glass cards for the
/// CPU/GPU/RAM/SSD rings, and one compact single-line info bar underneath for
/// download / upload / average fan / disk I/O. Colours stay on the rings; the
/// cards are neutral silver glass like the battery power cards.
struct HardwareMonitorSummaryView: View {
    @ObservedObject var model: HardwareMonitorObservable
    var metricColors: [HardwareMonitorMetric: IconRGBA] = [:]
    /// Colour of the SSD ring arc (not a sampled metric; see HardwareRingStrip).
    var diskColor: IconRGBA = HardwareRingColorConfiguration.solidStateDriveColor
    var showsRings: Bool = true
    var showsSummaryRow: Bool = true
    /// Routes a ring card or info-bar cell to its detail page. Nil disables taps
    /// (previews, design grid) without changing any drawing.
    var onOpenHardwareDetail: ((HardwareDetailKind) -> Void)? = nil
    /// Ring cards the user kept enabled, in their canonical order.
    var ringSlots: [HardwareRingSlot] = HardwareRingSlot.allCases
    /// RAM ring semantics (used/remaining/pressure); SSD stays used/remaining.
    var memoryRingDisplayMode: MemoryRingDisplayMode = .used
    var ssdRingDisplayMode: RingValueDisplayMode = .used
    /// Whether the SSD ring's percentage pools selected external volumes and
    /// whether the card shows the external total footer.
    var ssdIncludeExternalInPercent: Bool = false
    var ssdSelectedExternalPaths: Set<String> = []
    var cpuRingCenterContent: HardwareRingCenterContent = .temperature
    var gpuRingCenterContent: HardwareRingCenterContent = .temperature
    var hardwareTemperatureMonitoringEnabled: Bool = true
    /// Split each ring's progress across the top gap (left half 0–50%, right
    /// half 50–100%) so the percentage in the gap never hides progress (#375).
    var hardwareRingSplitGapProgress: Bool = false
    /// Bottom info-bar metrics the user kept enabled.
    var summaryMetrics: Set<HardwareSummaryMetric> = SettingsStore.defaultEnabledHardwareSummaryMetrics
    /// Unit style for the download/upload and disk rates in the info bar.
    var speedUnitStyle: SpeedUnitStyle = .standard
    /// Unit style for the CPU/GPU ring centre temperatures: "61°" or "61°C".
    var temperatureUnitStyle: TemperatureUnitStyle = .compact

    @EnvironmentObject private var localization: Localization

    var body: some View {
        if showsAnyBlock {
            content
        }
    }

    private static func pressureLevelLabel(_ level: MemoryPressureLevel?,
                                           localization: Localization) -> String {
        switch level {
        case .normal: return localization.string(.hardwareDetailPressureNormal)
        case .warning: return localization.string(.hardwareDetailPressureWarning)
        case .critical: return localization.string(.hardwareDetailPressureCritical)
        case .unknown, .none: return ""
        }
    }

    /// A block only counts as shown when the user enabled it and it still has at
    /// least one item; hiding every item makes that block disappear so the other
    /// block can use the full width.
    private var showsAnyBlock: Bool {
        (showsRings && !ringSlots.isEmpty) || (showsSummaryRow && !summaryMetrics.isEmpty)
    }

    private var visibleItems: [HardwareSummaryMetricPresentation] {
        HardwareMonitorSummaryPresentation.items(
            snapshot: model.panelSummarySnapshot, localization: localization,
            speedUnitStyle: speedUnitStyle
        ).filter { summaryMetrics.contains($0.metric) }
    }

    private var content: some View {
        VStack(spacing: 6) {
            if showsRings, !ringSlots.isEmpty {
                HardwareRingStrip(hardware: model, colors: metricColors, diskColor: diskColor, carded: true,
                                  onSelectSlot: onOpenHardwareDetail,
                                  visibleSlots: ringSlots,
                                  animatesProgress: false,
                                  memoryDisplayMode: memoryRingDisplayMode,
                                  pressureLabel: Self.pressureLevelLabel(
                                      model.panelSnapshot.memoryPressure?.level,
                                      localization: localization),
                                  ssdDisplayMode: ssdRingDisplayMode,
                                  cpuCenterContent: cpuRingCenterContent,
                                  gpuCenterContent: gpuRingCenterContent,
                                  temperatureMonitoringEnabled: hardwareTemperatureMonitoringEnabled,
                                  temperatureUnitStyle: temperatureUnitStyle,
                                  splitGapProgress: hardwareRingSplitGapProgress,
                                  ssdIncludeExternalInPercent: ssdIncludeExternalInPercent,
                                  ssdSelectedExternalPaths: ssdSelectedExternalPaths)
            }
            if showsSummaryRow, summaryMetrics.contains(.ane) {
                let reading = HardwareMonitorSummaryPresentation.ane(snapshot: model.panelSnapshot,
                                                                   localization: localization)
                HStack(spacing: 6) {
                    Text("NPU").fontWeight(.medium)
                    Text(reading.power).monospacedDigit()
                    Spacer(minLength: 8)
                    Text(reading.label).foregroundStyle(.secondary)
                    Text(reading.activity).monospacedDigit()
                }
                .font(.system(size: 12))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(height: HardwareSummaryMetricCell.barHeight)
                .hardwareMonitorCardSurface(.silver(.disconnected), cornerRadius: 10)
                .accessibilityElement(children: .combine)
                .accessibilityHint(localization.string(.hardwareMonitorANEHelp))
                .help(localization.string(.hardwareMonitorANEHelp))
            }
            if showsSummaryRow, !visibleItems.isEmpty {
                CompactSummaryInfoBar(items: visibleItems) { metric in
                    switch metric {
                    case .download, .upload: onOpenHardwareDetail?(.network)
                    case .disk: onOpenHardwareDetail?(.disk)
                    case .fan: onOpenHardwareDetail?(.fan)
                    case .ane: break
                    }
                }
            }
        }
        .padding(.vertical, 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localization.string(.hardwareMonitorTitle))
    }
}

/// One low-weight glass bar holding the four auxiliary metrics on one line.
struct CompactSummaryInfoBar: View {
    let items: [HardwareSummaryMetricPresentation]
    var onSelect: ((HardwareSummaryMetric) -> Void)? = nil

    @State private var hoveredMetric: HardwareSummaryMetric?
    @Environment(\.panelCardSurfaceStyle) private var panelCardStyle

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.metric) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 1, height: 14)
                }
                cell(item)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: HardwareSummaryMetricCell.barHeight)
        .hardwareMonitorCardSurface(.silver(.disconnected), cornerRadius: 10)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func cell(_ item: HardwareSummaryMetricPresentation) -> some View {
        if let onSelect {
            Button { onSelect(item.metric) } label: {
                HardwareSummaryMetricCell(item: item)
                    .padding(.horizontal, 4)
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(panelCardStyle == .solid
                          ? Color.primary.opacity(hoveredMetric == item.metric ? 0.06 : 0)
                          : Color.white.opacity(hoveredMetric == item.metric ? 0.08 : 0))
                    .allowsHitTesting(false)
            }
            .onHover { inside in
                if inside { hoveredMetric = item.metric }
                else if hoveredMetric == item.metric { hoveredMetric = nil }
            }
        } else {
            HardwareSummaryMetricCell(item: item)
                .padding(.horizontal, 4)
        }
    }
}

/// One info-bar group with fixed slots: [icon][value right-aligned][unit].
/// Every slot has a constant width so a value or unit change can never shift the
/// icon or the neighbouring metrics, and an empty unit keeps its reserved space.
struct HardwareSummaryMetricCell: View {
    let item: HardwareSummaryMetricPresentation

    static let barHeight: CGFloat = 28
    static let contentHeight: CGFloat = 26

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: item.symbol)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(item.valueText)
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .foregroundStyle(.primary)
                .opacity(item.isStale ? 0.45 : 1)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if !item.unitText.isEmpty {
                Text(item.unitText)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.contentHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityValue(item.accessibilityValue)
        .help(item.help)
    }
}
