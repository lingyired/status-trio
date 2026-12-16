import Foundation

/// How the menu bar and Dock spell a temperature readout.
///
/// `compact` keeps the historical "50°" form: it fits the fixed icon-ring gap
/// without widening it. `full` spells "50°C", which is unambiguous but needs a
/// wider top gap in the icon ring. Detail pages and cards always show the full
/// unit regardless of this style.
enum TemperatureUnitStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact
    case full

    var id: Self { self }

    var titleKey: LocalizationKey {
        switch self {
        case .compact: .hardwareMonitorTemperatureUnitCompact
        case .full: .hardwareMonitorTemperatureUnitFull
        }
    }

    /// The display text for a Celsius value, e.g. "50°" or "50°C".
    ///
    /// Uses the same whole-degree rounding as the detail pages, so the icon and
    /// the panel never disagree by one degree.
    func text(for value: Double) -> String {
        let number = "\(Int(value.rounded()))"
        switch self {
        case .compact: return number + "°"
        case .full: return number + "°C"
        }
    }
}
