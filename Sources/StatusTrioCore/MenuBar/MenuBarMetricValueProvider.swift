import Foundation

/// Produces the current display text for each requested metric from existing
/// snapshots. It never samples and never formats through a second code path: the
/// hardware sampler and status store stay the single source of truth.
protocol MenuBarMetricValueProviding {
    func readings(
        for metrics: Set<MenuBarMetricID>,
        hardware: HardwareMetricsSnapshot,
        status: StatusSnapshot
    ) -> [MenuBarMetricID: MenuBarMetricReading]
}

struct MenuBarMetricValueProvider: MenuBarMetricValueProviding {
    /// Resolves a localization key to display text. Defaults to the raw key so
    /// previews/tests stay deterministic; the app injects `Localization`.
    var localize: (LocalizationKey) -> String = { $0.rawValue }
    /// Paths the user ticked for the SSD card's external total. Kept as a
    /// closure so the provider remains a pure read of current settings.
    var externalVolumePaths: () -> Set<String> = { [] }
    /// Last known capacity values, used before the first sample of a launch.
    /// The cache store returns nil once the record is too old.
    var cachedDiskCapacity: () -> DiskCapacityCache? = { nil }
    /// Live power samples owned by `PowerSamplingService`; the menu-bar
    /// runtime registers its own demand so the panel's rails stay independent.
    var systemPower: () -> SystemPowerSample? = { nil }
    var inputPower: () -> SystemPowerSample? = { nil }
    var batteryPower: () -> BatteryPowerSample? = { nil }
    /// Unit style for network/disk byte rates, read at the moment of formatting
    /// so a settings change shows up on the next render without rebuilding the
    /// provider.
    var speedUnitStyle: () -> SpeedUnitStyle = { .standard }
    /// How a temperature readout spells its unit ("50°" or "50°C"). Read at
    /// format time for the same reason as `speedUnitStyle`.
    var temperatureStyle: () -> TemperatureUnitStyle = { .compact }

    static let dash = "--"

    private func format(_ value: Double, for metric: MenuBarMetricID) -> String {
        MenuBarMetricRegistry.format(value, for: metric, style: speedUnitStyle(),
                                     temperatureStyle: temperatureStyle())
    }

    func readings(
        for metrics: Set<MenuBarMetricID>,
        hardware: HardwareMetricsSnapshot,
        status: StatusSnapshot
    ) -> [MenuBarMetricID: MenuBarMetricReading] {
        var result: [MenuBarMetricID: MenuBarMetricReading] = [:]
        for metric in metrics {
            result[metric] = reading(for: metric, hardware: hardware, status: status)
        }
        return result
    }

