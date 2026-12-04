import Foundation

/// The two supported fan operating modes exposed by Status Trio.
///
/// Deliberately bounded to native automatic thermal management and hardware-max
/// cooling ("Full Blast"), avoiding standing background temperature-curve polls.
public enum FanControlMode: Int, Codable, CaseIterable, Equatable, Sendable {
    /// System/firmware automatic cooling (`F*Md = 0` or `thermalmonitord` `3`).
    case automatic = 0
    /// Forced manual mode pinned to the fan's SMC-reported `F*Mx` ceiling.
    case max = 1
}

/// Pure SMC packet codec and state transition rules for fan control.
///
/// Kept in `PowerHelperProtocol` so unit tests can exercise Intel (`fpe2` +
/// `FS! `) and Apple Silicon (`flt `, `F0Md`/`F0md`, `Ftst` unlock against
/// `thermalmonitord`) byte-for-byte without root or live hardware writes.
public enum FanControlCommand {
    /// Sentinel passed over XPC `fanIndex` to address every fan at once.
    public static let allFansIndex = -1

    /// Valid hardware RPM ceiling bounds accepted from `F*Mx`.
    public static let validMaxRPMRange: ClosedRange<Double> = 500...30_000

    /// 80-byte AppleSMC user-client command selectors (`data8` at offset 42).
    public enum SMCCommand {
        public static let readBytes: UInt8 = 5
        public static let writeBytes: UInt8 = 6
        public static let getKeyInfo: UInt8 = 9
    }

    /// FourCharCode data types used by SMC fan keys.
    public enum SMCDataType {
        public static let flt: UInt32 = 0x666c7420  // 'flt '
        public static let fpe2: UInt32 = 0x66706532 // 'fpe2'
        public static let ui8: UInt32 = 0x75693820  // 'ui8 '
        public static let ui16: UInt32 = 0x75693136 // 'ui16'
        public static let si16: UInt32 = 0x73693136 // 'si16'
        public static let flag: UInt32 = 0x666c6167 // 'flag'
    }

    public struct KeyInfo: Equatable, Sendable {
        public let size: UInt32
        public let type: UInt32

        public init(size: UInt32, type: UInt32) {
            self.size = size
            self.type = type
        }
    }

    public struct RawValue: Equatable, Sendable {
        public let info: KeyInfo
        public let bytes: [UInt8]

        public init(info: KeyInfo, bytes: [UInt8]) {
            self.info = info
            self.bytes = bytes
        }
    }

    public typealias Exchange = ([UInt8]) -> [UInt8]?

