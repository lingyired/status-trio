import Foundation

/// Stable identity for one scheduled collection job.
struct CollectionJobID: RawRepresentable, Hashable, Sendable, Identifiable {
    let rawValue: String

    var id: String { rawValue }

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    static func builtin(_ collector: CollectionCollector) -> CollectionJobID {
        switch collector {
        case .cpuUsage: return .init("builtin.job.hardware.cpuUsage")
        case .cpuFrequency: return .init("builtin.job.hardware.cpuFrequency")
        case .gpuUsage: return .init("builtin.job.hardware.gpuUsage")
        case .memory: return .init("builtin.job.hardware.memory")
        case .network: return .init("builtin.job.hardware.network")
        case .diskThroughput: return .init("builtin.job.hardware.diskThroughput")
        case .diskCapacity: return .init("builtin.job.hardware.diskCapacity")
        case .temperature: return .init("builtin.job.hardware.temperature")
        case .fan: return .init("builtin.job.hardware.fan")
        case .systemStatus: return .init("builtin.job.system.status")
        case .topApps: return .init("builtin.job.apps.top")
        case .appEnergy: return .init("builtin.job.apps.energy")
        case .batteryDetails: return .init("builtin.job.battery.details")
        }
    }
}

struct CollectionMetricID: RawRepresentable, Hashable, Sendable, Identifiable {
    let rawValue: String
    var id: String { rawValue }

    init(rawValue: String) { self.rawValue = rawValue }

    init(_ rawValue: String) { self.rawValue = rawValue }

    init(_ hardware: HardwareMetricID) {
        switch hardware {
        case .cpuUsage: self.rawValue = "builtin.metric.cpu.usage"
        case .cpuFrequency: self.rawValue = "builtin.metric.cpu.frequency"
        case .gpuUsage: self.rawValue = "builtin.metric.gpu.usage"
        case .anePower: self.rawValue = "builtin.metric.ane.power"
        case .aneUsage: self.rawValue = "builtin.metric.ane.usage"
        case .aneMemoryActivity: self.rawValue = "builtin.metric.ane.memoryActivity"
        case .memoryUsage: self.rawValue = "builtin.metric.memory.usage"
        case .memoryUsedBytes: self.rawValue = "builtin.metric.memory.usedBytes"
        case .memoryFreeBytes: self.rawValue = "builtin.metric.memory.freeBytes"
        case .memoryPressure: self.rawValue = "builtin.metric.memory.pressure"
        case .cpuTemperature: self.rawValue = "builtin.metric.temperature.cpu"
        case .gpuTemperature: self.rawValue = "builtin.metric.temperature.gpu"
        case .batteryTemperature: self.rawValue = "builtin.metric.temperature.battery"
        case .fanRPM(let index): self.rawValue = "builtin.metric.fan.\(index).rpm"
        case .networkDownload: self.rawValue = "builtin.metric.network.download"
        case .networkUpload: self.rawValue = "builtin.metric.network.upload"
        case .diskRead: self.rawValue = "builtin.metric.disk.read"
        case .diskWrite: self.rawValue = "builtin.metric.disk.write"
        case .diskTotal: self.rawValue = "builtin.metric.disk.total"
        case .diskUsedBytes: self.rawValue = "builtin.metric.disk.usedBytes"
        case .diskFreeBytes: self.rawValue = "builtin.metric.disk.freeBytes"
        case .diskExternalTotalBytes: self.rawValue = "builtin.metric.disk.externalTotalBytes"
        case .diskExternalFreeBytes: self.rawValue = "builtin.metric.disk.externalFreeBytes"
        case .volume: self.rawValue = "builtin.metric.volume"
        case .wifiSignal: self.rawValue = "builtin.metric.wifi.signal"
        case .batteryLevel: self.rawValue = "builtin.metric.battery.level"
        }
    }
}

struct CollectionOwnerID: Hashable, Sendable {
    let rawValue: String
    init(_ rawValue: String) { self.rawValue = rawValue }
}

struct CollectionUsageID: Hashable, Sendable {
    let rawValue: String
    init(_ rawValue: String) { self.rawValue = rawValue }
}

enum CollectionJobGroup: String, Sendable, CaseIterable {
    case hardware
    case system
    case apps
    case onDemand
}