    func reading(
        for metric: MenuBarMetricID,
        hardware: HardwareMetricsSnapshot,
        status: StatusSnapshot
    ) -> MenuBarMetricReading {
        switch metric {
        case .wifiConnectionStatus:
            let connected = status.wifi.state.isNetworkAssociated
            let key: LocalizationKey = connected ? .menuBarMetricWifiConnected : .menuBarMetricWifiDisconnected
            return MenuBarMetricReading(text: localize(key), value: nil, availability: .measured)
        case .memoryPressurePercent:
            guard let pressure = hardware.memoryPressure,
                  let percent = pressure.percent else {
                return MenuBarMetricReading(text: Self.dash, value: nil,
                                            availability: .collecting)
            }
            let value = Double(percent)
            return MenuBarMetricReading(
                text: format(value, for: metric),
                value: value,
                availability: pressure.isFresh(at: Date()) ? .measured : .stale
            )
        case .batteryLevel:
            guard status.battery.isPresent else {
                return MenuBarMetricReading(text: Self.dash, value: nil, availability: .unsupported)
            }
            let level = Double(status.battery.percentage)
            return MenuBarMetricReading(
                text: format(level, for: metric),
                value: level,
                availability: .measured
            )
        case .outputVolume:
            guard let scalar = status.volume.scalar else {
                return MenuBarMetricReading(text: Self.dash, value: nil, availability: .collecting)
            }
            let level = min(100, max(0, scalar * 100))
            return MenuBarMetricReading(
                text: format(level, for: metric),
                value: level,
                availability: .measured
            )
        case .screenBrightness:
            let scalar = status.brightness.displays.first(where: { $0.isBuiltin })?.scalar
                ?? status.brightness.displays.first?.scalar
            guard let scalar else {
                return MenuBarMetricReading(text: Self.dash, value: nil, availability: .collecting)
            }
            let level = min(100, max(0, scalar * 100))
            return MenuBarMetricReading(
                text: format(level, for: metric),
                value: level,
                availability: .measured
            )
        case .systemPower, .inputPower, .batteryPower:
            let text: String?
            let value: Double?
            if metric == .batteryPower {
                let sample = batteryPower()
                value = sample?.watts
                text = value.map { format($0, for: metric) }
                guard let sample, sample.isFresh(at: Date()) else {
                    return MenuBarMetricReading(text: Self.dash, value: nil,
                                                availability: .temporarilyUnavailable)
                }
            } else {
                let sample = metric == .systemPower ? systemPower() : inputPower()
                value = sample?.watts
                text = value.map { format($0, for: metric) }
                guard let sample, sample.isFresh(at: Date()) else {
                    return MenuBarMetricReading(text: Self.dash, value: nil,
                                                availability: .temporarilyUnavailable)
                }
            }
            return MenuBarMetricReading(text: text ?? Self.dash, value: value,
                                        availability: .measured)
        case .diskExternalTotal, .diskExternalFree:
            let selected = externalVolumePaths()
            let cachedVolumes = cachedDiskCapacity()?.volumes?.map(\.reading) ?? []
            let volumes = (hardware.diskVolumes ?? cachedVolumes).filter {
                $0.isExternal && selected.contains($0.mountPath)
            }
            guard !volumes.isEmpty else {
                // External volumes are hot-pluggable; an absent volume should
                // make the value disappear rather than reserve a "--" slot.
                return MenuBarMetricReading(text: "", value: nil,
                                            availability: .temporarilyUnavailable)
            }
            let bytes = volumes.reduce(UInt64(0)) { result, volume in
                result + (metric == .diskExternalTotal ? volume.totalBytes : volume.freeBytes)
            }
            let value = Double(bytes)
            return MenuBarMetricReading(
                text: format(value, for: metric),
                value: value,
                availability: .measured
            )
        case .diskUsagePercent:
            guard let internalCapacity = internalDiskCapacity(in: hardware) else {
                return MenuBarMetricReading(text: Self.dash, value: nil,
                                            availability: .collecting)
            }
            let value = Self.percent(used: internalCapacity.used,
                                     total: internalCapacity.used + internalCapacity.free)
            return Self.derivedReading(value, for: metric, style: speedUnitStyle())
        case .diskExternalUsagePercent:
            guard !externalVolumePaths().isEmpty,
                  let external = selectedExternalDiskCapacity(in: hardware) else {
                return MenuBarMetricReading(text: "", value: nil,
                                            availability: .temporarilyUnavailable)
            }
            let value = Self.percent(used: external.total - external.free,
                                     total: external.total)
            return Self.derivedReading(value, for: metric, style: speedUnitStyle())
        case .diskCombinedUsagePercent, .diskCombinedFree:
            guard let internalCapacity = internalDiskCapacity(in: hardware) else {
                return MenuBarMetricReading(text: Self.dash, value: nil,
                                            availability: .collecting)
            }
            let selected = externalVolumePaths()
            var externalTotal = 0.0
            var externalFree = 0.0
            if !selected.isEmpty,
               let external = selectedExternalDiskCapacity(in: hardware) {
                externalTotal = external.total
                externalFree = external.free
            }
            // Combined metrics intentionally fall back to the internal disk
            // when no external volume is selected or currently attached.
            if metric == .diskCombinedFree {
                let value = internalCapacity.free + externalFree
                return MenuBarMetricReading(
                    text: format(value, for: metric),
                    value: value,
                    availability: .measured
                )
            }
            let used = internalCapacity.used + (externalTotal - externalFree)
            let total = internalCapacity.used + internalCapacity.free + externalTotal
            return Self.derivedReading(Self.percent(used: used, total: total), for: metric,
                                       style: speedUnitStyle())
        default:
            guard let hardwareID = MenuBarMetricRegistry.hardwareMetricID(for: metric) else {
                return MenuBarMetricReading(text: Self.dash, value: nil, availability: .collecting)
            }
            let sample = hardware.samples[hardwareID]
            let availability = sample?.availability ?? .collecting
            // A CPU frequency estimate stays readable as a cached value: the
            // next 5 s read may be late or reset, and "--" in between is worse
            // than the last estimate. Everything else still requires a fresh read.
            let cachedFrequency = hardwareID == .cpuFrequency
                && availability == .stale
                && (sample.map { Date().timeIntervalSince($0.sampledAt) <= HardwareMetricSample.cacheLifetime } ?? false)
            guard availability == .measured || cachedFrequency, let value = sample?.value else {
                return MenuBarMetricReading(text: Self.dash, value: nil, availability: availability)
            }
            return MenuBarMetricReading(
                text: format(value, for: metric),
                value: value,
                availability: .measured
            )
        }
    }
    private func internalDiskCapacity(
        in hardware: HardwareMetricsSnapshot
    ) -> (used: Double, free: Double)? {
        if let usedValue = diskCapacityValue(hardware.samples[.diskUsedBytes]),
           let freeValue = diskCapacityValue(hardware.samples[.diskFreeBytes]),
           usedValue >= 0, freeValue >= 0 {
            return (usedValue, freeValue)
        }
        guard let cached = cachedDiskCapacity(),
              let usedValue = cached.usedBytes?.bytes,
              let freeValue = cached.freeBytes?.bytes,
              usedValue >= 0, freeValue >= 0 else { return nil }
        return (usedValue, freeValue)
    }

