import SwiftUI

/// Per-metric advanced settings (warning/critical thresholds, display range and
/// speed cap) shared by the icon ring, the bottom indicator and System
/// Monitoring. Every edit writes a `HardwareRingConfiguration`: the store's for
/// the main icon, or the edited instance's when a context is passed.
struct HardwareMetricAdvancedRow: View {
    @ObservedObject var store: SettingsStore
    /// Set when the row sits inside an icon editor. The thresholds and display
    /// range are layered fields, so they follow that icon; the speed caps are
    /// shared appearance and stay on the store. `nil` keeps the store path used
    /// by System Monitoring.
    var context: IconEditorContextBox? = nil
    let metric: HardwareMonitorMetric
    /// `true` on the System Monitoring page, where the metrics collapse behind a
    /// disclosure so the page stays scannable. The leaf pages keep the row
    /// inline.
    var collapsible: Bool = false
    @EnvironmentObject private var localization: Localization
    @State private var isExpanded = false

    /// The ring configuration this row edits.
    private var configuration: HardwareRingConfiguration {
        context?.context.hardwareRingConfiguration ?? store.hardwareRingConfiguration
    }

    private func write(_ configuration: HardwareRingConfiguration) {
        if let context {
            context.context.hardwareRingConfiguration = configuration
        } else {
            store.hardwareRingConfiguration = configuration
        }
    }

    /// Speed caps are one stored value shared by every icon. An instance editor
    /// must not expose a control that would rewrite the main icon's cap; the
    /// page's shared-appearance notice says where it lives.
    private var showsSharedSpeedCap: Bool {
        context?.context.showsSharedAppearanceControls ?? true
    }

    var body: some View {
        if metric.isSpeedMetric && !showsSharedSpeedCap {
            EmptyView()
        } else if collapsible {
            VStack(spacing: 0) {
                SettingsDisclosureRow(
                    metric.systemImage,
                    tint: .orange,
                    title: label,
                    subtitle: summary,
                    isExpanded: $isExpanded
                )
                if isExpanded {
                    SettingsDivider()
                    expandedControls
                }
            }
        } else {
            inlineRow
        }
    }

    @ViewBuilder
    private var inlineRow: some View {
        if metric.isSpeedMetric {
            SettingsRow(
                title: label,
                subtitle: localization.string(.hardwareMonitorSpeedCapDescription),
                leading: { SettingsIcon(symbol: metric.systemImage, tint: .orange) },
                trailing: {
                    HardwareCapField(value: speedCapBinding, range: SettingsStore.hardwareSpeedCapRange)
                }
            )
        } else {
            SettingsRow(
                title: label,
                subtitle: rangeSubtitle,
                leading: { SettingsIcon(symbol: metric.systemImage, tint: .orange) },
                trailing: { controlColumn }
            )
        }
    }

