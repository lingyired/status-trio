import Foundation

/// Registers one demand owner per enabled instance. Two instances that show the
/// same metric share a single underlying sample; disabling or removing an
/// instance releases only its own owner, never another's.
@MainActor
final class MenuBarInstanceDemandCoordinator {
    private let register: (String, Set<HardwareMetricID>) -> Void
    private let unregister: (String) -> Void
    private(set) var registeredOwners: [String: Set<HardwareMetricID>] = [:]

    init(
        register: @escaping (String, Set<HardwareMetricID>) -> Void,
        unregister: @escaping (String) -> Void
    ) {
        self.register = register
        self.unregister = unregister
    }

    static func ownerID(for id: UUID) -> String {
        "menuBarInstance:\(id.uuidString)"
    }

    /// Every hardware sample the instance needs while it is displayable.
    ///
    /// `externalVolumePaths` matches the runtime: combined disk metrics only
    /// demand external-volume reads when the user selected external volumes.
    /// Passing `nil` keeps the unpinned set used by the existing coordinator
    /// tests and callers that have no capacity settings.
    func metricSet(
        for instance: MenuBarInstance,
        externalVolumePaths: Set<String>? = nil
    ) -> Set<HardwareMetricID> {
        Self.hardwareMetricSet(
            for: instance,
            externalVolumePaths: externalVolumePaths
        )
    }

    /// The instance's sampler demand without a coordinator instance: the
    /// runtime registers one merged `.menuBarCenter` demand rather than one
    /// owner per instance, but the metric mapping must stay single-sourced.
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

    /// A ring instance samples at most three kinds of hardware metrics: the
    /// enabled hardware-ring slots (the primary arc and, for `dual`, the
    /// secondary one), the top marker when it pins a hardware metric, and the
    /// footer when `bottomIndicatorSource` is `.metric`. Values that come from
    /// the status snapshot (battery, volume, Wi-Fi signal) add no sampler
    /// demand. Memory pressure is the one footer choice without a
    /// `HardwareMonitorMetric` case, so it registers its sampler ID directly,
    /// matching the main icon's footer presentation.
    static func ringMetricSet(for fields: IconLayerFields) -> Set<HardwareMetricID> {
        var metrics: [HardwareMonitorMetric] = []
        var ids: Set<HardwareMetricID> = []
        if fields.outerRingContent == .hardwareMonitor {
            let configuration = fields.hardwareRingConfiguration
            metrics.append(configuration.primaryMetric)
            if configuration.layout == .dual, let secondary = configuration.secondaryMetric {
                metrics.append(secondary)
            }
            if let top = configuration.topContent.referencedMetric {
                metrics.append(top)
            }
        }
        if fields.bottomIndicatorSource == .metric {
            if fields.bottomIndicatorMetric == .memoryPressure {
                ids.insert(.memoryPressure)
            } else if let metric = fields.bottomIndicatorMetric.hardwareMetric,
                      !metric.usesStatusSnapshot {
                metrics.append(metric)
            }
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
        case .batteryTemperature, .wifiSignal: nil
        }
    }

    func setInstances(_ instances: [MenuBarInstance]) {
        var next: [String: Set<HardwareMetricID>] = [:]
        for instance in instances where instance.isEnabled && instance.hasVisibleContent {
            next[Self.ownerID(for: instance.id)] = metricSet(for: instance)
        }
        for key in registeredOwners.keys where next[key] == nil {
            unregister(key)
        }
        for (key, metrics) in next where registeredOwners[key] != metrics {
            register(key, metrics)
        }
        registeredOwners = next
    }

    var mergedMetrics: Set<HardwareMetricID> {
        registeredOwners.values.reduce(into: Set<HardwareMetricID>()) { $0.formUnion($1) }
    }
}
