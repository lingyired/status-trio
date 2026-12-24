import Foundation

/// Display-only layer over the existing monitoring sources. It never samples;
/// it maps each menu-bar metric to a title, a value kind, a formatter and the
/// hardware metric whose colour definition it reuses.
enum MenuBarMetricValueKind: Equatable, Sendable {
    case numeric
    case text
}

struct MenuBarMetricReading: Equatable, Sendable {
    var text: String
    var value: Double?
    var availability: HardwareMetricAvailability
}

enum MenuBarMetricRegistry {
    static let all = MenuBarMetricID.allCases

    static func titleKey(for metric: MenuBarMetricID) -> LocalizationKey {
        switch metric {
        case .cpuUsage: return .hardwareMonitorCPU
        case .cpuFrequency: return .menuBarMetricCPUFrequency
        case .cpuTemperature: return .hardwareMonitorTemperature
        case .gpuUsage: return .hardwareMonitorGPU
        case .gpuTemperature: return .hardwareMonitorGPUTemperature
        case .batteryTemperature: return .hardwareMonitorBatteryTemperature
        case .memoryUsage: return .hardwareMonitorMemory
        case .memoryUsed: return .menuBarMetricMemoryUsed
        case .memoryFree: return .menuBarMetricMemoryFree
        case .memoryPressurePercent: return .hardwareDetailPressure
        case .diskReadSpeed: return .menuBarMetricDiskRead
        case .diskWriteSpeed: return .menuBarMetricDiskWrite
        case .diskTotalSpeed: return .menuBarMetricDiskTotal
        case .diskUsed: return .menuBarMetricDiskUsed
        case .diskFree: return .menuBarMetricDiskFree
        case .diskExternalTotal: return .menuBarMetricDiskExternalTotal
        case .diskExternalFree: return .menuBarMetricDiskExternalFree
        case .diskUsagePercent: return .menuBarMetricDiskUsagePercent
        case .diskExternalUsagePercent: return .menuBarMetricDiskExternalUsagePercent
        case .diskCombinedUsagePercent: return .menuBarMetricDiskCombinedUsagePercent
        case .diskCombinedFree: return .menuBarMetricDiskCombinedFree
        case .networkDownload: return .hardwareMonitorDownload
        case .networkUpload: return .hardwareMonitorUpload
        case .fanRPM: return .hardwareMonitorFan
        case .batteryLevel: return .settingsHardwareRingTopBatteryPercentage
        case .systemPower: return .menuBarMetricSystemPower
        case .inputPower: return .menuBarMetricInputPower
        case .batteryPower: return .menuBarMetricBatteryPower
        case .wifiConnectionStatus: return .menuBarMetricWifiStatus
        case .outputVolume: return .hardwareMonitorVolume
        case .screenBrightness: return .settingsTabBrightness
        }
    }

    static func valueKind(for metric: MenuBarMetricID) -> MenuBarMetricValueKind {
        metric == .wifiConnectionStatus ? .text : .numeric
    }

    /// The hardware metric whose colour definition this menu-bar metric reuses,
    /// or nil when it has no hardware colour (text metrics / disk / brightness).
    static func hardwareMonitorMetric(for metric: MenuBarMetricID) -> HardwareMonitorMetric? {
        switch metric {
        case .cpuUsage, .cpuFrequency: return .cpuUsage
        case .cpuTemperature: return .cpuTemperature
        case .gpuUsage: return .gpuUsage
        case .gpuTemperature: return .gpuTemperature
        case .batteryTemperature: return .batteryTemperature
        case .memoryUsage, .memoryUsed, .memoryFree: return .memoryUsage
        case .memoryPressurePercent: return .memoryPressure
        case .networkDownload: return .downloadSpeed
        case .networkUpload: return .uploadSpeed
        case .fanRPM: return .fan
        case .batteryLevel: return .batteryLevel
        case .outputVolume: return .volume
        case .diskReadSpeed, .diskWriteSpeed, .diskTotalSpeed, .diskUsed, .diskFree,
             .diskExternalTotal, .diskExternalFree,
             .diskUsagePercent, .diskExternalUsagePercent,
             .diskCombinedUsagePercent, .diskCombinedFree,
             .systemPower, .inputPower, .batteryPower,
             .wifiConnectionStatus, .screenBrightness:
            return nil
        }
    }

    /// The hardware sampler identity, for demand registration.
    static func hardwareMetricID(for metric: MenuBarMetricID) -> HardwareMetricID? {
        switch metric {
        case .cpuUsage: return .cpuUsage
        case .cpuFrequency: return .cpuFrequency
        case .cpuTemperature: return .cpuTemperature
        case .gpuUsage: return .gpuUsage
        case .gpuTemperature: return .gpuTemperature
        case .batteryTemperature: return .batteryTemperature
        case .memoryUsage: return .memoryUsage
        case .memoryUsed: return .memoryUsedBytes
        case .memoryFree: return .memoryFreeBytes
        case .memoryPressurePercent: return .memoryPressure
        case .diskReadSpeed: return .diskRead
        case .diskWriteSpeed: return .diskWrite
        case .diskTotalSpeed: return .diskTotal
        case .diskUsed: return .diskUsedBytes
        case .diskFree: return .diskFreeBytes
        case .diskExternalTotal: return .diskExternalTotalBytes
        case .diskExternalFree: return .diskExternalFreeBytes
        case .diskUsagePercent: return .diskUsedBytes
        case .diskExternalUsagePercent: return .diskExternalTotalBytes
        case .diskCombinedUsagePercent, .diskCombinedFree: return .diskUsedBytes
        case .networkDownload: return .networkDownload
        case .networkUpload: return .networkUpload
        case .fanRPM: return .fanRPM(index: 0)
        // These come from snapshots, not the hardware sampler.
        case .batteryLevel, .systemPower, .inputPower, .batteryPower,
             .wifiConnectionStatus, .outputVolume, .screenBrightness:
            return nil
        }
    }

