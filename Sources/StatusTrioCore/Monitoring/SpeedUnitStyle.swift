import Foundation

/// How byte rates (network throughput and disk I/O) spell their unit.
///
/// `standard` keeps the full "12.5 MB/s" form. `compact` drops the per-second
/// suffix down to a single letter ("12.5M"), and `compactPerSecond` keeps the
/// slash ("12.5M/s") so the reading still says "per second". The icon-ring gap
/// stays on `compact` regardless because its space is fixed.
enum SpeedUnitStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case standard
    case compact
    case compactPerSecond

    var id: Self { self }

    var titleKey: LocalizationKey {
        switch self {
        case .standard: .hardwareMonitorSpeedUnitStandard
        case .compact: .hardwareMonitorSpeedUnitCompact
        case .compactPerSecond: .hardwareMonitorSpeedUnitCompactPerSecond
        }
    }
}
