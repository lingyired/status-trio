import Foundation

enum IconSlot: String, Codable, CaseIterable, Sendable {
    case outerRing
    case center
    case footer
}

enum RingSource: String, Codable, CaseIterable, Sendable {
    case automaticLegacy
    case systemBattery
    case airPodsBattery
    /// System monitoring (CPU/GPU/memory/temperature/fan). One top-level source;
    /// its single/dual layout is an internal setting, not a ring-level choice.
    case hardwareMonitor
    case none
}

enum CenterSource: String, Codable, CaseIterable, Sendable {
    case automaticLegacy
    case network
    /// The currently selected macOS input source (input method / keyboard
    /// layout). Explicitly selectable so the centre no longer has to borrow the
    /// legacy `.network` slot through a runtime flag.
    case inputSource
    case bluetoothAudioOutput
    case pinnedBluetoothGlyph
    case connectedBluetoothDevice
    case systemBatteryPercentage
    /// The battery/charging status drawn in the centre (#253/#195): the level
    /// while on battery, the bolt while charging, the plug while connected.
    case chargingStatus
    /// Whole-machine watts (falls back to the battery level / placeholder).
    case power
    /// A hardware-monitor reading (CPU/GPU usage, memory, temperature, fan,
    /// network speed, volume, Wi-Fi signal or battery level) drawn as a number.
    /// The concrete metric is a runtime setting
    /// (`SettingsStore.connectionCenterMetric`), not part of the V1 schema.
    case hardwareMetric
    case none
}

enum FooterSource: String, Codable, CaseIterable, Sendable {
    case systemVolume
    case none
}

struct SlotSelection<Source: Codable & Hashable & Sendable>: Codable, Equatable, Sendable {
    var primary: Source
    var fallback: Source?

    init(primary: Source, fallback: Source? = nil) {
        self.primary = primary
        self.fallback = fallback
    }
}

struct IconCompositionConfiguration: Codable, Equatable, Sendable {
    var outerRing: SlotSelection<RingSource>
    var center: SlotSelection<CenterSource>
    var footer: SlotSelection<FooterSource>
    var centerOverride: CenterOverridePolicy

    static let classic = Self(
        outerRing: SlotSelection(primary: .automaticLegacy),
        center: SlotSelection(primary: .automaticLegacy),
        footer: SlotSelection(primary: .systemVolume),
        centerOverride: CenterOverridePolicy(networkProblemOverridesPrimary: false)
    )
}

struct CenterOverridePolicy: Codable, Equatable, Sendable {
    var networkProblemOverridesPrimary: Bool
}