enum CollectionCadenceKind: Sendable {
    case dual
    case single
    case powerState
    case fixed
}

enum CollectionActivationPolicy: Sendable {
    case continuousPausedWhenIdle
    case visibleOnly
    case backgroundOnly
    case onDemand
    case systemFallback
}

enum CollectionUsagePlaceKind: Sendable {
    case ring(HardwareRingSlot)
    case ringCenter(HardwareRingSlot)
    case summary(HardwareSummaryMetric)
    case detail(HardwareDetailKind)
    case menuBar
    case appIcon
    case dock
    case backgroundHistory

    @MainActor
    func title(_ localization: Localization) -> String {
        switch self {
        case .ring(let slot):
            return localization.format(
                .collectionUsagePlaceRingFormat,
                localization.string(slot.titleKey))
        case .ringCenter(let slot):
            return localization.format(
                .collectionUsagePlaceRingCenterFormat,
                localization.string(slot.titleKey))
        case .summary(let metric):
            return localization.format(
                .collectionUsagePlaceSummaryFormat,
                localization.string(metric.titleKey))
        case .detail(let kind):
            return localization.format(
                .collectionUsagePlaceDetailFormat,
                localization.string(kind.collectionTitleKey))
        case .menuBar:
            return localization.string(LocalizationKey.settingsAppIconPlacementMenuBar)
        case .appIcon:
            return localization.string(LocalizationKey.settingsTabAppIcon)
        case .dock:
            return localization.string(LocalizationKey.collectionConsumerDock)
        case .backgroundHistory:
            return localization.string(LocalizationKey.collectionConsumerHistory)
        }
    }
}

enum CollectionUsageCondition: Sendable {
    case always
    case ring(HardwareRingSlot)
    case ringCenter(HardwareRingSlot, HardwareRingCenterContent)
    case summary(Set<HardwareSummaryMetric>)
    case ringOrSummary(HardwareRingSlot, Set<HardwareSummaryMetric>)
    case menuBarConfigured
    case runtimeConsumer(CollectionConsumer)
    case configuredSurface(CollectionConsumer)
    case backgroundHistory
    case any([CollectionUsageCondition])
}

struct CollectionUsageSnapshot: Sendable {
    let hardwareMonitorEnabled: Bool
    let showsHardwareRings: Bool
    let enabledRingSlots: Set<HardwareRingSlot>
    let showsSummaryRow: Bool
    let enabledSummaryMetrics: Set<HardwareSummaryMetric>
    let cpuRingCenter: HardwareRingCenterContent
    let gpuRingCenter: HardwareRingCenterContent
    let temperatureMonitoringEnabled: Bool
    let configuredMenuBarJobs: Set<CollectionJobID>
    let configuredIconJobs: [CollectionConsumer: Set<CollectionJobID>]
    let runtimeConsumers: [CollectionJobID: Set<CollectionConsumer>]
    let backgroundHistoryJobs: Set<CollectionJobID>

    func matches(_ condition: CollectionUsageCondition, jobID: CollectionJobID) -> Bool {
        if jobID == .builtin(.temperature), !temperatureMonitoringEnabled {
            return false
        }
        switch condition {
        case .always:
            return hardwareMonitorEnabled
        case .ring(let slot):
            return hardwareMonitorEnabled && showsHardwareRings && enabledRingSlots.contains(slot)
        case .ringCenter(let slot, let content):
            guard hardwareMonitorEnabled && showsHardwareRings && enabledRingSlots.contains(slot) else {
                return false
            }
            switch slot {
            case .cpu: return cpuRingCenter == content
            case .gpu: return content == .temperature && gpuRingCenter == .temperature
            case .ram, .ssd: return false
            }
        case .summary(let metrics):
            return hardwareMonitorEnabled && showsSummaryRow
                && !enabledSummaryMetrics.isDisjoint(with: metrics)
        case .ringOrSummary(let slot, let metrics):
            let ring = hardwareMonitorEnabled && showsHardwareRings && enabledRingSlots.contains(slot)
            let summary = hardwareMonitorEnabled && showsSummaryRow
                && !enabledSummaryMetrics.isDisjoint(with: metrics)
            return ring || summary
        case .menuBarConfigured:
            return configuredMenuBarJobs.contains(jobID)
        case .runtimeConsumer(let consumer):
            return runtimeConsumers[jobID]?.contains(consumer) == true
        case .configuredSurface(let consumer):
            return configuredIconJobs[consumer]?.contains(jobID) == true
        case .backgroundHistory:
            return backgroundHistoryJobs.contains(jobID)
        case .any(let conditions):
            return conditions.contains { matches($0, jobID: jobID) }
        }
    }
}

