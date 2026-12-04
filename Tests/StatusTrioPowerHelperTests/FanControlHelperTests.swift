import Foundation
import XCTest
@testable import PowerHelperProtocol
@testable import StatusTrioPowerHelper

final class FanControlHelperTests: XCTestCase {
    func testCodecRoundTripsFloatFixedPointAndIntegers() {
        let fltInfo = FanControlCommand.KeyInfo(size: 4, type: FanControlCommand.SMCDataType.flt)
        let fltBytes = FanControlCommand.encodeRPM(5777, for: fltInfo)
        XCTAssertEqual(fltBytes?.count, 4)
        let fltDecoded = fltBytes.flatMap {
            FanControlCommand.decodeNumeric(.init(info: fltInfo, bytes: $0))
        }
        XCTAssertEqual(fltDecoded ?? 0, 5777, accuracy: 0.5)

        let fpe2Info = FanControlCommand.KeyInfo(size: 2, type: FanControlCommand.SMCDataType.fpe2)
        let fpe2Bytes = FanControlCommand.encodeRPM(6150.25, for: fpe2Info)
        XCTAssertEqual(fpe2Bytes?.count, 2)
        let fpe2Decoded = fpe2Bytes.flatMap {
            FanControlCommand.decodeNumeric(.init(info: fpe2Info, bytes: $0))
        }
        XCTAssertEqual(fpe2Decoded ?? 0, 6150.25, accuracy: 0.01)

        let ui16Info = FanControlCommand.KeyInfo(size: 2, type: FanControlCommand.SMCDataType.ui16)
        let ui16Bytes = FanControlCommand.encodeUnsignedInteger(0x0003, for: ui16Info)
        XCTAssertEqual(ui16Bytes, [0x00, 0x03])
        XCTAssertEqual(
            FanControlCommand.decodeNumeric(.init(info: ui16Info, bytes: ui16Bytes!)),
            3
        )
    }

    func testWireModesAndDiagnosticsRoundTrip() {
        XCTAssertEqual(FanControlCommand.encodeWireModes([]), "")
        XCTAssertEqual(FanControlCommand.decodeWireModes(""), [])
        let modes: [FanControlMode] = [.automatic, .max]
        let wire = FanControlCommand.encodeWireModes(modes)
        XCTAssertEqual(wire, "0,1")
        XCTAssertEqual(FanControlCommand.decodeWireModes(wire), modes)
        XCTAssertNil(FanControlCommand.decodeWireModes("0,9"))

        let payload = FanControlDiagnostic.writeUnlockTimedOut.wireString(detail: "thermalmonitord busy")
        let decoded = FanControlDiagnostic.decode(payload)
        XCTAssertEqual(decoded.code, .writeUnlockTimedOut)
        XCTAssertEqual(decoded.detail, "thermalmonitord busy")
    }

    func testAppleSiliconThermalmonitordUnlockAndPerFanMixedControl() async {
        let smc = FakeAppleSMC.appleSiliconDualFanWithThermalLock()
        let runner = SystemSMCFanRunner(
            openSession: { body in
                body { request in smc.handle(request) }
                return true
            },
            sleep: { _ in },
            maxUnlockAttempts: 5,
            unlockRetryDelay: .milliseconds(1)
        )

        // Initially both fans are in thermalmonitord mode 3 -> `.automatic`.
        let initial = await runner.readModes()
        XCTAssertEqual(initial, .modes([.automatic, .automatic]))

        // Independent override on Fan 0 triggers `Ftst = 1` unlock, sets `F0Md = 1`
        // and `F0Tg = F0Mx` (5349), while leaving Fan 1 automatic.
        let mixed = await runner.setMode(.max, fanIndex: 0)
        XCTAssertEqual(mixed, .modes([.max, .automatic]))
        XCTAssertEqual(smc.uint8Value(for: "Ftst"), 1)
        XCTAssertEqual(smc.floatValue(for: "F0Tg") ?? 0, 5349, accuracy: 0.5)

        // Unified `.max` puts both fans at their hardware ceilings.
        let bothMax = await runner.setMode(.max, fanIndex: FanControlCommand.allFansIndex)
        XCTAssertEqual(bothMax, .modes([.max, .max]))
        XCTAssertEqual(smc.floatValue(for: "F1Tg") ?? 0, 5777, accuracy: 0.5)

        // Returning Fan 0 to automatic while Fan 1 stays max keeps `Ftst = 1`.
        let secondOnly = await runner.setMode(.automatic, fanIndex: 0)
        XCTAssertEqual(secondOnly, .modes([.automatic, .max]))
        XCTAssertEqual(smc.uint8Value(for: "Ftst"), 1)

        // Returning the last fan to automatic clears `Ftst = 0` so native
        // thermal management resumes.
        let allAuto = await runner.setMode(.automatic, fanIndex: 1)
        XCTAssertEqual(allAuto, .modes([.automatic, .automatic]))
        XCTAssertEqual(smc.uint8Value(for: "Ftst"), 0)
    }

