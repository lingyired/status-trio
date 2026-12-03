import Foundation

/// Maps registry jobs to a stable Core/Semantic preference namespace while the
/// legacy per-collector IDs remain readable.
enum CollectionSemanticAdapter {
    static let registry = CollectionBuiltInCatalog.registry

    static func preferenceID(
        jobID: CollectionJobID,
        key: CollectionCadenceKey
    ) -> String {
        "collection.job.\(jobID.rawValue).\(keyName(key))"
    }

    static func parse(_ id: String) -> (CollectionJobID, CollectionCadenceKey)? {
        for job in registry.jobs {
            for key in keys(for: job) {
                if preferenceID(jobID: job.id, key: key) == id {
                    return (job.id, key)
                }
            }
        }
        return nil
    }

    static var allPreferenceIDs: Set<String> {
        var ids = Set<String>()
        for job in registry.jobs {
            for key in keys(for: job) {
                ids.insert(preferenceID(jobID: job.id, key: key))
            }
        }
        return ids
    }

    private static func keys(for job: CollectionJobDescriptor) -> [CollectionCadenceKey] {
        switch job.cadenceKind {
        case .dual: return [.foreground, .background]
        case .single: return [.single]
        case .powerState: return [.onBattery, .onPower]
        case .fixed: return []
        }
    }

    private static func keyName(_ key: CollectionCadenceKey) -> String {
        switch key {
        case .foreground: return "foreground"
        case .background: return "background"
        case .single: return "single"
        case .onBattery: return "onBattery"
        case .onPower: return "onPower"
        }
    }
}
