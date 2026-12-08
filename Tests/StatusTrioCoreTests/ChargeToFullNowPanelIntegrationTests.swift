import XCTest
@testable import StatusTrioCore

@MainActor
final class ChargeToFullNowPanelIntegrationTests: XCTestCase {
    func testSettingGatesBothPanelSurfaces() async {
        let backend = PanelChargeBackend(state: .activeLimit)
        let chargeToFullNow = ChargeToFullNowController(backend: backend)
        let fixture = PanelStoreFixture()
        fixture.settings.showsChargeToFullNowButton = true
        let panel = fixture.makePanel(chargeToFullNow: chargeToFullNow)

        panel.start()
        fixture.store.start()
        defer {
            panel.stop()
            fixture.store.stop()
        }

        XCTAssertEqual(panel.chargeToFullNowPresentation, .hidden)
        XCTAssertEqual(panel.displayedChargeToFullNowPresentation, .hidden)
        XCTAssertEqual(backend.readCount, 0)

        fixture.store.setPopoverVisible(true)
        fixture.battery.send(connectedBattery(percentage: 80))
        let debounceStarted = await fixture.popupSleeper.waitForCallCount(1, timeout: .seconds(1))
        XCTAssertTrue(debounceStarted)
        fixture.popupSleeper.releaseAll()

        let becameAvailable = await waitUntil {
            panel.chargeToFullNowPresentation == .available
        }
        XCTAssertTrue(becameAvailable)
        XCTAssertEqual(panel.displayedChargeToFullNowPresentation, .available)

        // Turning the setting off hides the action on both the summary card and
        // the battery details page; the controller keeps its state.
        fixture.settings.showsChargeToFullNowButton = false
        XCTAssertEqual(panel.chargeToFullNowPresentation, .available)
        XCTAssertEqual(panel.displayedChargeToFullNowPresentation, .hidden)

        fixture.settings.showsChargeToFullNowButton = true
        XCTAssertEqual(panel.displayedChargeToFullNowPresentation, .available)

        // Closing the panel hides both surfaces.
        fixture.store.setPopoverVisible(false)
        XCTAssertEqual(panel.chargeToFullNowPresentation, .hidden)
        XCTAssertEqual(panel.displayedChargeToFullNowPresentation, .hidden)

        // Hiding the battery section still gates both surfaces.
        fixture.store.setPopoverVisible(true)
        fixture.settings.setPopupSection(.battery, enabled: false)
        XCTAssertEqual(panel.chargeToFullNowPresentation, .hidden)
        XCTAssertEqual(panel.displayedChargeToFullNowPresentation, .hidden)
    }

    func testStopClearsTheDemandWithoutAnotherPowerUIRead() {
        let backend = PanelChargeBackend(state: .activeLimit)
        let chargeToFullNow = ChargeToFullNowController(backend: backend)
        let fixture = PanelStoreFixture()
        fixture.settings.showsChargeToFullNowButton = true
        let panel = fixture.makePanel(chargeToFullNow: chargeToFullNow)

        panel.start()
        fixture.store.setPopoverVisible(true)
        let readsBeforeStop = backend.readCount

        panel.stop()

        XCTAssertEqual(panel.chargeToFullNowPresentation, .hidden)
        XCTAssertEqual(backend.readCount, readsBeforeStop)
    }

    func testChargeToFullClickUpdatesTheSummarySubtitleBeforeTheSnapshot() async {
        let backend = PanelChargeBackend(state: .activeLimit)
        let chargeToFullNow = ChargeToFullNowController(backend: backend)
        let fixture = PanelStoreFixture()
        fixture.settings.showsChargeToFullNowButton = true
        let panel = fixture.makePanel(chargeToFullNow: chargeToFullNow)

        panel.start()
        fixture.store.start()
        defer {
            panel.stop()
            fixture.store.stop()
        }

        fixture.store.setPopoverVisible(true)
        fixture.battery.send(BatteryStatus(
            rawPercentage: 80,
            isPresent: true,
            isCharging: false,
            isLowPowerMode: false,
            isConnectedToPower: true
        ))
        let debounceStarted = await fixture.popupSleeper.waitForCallCount(1, timeout: .seconds(1))
        XCTAssertTrue(debounceStarted)
        fixture.popupSleeper.releaseAll()
        let becameAvailable = await waitUntil {
            panel.chargeToFullNowPresentation == .available
        }
        XCTAssertTrue(becameAvailable)

        chargeToFullNow.performPrimaryAction()
        XCTAssertEqual(
            panel.battery.subtitle,
            fixture.localization.string(.batteryStateCalculatingTimeToFull)
        )
    }

    /// A persisted charge session can keep the controller on `.chargingToFull`
    /// after the battery already reads 100%. The panel must hide the row at that
    /// point without clearing the session the controller still needs.
    func testPersistedSessionHidesChargeRowAtFullPercentage() async {
        let backend = PanelChargeBackend(state: .activeLimit)
        let sessionStore = VolatileChargeToFullNowSessionStore(
            session: ChargeToFullNowSession(originalLimit: 80, acceptedAt: Date())
        )
        let chargeToFullNow = ChargeToFullNowController(
            backend: backend,
            sessionStore: sessionStore
        )
        let fixture = PanelStoreFixture()
        fixture.settings.showsChargeToFullNowButton = true
        let panel = fixture.makePanel(chargeToFullNow: chargeToFullNow)

        panel.start()
        fixture.store.start()
        defer {
            panel.stop()
            fixture.store.stop()
        }

        fixture.store.setPopoverVisible(true)
        fixture.battery.send(BatteryStatus(
            rawPercentage: 100,
            isPresent: true,
            isCharging: true,
            isLowPowerMode: false,
            isConnectedToPower: true
        ))
        _ = await fixture.popupSleeper.waitForCallCount(1, timeout: .seconds(1))
        fixture.popupSleeper.releaseAll()

        // The controller keeps its session and reports the raw charging state.
        let keptChargingState = await waitUntil {
            chargeToFullNow.presentation == .chargingToFull
        }
        XCTAssertTrue(keptChargingState)
        // Both panel surfaces hide the row at 100%.
        let hidBoth = await waitUntil {
            panel.chargeToFullNowPresentation == .hidden
                && panel.displayedChargeToFullNowPresentation == .hidden
        }
        XCTAssertTrue(hidBoth)
        // The subtitle is the trickle copy, never "Calculating time to full".
        let showsTrickle = await waitUntil {
            panel.battery.subtitle == fixture.localization.string(.batteryStateTrickleCharging)
        }
        XCTAssertTrue(showsTrickle)
    }
    private func connectedBattery(percentage: Int) -> BatteryStatus {
        BatteryStatus(
            rawPercentage: percentage,
            isPresent: true,
            isCharging: false,
            isLowPowerMode: false,
            isConnectedToPower: true
        )
    }

    private func waitUntil(
        timeout: Duration = .seconds(1),
        condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }
}

@MainActor
private final class PanelChargeBackend: BatteryChargeControlling {
    let capability: ChargeToFullNowCapability = .available
    var state: ChargeToFullNowDeviceState
    private(set) var readCount = 0

    init(state: ChargeToFullNowDeviceState) {
        self.state = state
    }

    func readState() -> ChargeToFullNowDeviceState {
        readCount += 1
        return state
    }

    func chargeToFullNow() async -> ChargeToFullNowWriteResult {
        .success
    }
}

private extension ChargeToFullNowDeviceState {
    static let activeLimit = ChargeToFullNowDeviceState(
        mclEnabledRawValue: 1,
        mclLimit: 80,
        chargingOverrideAllowed: false
    )
}