    /// The expanded controls reuse the same bindings, ranges and disabled
    /// conditions as the inline layout; only their container changes.
    private var expandedControls: some View {
        controlColumn
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, SettingsMetrics.dividerInset)
            .padding(.trailing, SettingsMetrics.rowPaddingH)
            .padding(.vertical, 6)
    }

    @ViewBuilder
    private var controlColumn: some View {
        if metric.isSpeedMetric {
            HardwareCapField(value: speedCapBinding, range: SettingsStore.hardwareSpeedCapRange)
        } else {
            VStack(alignment: .trailing, spacing: 6) {
                stepper(localization.string(.settingsHardwareRingWarning),
                        binding(\.warningThreshold), range: stepperRange,
                        step: metric == .fan ? 100 : 1)
                    .disabled(!thresholdsEnabled)
                stepper(localization.string(.settingsHardwareRingCritical),
                        binding(\.criticalThreshold), range: stepperRange,
                        step: metric == .fan ? 100 : 1)
                    .disabled(!thresholdsEnabled)
                if !metric.isPercentageMetric && metric != .fan {
                    stepper("\(localization.string(.settingsHardwareRingRange)) ↓",
                            binding(\.displayMinimum), range: -50...150, step: 1)
                    stepper("\(localization.string(.settingsHardwareRingRange)) ↑",
                            binding(\.displayMaximum), range: -50...150, step: 1)
                }
            }
        }
    }

    private var label: String { localization.string(metric.titleKey) }

    private var summary: String {
        HardwareMetricAdvancedSummary.text(
            metric: metric,
            options: configuration.options(for: metric),
            speedCap: metric == .downloadSpeed ? store.hardwareDownloadCapMbps : store.hardwareUploadCapMbps,
            localization: localization
        )
    }

    private var thresholdsEnabled: Bool {
        !configuration.color.monochrome && configuration.color.thresholdColors
    }

    private var stepperRange: ClosedRange<Double> {
        switch metric {
        case .cpuUsage, .gpuUsage, .memoryUsage: return 0...100
        case .cpuTemperature, .gpuTemperature: return 30...120
        case .batteryTemperature: return 20...80
        case .fan: return 0...10_000
        case .downloadSpeed, .uploadSpeed: return SettingsStore.hardwareSpeedCapRange
        case .volume, .wifiSignal, .batteryLevel, .memoryPressure: return 0...100
        case .cpuFrequency: return 0...10
        }
    }

    private var rangeSubtitle: String? {
        guard !metric.isPercentageMetric, !metric.isSpeedMetric, metric != .fan else { return nil }
        let options = configuration.options(for: metric)
        return "\(localization.string(.settingsHardwareRingRange)): \(Int(options.displayMinimum))–\(Int(options.displayMaximum))°C"
    }

    private func binding(
        _ keyPath: WritableKeyPath<HardwareMetricRingOptions, Double>
    ) -> Binding<Double> {
        Binding(
            get: { configuration.options(for: metric)[keyPath: keyPath] },
            set: { newValue in
                var next = configuration
                var options = next.options(for: metric)
                options[keyPath: keyPath] = newValue
                next.overrides[metric] = options.normalized(for: metric)
                write(next)
            }
        )
    }

    private var speedCapBinding: Binding<Double> {
        metric == .downloadSpeed
            ? Binding(get: { store.hardwareDownloadCapMbps },
                      set: { store.hardwareDownloadCapMbps = $0.rounded() })
            : Binding(get: { store.hardwareUploadCapMbps },
                      set: { store.hardwareUploadCapMbps = $0.rounded() })
    }

    private func stepper(
        _ label: String,
        _ value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Stepper(value: value, in: range, step: step) {
                Text("\(Int(value.wrappedValue.rounded()))")
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 44, alignment: .trailing)
            }
            .controlSize(.small)
        }
    }
}

/// The collapsed summary line, kept as plain text so its units can be tested
/// without rendering the row.
@MainActor
enum HardwareMetricAdvancedSummary {
    /// Speed rows show their cap; the rest show the warning and critical
    /// thresholds in the metric's own unit.
    static func text(
        metric: HardwareMonitorMetric,
        options: HardwareMetricRingOptions,
        speedCap: Double,
        localization: Localization
    ) -> String {
        if metric.isSpeedMetric {
            return "\(Int(speedCap.rounded())) Mbps"
        }
        let warning = Int(options.warningThreshold.rounded())
        let critical = Int(options.criticalThreshold.rounded())
        if metric == .fan {
            return "\(localization.format(.hardwareMonitorRPM, "\(warning)")) · "
                + "\(localization.format(.hardwareMonitorRPM, "\(critical)"))"
        }
        let unit = metric.isPercentageMetric ? "%" : "°C"
        return "\(localization.string(.settingsHardwareRingWarning)) \(warning)\(unit) · "
            + "\(localization.string(.settingsHardwareRingCritical)) \(critical)\(unit)"
    }
}

/// A group of advanced metric settings with an optional "reset all" action.
struct HardwareMetricAdvancedGroup: View {
    @ObservedObject var store: SettingsStore
    let metrics: [HardwareMonitorMetric]
    var title: LocalizationKey = .settingsHardwareRingGroupAdvanced
    var showsReset: Bool = true
    @EnvironmentObject private var localization: Localization

    var body: some View {
        SettingsGroup(localization.string(title)) {
            ForEach(Array(metrics.enumerated()), id: \.element) { index, metric in
                if index > 0 { SettingsDivider() }
                HardwareMetricAdvancedRow(store: store, metric: metric, collapsible: true)
            }
            if showsReset {
                SettingsDivider()
                SettingsRow(
                    title: localization.string(.settingsHardwareRingReset),
                    subtitle: nil,
                    leading: { SettingsIcon(symbol: "arrow.counterclockwise", tint: .gray) },
                    trailing: {
                        Button(localization.string(.settingsHardwareRingReset)) { reset() }
                            .controlSize(.small)
                    }
                )
            }
        }
    }

    private func reset() {
        var configuration = store.hardwareRingConfiguration
        for metric in metrics { configuration.overrides[metric] = nil }
        store.hardwareRingConfiguration = configuration
    }
}
