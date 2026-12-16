import AppKit

/// Resolves the colour a menu-bar data-source segment should paint with.
///
/// This is a deliberately minimal copy of `HardwareDetailView.metricColor` so the
/// menu bar can reuse the *same* colour definitions (recommended base + user
/// override + battery status colour) without touching the existing detail view.
/// TODO(p3): converge with HardwareDetailView into one shared resolver.
enum MenuBarMetricColorResolver {
    /// The colour a data-source segment inherits from its metric, or nil when the
    /// metric has no data-source colour and should use the system label colour.
    static func sourceColor(
        for metric: MenuBarMetricID,
        overrides: [HardwareMonitorMetric: IconRGBA],
        batteryContext: MenuBarBatteryContext,
        darkAppearance: Bool
    ) -> IconRGBA? {
        if metric == .batteryLevel {
            return batteryStatusColor(batteryContext, darkAppearance: darkAppearance)
        }
        guard let hardware = MenuBarMetricRegistry.hardwareMonitorMetric(for: metric) else {
            return nil
        }
        let color = overrides[hardware]
            ?? HardwareRingColorConfiguration.recommendedBaseColor(for: hardware)
        return color.isPrimaryAdaptive ? nil : color
    }

    /// Whether the metric has a data-source colour at all. The editor hides
    /// "跟随数据源" for metrics without one (disk, power, brightness, Wi-Fi
    /// state) instead of offering a choice that would only paint default ink.
    static func hasSourceColor(for metric: MenuBarMetricID) -> Bool {
        metric == .batteryLevel
            || MenuBarMetricRegistry.hardwareMonitorMetric(for: metric) != nil
    }

    /// The battery colour the icon ring paints with.
    ///
    /// The ring resolves its arc from the battery status role and the user's
    /// per-role palette; the menu bar reuses that resolution so "跟随数据源"
    /// never falls back to a fixed green while the arc is black/white, yellow
    /// or red. `nil` means the system template ink, which is exactly what the
    /// arc uses while discharging with the system colour.
    static func batteryStatusColor(
        _ context: MenuBarBatteryContext,
        darkAppearance: Bool
    ) -> IconRGBA? {
        let (_, role) = IconPresentationMapper.batteryColorRole(
            context.battery,
            isHighPowerMode: context.isHighPowerMode,
            options: context.options
        )
        let palette = BatteryStatusColorPalette
            .resolved(dark: darkAppearance)
            .applying(context.options.batteryStatusColors, darkAppearance: darkAppearance)
        switch role {
        case .discharging:
            return palette.dischargingIsSystem ? nil : rgba(palette.discharging)
        case .critical:
            return rgba(palette.critical)
        case .lowPower:
            return rgba(palette.lowPower)
        case .highPower:
            return rgba(palette.highPower)
        case .powered:
            return rgba(palette.charging)
        case .connected:
            return rgba(palette.connected)
        case .primary, .inactive, .bluetooth, .bluetoothIcon, .custom:
            // The battery role never returns these; `.primary` (status colours
            // off, or monochrome charging) is the system ink.
            return nil
        }
    }

    /// The colour actually painted for a line: fixed wins, otherwise inherit.
    static func appliedColor(line: LineColor, source: IconRGBA?) -> IconRGBA? {
        switch line {
        case .systemDefault:
            return nil
        case .fixed(let value):
            return IconRGBA(red: value.red, green: value.green, blue: value.blue, alpha: value.alpha)
        case .inheritSource:
            return source
        }
    }

    private static func rgba(_ color: CGColor) -> IconRGBA {
        let converted = NSColor(cgColor: color)?.usingColorSpace(.sRGB) ?? .labelColor
        return IconRGBA(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            alpha: Double(converted.alphaComponent)
        )
    }
}
