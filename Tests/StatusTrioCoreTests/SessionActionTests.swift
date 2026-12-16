import XCTest
@testable import StatusTrioCore

/// The two one-shot session commands: Lock Screen and Screen Saver. Neither
/// persists state, so the tests only assert that the request is issued, that an
/// unavailable entry point is reported instead of run, and how the tile reads.
@MainActor
final class SessionActionTests: XCTestCase {
    // MARK: - Lock Screen

    func testLockScreenIssuesTheRequestOnce() {
        let locker = QuickActionsScreenLocker()
        let controller = SessionActionController(
            locker: locker,
            launcher: QuickActionsScreenSaverLauncher()
        )

        controller.lockScreen()

        XCTAssertEqual(locker.lockCount, 1)
        XCTAssertFalse(controller.isRunning)
        XCTAssertNil(controller.lastError)
        XCTAssertTrue(controller.isLockAvailable)
    }

    func testLockScreenIsUnavailableWithoutTheLoginFrameworkSymbol() {
        let locker = QuickActionsScreenLocker()
        locker.isAvailable = false
        let controller = SessionActionController(
            locker: locker,
            launcher: QuickActionsScreenSaverLauncher()
        )

        controller.lockScreen()

        XCTAssertEqual(locker.lockCount, 0)
        XCTAssertFalse(controller.isLockAvailable)
    }

    // MARK: - Screen Saver

    func testScreenSaverStartsTheSystemBundle() async throws {
        let launcher = QuickActionsScreenSaverLauncher()
        let controller = SessionActionController(
            locker: QuickActionsScreenLocker(),
            launcher: launcher
        )

        controller.startScreenSaver()

        try await waitUntil { launcher.startCount == 1 && !controller.isRunning }
        XCTAssertNil(controller.lastError)
        XCTAssertTrue(controller.isScreenSaverAvailable)
    }

    func testScreenSaverFailureIsReported() async throws {
        let launcher = QuickActionsScreenSaverLauncher()
        launcher.succeeds = false
        let controller = SessionActionController(
            locker: QuickActionsScreenLocker(),
            launcher: launcher
        )

        controller.startScreenSaver()

        try await waitUntil { launcher.startCount == 1 && !controller.isRunning }
        XCTAssertNotNil(controller.lastError)
    }

    func testScreenSaverIsUnavailableWithoutTheBundle() {
        let launcher = QuickActionsScreenSaverLauncher()
        launcher.isAvailable = false
        let controller = SessionActionController(
            locker: QuickActionsScreenLocker(),
            launcher: launcher
        )

        controller.startScreenSaver()

        XCTAssertEqual(launcher.startCount, 0)
        XCTAssertFalse(controller.isScreenSaverAvailable)
    }

    // MARK: - Runtime probes (read-only)

    func testHostExposesTheLockEntryPoint() throws {
        try XCTSkipUnless(LoginFrameworkScreenLocker().isAvailable,
                          "login.framework lock entry point is unavailable")
    }

    func testHostShipsTheSystemScreenSaverBundle() {
        XCTAssertTrue(WorkspaceScreenSaverLauncher().isAvailable)
    }

    // MARK: - Tiles

    func testMomentaryTilesReadAsCommandsNotSwitches() {
        let locker = QuickActionsScreenLocker()
        let launcher = QuickActionsScreenSaverLauncher()
        let session = SessionActionController(locker: locker, launcher: launcher)
        let appearance = SystemAppearanceController(access: QuickActionsAppearanceAccess())
        let nightShift = NightShiftController(client: QuickActionsNightShiftClient())

        for action in [QuickActionID.lockScreen, .screenSaver] {
            let tile = presentation(
                action,
                appearance: appearance,
                nightShift: nightShift,
                session: session
            )
            XCTAssertEqual(tile?.subtitle, "Click to run")
            XCTAssertFalse(tile?.isOn ?? true)
            XCTAssertFalse(tile?.showsMenuHint ?? true)
            XCTAssertTrue(tile?.isEnabled ?? false)
        }
    }

    func testMomentaryTileExplainsAMissingEntryPoint() {
        let locker = QuickActionsScreenLocker()
        locker.isAvailable = false
        let session = SessionActionController(
            locker: locker,
            launcher: QuickActionsScreenSaverLauncher()
        )
        let appearance = SystemAppearanceController(access: QuickActionsAppearanceAccess())
        let nightShift = NightShiftController(client: QuickActionsNightShiftClient())

        let tile = presentation(
            .lockScreen,
            appearance: appearance,
            nightShift: nightShift,
            session: session
        )

        XCTAssertEqual(tile?.subtitle, "Not supported")
        XCTAssertFalse(tile?.isEnabled ?? true)
        XCTAssertEqual(tile?.unavailableReason, .unsupported)
    }

    // MARK: - Helpers

    private func waitUntil(
        _ condition: @MainActor () -> Bool,
        timeout: TimeInterval = 2
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("condition did not become true in time")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func presentation(
        _ action: QuickActionID,
        appearance: SystemAppearanceController,
        nightShift: NightShiftController,
        session: SessionActionController
    ) -> QuickActionTilePresentation? {
        let name = "StatusTrioCoreTests.SessionAction.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            fatalError("could not create isolated user defaults suite")
        }
        addTeardownBlock { TestUserDefaults.removeSuite(named: name) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        return QuickActionTilePresentation.make(
            action: action,
            control: SleepControlController(),
            lowPowerMode: LowPowerModeController(
                client: QuickActionsLowPowerClient(),
                initialIsLowPowerMode: false
            ),
            highPowerMode: HighPowerModeController(
                client: QuickActionsHighPowerClient(),
                platformSupported: true
            ),
            helperIsReady: true,
            controlsLowPowerMode: true,
            isConnectedToPower: false,
            suppressedPowerMode: nil,
            appearanceController: appearance,
            nightShiftController: nightShift,
            sessionActions: session,
            localization: localization,
            now: Date()
        )
    }
}
