import Foundation

/// Makes sure the nine built-in menu-bar instances exist. This runs once at
/// app startup and is intentionally idempotent: a preset already carrying its
/// `presetID` is never inserted twice.
@MainActor
enum MenuBarInstancePresetSeeder {
    static func ensureBuiltIns(
        store: SettingsStore,
        localization: Localization
    ) {
        var config = store.menuBarInstances
        var changed = Self.migrateLegacyWidths(&config)
        var autoJoinCandidates = Set<UUID>()

        for preset in MenuBarPreset.allCases {
            if config.instances.contains(where: { $0.presetID == preset.rawValue }) {
                continue
            }

            let defaultName = localization.string(preset.titleKey)
            if let index = config.instances.firstIndex(where: {
                $0.presetID == nil &&
                    $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == defaultName
            }) {
                // Adopt an existing same-name instance so development settings
                // and settings imports do not gain a duplicate.
                config.instances[index].presetID = preset.rawValue
                config.instances[index].nameOverride = nil
                autoJoinCandidates.insert(config.instances[index].id)
                changed = true
                continue
            }

            guard config.instances.count < MenuBarInstancesConfiguration.maximumInstances else {
                break
            }
            let instance = preset.makeBuiltIn(localization: localization)
            config.instances.append(instance)
            autoJoinCandidates.insert(instance.id)
            changed = true
        }

        if changed {
            store.menuBarInstances = config
            store.applyAutoJoinToUnassignedInstances(instanceIDs: autoJoinCandidates)
        }
    }

    /// Version 3 widens presets that clipped their most common three-digit
    /// values. Only instances still carrying the old preset default migrate;
    /// a user-customized width is preserved.
    private static let widthMigrationVersion = 3
    private static let legacyWidths: [MenuBarPreset: Double] = [
        .network: 54,
        .cpuTemperature: 46,
        .gpuTemperature: 46,
        .power: 40,
    ]

    private static func migrateLegacyWidths(
        _ config: inout MenuBarInstancesConfiguration
    ) -> Bool {
        guard config.schemaVersion < widthMigrationVersion else { return false }
        for index in config.instances.indices {
            guard let raw = config.instances[index].presetID,
                  let preset = MenuBarPreset(rawValue: raw),
                  let legacy = legacyWidths[preset],
                  case .lines(var lines) = config.instances[index].content,
                  let current = preset.makeInstance().content.lines?.minimumWidth,
                  lines.minimumWidth == legacy else { continue }
            lines.minimumWidth = current
            config.instances[index].content = .lines(lines)
        }
        config.schemaVersion = max(config.schemaVersion, widthMigrationVersion)
        return true
    }
}