    /// Every hardware sample a metric needs. Derived disk metrics depend on
    /// more than one capacity/volume sample, so demand must register all of them.
    static func hardwareMetricIDs(for metric: MenuBarMetricID) -> Set<HardwareMetricID> {
        switch metric {
        case .diskUsagePercent:
            return [.diskUsedBytes, .diskFreeBytes]
        case .diskExternalUsagePercent:
            return [.diskExternalTotalBytes, .diskExternalFreeBytes]
        case .diskCombinedUsagePercent, .diskCombinedFree:
            return [.diskUsedBytes, .diskFreeBytes,
                    .diskExternalTotalBytes, .diskExternalFreeBytes]
        default:
            return hardwareMetricID(for: metric).map { [$0] } ?? []
        }
    }

    /// The combined disk metrics only need external-volume samples when the
    /// user has configured external volumes. Without that demand the sampler
    /// can avoid enumerating every mounted volume just to fall back internally.
    static func hardwareMetricIDs(
        for metric: MenuBarMetricID,
        externalVolumePaths: Set<String>
    ) -> Set<HardwareMetricID> {
        let hasExternalVolumes = !externalVolumePaths.isEmpty
        switch metric {
        case .diskUsagePercent:
            return [.diskUsedBytes, .diskFreeBytes]
        case .diskExternalUsagePercent:
            return hasExternalVolumes ? [.diskExternalTotalBytes, .diskExternalFreeBytes] : []
        case .diskCombinedUsagePercent, .diskCombinedFree:
            if hasExternalVolumes {
                return [.diskUsedBytes, .diskFreeBytes,
                        .diskExternalTotalBytes, .diskExternalFreeBytes]
            }
            return [.diskUsedBytes, .diskFreeBytes]
        default:
            return hardwareMetricID(for: metric).map { [$0] } ?? []
        }
    }

    static func format(_ value: Double, for metric: MenuBarMetricID,
                       style: SpeedUnitStyle = .standard,
                       temperatureStyle: TemperatureUnitStyle = .compact) -> String {
        switch metric {
        case .cpuUsage, .gpuUsage, .memoryUsage, .memoryPressurePercent,
             .batteryLevel, .outputVolume, .screenBrightness:
            return String(format: "%.0f%%", value)
        case .cpuFrequency:
            return HardwareDetailFormat.frequency(value)
        case .memoryUsed, .memoryFree:
            return HardwareDetailFormat.memoryBytes(value)
        case .diskUsed, .diskFree, .diskExternalTotal, .diskExternalFree,
             .diskCombinedFree:
            return HardwareDetailFormat.bytes(value)
        case .diskUsagePercent, .diskExternalUsagePercent, .diskCombinedUsagePercent:
            return String(format: "%.0f%%", min(100, max(0, value)))
        case .cpuTemperature, .gpuTemperature, .batteryTemperature:
            return temperatureStyle.text(for: value)
        case .fanRPM:
            return String(format: "%.0f RPM", value)
        case .systemPower, .inputPower:
            return String(format: "%.1f W", max(0, value))
        case .batteryPower:
            if abs(value) < 0.05 { return "0.0 W" }
            return String(format: "%+.1f W", value)
        case .diskReadSpeed, .diskWriteSpeed, .diskTotalSpeed,
             .networkDownload, .networkUpload:
            return NetworkSpeedFormatter.display(bytesPerSecond: value, style: style)
        case .wifiConnectionStatus:
            return ""
        }
    }
}

/// The palette groups in the Menu Bar Text Layout editor's element library.
/// Every metric belongs to exactly one group; the order here is the order the
/// library renders.
enum MenuBarMetricCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case cpu
    case gpu
    case memory
    case disk
    case network
    case batteryPower
    case fan
    case displayAudio

    var id: String { rawValue }

    var titleKey: LocalizationKey {
        switch self {
        case .cpu: return .hardwareDetailTitleCPU
        case .gpu: return .hardwareDetailTitleGPU
        case .memory: return .hardwareDetailTitleMemory
        case .disk: return .hardwareDetailTitleDisk
        case .network: return .hardwareDetailTitleNetwork
        case .batteryPower: return .menuBarEditorMetricsBatteryPower
        case .fan: return .hardwareMonitorFan
        case .displayAudio: return .menuBarEditorMetricsDisplayAudio
        }
    }

    /// Metrics in this group, in `MenuBarMetricID.allCases` order.
    var metrics: [MenuBarMetricID] {
        MenuBarMetricID.allCases.filter { $0.category == self }
    }
}

extension MenuBarMetricID {
    /// The library group this metric is shown under.
    var category: MenuBarMetricCategory {
        switch self {
        case .cpuUsage, .cpuFrequency, .cpuTemperature:
            return .cpu
        case .gpuUsage, .gpuTemperature:
            return .gpu
        case .memoryUsage, .memoryUsed, .memoryFree, .memoryPressurePercent:
            return .memory
        case .diskReadSpeed, .diskWriteSpeed, .diskTotalSpeed, .diskUsed, .diskFree,
             .diskExternalTotal, .diskExternalFree, .diskUsagePercent,
             .diskExternalUsagePercent, .diskCombinedUsagePercent, .diskCombinedFree:
            return .disk
        case .networkDownload, .networkUpload, .wifiConnectionStatus:
            return .network
        case .batteryLevel, .batteryTemperature, .systemPower, .inputPower, .batteryPower:
            return .batteryPower
        case .fanRPM:
            return .fan
        case .outputVolume, .screenBrightness:
            return .displayAudio
        }
    }
}
