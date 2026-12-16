import Foundation

/// What the memory ring shows in its centre: consumed memory, remaining
/// memory, or the system memory-pressure percentage.
///
/// Kept separate from `RingValueDisplayMode` (used/remaining) so the SSD ring
/// cannot offer pressure and the two rings can evolve independently.
enum MemoryRingDisplayMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case used
    case remaining
    case pressure

    var id: Self { self }

    var titleKey: LocalizationKey {
        switch self {
        case .used: .hardwareMonitorRingValueUsed
        case .remaining: .hardwareMonitorRingValueRemaining
        case .pressure: .hardwareMonitorRingValuePressure
        }
    }
}
