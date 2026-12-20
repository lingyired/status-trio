import Foundation

/// Makes sure the built-in ring icon presets exist. This runs once at app
/// startup and is intentionally idempotent: a preset already carrying its
/// `presetID` is never inserted twice.
@MainActor
enum IconInstancePresetSeeder {
    static func ensureBuiltIns(
        store: SettingsStore,
        localization: Localization
    ) {
        var config = store.menuBarInstances
        var changed = false
        var autoJoinCandidates = Set<UUID>()

        for preset in IconInstancePreset.allCases {
            if config.instances.contains(where: {
                IconInstancePreset.preset(for: $0.presetID) == preset
            }) {
                continue
            }

            guard config.instances.count < MenuBarInstancesConfiguration.maximumInstances else {
                break
            }

            let defaultName = localization.string(preset.titleKey)
            let templateContent = preset.makeInstance().content
            if let index = config.instances.firstIndex(where: {
                $0.presetID == nil &&
                    $0.content == templateContent &&
                    $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        .localizedCaseInsensitiveCompare(defaultName) == .orderedSame
            }) {
                // Adopt an already-imported copy of this exact preset so
                // upgrading does not duplicate it. Both its body and its
                // default name (ignoring only capitalization) must match: a
                // user's custom ring that merely shares the name stays
                // ordinary and deletable. Its enabled state and any name
                // override are left untouched.
                config.instances[index].presetID = preset.rawValue
                autoJoinCandidates.insert(config.instances[index].id)
                changed = true
                continue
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
}
