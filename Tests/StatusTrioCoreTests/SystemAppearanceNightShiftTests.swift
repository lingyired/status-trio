import XCTest
@testable import StatusTrioCore

/// Unit coverage for the two shortcut-free system actions: appearance through
/// the runtime-resolved SkyLight bridge and Night Shift through the validated
/// CoreBrightness client. The real frameworks are never called here; the fakes
/// implement the same contracts.
@MainActor
final class SystemAppearanceNightShiftTests: XCTestCase {
    // MARK: - Appearance

    func testAppearanceStartsFromTheObservedTheme() {
        let access = QuickActionsAppearanceAccess()
        access.snapshot = SystemAppearanceSnapshot(isDark: true, isAutomatic: false)
        let controller = SystemAppearanceController(access: access)

        XCTAssertTrue(controller.isAvailable)
        XCTAssertTrue(controller.isDark)
        XCTAssertFalse(controller.isAutomatic)
        XCTAssertEqual(controller.mode, .dark)
    }

    func testAppearanceToggleForcesTheOppositeExplicitTheme() {
        let access = QuickActionsAppearanceAccess()
        let controller = SystemAppearanceController(access: access)

        controller.toggle()

        XCTAssertTrue(controller.isDark)
        XCTAssertEqual(controller.mode, .dark)
        XCTAssertFalse(access.snapshot.isAutomatic)

        controller.toggle()

        XCTAssertFalse(controller.isDark)
        XCTAssertEqual(controller.mode, .light)
    }

    func testAppearanceToggleLeavesAutomaticForAnExplicitChoice() {
        let access = QuickActionsAppearanceAccess()
        access.snapshot = SystemAppearanceSnapshot(isDark: true, isAutomatic: true)
        let controller = SystemAppearanceController(access: access)

        controller.toggle()

        XCTAssertFalse(controller.isAutomatic)
        XCTAssertFalse(controller.isDark)
        XCTAssertEqual(controller.mode, .light)
    }

    func testAppearanceToggleCanKeepAutomaticAndOnlyFlipTheTheme() {
        let access = QuickActionsAppearanceAccess()
        access.snapshot = SystemAppearanceSnapshot(isDark: true, isAutomatic: true)
        let controller = SystemAppearanceController(access: access)

        controller.toggle(keepingAutomatic: true)

        XCTAssertTrue(controller.isAutomatic, "the automatic policy must survive a temporary toggle")
        XCTAssertFalse(controller.isDark)
        XCTAssertEqual(controller.mode, .automatic)

        controller.toggle(keepingAutomatic: true)

        XCTAssertTrue(controller.isAutomatic)
        XCTAssertTrue(controller.isDark)
    }

    func testAppearanceToggleKeepingAutomaticStillPinsWhenThePolicyIsManual() {
        let access = QuickActionsAppearanceAccess()
        let controller = SystemAppearanceController(access: access)

        controller.toggle(keepingAutomatic: true)

        XCTAssertTrue(controller.isDark)
        XCTAssertFalse(controller.isAutomatic)
        XCTAssertEqual(controller.mode, .dark)
    }

    func testAppearanceRefreshesWhenTheSystemThemeChangesExternally() {
        let access = QuickActionsAppearanceAccess()
        let notifications = NotificationCenter()
        access.snapshot = SystemAppearanceSnapshot(isDark: false, isAutomatic: true)
        let controller = SystemAppearanceController(access: access, notificationCenter: notifications)
        XCTAssertFalse(controller.isDark)

        // System Settings / Control Center changed the theme behind our back.
        access.snapshot = SystemAppearanceSnapshot(isDark: true, isAutomatic: true)
        notifications.post(
            name: SystemAppearanceController.appearanceChangedNotification,
            object: nil
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        XCTAssertTrue(controller.isDark)
        XCTAssertTrue(controller.isAutomatic)
    }

    func testAppearanceCanReturnToAutomatic() {
        let access = QuickActionsAppearanceAccess()
        let controller = SystemAppearanceController(access: access)

        controller.setMode(.automatic)

        XCTAssertTrue(controller.isAutomatic)
        XCTAssertEqual(controller.mode, .automatic)

        controller.setMode(.dark)

        XCTAssertFalse(controller.isAutomatic)
        XCTAssertTrue(controller.isDark)
        XCTAssertEqual(controller.mode, .dark)
    }

    func testAppearanceFailedWriteKeepsTheObservedTheme() {
        let access = StuckAppearanceAccess()
        let controller = SystemAppearanceController(access: access)

        controller.setMode(.dark)
        XCTAssertTrue(controller.isApplying)

        // The controller re-reads once before it reports the failure.
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))

