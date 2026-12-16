import Foundation

/// One drawable state role that can carry a user-chosen colour.
///
/// This stays separate from `IconColorRole` because `IconColorRole` is the
/// renderer's resolution vocabulary (it also carries `.primary`, `.inactive`
/// and `.bluetooth`, which are not customisable), while this type is the
/// settings-facing identity of a customisable battery state.
enum BatteryStatusColorRole: String, CaseIterable, Hashable, Sendable {
    /// The plain "on battery, not connected to power" state (#357). Defaults to
    /// the system foreground colour so an existing install gains the state
    /// without changing its saved palette.
    case discharging
    /// Actively charging (the battery is gaining charge).
    case charging
    /// Connected to power without charging. Split from `charging` so the two
    /// states can carry independent colours (#389).
    case connected
    case lowPower
    /// High Power Mode's ring colour (#235). Defaults to the system blue so an
    /// existing install gains the state without changing its saved palette.
    case highPower
    case critical
}

/// The colour a user picked for one role.
///
/// `.system` means "use the system semantic colour" and is the default, so an
/// upgrade never changes an existing icon. `.preset` names one of the built-in
/// palettes, which adapts to the menu bar's light/dark appearance by itself.
/// `.custom` stores the colour the picker reported and applies it unchanged to
/// both appearances, apart from the visibility floor.
enum BatteryStatusColorSelection: Equatable, Hashable, Sendable {
    case system
    /// 主色: the system foreground ink — white in a dark appearance, black in a
    /// light one. Distinct from `.system`, which keeps the role's semantic
    /// baseline colour (green while charging, red when critical, …).
    case primary
    case preset(BatteryStatusColorPreset)
    case custom(BatteryStatusColorComponents)

    var isSystem: Bool {
        if case .system = self { return true }
        return false
    }
}

/// Built-in alternatives to the system colour.
///
/// The concrete values live in `BatteryStatusColorResolver` so this model layer
/// stays free of AppKit; the raw values are persisted, so they must not change.
enum BatteryStatusColorPreset: String, CaseIterable, Hashable, Sendable {
    case mint
    case sky
    case lavender
    case amber
    case rose
    case slate
    /// Pure white. It does not adapt between appearances (white is white), but
    /// it belongs to the shared palette so every colour row can offer it.
    case white
}

/// An HSB triple.
///
/// Stored as three components rather than RGB or a hex string so the picker and
/// the persisted value stay in the colour model the user edited. Presets are
/// fixed HSB pairs; a custom colour is mixed in RGB only when the visibility
/// floor needs it.
struct BatteryStatusColorComponents: Equatable, Hashable, Sendable {
    let hue: Double
    let saturation: Double
    let brightness: Double

    init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = Self.clamp(hue)
        self.saturation = Self.clamp(saturation)
        self.brightness = Self.clamp(brightness)
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }
}

/// The per-role custom colour configuration, carried by `BatteryIconOptions`
/// and from there into the scene and the render environment, so the menu bar,
/// the Dock, the popover and every settings preview resolve one shared answer.
struct BatteryStatusColors: Equatable, Hashable, Sendable {
    var discharging: BatteryStatusColorSelection
    var charging: BatteryStatusColorSelection
    var connected: BatteryStatusColorSelection
    var lowPower: BatteryStatusColorSelection
    var highPower: BatteryStatusColorSelection
    var critical: BatteryStatusColorSelection

    init(
        discharging: BatteryStatusColorSelection = .system,
        charging: BatteryStatusColorSelection = .system,
        connected: BatteryStatusColorSelection = .system,
        lowPower: BatteryStatusColorSelection = .system,
        highPower: BatteryStatusColorSelection = .system,
        critical: BatteryStatusColorSelection = .system
    ) {
        self.discharging = discharging
        self.charging = charging
        self.connected = connected
        self.lowPower = lowPower
        self.highPower = highPower
        self.critical = critical
    }

    static let standard = BatteryStatusColors()

    /// Whether any role overrides the system colour. Used by the settings page
    /// to decide if the "follow system" reset is worth offering.
    var hasOverrides: Bool {
        !discharging.isSystem || !charging.isSystem || !connected.isSystem
            || !lowPower.isSystem || !highPower.isSystem || !critical.isSystem
    }

    func selection(for role: BatteryStatusColorRole) -> BatteryStatusColorSelection {
        switch role {
        case .discharging: discharging
        case .charging: charging
        case .connected: connected
        case .lowPower: lowPower
        case .highPower: highPower
        case .critical: critical
        }
    }

    mutating func setSelection(_ selection: BatteryStatusColorSelection, for role: BatteryStatusColorRole) {
        switch role {
        case .discharging: discharging = selection
        case .charging: charging = selection
        case .connected: connected = selection
        case .lowPower: lowPower = selection
        case .highPower: highPower = selection
        case .critical: critical = selection
        }
    }
}

// MARK: - Persistence

extension BatteryStatusColorSelection {
    /// A compact defaults value. Kept deliberately parseable-by-hand so a
    /// corrupted preference falls back to `.system` instead of trapping.
    var storageValue: String {
        switch self {
        case .system:
            "system"
        case .primary:
            "primary"
        case .preset(let preset):
            "preset:\(preset.rawValue)"
        case .custom(let components):
            "custom:\(components.hue),\(components.saturation),\(components.brightness)"
        }
    }

    init(storageValue: String) {
        if storageValue == "system" {
            self = .system
            return
        }
        if storageValue == "primary" {
            self = .primary
            return
        }
        if storageValue.hasPrefix("preset:"),
           let preset = BatteryStatusColorPreset(rawValue: String(storageValue.dropFirst("preset:".count))) {
            self = .preset(preset)
            return
        }
        if storageValue.hasPrefix("custom:") {
            let parts = storageValue.dropFirst("custom:".count).split(separator: ",")
            if parts.count == 3,
               let hue = Double(parts[0]),
               let saturation = Double(parts[1]),
               let brightness = Double(parts[2]),
               hue.isFinite, saturation.isFinite, brightness.isFinite {
                self = .custom(BatteryStatusColorComponents(
                    hue: hue,
                    saturation: saturation,
                    brightness: brightness
                ))
                return
            }
        }
        self = .system
    }
}
