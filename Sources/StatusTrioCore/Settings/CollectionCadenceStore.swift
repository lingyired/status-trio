import Foundation

enum CollectionCadenceKey: Hashable, Sendable {
    case foreground
    case background
    case single
    case onBattery
    case onPower
}

enum CollectionCadenceValue: Equatable, Sendable {
    case dual(CollectionCadencePair)
    case single(Int)
    case powerState(onBattery: Int, onPower: Int)
    case fixed(Int)
}

/// Phase 2 facade over the existing typed settings. It gives the registry a
/// single `(job, key)` read/write API while preserving the legacy properties
/// and their migration behavior underneath.
@MainActor
struct CollectionCadenceStore {
    let settings: SettingsStore
    let registry: CollectionJobRegistry

    init(settings: SettingsStore, registry: CollectionJobRegistry = CollectionBuiltInCatalog.registry) {
        self.settings = settings
        self.registry = registry
    }

    func value(for jobID: CollectionJobID, key: CollectionCadenceKey) -> Int? {
        guard let job = registry.jobs.first(where: { $0.id == jobID }) else { return nil }
        let collector = job.collector
        switch job.cadenceKind {
        case .dual:
            switch key {
            case .foreground:
                return settings.hardwareCadenceSeconds(for: collector, context: .foreground)
            case .background:
                return settings.hardwareCadenceSeconds(for: collector, context: .background)
            case .single, .onBattery, .onPower:
                return nil
            }
        case .single:
            guard key == .single else { return nil }
            switch collector {
            case .topApps: return settings.hardwareTopAppsRefreshSeconds
            case .appEnergy: return Int(settings.highEnergyAppsRefreshIntervalSeconds.rounded())
            default: return nil
            }
        case .powerState:
            switch key {
            case .onBattery: return Int(settings.refreshIntervalOnBatterySeconds.rounded())
            case .onPower: return Int(settings.refreshIntervalOnPowerSeconds.rounded())
            default: return nil
            }
        case .fixed:
            return nil
        }
    }

    func setValue(_ value: Int, for jobID: CollectionJobID, key: CollectionCadenceKey) {
        guard let job = registry.jobs.first(where: { $0.id == jobID }) else { return }
        let collector = job.collector
        switch job.cadenceKind {
        case .dual:
            guard key == .foreground || key == .background else { return }
            settings.setHardwareCadenceSeconds(
                value,
                for: collector,
                context: key == .foreground ? .foreground : .background)
        case .single:
            guard key == .single else { return }
            switch collector {
            case .topApps: settings.hardwareTopAppsRefreshSeconds = value
            case .appEnergy: settings.highEnergyAppsRefreshIntervalSeconds = Double(value)
            default: break
            }
        case .powerState:
            switch key {
            case .onBattery: settings.refreshIntervalOnBatterySeconds = Double(value)
            case .onPower: settings.refreshIntervalOnPowerSeconds = Double(value)
            default: break
            }
        case .fixed:
            break
        }
    }

    func values(for jobID: CollectionJobID) -> [CollectionCadenceKey: Int] {
        guard let job = registry.jobs.first(where: { $0.id == jobID }) else { return [:] }
        switch job.cadenceKind {
        case .dual:
            return [
                .foreground: value(for: jobID, key: .foreground),
                .background: value(for: jobID, key: .background)
            ].compactMapValues { $0 }
        case .single:
            return value(for: jobID, key: .single).map { [.single: $0] } ?? [:]
        case .powerState:
            return [
                .onBattery: value(for: jobID, key: .onBattery),
                .onPower: value(for: jobID, key: .onPower)
            ].compactMapValues { $0 }
        case .fixed:
            return [:]
        }
    }
}

struct CollectionPresetDefinition: Identifiable, Sendable {
    let id: CollectionPreset
    let titleKey: LocalizationKey

    var idString: String { id.rawValue }
}

@MainActor
struct CollectionPresetCatalog {
    let registry: CollectionJobRegistry
    let cadenceStore: CollectionCadenceStore

    init(settings: SettingsStore, registry: CollectionJobRegistry = CollectionBuiltInCatalog.registry) {
        self.registry = registry
        self.cadenceStore = CollectionCadenceStore(settings: settings, registry: registry)
    }

    var definitions: [CollectionPresetDefinition] {
        CollectionPreset.allCases.map {
            CollectionPresetDefinition(id: $0, titleKey: $0.titleKey)
        }
    }

    func values(for preset: CollectionPreset) -> [CollectionJobID: CollectionCadenceValue] {
        var result: [CollectionJobID: CollectionCadenceValue] = [:]
        for job in registry.jobs {
            guard let pair = preset.values[job.collector] else { continue }
            switch job.cadenceKind {
            case .dual:
                result[job.id] = .dual(pair)
            case .single:
                result[job.id] = .single(pair[.foreground])
            case .powerState:
                result[job.id] = .powerState(
                    onBattery: pair[.foreground],
                    onPower: pair[.background])
            case .fixed:
                break
            }
        }
        return result
    }

    func apply(_ preset: CollectionPreset) {
        for (jobID, value) in values(for: preset) {
            switch value {
            case .dual(let pair):
                cadenceStore.setValue(pair.foreground, for: jobID, key: .foreground)
                cadenceStore.setValue(pair.background, for: jobID, key: .background)
            case .single(let seconds):
                cadenceStore.setValue(seconds, for: jobID, key: .single)
            case .powerState(let onBattery, let onPower):
                cadenceStore.setValue(onBattery, for: jobID, key: .onBattery)
                cadenceStore.setValue(onPower, for: jobID, key: .onPower)
            case .fixed:
                break
            }
        }
    }

    func currentPreset() -> CollectionPreset? {
        definitions.first { definition in
            let expected = values(for: definition.id)
            guard !expected.isEmpty else { return false }
            return expected.allSatisfy { jobID, value in
                switch value {
                case .dual(let pair):
                    return cadenceStore.value(for: jobID, key: .foreground) == pair.foreground
                        && cadenceStore.value(for: jobID, key: .background) == pair.background
                case .single(let seconds):
                    return cadenceStore.value(for: jobID, key: .single) == seconds
                case .powerState(let onBattery, let onPower):
                    return cadenceStore.value(for: jobID, key: .onBattery) == onBattery
                        && cadenceStore.value(for: jobID, key: .onPower) == onPower
                case .fixed:
                    return true
                }
            }
        }?.id
    }
}
