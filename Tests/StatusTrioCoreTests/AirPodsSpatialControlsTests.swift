import XCTest
@testable import StatusTrioCore

final class AirPodsSpatialControlsTests: XCTestCase {
    func testSavedAutomaticModeDoesNotPretendStereoIsSpatialized() {
        XCTAssertEqual(AirPodsSpatialState.mode(configuration: [1,0,0,0,1,0,0,0], active: false), .off)
        XCTAssertEqual(AirPodsSpatialState.mode(configuration: [2,0,0,0,0,0,0,0], active: true), .fixed)
        XCTAssertEqual(AirPodsSpatialState.mode(configuration: [2,0,0,0,1,0,0,0], active: true), .headTracked)
        XCTAssertNil(AirPodsSpatialState.mode(configuration: [9,0,0,0,1,0,0,0], active: true))
        XCTAssertNil(AirPodsSpatialState.mode(configuration: [2,0,0,0,2,0,0,0], active: true))
        XCTAssertNil(AirPodsSpatialState.mode(configuration: [2,0], active: true))
    }
    /// Control Center showed Fixed while the client's saved `spcf` byte still
    /// said head tracked; the live `htst` value decides when it is valid.
    func testLiveHeadTrackingStateOverridesTheSavedConfigurationByte() {
        XCTAssertEqual(AirPodsSpatialState.mode(configuration: [2,0,0,0,1,0,0,0], active: true, headTracking: 0), .fixed)
        XCTAssertEqual(AirPodsSpatialState.mode(configuration: [2,0,0,0,0,0,0,0], active: true, headTracking: 1), .headTracked)
        XCTAssertEqual(AirPodsSpatialState.mode(configuration: [2,0,0,0,1,0,0,0], active: false, headTracking: 1), .off)
        // An unreadable or out-of-range htst falls back to the saved byte.
        XCTAssertEqual(AirPodsSpatialState.mode(configuration: [2,0,0,0,1,0,0,0], active: true, headTracking: nil), .headTracked)
        XCTAssertEqual(AirPodsSpatialState.mode(configuration: [2,0,0,0,0,0,0,0], active: true, headTracking: 7), .fixed)
    }

    private typealias Read = Result<AirPodsSpatialControls.State, Error>
    private func state(_ mode: AirPodsSpatialState.Mode, pid: UInt32 = 7) -> Read {
        .success(.init(pid: pid, bundleID: "player", mode: mode))
    }
    @MainActor
    private func confirm(_ mode: AirPodsSpatialState.Mode, _ reads: [Read]) throws -> AirPodsSpatialState.Mode {
        try AirPodsSpatialState.confirm(mode, reads: reads, client: { ($0.pid, $0.bundleID) },
                                        expectedClient: (7, "player"), modeOf: { $0.mode }).mode
    }

    /// A read that briefly fails while BTAudio reconfigures must not turn an
    /// applied switch into "macOS did not confirm the change".
    @MainActor
    func testTransientUnavailableReadsDoNotFailAnAppliedSwitch() throws {
        let failed: Read = .failure(AirPodsSystemControlError.unavailable)
        XCTAssertEqual(try confirm(.fixed, [state(.headTracked), failed, state(.fixed), failed]), .fixed)
    }

    @MainActor
    func testConfirmationUsesTheLatestReadAndReportsRealFailures() {
        XCTAssertThrowsError(try confirm(.fixed, [state(.fixed), state(.headTracked)])) {
            XCTAssertEqual($0 as? AirPodsSystemControlError, .unconfirmed)
        }
        XCTAssertThrowsError(try confirm(.fixed, [.failure(AirPodsSystemControlError.unavailable)])) {
            XCTAssertEqual($0 as? AirPodsSystemControlError, .unconfirmed)
        }
        XCTAssertThrowsError(try confirm(.fixed, [state(.fixed, pid: 8)])) {
            XCTAssertEqual($0 as? AirPodsSystemControlError, .routeChanged)
        }
        XCTAssertThrowsError(try confirm(.fixed, [state(.fixed), .failure(CancellationError())])) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testCommandsArePIDScopedAndNeverUseAZeroClient() {
        XCTAssertNil(AirPodsSpatialState.command(.fixed, pid: 0))
        XCTAssertEqual(AirPodsSpatialState.command(.fixed, pid: 0x1234), [0x34,0x12,0,0,0,1,0,0])
        XCTAssertEqual(AirPodsSpatialState.command(.headTracked, pid: 0x1234), [0x34,0x12,0,0,1,1,0,0])
    }
    @MainActor
    func testRouteValidationStopsSpatialWriteBeforeHardwareAccess() async {
        var checked = false
        do {
            _ = try await AirPodsSpatialControls(deviceID: 0).set(.fixed,
                expected: .init(pid: 1, bundleID: "test", mode: .off)) {
                    checked = true
                    throw AirPodsSystemControlError.routeChanged
                }
            XCTFail("Changed route must not reach hardware")
        } catch {
            XCTAssertEqual(error as? AirPodsSystemControlError, .routeChanged)
        }
        XCTAssertTrue(checked)
    }

    @MainActor
    func testCancelledSpatialReadStopsBeforeHardwareAccess() async {
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return try AirPodsSpatialControls(deviceID: 0).read()
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

}