struct CollectionJobDescriptor: Identifiable, Sendable {
    let id: CollectionJobID
    let collector: CollectionCollector
    let group: CollectionJobGroup
    let cadenceKind: CollectionCadenceKind
    let metrics: [CollectionMetricID]
    let activation: CollectionActivationPolicy
    let subtitleKey: LocalizationKey?

    var titleKey: LocalizationKey { collector.titleKey }
    var symbolName: String { collector.symbolName }

    var foregroundRange: ClosedRange<Int>? {
        cadenceKind == .dual ? collector.foregroundRange : nil
    }

    var backgroundRange: ClosedRange<Int>? {
        cadenceKind == .dual ? collector.backgroundRange : nil
    }
}

struct CollectionUsageDescriptor: Identifiable, Sendable {
    let id: CollectionUsageID
    let jobID: CollectionJobID
    let context: CollectionSamplingContext
    let place: CollectionUsagePlaceKind
    let condition: CollectionUsageCondition
    let consumer: CollectionConsumer?

    var ownerID: CollectionOwnerID {
        CollectionOwnerID(id.rawValue)
    }
}

struct CollectionJobRegistry: Sendable {
    let jobs: [CollectionJobDescriptor]
    let usages: [CollectionUsageDescriptor]

    var hardwareJobs: [CollectionJobDescriptor] {
        jobs.filter { $0.group == .hardware }
    }

    func job(for collector: CollectionCollector) -> CollectionJobDescriptor? {
        jobs.first { $0.collector == collector }
    }

    func usagePlaces(
        for jobID: CollectionJobID,
        context: CollectionSamplingContext,
        snapshot: CollectionUsageSnapshot
    ) -> [CollectionUsageDescriptor] {
        usages.filter {
            $0.jobID == jobID
                && $0.context == context
                && snapshot.matches($0.condition, jobID: jobID)
        }
    }

    func foregroundUsed(
        for jobID: CollectionJobID,
        snapshot: CollectionUsageSnapshot
    ) -> Bool {
        !usagePlaces(for: jobID, context: .foreground, snapshot: snapshot).isEmpty
    }

    @MainActor
    func foregroundPlaceTitles(
        for jobID: CollectionJobID,
        snapshot: CollectionUsageSnapshot,
        localization: Localization
    ) -> [String] {
        usagePlaces(for: jobID, context: .foreground, snapshot: snapshot)
            .map { $0.place.title(localization) }
    }

    func backgroundConsumers(
        for jobID: CollectionJobID,
        snapshot: CollectionUsageSnapshot
    ) -> [CollectionConsumer] {
        var seen = Set<CollectionConsumer>()
        return usagePlaces(for: jobID, context: .background, snapshot: snapshot)
            .compactMap { usage in
                guard let consumer = usage.consumer, seen.insert(consumer).inserted else {
                    return nil
                }
                return consumer
            }
    }
}

extension HardwareDetailKind {
    var collectionTitleKey: LocalizationKey {
        switch self {
        case .cpu: return .hardwareDetailTitleCPU
        case .gpu: return .hardwareDetailTitleGPU
        case .memory: return .hardwareDetailTitleMemory
        case .network: return .hardwareDetailTitleNetwork
        case .disk: return .hardwareDetailTitleDisk
        case .fan: return .hardwareMonitorFan
        }
    }
}

extension CollectionCollector {
    var collectionGroup: CollectionJobGroup {
        switch self {
        case .cpuUsage, .cpuFrequency, .gpuUsage, .memory,
             .network, .diskThroughput, .diskCapacity, .temperature, .fan:
            return .hardware
        case .systemStatus:
            return .system
        case .topApps, .appEnergy:
            return .apps
        case .batteryDetails:
            return .onDemand
        }
    }

    var collectionCadenceKind: CollectionCadenceKind {
        switch policy {
        case .slider:
            switch self {
            case .topApps, .appEnergy: return .single
            default: return .dual
            }
        case .powerState: return .powerState
        case .fixed: return .fixed
        }
    }

