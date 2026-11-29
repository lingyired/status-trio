import Foundation

/// One independently scheduled collection task.
///
/// A collector is the unit the Settings page edits and the sampler schedules.
/// It usually maps to one underlying read; a few collectors group reads that
/// must share a schedule (memory statistics + pressure, SMC + HID fallback).
enum CollectionCollector: String, CaseIterable, Identifiable, Sendable {
    case cpuUsage
    case cpuFrequency
    case gpuUsage
    case memory
    case network
    case diskThroughput
    case diskCapacity
    case temperature
    case topApps
    case systemStatus
    case appEnergy
    case batteryDetails

    var id: String { rawValue }

    var titleKey: LocalizationKey {
        switch self {
        case .cpuUsage: return .hardwareMonitorCPU
        case .cpuFrequency: return .menuBarMetricCPUFrequency
        case .gpuUsage: return .hardwareMonitorGPU
        case .memory: return .hardwareMonitorMemory
        case .network: return .settingsTabNetwork
        case .diskThroughput: return .hardwareMonitorDisk
        case .diskCapacity: return .hardwareMonitorSettingsItemDiskCapacity
        case .temperature: return .collectionRowTemperature
        case .topApps: return .collectionRowTopApps
        case .systemStatus: return .collectionGroupSystem
        case .appEnergy: return .collectionRowAppEnergy
        case .batteryDetails: return .collectionRowBatteryDetails
        }
    }

    var symbolName: String {
        switch self {
        case .cpuUsage, .cpuFrequency: return "cpu"
        case .gpuUsage: return "cpu"
        case .memory: return "memorychip"
        case .network: return "network"
        case .diskThroughput: return "internaldrive"
        case .diskCapacity: return "externaldrive"
        case .temperature: return "thermometer"
        case .topApps: return "list.number"
        case .systemStatus: return "battery.100"
        case .appEnergy: return "bolt.fill"
        case .batteryDetails: return "battery.75"
        }
    }

    var tint: CollectionTint {
        switch self {
        case .cpuUsage: return .blue
        case .cpuFrequency: return .cyan
        case .gpuUsage: return .indigo
        case .memory: return .green
        case .network: return .blue
        case .diskThroughput: return .orange
        case .diskCapacity: return .teal
        case .temperature: return .pink
        case .topApps: return .purple
        case .systemStatus: return .green
        case .appEnergy: return .orange
        case .batteryDetails: return .orange
        }
    }

    var summaryGroup: CollectionSummaryGroup {
        switch self {
        case .cpuUsage, .cpuFrequency, .gpuUsage, .memory, .network,
             .diskThroughput, .diskCapacity, .temperature:
            return .hardware
        case .systemStatus: return .system
        case .topApps, .appEnergy: return .apps
        case .batteryDetails: return .onDemand
        }
    }

    var isHardware: Bool { summaryGroup == .hardware }

    /// Hardware metrics produced by this collector. Empty for collectors that
    /// are driven by another owner (status poll, app scan, IOPS).
    var hardwareMetrics: [HardwareMetricID] {
        switch self {
        case .cpuUsage: return [.cpuUsage]
        case .cpuFrequency: return [.cpuFrequency]
        case .gpuUsage: return [.gpuUsage]
        case .memory: return [.memoryUsage, .memoryUsedBytes, .memoryFreeBytes, .memoryPressure]
        case .network: return [.networkDownload, .networkUpload]
        case .diskThroughput: return [.diskRead, .diskWrite, .diskTotal]
        case .diskCapacity: return [.diskUsedBytes, .diskFreeBytes,
                                    .diskExternalTotalBytes, .diskExternalFreeBytes]
        case .temperature: return [.cpuTemperature, .gpuTemperature, .batteryTemperature]
        case .topApps, .systemStatus, .appEnergy, .batteryDetails: return []
        }
    }

    var policy: CollectionCadencePolicy {
        switch self {
        case .cpuUsage:
            return .slider(range: 2...30, defaultSeconds: 2)
        case .cpuFrequency:
            return .slider(range: 2...30, defaultSeconds: 5)
        case .gpuUsage:
            return .slider(range: 2...30, defaultSeconds: 2)
        case .memory:
            return .slider(range: 2...30, defaultSeconds: 2)
        case .network:
            return .slider(range: 1...30, defaultSeconds: 1)
        case .diskThroughput:
            return .slider(range: 1...30, defaultSeconds: 1)
        case .diskCapacity:
            return .slider(range: 10...300, defaultSeconds: 15)
        case .temperature:
            return .slider(range: 4...30, defaultSeconds: 4)
        case .topApps:
            return .slider(range: 1...30, defaultSeconds: 4)
        case .systemStatus:
            return .powerState(defaultSeconds: 15)
        case .appEnergy:
            return .slider(range: 10...60, defaultSeconds: 10)
        case .batteryDetails:
            return .fixed(seconds: 2)
        }
    }

