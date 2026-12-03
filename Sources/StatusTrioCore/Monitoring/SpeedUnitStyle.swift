import Foundation

/// How byte rates (network throughput and disk I/O) spell their unit.
///
/// `standard` keeps the full "12.5 MB/s" form. `compact` shortens the unit to a
/// single letter but keeps the per-second slash ("12.5M/s"), and `minimal`
/// drops the slash entirely ("12.5M"). The icon-ring gap stays on `minimal`
/// regardless because its space is fixed.
enum SpeedUnitStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case standard
    case compact
    case minimal

    var id: Self { self }

    var titleKey: LocalizationKey {
        switch self {
        case .standard: .hardwareMonitorSpeedUnitStandard
        case .compact: .hardwareMonitorSpeedUnitCompact
        case .minimal: .hardwareMonitorSpeedUnitMinimal
        }
    }
}