    func testLowercaseModeKeyVariantOnNewerAppleSilicon() async {
        let smc = FakeAppleSMC.appleSiliconLowercaseModeKey()
        let runner = SystemSMCFanRunner(
            openSession: { body in
                body { request in smc.handle(request) }
                return true
            },
            sleep: { _ in }
        )

        let setMax = await runner.setMode(.max, fanIndex: FanControlCommand.allFansIndex)
        XCTAssertEqual(setMax, .modes([.max]))
        XCTAssertEqual(smc.uint8Value(for: "F0md"), 1)
        XCTAssertEqual(smc.floatValue(for: "F0Tg") ?? 0, 6000, accuracy: 0.5)

        let setAuto = await runner.setMode(.automatic, fanIndex: FanControlCommand.allFansIndex)
        XCTAssertEqual(setAuto, .modes([.automatic]))
        XCTAssertEqual(smc.uint8Value(for: "F0md"), 0)
    }

    func testLegacyIntelForceMaskAndFpe2Target() async {
        let smc = FakeAppleSMC.intelDualFanForceMask()
        let runner = SystemSMCFanRunner(
            openSession: { body in
                body { request in smc.handle(request) }
                return true
            },
            sleep: { _ in }
        )

        let fan1Max = await runner.setMode(.max, fanIndex: 1)
        XCTAssertEqual(fan1Max, .modes([.automatic, .max]))
        XCTAssertEqual(smc.uint16Value(for: "FS! "), 0x0002)
        XCTAssertEqual(smc.fpe2Value(for: "F1Tg") ?? 0, 6200, accuracy: 0.25)

        let allAuto = await runner.setMode(.automatic, fanIndex: FanControlCommand.allFansIndex)
        XCTAssertEqual(allAuto, .modes([.automatic, .automatic]))
        XCTAssertEqual(smc.uint16Value(for: "FS! "), 0x0000)
    }

    func testFanlessAndUnlockTimeoutPathsCleanUpSafely() async {
        let fanlessSMC = FakeAppleSMC.fanless()
        let fanlessRunner = SystemSMCFanRunner(
            openSession: { body in
                body { request in fanlessSMC.handle(request) }
                return true
            },
            sleep: { _ in }
        )
        let fanlessModes = await fanlessRunner.readModes()
        XCTAssertEqual(fanlessModes, .modes([]))
        if case let .failure(code, _) = await fanlessRunner.setMode(.max, fanIndex: -1) {
            XCTAssertEqual(code, .writeFanless)
        } else {
            XCTFail("Expected writeFanless failure on fanless Mac")
        }

        let stuckSMC = FakeAppleSMC.appleSiliconDualFanWithThermalLock(neverUnlocks: true)
        let stuckRunner = SystemSMCFanRunner(
            openSession: { body in
                body { request in stuckSMC.handle(request) }
                return true
            },
            sleep: { _ in },
            maxUnlockAttempts: 3,
            unlockRetryDelay: .milliseconds(1)
        )
        if case let .failure(code, _) = await stuckRunner.setMode(.max, fanIndex: 0) {
            XCTAssertEqual(code, .writeUnlockTimedOut)
            XCTAssertEqual(stuckSMC.uint8Value(for: "Ftst"), 0, "Timed-out unlock must reset Ftst to 0")
        } else {
            XCTFail("Expected writeUnlockTimedOut when thermalmonitord refuses to yield")
        }
    }