    var collectionSubtitleKey: LocalizationKey? {
        switch self {
        case .topApps: return .collectionNoteTopApps
        case .appEnergy: return .collectionNoteAppEnergy
        case .batteryDetails: return .collectionNoteBatteryDetails
        default: return nil
        }
    }

    var collectionActivation: CollectionActivationPolicy {
        switch self {
        case .batteryDetails: return .onDemand
        case .systemStatus: return .systemFallback
        case .topApps: return .visibleOnly
        case .appEnergy: return .backgroundOnly
        default: return .continuousPausedWhenIdle
        }
    }

    var collectionMetrics: [CollectionMetricID] {
        hardwareMetrics.map { CollectionMetricID($0) }
    }
}

enum CollectionBuiltInCatalog {
    static let registry: CollectionJobRegistry = {
        let jobs = CollectionCollector.allCases.map { collector in
            CollectionJobDescriptor(
                id: .builtin(collector),
                collector: collector,
                group: collector.collectionGroup,
                cadenceKind: collector.collectionCadenceKind,
                metrics: collector.collectionMetrics,
                activation: collector.collectionActivation,
                subtitleKey: collector.collectionSubtitleKey
            )
        }

        var usages: [CollectionUsageDescriptor] = []

        func foreground(
            _ collector: CollectionCollector,
            place: CollectionUsagePlaceKind,
            condition: CollectionUsageCondition
        ) {
            let job = CollectionJobID.builtin(collector)
            usages.append(CollectionUsageDescriptor(
                id: CollectionUsageID("foreground.\(job.rawValue).\(place.idSuffix)"),
                jobID: job,
                context: .foreground,
                place: place,
                condition: condition,
                consumer: .panel
            ))
        }

        func background(
            _ collector: CollectionCollector,
            place: CollectionUsagePlaceKind,
            condition: CollectionUsageCondition,
            consumer: CollectionConsumer
        ) {
            let job = CollectionJobID.builtin(collector)
            usages.append(CollectionUsageDescriptor(
                id: CollectionUsageID("background.\(job.rawValue).\(consumer.rawValue)"),
                jobID: job,
                context: .background,
                place: place,
                condition: condition,
                consumer: consumer
            ))
        }

        foreground(.cpuUsage, place: .ring(.cpu), condition: .ring(.cpu))
        foreground(.cpuUsage, place: .detail(.cpu), condition: .ring(.cpu))
        foreground(.cpuFrequency,
                   place: .ringCenter(.cpu),
                   condition: .ringCenter(.cpu, .frequency))
        foreground(.cpuFrequency, place: .detail(.cpu), condition: .ring(.cpu))
        foreground(.fan, place: .detail(.fan), condition: .summary([.fan]))
        foreground(.gpuUsage, place: .summary(.ane), condition: .summary([.ane]))
        foreground(.gpuUsage, place: .ring(.gpu), condition: .ring(.gpu))
        foreground(.gpuUsage, place: .detail(.gpu), condition: .ring(.gpu))
        foreground(.memory, place: .ring(.ram), condition: .ring(.ram))
        foreground(.memory, place: .detail(.memory), condition: .ring(.ram))
        foreground(.network, place: .summary(.download), condition: .summary([.download]))
        foreground(.network, place: .summary(.upload), condition: .summary([.upload]))
        foreground(.network, place: .detail(.network),
                   condition: .summary([.download, .upload]))
        foreground(.diskThroughput, place: .summary(.disk), condition: .summary([.disk]))
        foreground(.diskThroughput,
                   place: .detail(.disk),
                   condition: .ringOrSummary(.ssd, [.disk]))
        foreground(.diskCapacity, place: .ring(.ssd), condition: .ring(.ssd))
        foreground(.diskCapacity, place: .detail(.disk), condition: .ringOrSummary(.ssd, [.disk]))
        foreground(.temperature,
                   place: .ringCenter(.cpu),
                   condition: .ringCenter(.cpu, .temperature))
        foreground(.temperature,
                   place: .ringCenter(.gpu),
                   condition: .ringCenter(.gpu, .temperature))
        foreground(.temperature, place: .detail(.cpu), condition: .ring(.cpu))
        foreground(.temperature, place: .detail(.gpu), condition: .ring(.gpu))
        foreground(.temperature, place: .detail(.fan), condition: .summary([.fan]))

        for collector in CollectionCollector.hardwareCollectors {
            background(collector,
                       place: .menuBar,
                       condition: .any([.menuBarConfigured, .runtimeConsumer(.menuBar)]),
                       consumer: .menuBar)
            background(collector,
                       place: .appIcon,
                       condition: .any([.runtimeConsumer(.icon), .configuredSurface(.icon)]),
                       consumer: .icon)
            background(collector,
                       place: .dock,
                       condition: .any([.runtimeConsumer(.dock), .configuredSurface(.dock)]),
                       consumer: .dock)
        }

        for collector in CollectionCollector.hardwareCollectors
        where !Set(collector.hardwareMetrics)
            .isDisjoint(with: Set(HardwareMonitorObservable.historyMetricIDs)) {
            background(collector,
                       place: .backgroundHistory,
                       condition: .backgroundHistory,
                       consumer: .background)
        }

        return CollectionJobRegistry(jobs: jobs, usages: usages)
    }()
}