    /// Inclusive range the settings slider exposes. The sampler still applies
    /// each metric's own floor on top of this, so a value below the floor is
    /// only a preference and never makes the read faster than the metric allows.
    var cadenceRange: ClosedRange<Int> {
        switch policy {
        case let .slider(range, _): return range
        case .powerState: return 5...60
        case let .fixed(seconds): return seconds...seconds
        }
    }

    /// Every value the slider can represent. Kept for migration tests and for
    /// callers that need to enumerate a range without building a slider.
    var cadenceOptions: [Int] {
        let range = cadenceRange
        return Array(range.lowerBound...range.upperBound)
    }

    var defaultSeconds: Int {
        switch policy {
        case let .slider(_, defaultSeconds): return defaultSeconds
        case let .powerState(defaultSeconds): return defaultSeconds
        case let .fixed(seconds): return seconds
        }
    }

    func owns(_ metric: HardwareMetricID) -> Bool {
        switch self {
        case .temperature:
            if case .fanRPM = metric { return true }
            return hardwareMetrics.contains(metric)
        default:
            return hardwareMetrics.contains(metric)
        }
    }

    static func collector(for metric: HardwareMetricID) -> CollectionCollector? {
        switch metric {
        case .cpuUsage: return .cpuUsage
        case .cpuFrequency: return .cpuFrequency
        case .gpuUsage: return .gpuUsage
        case .memoryUsage, .memoryUsedBytes, .memoryFreeBytes, .memoryPressure: return .memory
        case .networkDownload, .networkUpload: return .network
        case .diskRead, .diskWrite, .diskTotal: return .diskThroughput
        case .diskUsedBytes, .diskFreeBytes,
             .diskExternalTotalBytes, .diskExternalFreeBytes: return .diskCapacity
        case .cpuTemperature, .gpuTemperature, .batteryTemperature, .fanRPM: return .temperature
        case .volume, .wifiSignal, .batteryLevel: return nil
        }
    }

    static let hardwareCollectors: [CollectionCollector] = allCases.filter(\.isHardware)
}

enum CollectionSummaryGroup: String, CaseIterable, Sendable {
    case hardware
    case system
    case apps
    case onDemand
}

enum CollectionTint: String, Sendable {
    case blue, cyan, indigo, green, orange, pink, purple, teal
}

enum CollectionCadencePolicy: Equatable, Sendable {
    /// Continuous preference; the page renders one slider per collector.
    case slider(range: ClosedRange<Int>, defaultSeconds: Int)
    /// One effective interval at a time, selected by the power source.
    case powerState(defaultSeconds: Int)
    /// On-demand collector with no user cadence.
    case fixed(seconds: Int)
}

enum CollectionConsumer: String, CaseIterable, Identifiable, Sendable {
    case icon
    case dock
    case menuBar
    case panel
    case background

    var id: String { rawValue }

    var titleKey: LocalizationKey {
        switch self {
        case .icon: return .settingsTabAppIcon
        case .dock: return .collectionConsumerDock
        case .menuBar: return .settingsAppIconPlacementMenuBar
        case .panel: return .settingsTabPanel
        case .background: return .collectionBadgeBackground
        }
    }
}

enum CollectionPreset: String, CaseIterable, Identifiable, Sendable {
    case eco
    case balanced
    case responsive

    var id: String { rawValue }

    var titleKey: LocalizationKey {
        switch self {
        case .eco: return .collectionPresetEco
        case .balanced: return .collectionPresetBalanced
        case .responsive: return .collectionPresetResponsive
        }
    }

    /// Values for the eight hardware collectors plus system status, top apps
    /// and the app-energy background interval. `systemStatus` is applied to both
    /// the battery and external-power keys.
    var values: [CollectionCollector: Int] {
        switch self {
        case .eco:
            return [.cpuUsage: 5, .cpuFrequency: 10, .gpuUsage: 10, .memory: 5,
                    .network: 2, .diskThroughput: 2, .diskCapacity: 60, .temperature: 10,
                    .systemStatus: 30, .topApps: 5, .appEnergy: 30]
        case .balanced:
            return [.cpuUsage: 2, .cpuFrequency: 5, .gpuUsage: 2, .memory: 2,
                    .network: 1, .diskThroughput: 1, .diskCapacity: 15, .temperature: 4,
                    .systemStatus: 15, .topApps: 4, .appEnergy: 10]
        case .responsive:
            return [.cpuUsage: 2, .cpuFrequency: 2, .gpuUsage: 2, .memory: 2,
                    .network: 1, .diskThroughput: 1, .diskCapacity: 10, .temperature: 4,
                    .systemStatus: 5, .topApps: 1, .appEnergy: 10]
        }
    }
}