    func testPowerModeServiceExposesProtocolVersion4AndFanEndpoints() {
        let smc = FakeAppleSMC.appleSiliconLowercaseModeKey()
        let fanRunner = SystemSMCFanRunner(
            openSession: { body in
                body { request in smc.handle(request) }
                return true
            },
            sleep: { _ in }
        )
        let service = PowerModeService(fanRunner: fanRunner)

        let versionExp = expectation(description: "protocolVersion")
        service.readProtocolVersion { version, error in
            XCTAssertNil(error)
            XCTAssertEqual(version, PowerHelperProtocolVersion.fanControl)
            XCTAssertEqual(version, 4)
            versionExp.fulfill()
        }
        wait(for: [versionExp], timeout: 2)

        let writeExp = expectation(description: "setFanControlMode")
        service.setFanControlMode(FanControlMode.max.rawValue, fanIndex: -1) { wire, error in
            XCTAssertNil(error)
            XCTAssertEqual(wire, "1")
            writeExp.fulfill()
        }
        wait(for: [writeExp], timeout: 2)
    }
}

// MARK: - In-Memory AppleSMC Fixture

private final class FakeAppleSMC: @unchecked Sendable {
    struct Entry {
        let info: FanControlCommand.KeyInfo
        var bytes: [UInt8]
    }

    private let lock = NSLock()
    private var entries: [UInt32: Entry] = [:]
    private var thermalLocked: Bool = false
    private var neverUnlocks: Bool = false
    private var ftstWriteCount: Int = 0

    static func fanless() -> FakeAppleSMC {
        let smc = FakeAppleSMC()
        smc.setUInt8("FNum", 0)
        return smc
    }

    static func appleSiliconDualFanWithThermalLock(neverUnlocks: Bool = false) -> FakeAppleSMC {
        let smc = FakeAppleSMC()
        smc.thermalLocked = true
        smc.neverUnlocks = neverUnlocks
        smc.setUInt8("FNum", 2)
        smc.setUInt8("Ftst", 0)
        smc.setUInt8("F0Md", 3)
        smc.setUInt8("F1Md", 3)
        smc.setFloat("F0Mx", 5349)
        smc.setFloat("F1Mx", 5777)
        smc.setFloat("F0Tg", 1350)
        smc.setFloat("F1Tg", 1350)
        return smc
    }

    static func appleSiliconLowercaseModeKey() -> FakeAppleSMC {
        let smc = FakeAppleSMC()
        smc.setUInt8("FNum", 1)
        smc.setUInt8("F0md", 0)
        smc.setFloat("F0Mx", 6000)
        smc.setFloat("F0Tg", 1200)
        return smc
    }

    static func intelDualFanForceMask() -> FakeAppleSMC {
        let smc = FakeAppleSMC()
        smc.setUInt8("FNum", 2)
        smc.setUInt16("FS! ", 0)
        smc.setFpe2("F0Mx", 5900)
        smc.setFpe2("F1Mx", 6200)
        smc.setFpe2("F0Tg", 1800)
        smc.setFpe2("F1Tg", 1800)
        return smc
    }