private extension CollectionUsagePlaceKind {
    var idSuffix: String {
        switch self {
        case .ring(let slot): return "ring.\(slot.rawValue)"
        case .ringCenter(let slot): return "ringCenter.\(slot.rawValue)"
        case .summary(let metric): return "summary.\(metric.rawValue)"
        case .detail(let kind): return "detail.\(kind.rawValue)"
        case .menuBar: return "menuBar"
        case .appIcon: return "appIcon"
        case .dock: return "dock"
        case .backgroundHistory: return "backgroundHistory"
        }
    }
}

@MainActor
struct LegacyCollectionUsageSnapshotProvider {
    let store: SettingsStore
    let hardware: HardwareMetricsService

    func snapshot() -> CollectionUsageSnapshot {
        let configuredMenuBarJobs = configuredMenuBarJobs()
        var runtimeConsumers: [CollectionJobID: Set<CollectionConsumer>] = [:]
        for collector in CollectionCollector.hardwareCollectors {
            let labels = Set(hardware.consumerLabels(for: collector))
            if !labels.isEmpty {
                runtimeConsumers[.builtin(collector)] = labels
            }
        }
        var backgroundHistoryJobs = Set<CollectionJobID>()
        if store.hardwareBackgroundHistoryEnabled {
            let summary = HardwareMetricDemandResolver.PanelSummaryInputs(
                showsHardwareRings: store.showsHardwareRings,
                enabledRingSlots: store.enabledHardwareRingSlots,
                showsHardwareSummaryRow: store.showsHardwareSummaryRow,
                enabledSummaryMetrics: store.enabledHardwareSummaryMetrics)
            let historyMetrics = HardwareMetricDemandResolver.backgroundHistoryMetrics(summary: summary)
            for collector in CollectionCollector.hardwareCollectors
            where !Set(collector.hardwareMetrics).isDisjoint(with: historyMetrics) {
                backgroundHistoryJobs.insert(.builtin(collector))
            }
        }
        return CollectionUsageSnapshot(
            hardwareMonitorEnabled: store.enabledPopupSections.contains(.hardwareMonitor),
            showsHardwareRings: store.showsHardwareRings,
            enabledRingSlots: store.enabledHardwareRingSlots,
            showsSummaryRow: store.showsHardwareSummaryRow,
            enabledSummaryMetrics: store.enabledHardwareSummaryMetrics,
            cpuRingCenter: store.cpuRingCenterContent,
            gpuRingCenter: store.gpuRingCenterContent,
            temperatureMonitoringEnabled: store.hardwareTemperatureMonitoringEnabled,
            configuredMenuBarJobs: configuredMenuBarJobs,
            configuredIconJobs: configuredIconJobs(),
            runtimeConsumers: runtimeConsumers,
            backgroundHistoryJobs: backgroundHistoryJobs
        )
    }

