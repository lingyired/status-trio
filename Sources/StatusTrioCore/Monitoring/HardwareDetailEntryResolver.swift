import Foundation

/// Which hardware detail pages have a visible/configured entry. History is
/// retained only for these pages, so disabling the GPU ring (with no menu-bar
/// deep link) cannot leave a GPU series accumulating or occupying the chart.
@MainActor
enum HardwareDetailEntryResolver {
    static func availableKinds(settings: SettingsStore) -> Set<HardwareDetailKind> {
        guard settings.enabledPopupSections.contains(.hardwareMonitor) else { return [] }
        var kinds = Set<HardwareDetailKind>()

        if settings.showsHardwareRings {
            let slots = settings.enabledHardwareRingSlots
            if slots.contains(.cpu) { kinds.insert(.cpu) }
            if slots.contains(.gpu) { kinds.insert(.gpu) }
            if slots.contains(.ram) { kinds.insert(.memory) }
        }

        if settings.showsHardwareSummaryRow {
            let metrics = settings.enabledHardwareSummaryMetrics
            if metrics.contains(.download) || metrics.contains(.upload) {
                kinds.insert(.network)
            }
            if metrics.contains(.disk) { kinds.insert(.disk) }
            if metrics.contains(.fan) { kinds.insert(.fan) }
        }

        for instance in settings.menuBarInstances.instances where instance.isEnabled {
            for activation in [instance.clickAction, instance.hoverAction] {
                guard case let .panel(raw) = activation,
                      let kind = HardwareDetailKind(rawValue: raw)
                else { continue }
                kinds.insert(kind)
            }
        }
        return kinds
    }

    static func historyMetricIDs(settings: SettingsStore) -> Set<HardwareMetricID> {
        var metrics = Set<HardwareMetricID>()
        for kind in availableKinds(settings: settings) {
            switch kind {
            case .cpu: metrics.insert(.cpuUsage)
            case .gpu: metrics.insert(.gpuUsage)
            case .memory: metrics.insert(.memoryUsage)
            case .network:
                metrics.insert(.networkDownload)
                metrics.insert(.networkUpload)
            case .disk, .fan:
                break
            }
        }
        return metrics
    }
}
