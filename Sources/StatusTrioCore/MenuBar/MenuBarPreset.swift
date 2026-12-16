import Foundation
import OSLog

private let presetLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "menubar-presets"
)

/// The nine built-in menu-bar presets. Their bodies live in the bundled JSON;
/// this type supplies stable identity, localized names and restore semantics.
enum MenuBarPreset: String, CaseIterable, Identifiable, Sendable {
    case network
    case cpuTemperature
    case gpuTemperature
    case memory
    case disk
    case power
    case fan
    case cpu
    case gpu

    var id: String { rawValue }

    var titleKey: LocalizationKey {
        switch self {
        case .network: return .menuBarPresetNetwork
        case .cpuTemperature: return .menuBarPresetCPUTemperature
        case .gpuTemperature: return .menuBarPresetGPUTemperature
        case .memory: return .menuBarPresetMemory
        case .disk: return .menuBarPresetDisk
        case .power: return .menuBarPresetPower
        case .fan: return .menuBarPresetFan
        case .cpu: return .menuBarPresetCPU
        case .gpu: return .menuBarPresetGPU
        }
    }

    static func preset(for id: String?) -> MenuBarPreset? {
        guard let id else { return nil }
        return MenuBarPreset(rawValue: id)
    }

    func makeInstance() -> MenuBarInstance {
        var instance = Self.templates[rawValue]
            ?? MenuBarInstance(name: titleKey.rawValue, top: MenuBarLine())
        instance.id = UUID()
        // The JSON marker only routes the template lookup. A copy made here is
        // a plain instance; claiming built-in identity is `makeBuiltIn`'s and
        // `restoredInstance`'s job, and user instances must never inherit it.
        instance.presetID = nil
        // The exported source accidentally routed both GPU presets to the CPU
        // detail page; the preset itself should always match its metric.
        if self == .gpuTemperature || self == .gpu {
            instance.clickAction = .panel("gpu")
        }
        return instance
    }

    /// Creates a real built-in instance for the first launch.
    ///
    /// Presets ship hidden so a new install starts with only the main menu-bar
    /// icon; the guide's setup page and the Menu Bar pane turn on the ones the
    /// user wants. Existing installs never re-run this for presets they
    /// already have, so their enabled state is untouched.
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
    func restoredInstance(_ source: MenuBarInstance, localization: Localization) -> MenuBarInstance {
        var instance = makeInstance()
        instance.id = source.id
        instance.isEnabled = source.isEnabled
        instance.presetID = rawValue
        instance.nameOverride = nil
        instance.name = localization.string(titleKey)
        return instance
    }

    /// Templates live in the bundled JSON so the presets stay editable as data
    /// rather than a large Swift literal. Each entry carries its `presetID`;
    /// lookups never depend on JSON ordering. A load or decode failure logs
    /// loudly instead of silently seeding nine blank instances — the fallback
    /// instance is only a last resort for a broken bundle.
    private static let templates: [String: MenuBarInstance] = {
        guard let url = Bundle.module.url(forResource: "MenuBarInstancePresets",
                                          withExtension: "json") else {
            presetLogger.error("preset template resource missing from bundle")
            return [:]
        }
        do {
            let data = try Data(contentsOf: url)
            let document = try MenuBarInstanceTransfer.decodeAll(data)
            var table: [String: MenuBarInstance] = [:]
            for instance in document {
                guard let presetID = instance.presetID, table[presetID] == nil else { continue }
                table[presetID] = instance
            }
            let missing = MenuBarPreset.allCases
                .map(\.rawValue)
                .filter { table[$0] == nil }
            if !missing.isEmpty {
                presetLogger.error("preset templates missing markers: \(missing, privacy: .public)")
            }
            return table
        } catch {
            presetLogger.error("preset template decode failed: \(String(describing: error), privacy: .public)")
            return [:]
        }
    }()
}