        XCTAssertFalse(controller.isDark)
        XCTAssertEqual(controller.mode, .light)
        XCTAssertNotNil(controller.lastError)
        XCTAssertFalse(controller.isApplying)
    }

    func testAppearanceUnavailableIsNotReportedAsASwitch() {
        let access = QuickActionsAppearanceAccess()
        access.isAvailable = false
        let controller = SystemAppearanceController(access: access)

        controller.toggle()

        XCTAssertFalse(controller.isAvailable)
        XCTAssertNil(controller.snapshot)
        XCTAssertFalse(controller.isDark)
    }

    // MARK: - Night Shift

    func testNightShiftStartsFromTheObservedSwitch() {
        let client = QuickActionsNightShiftClient()
        client.enabled = true
        let controller = NightShiftController(client: client)

        XCTAssertTrue(controller.isSupported)
        XCTAssertTrue(controller.isEnabled)
    }

    func testNightShiftToggleReadsBackTheAppliedState() {
        let client = QuickActionsNightShiftClient()
        let controller = NightShiftController(client: client)

        controller.toggle()
        XCTAssertTrue(controller.isEnabled)
        XCTAssertTrue(client.enabled)

        controller.toggle()
        XCTAssertFalse(controller.isEnabled)
        XCTAssertFalse(client.enabled)
    }

    func testNightShiftFailedWriteKeepsTheLastObservedState() {
        let client = QuickActionsNightShiftClient()
        client.enabled = true
        client.failWrites = true
        let controller = NightShiftController(client: client)

        controller.setEnabled(false)

        XCTAssertTrue(controller.isEnabled)
        XCTAssertNotNil(controller.lastError)
        XCTAssertFalse(controller.isApplying)
    }

    func testNightShiftWithoutAClientIsUnsupported() {
        let controller = NightShiftController(client: nil)

        XCTAssertFalse(controller.isSupported)
        controller.toggle()

        XCTAssertFalse(controller.isEnabled)
    }

    // MARK: - CoreBrightness ABI

    func testStatusLayoutMatchesTheRuntimeEncoding() {
        // The encoding macOS 27 exports for getBlueLightStatus:.
        let layout = NightShiftStatusBufferLayout.resolve(
            argumentType: "^{?=BBBi{?={?=ii}{?=ii}}QB}"
        )

        XCTAssertEqual(
            layout,
            NightShiftStatusBufferLayout(byteCount: 40, alignment: 8, enabledOffset: 1)
        )
    }

    func testStatusLayoutRejectsEncodingsItCannotRead() {
        XCTAssertNil(NightShiftStatusBufferLayout.resolve(argumentType: "^v"))
        XCTAssertNil(NightShiftStatusBufferLayout.resolve(argumentType: "^{?=i}"))
        XCTAssertNil(NightShiftStatusBufferLayout.resolve(argumentType: "^{?=B}"))
        XCTAssertNil(NightShiftStatusBufferLayout.resolve(argumentType: "^{?=BQ}"))
        XCTAssertNil(
            NightShiftStatusBufferLayout.resolve(
                argumentType: "^{?=BBB" + String(repeating: "i", count: 2_000) + "}"
            )
        )
    }

    // MARK: - Runtime probes (read-only)

    func testSkyLightBridgeReadsTheHostWhenTheSymbolsExist() throws {
        let access = SkyLightAppearanceAccess()
        try XCTSkipUnless(access.isAvailable, "SkyLight appearance entry points are unavailable")
        let snapshot = try XCTUnwrap(access.read())
        // A read must agree with the public system preference when the theme
        // is pinned; automatic switching is a separate policy.
        if !snapshot.isAutomatic {
            let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
            XCTAssertEqual(snapshot.isDark, style == "Dark")
        }
    }

    func testCoreBrightnessClientReadsTheHostWhenTheABIMatches() throws {
        guard let client = CoreBrightnessNightShiftClient.make() else {
            throw XCTSkip("CoreBrightness ABI is unavailable")
        }
        XCTAssertNotNil(client.readEnabled())
    }

    // MARK: - Presentation

    func testAppearanceTileShowsTheCurrentMode() {
        let access = QuickActionsAppearanceAccess()
        let appearance = SystemAppearanceController(access: access)
        let nightShift = NightShiftController(client: QuickActionsNightShiftClient())

        var tile = presentation(.appearanceMode, appearance: appearance, nightShift: nightShift)
        XCTAssertEqual(tile?.subtitle, "Off")
        XCTAssertEqual(tile?.action, .appearanceMode)
        XCTAssertTrue(tile?.showsMenuHint ?? false)

        appearance.setMode(.dark)
        tile = presentation(.appearanceMode, appearance: appearance, nightShift: nightShift)
        XCTAssertEqual(tile?.subtitle, "On")
        XCTAssertEqual(tile?.isOn, true)

        appearance.setMode(.automatic)
        tile = presentation(.appearanceMode, appearance: appearance, nightShift: nightShift)
        XCTAssertEqual(tile?.subtitle, "Automatic")
    }

    func testAppearanceTileExplainsAnUnavailableBridge() {
        let access = QuickActionsAppearanceAccess()
        access.isAvailable = false
        let appearance = SystemAppearanceController(access: access)
        let nightShift = NightShiftController(client: QuickActionsNightShiftClient())

        let tile = presentation(.appearanceMode, appearance: appearance, nightShift: nightShift)

        XCTAssertEqual(tile?.subtitle, "Not supported")
        XCTAssertFalse(tile?.isEnabled ?? true)
        XCTAssertEqual(tile?.unavailableReason, .unsupported)
    }

    func testNightShiftTileShowsOffOnAndSupport() {
        let client = QuickActionsNightShiftClient()
        let appearance = SystemAppearanceController(access: QuickActionsAppearanceAccess())
        let nightShift = NightShiftController(client: client)

        var tile = presentation(.nightShift, appearance: appearance, nightShift: nightShift)
        XCTAssertEqual(tile?.subtitle, "Off")
        XCTAssertFalse(tile?.isOn ?? true)
        XCTAssertFalse(tile?.showsMenuHint ?? true)

        nightShift.setEnabled(true)
        tile = presentation(.nightShift, appearance: appearance, nightShift: nightShift)
        XCTAssertEqual(tile?.subtitle, "On")
        XCTAssertTrue(tile?.isOn ?? false)

        client.isSupported = false
        let unsupported = NightShiftController(client: client)
        tile = presentation(.nightShift, appearance: appearance, nightShift: unsupported)
        XCTAssertEqual(tile?.subtitle, "Not supported")
        XCTAssertFalse(tile?.isEnabled ?? true)
    }

    private func presentation(
        _ action: QuickActionID,
        appearance: SystemAppearanceController,
        nightShift: NightShiftController
    ) -> QuickActionTilePresentation? {
        let name = "StatusTrioCoreTests.SystemAppearanceNightShift.\(UUID().uuidString)"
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
            sessionActions: SessionActionController(
                locker: QuickActionsScreenLocker(),
                launcher: QuickActionsScreenSaverLauncher()
            ),
            localization: localization,
            now: Date()
        )
    }
}

/// Accepts reads but never applies a write, like a system that rejects the
/// appearance change. `setDark` reports failure explicitly.
private final class StuckAppearanceAccess: SystemAppearanceAccessing {
    var isAvailable = true
    let snapshot = SystemAppearanceSnapshot(isDark: false, isAutomatic: false)

    func read() -> SystemAppearanceSnapshot? { snapshot }
    func setDark(_ dark: Bool) -> Bool { false }
    func setTheme(_ dark: Bool) -> Bool { false }
    func setAutomatic(_ automatic: Bool) -> Bool { false }
}
