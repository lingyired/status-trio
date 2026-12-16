import Foundation
import OSLog

private let iconPresetLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "app-icon-presets"
)

/// The built-in presets for ring icon instances on the App Icon page.
///
/// Their bodies live in the bundled `IconInstancePresets.json`; this type
/// supplies stable identity, localized names and restore semantics. The raw
/// values are namespaced so the text-preset catalog never mistakes a ring
/// preset for one of its own.
enum IconInstancePreset: String, CaseIterable, Identifiable, Sendable {
    case cpu = "appIcon.cpu"
    case batteryPower = "appIcon.batteryPower"
    case fanTemperature = "appIcon.fanTemperature"
    case airPodsInputSource = "appIcon.airPodsInputSource"

    var id: String { rawValue }

    var titleKey: LocalizationKey {
        switch self {
        case .cpu: return .iconPresetCPU
        case .batteryPower: return .iconPresetBatteryPower
        case .fanTemperature: return .iconPresetFanTemperature
        case .airPodsInputSource: return .iconPresetAirPodsInputSource
        }
    }

    static func preset(for id: String?) -> IconInstancePreset? {
        guard let id else { return nil }
        return IconInstancePreset(rawValue: id)
    }

    /// The template copy without built-in identity. A template that cannot be
    /// loaded falls back to the classic ring so the preset still has a usable
    /// body; the loader logs the missing or unreadable template.
    func makeInstance() -> MenuBarInstance {
        var instance = Self.templates[rawValue]
            ?? MenuBarInstance(name: titleKey.rawValue, content: .ring(.classic))
        instance.id = UUID()
        instance.presetID = nil
        instance.nameOverride = nil
        return instance
    }

    /// Creates a real built-in instance for a fresh install or an upgraded
    /// store. Built-in icon presets ship disabled: the main icon stays the only
    /// menu-bar item until the user switches one of them on.
    @MainActor
    func makeBuiltIn(localization: Localization) -> MenuBarInstance {
        var instance = makeInstance()
        instance.presetID = rawValue
        instance.nameOverride = nil
        instance.name = localization.string(titleKey)
        instance.isEnabled = false
        return instance
    }

    /// Restores a built-in's content and localized name while preserving the
    /// user's identity, order and enabled state.
    @MainActor
    func restoredInstance(
        _ source: MenuBarInstance,
        localization: Localization
    ) -> MenuBarInstance {
        var instance = makeInstance()
        instance.id = source.id
        instance.isEnabled = source.isEnabled
        instance.presetID = rawValue
        instance.nameOverride = nil
        instance.name = localization.string(titleKey)
        return instance
    }

    private static let templates: [String: MenuBarInstance] = {
        guard let url = Bundle.module.url(forResource: "IconInstancePresets",
                                          withExtension: "json") else {
            iconPresetLogger.error("icon preset template resource missing from bundle")
            return [:]
        }
        do {
            let data = try Data(contentsOf: url)
            let document = try JSONDecoder().decode(MenuBarInstancesDocument.self, from: data)
            guard document.format == MenuBarInstancesDocument.formatIdentifier else {
                iconPresetLogger.error("icon preset template has unexpected format")
                return [:]
            }
            var table: [String: MenuBarInstance] = [:]
            for instance in document.instances {
                guard let id = instance.presetID,
                      IconInstancePreset(rawValue: id) != nil,
                      instance.content.isRing,
                      table[id] == nil
                else {
                    iconPresetLogger.error(
                        "icon preset template entry is invalid or duplicated"
                    )
                    continue
                }
                table[id] = instance
            }
            let missing = IconInstancePreset.allCases
                .map(\.rawValue)
                .filter { table[$0] == nil }
            if !missing.isEmpty {
                iconPresetLogger.error(
                    "icon preset templates missing markers: \(missing, privacy: .public)"
                )
            }
            return table
        } catch {
            iconPresetLogger.error(
                "icon preset template decode failed: \(String(describing: error), privacy: .public)"
            )
            return [:]
        }
    }()
}
