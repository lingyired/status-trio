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
        var changed = false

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
                changed = true
                continue
            }

            guard config.instances.count < MenuBarInstancesConfiguration.maximumInstances else {
                break
            }
            config.instances.append(preset.makeBuiltIn(localization: localization))
            changed = true
        }

        if changed {
            store.menuBarInstances = config
        }
    }
}