    public static func keyCode(_ name: String) -> UInt32? {
        let utf8 = Array(name.utf8)
        guard utf8.count == 4, utf8.allSatisfy({ $0 < 128 }) else { return nil }
        return utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    public static func fanPrefix(for index: Int) -> String? {
        guard (0...15).contains(index) else { return nil }
        return "F\(String(index, radix: 16, uppercase: true))"
    }

    public static func readKeyInfo(name: String, exchange: Exchange) -> KeyInfo? {
        guard let key = keyCode(name) else { return nil }
        var request = [UInt8](repeating: 0, count: 80)
        writeLittleEndianUInt32(key, into: &request, at: 0)
        request[42] = SMCCommand.getKeyInfo
        guard let response = exchange(request), response.count == 80, response[40] == 0 else {
            return nil
        }
        let size = readLittleEndianUInt32(response, at: 28)
        guard (1...32).contains(size) else { return nil }
        let type = readLittleEndianUInt32(response, at: 32)
        return KeyInfo(size: size, type: type)
    }

    public static func readRaw(name: String, exchange: Exchange) -> RawValue? {
        guard let key = keyCode(name),
              let info = readKeyInfo(name: name, exchange: exchange) else {
            return nil
        }
        var request = [UInt8](repeating: 0, count: 80)
        writeLittleEndianUInt32(key, into: &request, at: 0)
        writeLittleEndianUInt32(info.size, into: &request, at: 28)
        request[42] = SMCCommand.readBytes
        guard let response = exchange(request), response.count == 80, response[40] == 0 else {
            return nil
        }
        let payload = Array(response[48..<(48 + Int(info.size))])
        return RawValue(info: info, bytes: payload)
    }

    @discardableResult
    public static func writeRaw(name: String, info: KeyInfo, payload: [UInt8], exchange: Exchange) -> Bool {
        guard let key = keyCode(name),
              (1...32).contains(info.size),
              payload.count == Int(info.size) else {
            return false
        }
        var request = [UInt8](repeating: 0, count: 80)
        writeLittleEndianUInt32(key, into: &request, at: 0)
        writeLittleEndianUInt32(info.size, into: &request, at: 28)
        request[42] = SMCCommand.writeBytes
        request.replaceSubrange(48..<(48 + payload.count), with: payload)
        guard let response = exchange(request), response.count == 80 else {
            return false
        }
        return response[40] == 0
    }

    public static func decodeNumeric(_ raw: RawValue) -> Double? {
        guard raw.bytes.count == Int(raw.info.size) else { return nil }
        let value: Double
        switch (raw.info.type, raw.info.size) {
        case (SMCDataType.flt, 4):
            value = Double(Float(bitPattern: readLittleEndianUInt32(raw.bytes, at: 0)))
        case (SMCDataType.fpe2, 2):
            value = Double(UInt16(raw.bytes[0]) << 8 | UInt16(raw.bytes[1])) / 4.0
        case (_, 1):
            value = Double(raw.bytes[0])
        case (SMCDataType.ui16, 2):
            value = Double(UInt16(raw.bytes[0]) << 8 | UInt16(raw.bytes[1]))
        case (SMCDataType.si16, 2):
            let bits = UInt16(raw.bytes[0]) << 8 | UInt16(raw.bytes[1])
            value = Double(Int16(bitPattern: bits))
        default:
            return nil
        }
        return value.isFinite ? value : nil
    }

    public static func encodeUnsignedInteger(_ integer: UInt16, for info: KeyInfo) -> [UInt8]? {
        switch info.size {
        case 1:
            guard integer <= UInt16(UInt8.max) else { return nil }
            return [UInt8(integer)]
        case 2 where info.type == SMCDataType.ui16:
            return [UInt8((integer >> 8) & 0xff), UInt8(integer & 0xff)]
        default:
            return nil
        }
    }

    public static func encodeRPM(_ rpm: Double, for info: KeyInfo) -> [UInt8]? {
        guard rpm.isFinite, rpm >= 0 else { return nil }
        switch (info.type, info.size) {
        case (SMCDataType.flt, 4):
            let bits = Float(rpm).bitPattern
            return [
                UInt8(truncatingIfNeeded: bits),
                UInt8(truncatingIfNeeded: bits >> 8),
                UInt8(truncatingIfNeeded: bits >> 16),
                UInt8(truncatingIfNeeded: bits >> 24),
            ]
        case (SMCDataType.fpe2, 2):
            let scaled = (rpm * 4.0).rounded()
            guard scaled >= 0, scaled <= Double(UInt16.max) else { return nil }
            let raw = UInt16(scaled)
            return [UInt8((raw >> 8) & 0xff), UInt8(raw & 0xff)]
        case (SMCDataType.ui16, 2):
            let rounded = rpm.rounded()
            guard rounded >= 0, rounded <= Double(UInt16.max) else { return nil }
            let raw = UInt16(rounded)
            return [UInt8((raw >> 8) & 0xff), UInt8(raw & 0xff)]
        default:
            return nil
        }
    }

    /// Resolves `F0Md` (Intel & M1–M4) or `F0md` (newer M5 variants).
    public static func resolveModeKey(forFan index: Int, exchange: Exchange) -> (name: String, info: KeyInfo)? {
        guard let prefix = fanPrefix(for: index) else { return nil }
        for suffix in ["Md", "md"] {
            let candidate = prefix + suffix
            if let info = readKeyInfo(name: candidate, exchange: exchange) {
                return (candidate, info)
            }
        }
        return nil
    }

    /// Interprets the hardware mode of one fan.
    ///
    /// On Apple Silicon M3/M4+, `thermalmonitord` holds `F*Md = 3` (System
    /// Automatic) during normal operation; `0` is firmware automatic and `1` is
    /// manual override. Both `0` and `3` map to `.automatic`.
    public static func readFanMode(index: Int, exchange: Exchange) -> FanControlMode? {
        if let modeKey = resolveModeKey(forFan: index, exchange: exchange),
           let raw = readRaw(name: modeKey.name, exchange: exchange),
           let numeric = decodeNumeric(raw) {
            return Int(numeric.rounded()) == 1 ? .max : .automatic
        }
        if let forceMaskRaw = readRaw(name: "FS! ", exchange: exchange),
           let maskNumeric = decodeNumeric(forceMaskRaw) {
            let mask = UInt16(clamping: Int(maskNumeric.rounded()))
            return (mask & (UInt16(1) << UInt16(index))) != 0 ? .max : .automatic
        }
        return nil
    }

    public static func readFanCount(exchange: Exchange) -> Int? {
        guard let raw = readRaw(name: "FNum", exchange: exchange),
              let count = decodeNumeric(raw),
              count.isFinite,
              (0...9).contains(count),
              count.rounded(.towardZero) == count else {
            return nil
        }
        return Int(count)
    }

    /// Encodes per-fan modes into an ASCII wire string (`""` for 0 fans, `"0"`, `"1,0"`).
    /// Using `String` over XPC avoids `NSArray` secure-coding allowlist differences across macOS versions.
    public static func encodeWireModes(_ modes: [FanControlMode]) -> String {
        modes.map { String($0.rawValue) }.joined(separator: ",")
    }

    /// Decodes a wire string produced by `encodeWireModes`.
    public static func decodeWireModes(_ wire: String) -> [FanControlMode]? {
        let trimmed = wire.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        var result: [FanControlMode] = []
        for token in trimmed.split(separator: ",", omittingEmptySubsequences: false) {
            guard let raw = Int(token), let mode = FanControlMode(rawValue: raw) else {
                return nil
            }
            result.append(mode)
        }
        return result
    }

    private static func readLittleEndianUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | (UInt32(bytes[offset + $1]) << ($1 * 8)) }
    }

    private static func writeLittleEndianUInt32(_ value: UInt32, into bytes: inout [UInt8], at offset: Int) {
        for index in 0..<4 {
            bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (index * 8))
        }
    }
}