    private func configuredIconJobs() -> [CollectionConsumer: Set<CollectionJobID>] {
        let configuration = store.iconConfiguration.normalized()
        let dependencies = IconContentDependencyResolver.dependencies(
            configuration: configuration,
            targetIsAudio: false,
            bottomIndicatorSource: store.bottomIndicatorSource,
            centerMetric: store.connectionCenterMetric,
            bindings: store.iconSlotBindings
        )
        guard !dependencies.hardwareMetricIDs.isEmpty else { return [:] }
        let jobs = Set(dependencies.hardwareMetricIDs.compactMap { metric in
            CollectionCollector.collector(for: metric).map { CollectionJobID.builtin($0) }
        })
        guard !jobs.isEmpty else { return [:] }
        var result: [CollectionConsumer: Set<CollectionJobID>] = [:]
        if store.appIconVisibility.showsMenuBarIcons { result[.icon] = jobs }
        if store.appIconVisibility.showsDockIcon { result[.dock] = jobs }
        return result
    }

    private func configuredMenuBarJobs() -> Set<CollectionJobID> {
        let visibility = store.appIconVisibility
        let hiddenGroupMemberIDs = Set(
            store.menuBarGroups.groups
                .filter { !$0.isEnabled }
                .flatMap { $0.members.compactMap(\.instanceID) }
        )
        var jobs = Set<CollectionJobID>()
        for instance in store.menuBarInstances.instances where instance.isEnabled {
            let visibleByKind = instance.content.isRing
                ? visibility.showsMenuBarIcons
                : visibility.showsMenuBarTextInstances
            guard visibleByKind, !hiddenGroupMemberIDs.contains(instance.id) else { continue }
            for (_, line) in instance.renderedLines {
                for element in line.elements {
                    guard case .metric(let metric) = element.content else { continue }
                    for hardwareMetric in MenuBarMetricRegistry.hardwareMetricIDs(for: metric) {
                        guard let collector = CollectionCollector.collector(for: hardwareMetric) else {
                            continue
                        }
                        jobs.insert(.builtin(collector))
                    }
                }
            }
        }
        return jobs
    }
}

enum CollectionJobRowStatus: Sendable {
    case onDemand
    case background
    case closed
    case fixed
}

@MainActor
protocol CollectionJobSettingsBinding {
    func value(in store: SettingsStore) -> Int
    func setValue(_ value: Int, in store: SettingsStore)
    func isEnabled(in store: SettingsStore) -> Bool
    func status(in store: SettingsStore) -> CollectionJobRowStatus
}

@MainActor
struct CollectionJobSettingsBindingRegistry {
    private var bindings: [CollectionJobID: any CollectionJobSettingsBinding] = [:]

    static var builtIn: CollectionJobSettingsBindingRegistry {
        var registry = CollectionJobSettingsBindingRegistry()
        registry.register(TopAppsCollectionJobBinding(), for: .builtin(.topApps))
        registry.register(AppEnergyCollectionJobBinding(), for: .builtin(.appEnergy))
        return registry
    }

    mutating func register(
        _ binding: any CollectionJobSettingsBinding,
        for jobID: CollectionJobID
    ) {
        bindings[jobID] = binding
    }

    func binding(for jobID: CollectionJobID) -> (any CollectionJobSettingsBinding)? {
        bindings[jobID]
    }
}

@MainActor
private struct TopAppsCollectionJobBinding: CollectionJobSettingsBinding {
    func value(in store: SettingsStore) -> Int {
        store.hardwareTopAppsRefreshSeconds
    }

    func setValue(_ value: Int, in store: SettingsStore) {
        store.hardwareTopAppsRefreshSeconds = value
    }

    func isEnabled(in store: SettingsStore) -> Bool {
        store.showsHardwareTopApps
    }

    func status(in store: SettingsStore) -> CollectionJobRowStatus {
        store.showsHardwareTopApps ? .onDemand : .closed
    }
}

@MainActor
private struct AppEnergyCollectionJobBinding: CollectionJobSettingsBinding {
    func value(in store: SettingsStore) -> Int {
        Int(store.highEnergyAppsRefreshIntervalSeconds.rounded())
    }

    func setValue(_ value: Int, in store: SettingsStore) {
        store.highEnergyAppsRefreshIntervalSeconds = Double(value)
    }

    func isEnabled(in store: SettingsStore) -> Bool {
        store.showsHighEnergyApps
    }

    func status(in store: SettingsStore) -> CollectionJobRowStatus {
        guard store.showsHighEnergyApps else { return .closed }
        return store.hardwareBackgroundHistoryEnabled ? .background : .onDemand
    }
}
