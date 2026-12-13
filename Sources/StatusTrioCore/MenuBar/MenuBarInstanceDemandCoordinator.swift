import Foundation

/// Maps one menu-bar instance's settings-facing data to the hardware samples it
/// needs.
///
/// This is a pure mapping, not an owner registry: `MenuBarInstancesRuntime`
/// merges every enabled, displayable instance into one `.menuBarCenter` demand,
/// so disabling or removing one shrinks the recomputed union without a separate
/// register/unregister contract. Keeping the mapping static means there is only
/// one model for what an instance samples.
@MainActor
enum MenuBarInstanceDemandCoordinator {
    /// Every hardware sample the instance needs while it is displayable.
    ///
    /// `externalVolumePaths` matches the runtime: combined disk metrics only
    /// demand external-volume reads when the user selected external volumes.
    /// Passing `nil` keeps the unpinned set used by the mapping tests and
    /// callers that have no capacity settings.
    static func hardwareMetricSet(
        for instance: MenuBarInstance,
        externalVolumePaths: Set<String>? = nil
    ) -> Set<HardwareMetricID> {
        switch instance.content {
        case .lines:
            return Set(instance.demandedMetrics.flatMap { metric in
                if let externalVolumePaths {
                    MenuBarMetricRegistry.hardwareMetricIDs(
                        for: metric,
                        externalVolumePaths: externalVolumePaths
                    )
                } else {
                    MenuBarMetricRegistry.hardwareMetricIDs(for: metric)
                }
            })
        case .ring(let fields):
            return ringMetricSet(for: fields)
        }
    }

    /// A ring instance samples the hardware metrics its three layers read: the
    /// hardware-ring arcs (both sides of `dual`, including the fallback the
    /// configuration draws when `secondaryMetric` is nil or repeats the
    /// primary), the top marker when it pins a hardware metric, the footer when
    /// `bottomIndicatorSource` is `.metric`, and the centre when its source is
    /// `.hardwareMetric`.
    ///
    /// `configuration.normalized()` is the single source for the ring's own
    /// metrics, so a fallback arc can never render without its sample. The top
    /// `.memoryPressure` mode is the one marker that cannot report itself
    /// (`referencedMetric` is nil because it has no `HardwareMonitorMetric`
    /// counterpart), so it registers its sampler ID directly, exactly like the
    /// footer's memory-pressure choice. Values that come from the status
    /// snapshot (battery, volume, Wi-Fi signal) add no sampler demand.
    static func ringMetricSet(for fields: IconLayerFields) -> Set<HardwareMetricID> {
        var metrics: [HardwareMonitorMetric] = []
        var ids: Set<HardwareMetricID> = []
        if fields.outerRingContent == .hardwareMonitor {
            let configuration = fields.hardwareRingConfiguration.normalized()
            metrics.append(contentsOf: configuration.referencedMetrics)
            if configuration.topContent == .memoryPressure {
                ids.insert(.memoryPressure)
            }
        }
        if fields.bottomIndicatorSource == .metric {
            if fields.bottomIndicatorMetric == .memoryPressure {
                ids.insert(.memoryPressure)
            } else if let metric = fields.bottomIndicatorMetric.hardwareMetric {
                metrics.append(metric)
            }
        }
        // The centre can draw a hardware reading without contributing an arc,
        // top marker or footer. Without registering its sample the sampler
        // stays off and a CPU-frequency centre can only draw "--"; the `.power`
        // centre already has an equivalent guard in the runtime.
        if fields.connectionCenterSource == .hardwareMetric, let centerMetric = fields.centerMetric {
            metrics.append(centerMetric)
        }
        ids.formUnion(metrics
            .filter { !$0.usesStatusSnapshot }
            .flatMap(Self.hardwareMetricIDs(for:)))
        return ids
    }

    /// Reuses the menu-bar metric's sampler dependency set so a ring cannot
    /// drift from the text path. The settings-facing hardware metric has no
    /// menu-bar counterpart for battery temperature, so fall back to the
    /// sampler identity it already owns.
    private static func hardwareMetricIDs(for metric: HardwareMonitorMetric) -> Set<HardwareMetricID> {
        if let menuBarMetric = menuBarMetric(for: metric) {
            return MenuBarMetricRegistry.hardwareMetricIDs(for: menuBarMetric)
        }
        return [metric.metricID]
    }

    private static func menuBarMetric(for metric: HardwareMonitorMetric) -> MenuBarMetricID? {
        switch metric {
        case .cpuUsage: .cpuUsage
        case .gpuUsage: .gpuUsage
        case .memoryUsage: .memoryUsage
        case .memoryPressure: .memoryPressurePercent
        case .cpuTemperature: .cpuTemperature
        case .gpuTemperature: .gpuTemperature
        case .fan: .fanRPM
        case .downloadSpeed: .networkDownload
        case .uploadSpeed: .networkUpload
        case .volume: .outputVolume
        case .batteryLevel: .batteryLevel
        case .cpuFrequency: .cpuFrequency
        case .batteryTemperature, .wifiSignal: nil
        }
    }
}