    /// Capacity is sampled rarely, so a stale sample is still the best cached
    /// value to show between reads. Only unavailable/collecting samples become
    /// a dash.
    private func diskCapacityValue(_ sample: HardwareMetricSample?) -> Double? {
        guard let sample, let value = sample.value else { return nil }
        switch sample.availability {
        case .measured, .stale:
            return value
        case .collecting, .temporarilyUnavailable, .unsupported:
            return nil
        }
    }

    private func selectedExternalDiskCapacity(
        in hardware: HardwareMetricsSnapshot
    ) -> (total: Double, free: Double)? {
        let selected = externalVolumePaths()
        let volumes = (hardware.diskVolumes ?? []).filter {
            $0.isExternal && selected.contains($0.mountPath)
        }
        guard !volumes.isEmpty else { return nil }
        let total = volumes.reduce(UInt64(0)) { $0 + $1.totalBytes }
        let free = volumes.reduce(UInt64(0)) { $0 + $1.freeBytes }
        return (Double(total), Double(free))
    }

    private static func percent(used: Double, total: Double) -> Double? {
        guard total > 0, used.isFinite, total.isFinite else { return nil }
        return min(100, max(0, used / total * 100))
    }

    private static func derivedReading(
        _ value: Double?,
        for metric: MenuBarMetricID,
        style: SpeedUnitStyle
    ) -> MenuBarMetricReading {
        guard let value else {
            return MenuBarMetricReading(text: dash, value: nil,
                                        availability: .temporarilyUnavailable)
        }
        return MenuBarMetricReading(
            text: MenuBarMetricRegistry.format(value, for: metric, style: style),
            value: value,
            availability: .measured
        )
    }

}
