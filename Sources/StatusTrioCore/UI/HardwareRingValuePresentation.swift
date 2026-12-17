import Foundation


/// What a CPU/GPU ring shows in the middle of the arc. CPU offers both because
/// its estimate comes from IOReport; GPU only exposes temperature because macOS
/// has no reliable unprivileged GPU clock reading.
enum HardwareRingCenterContent: String, CaseIterable, Identifiable, Codable, Sendable {
    case temperature
    case frequency

    var id: Self { self }

    var titleKey: LocalizationKey {
        switch self {
        case .temperature: .hardwareMonitorRingCenterTemperature
        case .frequency: .hardwareMonitorRingCenterFrequency
        }
    }
}


/// Whether a RAM/SSD ring reads as consumed or remaining. CPU/GPU rings are
/// always consumed; only memory and the SSD have a meaningful "free" side, so
/// they are configurable independently (Settings → 监控 → 环内显示).
enum RingValueDisplayMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case used
    case remaining

    var id: Self { self }

    var titleKey: LocalizationKey {
        switch self {
        case .used: .hardwareMonitorRingValueUsed
        case .remaining: .hardwareMonitorRingValueRemaining
        }
    }
}

/// The three values one ring draws, resolved from a sample and a display mode.
/// Pure so the used/remaining maths stays unit-testable without a SwiftUI host.
struct HardwareRingValueSpec: Equatable {
    let topText: String
    let centerText: String
    let progress: Double
}

/// The two values a percentage ring draws: the number in the top gap and the
/// arc's fill. Split out so the "no reading yet" case cannot silently become a
/// measured-looking `0%`.
struct HardwareRingPercentSpec: Equatable {
    let topText: String
    let progress: Double
}

enum HardwareRingValuePresentation {
    /// - Parameters:
    ///   - pressurePercent: 0–100 from `MemoryReader.pressurePercent()`, used only
    ///     when `mode == .pressure`. `nil` renders placeholders, never `0%`.
    ///   - pressureLabel: localised level text (normal/warning/critical) shown in
    ///     the centre in pressure mode; caller supplies it because this type is
    ///     locale-independent and unit-testable.
    static func memory(usedPercent: Double?, totalBytes: UInt64,
                       mode: MemoryRingDisplayMode,
                       pressurePercent: Int? = nil,
                       pressureLabel: String = "") -> HardwareRingValueSpec {
        if mode == .pressure {
            guard let pressurePercent else {
                return HardwareRingValueSpec(topText: "—", centerText: "--", progress: 0)
            }
            let fraction = min(1, max(0, Double(pressurePercent) / 100))
            return HardwareRingValueSpec(topText: topText(fraction),
                                         centerText: pressureLabel,
                                         progress: fraction)
        }
        guard let usedPercent, usedPercent.isFinite else {
            return HardwareRingValueSpec(topText: "--", centerText: "--", progress: 0)
        }
        let used = min(1, max(0, usedPercent / 100))
        let fraction = mode == .used ? used : 1 - used
        let bytes = Double(totalBytes) * fraction
        return HardwareRingValueSpec(topText: topText(fraction),
                                     centerText: HardwareDetailFormat.compactMemory(bytes),
                                     progress: fraction)
    }

    static func disk(usedFraction: Double?, totalBytes: Int64?, freeBytes: Int64?,
                     mode: RingValueDisplayMode) -> HardwareRingValueSpec {
        guard let usedFraction, usedFraction.isFinite else {
            return HardwareRingValueSpec(topText: "--", centerText: "--", progress: 0)
        }
        let used = min(1, max(0, usedFraction))
        let fraction = mode == .used ? used : 1 - used
        let bytes: Int64?
        switch mode {
        case .used: bytes = Self.usedDiskBytes(totalBytes: totalBytes, freeBytes: freeBytes)
        case .remaining: bytes = freeBytes
        }
        let center = bytes.map { HardwareDetailFormat.compactDisk(Double($0)) } ?? "--"
        return HardwareRingValueSpec(topText: topText(fraction), centerText: center, progress: fraction)
    }

    /// A CPU/GPU usage ring's gap percentage and arc fill.
    ///
    /// A sample that carries no value yet (the first read after launch or a long
    /// panel close is a baseline read, so it reports nothing) draws the same
    /// placeholder the ring centre uses. Rendering it as `0%` claimed a measured
    /// idle CPU that had not been measured, which is what made the panel open on
    /// a fake zero before the first real sample landed.
    static func percent(_ sample: HardwareMetricSample?) -> HardwareRingPercentSpec {
        guard let value = sample?.value, value.isFinite else {
            return HardwareRingPercentSpec(topText: "--", progress: 0)
        }
        let fraction = min(1, max(0, value / 100))
        return HardwareRingPercentSpec(topText: topText(fraction), progress: fraction)
    }

    static func usedDiskBytes(totalBytes: Int64?, freeBytes: Int64?) -> Int64? {
        guard let totalBytes, let freeBytes else { return nil }
        return max(0, totalBytes - freeBytes)
    }

    /// Used fraction when the SSD ring pools the internal disk with ticked
    /// external volumes: (internal + external used) / (internal + external
    /// total). Returns nil when the internal totals are unknown or the pooled
    /// capacity is zero, so callers fall back to the internal-only value.
    static func combinedUsedFraction(internalTotal: Int64?, internalFree: Int64?,
                                     externalTotal: Int64, externalFree: Int64) -> Double? {
        guard let internalTotal, let internalFree else { return nil }
        let total = Double(max(0, internalTotal) + max(0, externalTotal))
        guard total > 0 else { return nil }
        let free = Double(max(0, internalFree) + max(0, externalFree))
        return min(1, max(0, (total - free) / total))
    }

    private static func topText(_ fraction: Double) -> String {
        String(format: "%d%%", Int((min(1, max(0, fraction)) * 100).rounded()))
    }
}
