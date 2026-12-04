import Foundation
import IOKit
import PowerHelperProtocol

enum FanControlReadResult: Equatable, Sendable {
    case modes([FanControlMode])
    case failure(FanControlDiagnostic, String)
}

enum FanControlWriteResult: Equatable, Sendable {
    case modes([FanControlMode])
    case failure(FanControlDiagnostic, String)
}

protocol FanControlRunning: Sendable {
    func readModes() async -> FanControlReadResult
    func setMode(_ mode: FanControlMode, fanIndex: Int) async -> FanControlWriteResult
}

/// Default no-op fallback so existing `PowerModeService` tests that only inject
/// `PmsetRunning` need no boilerplate changes.
struct UnavailableFanControlRunner: FanControlRunning {
    func readModes() async -> FanControlReadResult {
        .failure(.readSMCUnavailable, "SMC fan runner is not configured")
    }

    func setMode(_ mode: FanControlMode, fanIndex: Int) async -> FanControlWriteResult {
        .failure(.writeSMCUnavailable, "SMC fan runner is not configured")
    }
}

/// Serialized AppleSMC fan controller running inside the root helper.
///
/// Opens `AppleSMC` only for each bounded synchronous step so an `io_connect_t`
/// handle is never held across an `await` suspension point or leaked on task
/// cancellation.
actor SystemSMCFanRunner: FanControlRunning {
    typealias SessionProvider = @Sendable ((FanControlCommand.Exchange) -> Void) -> Bool

    private let openSession: SessionProvider
    private let sleep: @Sendable (Duration) async -> Void
    private let maxUnlockAttempts: Int
    private let unlockRetryDelay: Duration

    init(
        openSession: @escaping SessionProvider = { body in
            SystemSMCFanRunner.withAppleSMCConnection(body)
        },
        sleep: @escaping @Sendable (Duration) async -> Void = { duration in
            try? await Task.sleep(for: duration)
        },
        maxUnlockAttempts: Int = 16,
        unlockRetryDelay: Duration = .milliseconds(150)
    ) {
        self.openSession = openSession
        self.sleep = sleep
        self.maxUnlockAttempts = maxUnlockAttempts
        self.unlockRetryDelay = unlockRetryDelay
    }

    func readModes() async -> FanControlReadResult {
        var result: FanControlReadResult = .failure(.readSMCUnavailable, "AppleSMC connection unavailable")
        let opened = openSession { exchange in
            guard let count = FanControlCommand.readFanCount(exchange: exchange) else {
                result = .failure(.readFanCountUnavailable, "FNum could not be read")
                return
            }
            if count == 0 {
                result = .modes([])
                return
            }
            var modes: [FanControlMode] = []
            modes.reserveCapacity(count)
            for index in 0..<count {
                guard let mode = FanControlCommand.readFanMode(index: index, exchange: exchange) else {
                    result = .failure(.readModeUnavailable, "Fan \(index) mode key unavailable")
                    return
                }
                modes.append(mode)
            }
            result = .modes(modes)
        }
        if !opened {
            return .failure(.readSMCUnavailable, "AppleSMC connection unavailable")
        }
        return result
    }

    func setMode(_ mode: FanControlMode, fanIndex: Int) async -> FanControlWriteResult {
        // Step 1: Validate fan count and resolve target indices.
        var parsedFanCount: Int?
        let openedInitial = openSession { exchange in
            parsedFanCount = FanControlCommand.readFanCount(exchange: exchange)
        }
        guard openedInitial else {
            return .failure(.writeSMCUnavailable, "AppleSMC connection unavailable")
        }
        guard let fanCount = parsedFanCount else {
            return .failure(.writeKeyUnavailable, "FNum could not be read")
        }

        guard fanCount > 0 else {
            return .failure(.writeFanless, "This Mac has no controllable fans")
        }

        let targetIndices: [Int]
        if fanIndex == FanControlCommand.allFansIndex {
            targetIndices = Array(0..<fanCount)
        } else if (0..<fanCount).contains(fanIndex) {
            targetIndices = [fanIndex]
        } else {
            return .failure(.writeInvalidFanIndex, "Fan index \(fanIndex) out of range 0..<\(fanCount)")
        }

        // Step 2: Apply requested mode to each target fan.
        for index in targetIndices {
            switch mode {
            case .max:
                if let failure = await enableMaxSpeed(forFan: index) {
                    return failure
                }
            case .automatic:
                if let failure = restoreAutomatic(forFan: index) {
                    return failure
                }
            }
        }

        // Step 3: Read back all fans; if none remain in `.max`, release `FS! ` and
        // `Ftst` so macOS `thermalmonitord` regains full native control.
        var finalResult: FanControlWriteResult = .failure(
            .writeSMCUnavailable, "AppleSMC connection unavailable"
        )
        let openedFinal = openSession { exchange in
            var observed: [FanControlMode] = []
            observed.reserveCapacity(fanCount)
            for idx in 0..<fanCount {
                guard let current = FanControlCommand.readFanMode(index: idx, exchange: exchange) else {
                    finalResult = .failure(.writeRejected, "Could not verify fan \(idx) mode")
                    return
                }
                observed.append(current)
            }

            if !observed.contains(.max) {
                Self.clearGlobalOverrides(exchange: exchange)
                observed.removeAll(keepingCapacity: true)
                for idx in 0..<fanCount {
                    guard let current = FanControlCommand.readFanMode(index: idx, exchange: exchange) else {
                        finalResult = .failure(.writeRejected, "Could not re-verify fan \(idx) mode")
                        return
                    }
                    observed.append(current)
                }
            }

            for idx in targetIndices where observed[idx] != mode {
                finalResult = .failure(
                    .writeRejected,
                    "Fan \(idx) remained in \(observed[idx]) instead of \(mode)"
                )
                return
            }
            finalResult = .modes(observed)
        }
        guard openedFinal else {
            return .failure(.writeSMCUnavailable, "AppleSMC connection unavailable")
        }
        return finalResult
    }

    // MARK: - Per-fan operations

    private enum DirectMaxStep {
        case applied
        case needsThermalUnlock
        case failed(FanControlDiagnostic, String)
    }

    private func enableMaxSpeed(forFan index: Int) async -> FanControlWriteResult? {
        guard let prefix = FanControlCommand.fanPrefix(for: index) else {
            return .failure(.writeInvalidFanIndex, "Invalid fan index \(index)")
        }

        var step: DirectMaxStep = .failed(.writeSMCUnavailable, "AppleSMC connection unavailable")
        var resolvedMaxRPM: Double = 0

        let opened = openSession { exchange in
            guard let maxRaw = FanControlCommand.readRaw(name: prefix + "Mx", exchange: exchange),
                  let maxRPM = FanControlCommand.decodeNumeric(maxRaw),
                  FanControlCommand.validMaxRPMRange.contains(maxRPM) else {
                step = .failed(.writeKeyUnavailable, "\(prefix)Mx unavailable or out of range")
                return
            }
            guard let targetInfo = FanControlCommand.readKeyInfo(name: prefix + "Tg", exchange: exchange),
                  let targetPayload = FanControlCommand.encodeRPM(maxRPM, for: targetInfo) else {
                step = .failed(.writeKeyUnavailable, "\(prefix)Tg unavailable or unsupported encoding")
                return
            }
            resolvedMaxRPM = maxRPM

            let modeKey = FanControlCommand.resolveModeKey(forFan: index, exchange: exchange)
            let forceMaskInfo = FanControlCommand.readKeyInfo(name: "FS! ", exchange: exchange)
            guard modeKey != nil || forceMaskInfo != nil else {
                step = .failed(.writeKeyUnavailable, "Neither \(prefix)Md nor FS! is available")
                return
            }

            if let forceMaskInfo {
                guard Self.updateForceMask(fanIndex: index, manual: true, info: forceMaskInfo, exchange: exchange) else {
                    step = .failed(.writeRejected, "FS! write rejected for fan \(index)")
                    return
                }
            }

            if let modeKey {
                guard let manualBytes = FanControlCommand.encodeUnsignedInteger(1, for: modeKey.info) else {
                    step = .failed(.writeKeyUnavailable, "\(modeKey.name) has unsupported size")
                    return
                }
                let wrote = FanControlCommand.writeRaw(
                    name: modeKey.name, info: modeKey.info, payload: manualBytes, exchange: exchange
                )
                let observed = FanControlCommand.readFanMode(index: index, exchange: exchange)
                if !wrote || observed != .max {
                    // On M3/M4+ Apple Silicon, `thermalmonitord` locks `F*Md` in
                    // system mode (`3`) until `Ftst = 1` requests diagnostic yield.
                    guard let ftstInfo = FanControlCommand.readKeyInfo(name: "Ftst", exchange: exchange),
                          let unlockBytes = FanControlCommand.encodeUnsignedInteger(1, for: ftstInfo),
                          FanControlCommand.writeRaw(name: "Ftst", info: ftstInfo, payload: unlockBytes, exchange: exchange) else {
                        step = .failed(.writeRejected, "\(modeKey.name) rejected manual mode and Ftst unlock failed")
                        return
                    }
                    step = .needsThermalUnlock
                    return
                }
            }

            guard FanControlCommand.writeRaw(
                name: prefix + "Tg", info: targetInfo, payload: targetPayload, exchange: exchange
            ) else {
                step = .failed(.writeRejected, "\(prefix)Tg rejected target RPM")
                return
            }
            step = .applied
        }

        guard opened else {
            return .failure(.writeSMCUnavailable, "AppleSMC connection unavailable")
        }

        switch step {
        case .applied:
            return nil
        case let .failed(diagnostic, detail):
            return .failure(diagnostic, detail)
        case .needsThermalUnlock:
            break
        }

        // Bounded retry window while `thermalmonitord` yields after `Ftst = 1`.
        for _ in 0..<maxUnlockAttempts {
            await sleep(unlockRetryDelay)
            var unlocked = false
            var targetWriteFailed = false
            let retryOpened = openSession { exchange in
                guard let modeKey = FanControlCommand.resolveModeKey(forFan: index, exchange: exchange),
                      let manualBytes = FanControlCommand.encodeUnsignedInteger(1, for: modeKey.info) else {
                    return
                }
                let wroteMode = FanControlCommand.writeRaw(
                    name: modeKey.name, info: modeKey.info, payload: manualBytes, exchange: exchange
                )
                guard wroteMode, FanControlCommand.readFanMode(index: index, exchange: exchange) == .max else {
                    return
                }
                guard let targetInfo = FanControlCommand.readKeyInfo(name: prefix + "Tg", exchange: exchange),
                      let targetPayload = FanControlCommand.encodeRPM(resolvedMaxRPM, for: targetInfo),
                      FanControlCommand.writeRaw(
                          name: prefix + "Tg", info: targetInfo, payload: targetPayload, exchange: exchange
                      ) else {
                    targetWriteFailed = true
                    return
                }
                unlocked = true
            }
            if !retryOpened {
                return .failure(.writeSMCUnavailable, "AppleSMC connection lost during thermal unlock")
            }
            if targetWriteFailed {
                return .failure(.writeRejected, "\(prefix)Tg rejected target RPM after unlock")
            }
            if unlocked {
                return nil
            }
        }

        // Clean up `Ftst` if no fan actually entered manual mode, so a timed-out
        // unlock attempt never leaves `Ftst = 1` behind.
        _ = openSession { exchange in
            if let count = FanControlCommand.readFanCount(exchange: exchange), count > 0 {
                let anyManual = (0..<count).contains {
                    FanControlCommand.readFanMode(index: $0, exchange: exchange) == .max
                }
                if !anyManual {
                    Self.clearGlobalOverrides(exchange: exchange)
                }
            }
        }
        return .failure(.writeUnlockTimedOut, "Timed out waiting for thermalmonitord to release fan \(index)")
    }

    private func restoreAutomatic(forFan index: Int) -> FanControlWriteResult? {
        guard let prefix = FanControlCommand.fanPrefix(for: index) else {
            return .failure(.writeInvalidFanIndex, "Invalid fan index \(index)")
        }
        var failure: FanControlWriteResult?
        let opened = openSession { exchange in
            let modeKey = FanControlCommand.resolveModeKey(forFan: index, exchange: exchange)
            let forceMaskInfo = FanControlCommand.readKeyInfo(name: "FS! ", exchange: exchange)
            guard modeKey != nil || forceMaskInfo != nil else {
                failure = .failure(.writeKeyUnavailable, "Neither \(prefix)Md nor FS! is available")
                return
            }
            if let forceMaskInfo {
                if !Self.updateForceMask(fanIndex: index, manual: false, info: forceMaskInfo, exchange: exchange) {
                    failure = .failure(.writeRejected, "FS! clear rejected for fan \(index)")
                    return
                }
            }
            if let modeKey {
                guard let autoBytes = FanControlCommand.encodeUnsignedInteger(0, for: modeKey.info),
                      FanControlCommand.writeRaw(
                          name: modeKey.name, info: modeKey.info, payload: autoBytes, exchange: exchange
                      ) else {
                    failure = .failure(.writeRejected, "\(modeKey.name) rejected automatic mode")
                    return
                }
            }
        }
        if !opened {
            return .failure(.writeSMCUnavailable, "AppleSMC connection unavailable")
        }
        return failure
    }

    private static func updateForceMask(
        fanIndex: Int,
        manual: Bool,
        info: FanControlCommand.KeyInfo,
        exchange: FanControlCommand.Exchange
    ) -> Bool {
        let currentMask: UInt16
        if let raw = FanControlCommand.readRaw(name: "FS! ", exchange: exchange),
           let decoded = FanControlCommand.decodeNumeric(raw) {
            currentMask = UInt16(clamping: Int(decoded.rounded()))
        } else {
            currentMask = 0
        }
        let bit = UInt16(1) << UInt16(fanIndex)
        let nextMask = manual ? (currentMask | bit) : (currentMask & ~bit)
        guard let payload = FanControlCommand.encodeUnsignedInteger(nextMask, for: info) else {
            return false
        }
        return FanControlCommand.writeRaw(name: "FS! ", info: info, payload: payload, exchange: exchange)
    }

    private static func clearGlobalOverrides(exchange: FanControlCommand.Exchange) {
        if let fsInfo = FanControlCommand.readKeyInfo(name: "FS! ", exchange: exchange),
           let zeroMask = FanControlCommand.encodeUnsignedInteger(0, for: fsInfo) {
            _ = FanControlCommand.writeRaw(name: "FS! ", info: fsInfo, payload: zeroMask, exchange: exchange)
        }
        if let ftstInfo = FanControlCommand.readKeyInfo(name: "Ftst", exchange: exchange),
           let zeroFlag = FanControlCommand.encodeUnsignedInteger(0, for: ftstInfo) {
            _ = FanControlCommand.writeRaw(name: "Ftst", info: ftstInfo, payload: zeroFlag, exchange: exchange)
        }
    }

    // MARK: - Live IOKit AppleSMC connection

    private static func withAppleSMCConnection(_ body: (FanControlCommand.Exchange) -> Void) -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }

        var rawConnection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &rawConnection) == KERN_SUCCESS else {
            return false
        }
        let connection = rawConnection
        defer { IOServiceClose(connection) }

        body { request in
            guard request.count == 80,
                  request[42] == FanControlCommand.SMCCommand.getKeyInfo
                      || request[42] == FanControlCommand.SMCCommand.readBytes
                      || request[42] == FanControlCommand.SMCCommand.writeBytes else {
                return nil
            }
            var response = [UInt8](repeating: 0, count: 80)
            var size = response.count
            let result = request.withUnsafeBytes { input in
                response.withUnsafeMutableBytes { output in
                    IOConnectCallStructMethod(
                        connection, 2,
                        input.baseAddress, input.count,
                        output.baseAddress, &size
                    )
                }
            }
            return result == KERN_SUCCESS && size == 80 ? response : nil
        }
        return true
    }
}