    func handle(_ request: [UInt8]) -> [UInt8]? {
        guard request.count == 80 else { return nil }
        lock.lock()
        defer { lock.unlock() }

        let key = (0..<4).reduce(UInt32(0)) { $0 | (UInt32(request[$1]) << ($1 * 8)) }
        let cmd = request[42]
        var response = [UInt8](repeating: 0, count: 80)

        guard var entry = entries[key] else {
            response[40] = 0x84 // key not found
            return response
        }

        switch cmd {
        case FanControlCommand.SMCCommand.getKeyInfo:
            for i in 0..<4 {
                response[28 + i] = UInt8(truncatingIfNeeded: entry.info.size >> (i * 8))
                response[32 + i] = UInt8(truncatingIfNeeded: entry.info.type >> (i * 8))
            }
            response[40] = 0
            return response

        case FanControlCommand.SMCCommand.readBytes:
            response.replaceSubrange(48..<(48 + entry.bytes.count), with: entry.bytes)
            response[40] = 0
            return response

        case FanControlCommand.SMCCommand.writeBytes:
            let size = Int(entry.info.size)
            let payload = Array(request[48..<(48 + size)])
            let ftstKey = FanControlCommand.keyCode("Ftst")!
            let f0MdKey = FanControlCommand.keyCode("F0Md")!
            let f1MdKey = FanControlCommand.keyCode("F1Md")!

            if key == ftstKey {
                entry.bytes = payload
                entries[key] = entry
                if payload.first == 1 {
                    ftstWriteCount += 1
                } else if payload.first == 0, thermalLocked {
                    // When Ftst returns to 0, thermalmonitord reclaims auto fans to mode 3.
                    for modeKey in [f0MdKey, f1MdKey] {
                        if var m = entries[modeKey], m.bytes.first == 0 {
                            m.bytes = [3]
                            entries[modeKey] = m
                        }
                    }
                }
                response[40] = 0
                return response
            }

            if thermalLocked, (key == f0MdKey || key == f1MdKey), payload.first == 1 {
                let ftst = entries[ftstKey]?.bytes.first ?? 0
                if ftst == 0 || neverUnlocks {
                    // Simulate thermalmonitord rejecting or overriding manual mode.
                    response[40] = 0x87
                    return response
                }
            }

            entry.bytes = payload
            entries[key] = entry
            response[40] = 0
            return response

        default:
            return nil
        }
    }

    func uint8Value(for name: String) -> UInt8? {
        lock.lock()
        defer { lock.unlock() }
        guard let code = FanControlCommand.keyCode(name) else { return nil }
        return entries[code]?.bytes.first
    }

    func uint16Value(for name: String) -> UInt16? {
        lock.lock()
        defer { lock.unlock() }
        guard let code = FanControlCommand.keyCode(name),
              let entry = entries[code],
              let val = FanControlCommand.decodeNumeric(.init(info: entry.info, bytes: entry.bytes)) else {
            return nil
        }
        return UInt16(val)
    }

    func floatValue(for name: String) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let code = FanControlCommand.keyCode(name),
              let entry = entries[code] else { return nil }
        return FanControlCommand.decodeNumeric(.init(info: entry.info, bytes: entry.bytes))
    }

    func fpe2Value(for name: String) -> Double? {
        floatValue(for: name)
    }

    private func setUInt8(_ name: String, _ value: UInt8) {
        let info = FanControlCommand.KeyInfo(size: 1, type: FanControlCommand.SMCDataType.ui8)
        entries[FanControlCommand.keyCode(name)!] = Entry(info: info, bytes: [value])
    }

    private func setUInt16(_ name: String, _ value: UInt16) {
        let info = FanControlCommand.KeyInfo(size: 2, type: FanControlCommand.SMCDataType.ui16)
        entries[FanControlCommand.keyCode(name)!] = Entry(
            info: info,
            bytes: FanControlCommand.encodeUnsignedInteger(value, for: info)!
        )
    }

    private func setFloat(_ name: String, _ value: Double) {
        let info = FanControlCommand.KeyInfo(size: 4, type: FanControlCommand.SMCDataType.flt)
        entries[FanControlCommand.keyCode(name)!] = Entry(
            info: info,
            bytes: FanControlCommand.encodeRPM(value, for: info)!
        )
    }

    private func setFpe2(_ name: String, _ value: Double) {
        let info = FanControlCommand.KeyInfo(size: 2, type: FanControlCommand.SMCDataType.fpe2)
        entries[FanControlCommand.keyCode(name)!] = Entry(
            info: info,
            bytes: FanControlCommand.encodeRPM(value, for: info)!
        )
    }
}
