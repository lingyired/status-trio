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
    case fan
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
        case .fan: return .hardwareMonitorFan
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
        case .fan: return "fanblades"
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
        case .fan: return .teal
        case .topApps: return .purple
        case .systemStatus: return .green
        case .appEnergy: return .orange
        case .batteryDetails: return .orange
        }
    }

    var summaryGroup: CollectionSummaryGroup {
        switch self {
        case .cpuUsage, .cpuFrequency, .gpuUsage, .memory, .network,
             .diskThroughput, .diskCapacity, .temperature, .fan:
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
        // Share the GPU cadence, but request the ANE samples only for their own row.
        case .gpuUsage: return [.gpuUsage, .anePower, .aneUsage, .aneMemoryActivity]
        case .memory: return [.memoryUsage, .memoryUsedBytes, .memoryFreeBytes, .memoryPressure]
        case .network: return [.networkDownload, .networkUpload]
        case .diskThroughput: return [.diskRead, .diskWrite, .diskTotal]
        case .diskCapacity: return [.diskUsedBytes, .diskFreeBytes,
                                    .diskExternalTotalBytes, .diskExternalFreeBytes]
        case .temperature: return [.cpuTemperature, .gpuTemperature, .batteryTemperature]
        case .fan: return [.fanRPM(index: 0)]
        case .topApps, .systemStatus, .appEnergy, .batteryDetails: return []
        }
    }

    var policy: CollectionCadencePolicy {
        switch self {
        case .cpuUsage:
            return .slider(range: 1...20, defaultSeconds: 2)
        case .cpuFrequency:
            return .slider(range: 2...20, defaultSeconds: 5)
        case .gpuUsage:
            return .slider(range: 2...20, defaultSeconds: 2)
        case .memory:
            return .slider(range: 2...20, defaultSeconds: 2)
        case .network:
            return .slider(range: 1...20, defaultSeconds: 2)
        case .diskThroughput:
            return .slider(range: 1...20, defaultSeconds: 2)
        case .diskCapacity:
            return .slider(range: 10...300, defaultSeconds: 15)
        case .temperature:
            return .slider(range: 4...20, defaultSeconds: 4)
        case .fan:
            return .slider(range: 4...20, defaultSeconds: 4)
        case .topApps:
            return .slider(range: 1...20, defaultSeconds: 4)
        case .systemStatus:
            return .powerState(defaultSeconds: 15)
        case .appEnergy:
            return .slider(range: 10...60, defaultSeconds: 10)
        case .batteryDetails:
            return .fixed(seconds: 2)
        }
    }

    /// Inclusive range for the foreground slider. Hardware collectors share the
    /// same range on both sides; CPU usage is the one collector whose range
    /// starts at 1 s so the user can opt into it manually.
    var foregroundRange: ClosedRange<Int> { baseRange }

    /// Inclusive range for the background slider.
    var backgroundRange: ClosedRange<Int> { baseRange }

    private var baseRange: ClosedRange<Int> {
        switch policy {
        case let .slider(range, _): return range
        case .powerState: return 5...60
        case let .fixed(seconds): return seconds...seconds
        }
    }

    /// Legacy name used by sliders and migration that only had one cadence.
    var cadenceRange: ClosedRange<Int> { foregroundRange }

    /// Every value the foreground slider can represent. Kept for migration tests.
    var cadenceOptions: [Int] {
        let range = foregroundRange
        return Array(range.lowerBound...range.upperBound)
    }

    var defaultSeconds: Int {
        switch policy {
        case let .slider(_, defaultSeconds): return defaultSeconds
        case let .powerState(defaultSeconds): return defaultSeconds
        case let .fixed(seconds): return seconds
        }
    }

    var foregroundDefaultSeconds: Int { defaultSeconds }
    var backgroundDefaultSeconds: Int { defaultSeconds }

    func owns(_ metric: HardwareMetricID) -> Bool {
        hardwareMetrics.contains(metric)
    }

    static func collector(for metric: HardwareMetricID) -> CollectionCollector? {
        switch metric {
        case .cpuUsage: return .cpuUsage
        case .cpuFrequency: return .cpuFrequency
        case .gpuUsage, .anePower, .aneUsage, .aneMemoryActivity: return .gpuUsage
        case .memoryUsage, .memoryUsedBytes, .memoryFreeBytes, .memoryPressure: return .memory
        case .networkDownload, .networkUpload: return .network
        case .diskRead, .diskWrite, .diskTotal: return .diskThroughput
        case .diskUsedBytes, .diskFreeBytes,
             .diskExternalTotalBytes, .diskExternalFreeBytes: return .diskCapacity
        case .cpuTemperature, .gpuTemperature, .batteryTemperature: return .temperature
        case .fanRPM: return .fan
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

enum CollectionSamplingContext: String, CaseIterable, Sendable {
    case foreground
    case background
}

struct CollectionCadencePair: Equatable, Sendable {
    var foreground: Int
    var background: Int

    subscript(context: CollectionSamplingContext) -> Int {
        switch context {
        case .foreground: return foreground
        case .background: return background
        }
    }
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
    var values: [CollectionCollector: CollectionCadencePair] {
        func pair(_ value: Int) -> CollectionCadencePair {
            CollectionCadencePair(foreground: value, background: value)
        }
        switch self {
        case .eco:
            return [.cpuUsage: pair(5), .cpuFrequency: pair(10), .gpuUsage: pair(10),
                    .memory: pair(5), .network: pair(3), .diskThroughput: pair(3),
                    .diskCapacity: pair(60), .temperature: pair(10), .fan: pair(10),
                    .systemStatus: pair(30), .topApps: pair(5), .appEnergy: pair(30)]
        case .balanced:
            return [.cpuUsage: pair(2), .cpuFrequency: pair(5), .gpuUsage: pair(2),
                    .memory: pair(2), .network: pair(2), .diskThroughput: pair(2),
                    .diskCapacity: pair(15), .temperature: pair(4), .fan: pair(4),
                    .systemStatus: pair(15), .topApps: pair(4), .appEnergy: pair(10)]
        case .responsive:
            return [.cpuUsage: pair(1), .cpuFrequency: pair(2), .gpuUsage: pair(2),
                    .memory: pair(2), .network: pair(1), .diskThroughput: pair(1),
                    .diskCapacity: pair(10), .temperature: pair(4), .fan: pair(4),
                    .systemStatus: pair(5), .topApps: pair(1), .appEnergy: pair(10)]
        }
    }
}
