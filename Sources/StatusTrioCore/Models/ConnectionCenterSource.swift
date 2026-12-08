import Foundation

/// The exclusive content source for the shared menu bar and Dock centre slot.
enum ConnectionCenterSource: String, CaseIterable, Identifiable, Sendable {
    case network
    case bluetoothDevice
    case inputSource
    case batteryPercentage
    /// Fresh whole-machine watts, or battery level / a neutral placeholder.
    case power
    /// The battery/charging status drawn inside the ring: the level percentage
    /// while on battery, the bolt while charging, and the plug while connected.
    case chargingStatus
    /// A hardware-monitor reading (CPU/GPU usage, memory, temperature, fan,
    /// network speed, volume, Wi-Fi signal or battery level) drawn as a number
    /// in the centre. The concrete metric lives in
    /// `SettingsStore.connectionCenterMetric`, mirroring
    /// `bottomIndicatorSource == .metric`; the case only says "draw that metric".
    case hardwareMetric

    var id: Self { self }
    var needsPowerSampling: Bool { self == .power }
}
