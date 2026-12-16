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
    func testCommandsArePIDScopedAndNeverUseAZeroClient() {
        XCTAssertNil(AirPodsSpatialState.command(.fixed, pid: 0))
        XCTAssertEqual(AirPodsSpatialState.command(.fixed, pid: 0x1234), [0x34,0x12,0,0,0,1,0,0])
        XCTAssertEqual(AirPodsSpatialState.command(.headTracked, pid: 0x1234), [0x34,0x12,0,0,1,1,0,0])
    }

    func testWriteSelectorsPreferTheActivePathAndNeverWriteBothBackToBack() {
        XCTAssertEqual(AirPodsSpatialState.writeSelectors(multichannelActive: true, stereoActive: false),
                       [0x73706373])
        XCTAssertEqual(AirPodsSpatialState.writeSelectors(multichannelActive: false, stereoActive: true),
                       [0x73707373])
        XCTAssertEqual(AirPodsSpatialState.writeSelectors(multichannelActive: true, stereoActive: true),
                       [0x73706373, 0x73707373])
        XCTAssertEqual(AirPodsSpatialState.writeSelectors(multichannelActive: false, stereoActive: false),
                       [0x73707373, 0x73706373])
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

    @MainActor
    private func read(_ mode: AirPodsSpatialState.Mode, pid: UInt32 = 7)
        -> Result<AirPodsSpatialControls.State, Error> {
        .success(.init(pid: pid, bundleID: "player", mode: mode))
    }

    @MainActor
    func testConfirmationSkipsTransientUnavailableReadsWithoutResettingTheStreak() throws {
        var confirmation = AirPodsSpatialState.Confirmation(
            mode: .fixed, expected: .init(pid: 7, bundleID: "player", mode: .headTracked))
        XCTAssertNil(try confirmation.observe(.failure(AirPodsSystemControlError.unavailable)))
        XCTAssertNil(try confirmation.observe(read(.fixed)))
        XCTAssertNil(try confirmation.observe(read(.fixed)))
        XCTAssertNil(try confirmation.observe(.failure(AirPodsSystemControlError.unavailable)))
        XCTAssertEqual(try confirmation.observe(read(.fixed))?.mode, .fixed,
                       "A transient read gap must not reset the three-read streak")
        XCTAssertEqual(confirmation.last?.mode, .fixed)
    }

    @MainActor
    func testConfirmationRequiresThreeConsecutiveMatchingReads() throws {
        var confirmation = AirPodsSpatialState.Confirmation(
            mode: .fixed, expected: .init(pid: 7, bundleID: "player", mode: .headTracked))
        XCTAssertNil(try confirmation.observe(read(.fixed)))
        XCTAssertNil(try confirmation.observe(read(.fixed)))
        XCTAssertNil(try confirmation.observe(read(.headTracked)), "A mismatch restarts the streak")
        XCTAssertNil(try confirmation.observe(read(.fixed)))
        XCTAssertNil(try confirmation.observe(read(.fixed)))
        XCTAssertEqual(try confirmation.observe(read(.fixed))?.mode, .fixed)
    }

    @MainActor
    func testConfirmationTreatsAnotherClientAsARouteChange() {
        var confirmation = AirPodsSpatialState.Confirmation(
            mode: .fixed, expected: .init(pid: 7, bundleID: "player", mode: .headTracked))
        XCTAssertThrowsError(try confirmation.observe(read(.fixed, pid: 8))) {
            XCTAssertEqual($0 as? AirPodsSystemControlError, .routeChanged)
        }
    }

    @MainActor
    func testConfirmationRethrowsANonTransientFailure() {
        var confirmation = AirPodsSpatialState.Confirmation(
            mode: .fixed, expected: .init(pid: 7, bundleID: "player", mode: .headTracked))
        XCTAssertThrowsError(try confirmation.observe(.failure(AirPodsSystemControlError.routeChanged)))
    }
}
