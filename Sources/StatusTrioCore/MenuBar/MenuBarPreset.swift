import Foundation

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
        let index = Self.allCases.firstIndex(of: self) ?? 0
        guard Self.templates.indices.contains(index) else {
            return MenuBarInstance(name: titleKey.rawValue, top: MenuBarLine())
        }
        var instance = Self.templates[index]
        instance.id = UUID()
        // The exported source accidentally routed both GPU presets to the CPU
        // detail page; the preset itself should always match its metric.
        if self == .gpuTemperature || self == .gpu {
            instance.clickAction = .panel("gpu")
        }
        return instance
    }

    /// Creates a real built-in instance for the first launch.
    @MainActor
    func makeBuiltIn(localization: Localization) -> MenuBarInstance {
        var instance = makeInstance()
        instance.presetID = rawValue
        instance.nameOverride = nil
        instance.name = localization.string(titleKey)
        instance.isEnabled = true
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
    /// rather than a large Swift literal.
    private static let templates: [MenuBarInstance] = {
        guard let url = Bundle.module.url(forResource: "MenuBarInstancePresets",
                                          withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let document = try? MenuBarInstanceTransfer.decodeAll(data)
        else { return [] }
        return document
    }()
}
