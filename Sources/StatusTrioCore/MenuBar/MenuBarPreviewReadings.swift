import Foundation

/// Deterministic sample readings for menu-bar editors and previews.
///
/// A user can design an instance long before it is enabled (or before its
/// hardware monitor is running), and a live reading would be "--" the whole
/// time. Previews therefore always render these samples, formatted through
/// `MenuBarMetricRegistry` so the text matches what the real item shows.
enum MenuBarPreviewReadings {
    static func readings(
        for metrics: Set<MenuBarMetricID>,
        style: SpeedUnitStyle = .standard,
        temperatureStyle: TemperatureUnitStyle = .compact
    ) -> [MenuBarMetricID: MenuBarMetricReading] {
        Dictionary(
            uniqueKeysWithValues: metrics.map { metric in
                (metric, reading(for: metric, style: style, temperatureStyle: temperatureStyle))
            }
        )
    }

    static func reading(
        for metric: MenuBarMetricID,
        style: SpeedUnitStyle = .standard,
        temperatureStyle: TemperatureUnitStyle = .compact
    ) -> MenuBarMetricReading {
        // The Wi-Fi element draws its own state text, not a formatted number.
        if metric == .wifiConnectionStatus {
            return MenuBarMetricReading(
                text: "Wi-Fi",
                value: nil,
                availability: .measured
            )
        }
        let value = sampleValue(for: metric)
        return MenuBarMetricReading(
            text: MenuBarMetricRegistry.format(value, for: metric, style: style,
                                               temperatureStyle: temperatureStyle),
            value: value,
            availability: .measured
        )
    }

    /// One plausible value per metric, chosen in the unit each formatter
    /// expects (GHz, bytes, bytes per second, watts).
    static func sampleValue(for metric: MenuBarMetricID) -> Double {
        switch metric {
        case .cpuUsage: return 42
        case .cpuFrequency: return 3.5
        case .cpuTemperature: return 58
        case .gpuUsage: return 35
        case .gpuTemperature: return 52
        case .batteryTemperature: return 34
        case .memoryUsage: return 62
        case .memoryUsed: return 20 * 1_073_741_824
        case .memoryFree: return 12 * 1_073_741_824
        case .memoryPressurePercent: return 18
        case .diskReadSpeed: return 12_500_000
        case .diskWriteSpeed: return 8_200_000
        case .diskTotalSpeed: return 20_700_000
        case .diskUsed: return 500_000_000_000
        case .diskFree: return 1_000_000_000_000
        case .diskExternalTotal: return 2_000_000_000_000
        case .diskExternalFree: return 1_200_000_000_000
        case .diskUsagePercent: return 45
        case .diskExternalUsagePercent: return 40
        case .diskCombinedUsagePercent: return 44
        case .diskCombinedFree: return 1_500_000_000_000
        case .networkDownload: return 1_800_000
        case .networkUpload: return 240_000
        case .fanRPM: return 1800
        case .batteryLevel: return 82
        case .systemPower: return 12.4
        case .inputPower: return 45
        case .batteryPower: return -6.8
        case .wifiConnectionStatus: return 0
        case .outputVolume: return 65
        case .screenBrightness: return 70
        }
    }
}
