import XCTest
@testable import StatusTrioCore

final class ClamshellMonitorTests: XCTestCase {
    func testStateChangeBitSetMeansClosed() {
        let argument = UnsafeMutableRawPointer(bitPattern: UInt(kClamshellStateBit))
        XCTAssertEqual(
            ClamshellMessage.lidState(
                messageType: ClamshellMessage.stateChangeMessage,
                argument: argument
            ),
            .closed
        )
    }

    func testStateChangeBitClearMeansOpen() {
        XCTAssertEqual(
            ClamshellMessage.lidState(
                messageType: ClamshellMessage.stateChangeMessage,
                argument: nil
            ),
            .open
        )
    }

    func testOtherGeneralInterestMessagesAreIgnored() {
        let argument = UnsafeMutableRawPointer(bitPattern: UInt(kClamshellStateBit))
        XCTAssertNil(
            ClamshellMessage.lidState(
                messageType: ClamshellMessage.stateChangeMessage &+ 0x10,
                argument: argument
            )
        )
    }

    func testSleepBitDoesNotChangeClosedState() {
        let bits = UInt(kClamshellStateBit) | UInt(kClamshellSleepBit)
        let argument = UnsafeMutableRawPointer(bitPattern: bits)
        XCTAssertEqual(
            ClamshellMessage.lidState(
                messageType: ClamshellMessage.stateChangeMessage,
                argument: argument
            ),
            .closed
        )
    }

    func testInitialStateReadFailureIsUnknown() {
        XCTAssertEqual(ClamshellStateReader.read(propertyReader: { nil }), .unknown)
    }

    func testInitialStateReadsClosedAndOpen() {
        XCTAssertEqual(ClamshellStateReader.read(propertyReader: { true }), .closed)
        XCTAssertEqual(ClamshellStateReader.read(propertyReader: { false }), .open)
    }
}
