import SwiftUI

/// The hardware-monitor metric colour group: the CPU/GPU/other metric wells,
/// the SSD disk-capacity colour, and the reset button.
///
/// Extracted from `HardwareMonitorSectionView` so Settings → 监控 and the
/// unified Settings → 颜色 page render the exact same controls over the same
/// global `SettingsStore` metric colours. There is one source of truth, not two.
struct HardwareMonitorColorGroup: View {
    @ObservedObject var store: SettingsStore
    @EnvironmentObject private var localization: Localization
    /// The anchor the Settings search field scrolls to. The monitor page keeps
    /// its historical `monitor.group.color`; the colours page passes its own.
    var revealID: String = "monitor.group.color"

    var body: some View {
        SettingsGroup(localization.string(.hardwareMonitorSettingsColorTitle), revealID: revealID) {
            VStack(spacing: 0) {
                ForEach(Array(colorGroups.enumerated()), id: \.offset) { groupIndex, group in
                    if groupIndex > 0 { SettingsDivider() }
                    Text(group.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, SettingsMetrics.rowPaddingH)
                        .padding(.top, 8)
                        .padding(.bottom, 2)
                    ForEach(Array(group.options.enumerated()), id: \.element) { rowIndex, row in
                        if rowIndex > 0 { SettingsDivider() }
                        SettingsRow(
                            title: localization.string(row.titleKey),
                            leading: {
                                HardwareMetricSymbolView(symbol: row.symbol, box: 26, glyph: 14)
                            },
                            trailing: {
                                PaletteColorControl(
                                    selection: rgbaBinding(for: row),
                                    defaultColor: defaultColor(for: row),
                                    showsPrimary: true,
                                    primarySelected: storedRGBA(for: row).isPrimaryAdaptive,
                                    onPrimary: { setPrimary(for: row) }
                                )
                                .accessibilityLabel(localization.string(row.titleKey))
                            }
                        )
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

    private func rgbaBinding(for row: ColorRow) -> Binding<IconRGBA> {
        switch row {
        case .metric(let metric):
            return Binding(
                get: { store.hardwareColor(for: metric) },
                set: { store.setHardwareColor($0, for: metric) }
            )
        case .disk:
            return Binding(
                get: { store.hardwareDiskRingColor },
                set: { store.hardwareDiskRingColor = $0.normalized() }
            )
        }
    }

    private func storedRGBA(for row: ColorRow) -> IconRGBA {
        switch row {
        case .metric(let metric): store.hardwareColor(for: metric)
        case .disk: store.hardwareDiskRingColor
        }
    }

    private func setPrimary(for row: ColorRow) {
        switch row {
        case .metric(let metric): store.setHardwareColor(.primaryAdaptive, for: metric)
        case .disk: store.hardwareDiskRingColor = .primaryAdaptive
        }
    }

    private func defaultColor(for row: ColorRow) -> IconRGBA {
        switch row {
        case .metric(let metric): HardwareRingColorConfiguration.recommendedBaseColor(for: metric)
        case .disk: HardwareRingColorConfiguration.solidStateDriveColor
        }
    }
}
