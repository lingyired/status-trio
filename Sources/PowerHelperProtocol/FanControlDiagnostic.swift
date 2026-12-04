import Foundation

/// Stable, language-neutral diagnostic codes for privileged SMC fan control.
///
/// Follows the same wire convention as `DisableSleepDiagnostic`: the daemon
/// prefixes its XPC error string with `"FC-…"` so user reports carry an exact,
/// triageable failure code without changing the XPC signature.
public enum FanControlDiagnostic: String, CaseIterable, Sendable {
    /// Read failures from `readFanControlModes`.
    case readSMCUnavailable = "FC-R1"
    case readFanCountUnavailable = "FC-R2"
    case readModeUnavailable = "FC-R3"
    case readUnavailable = "FC-R0"

    /// Write failures from `setFanControlMode`.
    case writeSMCUnavailable = "FC-W1"
    case writeFanless = "FC-W2"
    case writeInvalidFanIndex = "FC-W3"
    case writeKeyUnavailable = "FC-W4"
    case writeUnlockTimedOut = "FC-W5"
    case writeRejected = "FC-W6"

    public func wireString(detail: String = "") -> String {
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? rawValue : "\(rawValue): \(trimmed)"
    }

    public static func decode(_ raw: String?) -> (code: FanControlDiagnostic?, detail: String) {
        guard let raw, !raw.isEmpty else { return (nil, "") }
        for diagnostic in allCases {
            if raw == diagnostic.rawValue { return (diagnostic, "") }
            let prefix = diagnostic.rawValue + ": "
            if raw.hasPrefix(prefix) {
                return (diagnostic, String(raw.dropFirst(prefix.count)))
            }
        }
        return (nil, raw)
    }
}
