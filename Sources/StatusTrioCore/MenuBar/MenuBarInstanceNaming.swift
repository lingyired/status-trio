import Foundation

/// Central name resolution for menu-bar instances. Built-ins use their
/// catalog key until the user explicitly renames them; ordinary instances use
/// the stored name.
@MainActor
enum MenuBarInstanceNaming {
    static func displayName(
        for instance: MenuBarInstance,
        localization: Localization
    ) -> String {
        if let override = trimmedOverride(instance.nameOverride) {
            return override
        }
        if let key = defaultNameKey(for: instance) {
            return localization.string(key)
        }
        let name = instance.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? localization.string(.menuBarEditorUntitled) : name
    }

    /// The value shown in the name field. Unlike `displayName`, an empty
    /// ordinary name stays empty so the text field can show its placeholder.
    static func editingName(
        for instance: MenuBarInstance,
        localization: Localization
    ) -> String {
        if let override = instance.nameOverride {
            return override
        }
        if let key = defaultNameKey(for: instance) {
            return localization.string(key)
        }
        return instance.name
    }

    static func defaultName(
        for instance: MenuBarInstance,
        localization: Localization
    ) -> String? {
        guard let key = defaultNameKey(for: instance) else { return nil }
        return localization.string(key)
    }

    /// Both built-in catalogs resolve their names here: the text presets and
    /// the App Icon page's ring presets. Their `presetID` namespaces differ.
    private static func defaultNameKey(for instance: MenuBarInstance) -> LocalizationKey? {
        if let preset = MenuBarPreset.preset(for: instance.presetID) {
            return preset.titleKey
        }
        return IconInstancePreset.preset(for: instance.presetID)?.titleKey
    }

    private static func trimmedOverride(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else { return nil }
        return trimmed
    }
}
