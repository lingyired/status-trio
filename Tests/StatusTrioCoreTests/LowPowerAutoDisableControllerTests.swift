import XCTest
@testable import StatusTrioCore

/// #423: Low Power Mode switches back off by itself once the battery reaches
/// the auto-disable threshold, at most once per high-battery cycle.
@MainActor
final class LowPowerAutoDisableControllerTests: XCTestCase {
    func testFiresOnceWhenTheBatteryReachesTheThreshold() {
        let controller = LowPowerAutoDisableController()

        XCTAssertTrue(
            controller.evaluate(
                battery: battery(percent: 50, connected: false, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
        // A second high snapshot in the same cycle must not write again.
        XCTAssertFalse(
            controller.evaluate(
                battery: battery(percent: 55, connected: false, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
    }

    func testDoesNotFireBelowTheThreshold() {
        let controller = LowPowerAutoDisableController()
        XCTAssertFalse(
            controller.evaluate(
                battery: battery(percent: 49, connected: false, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
    }

    func testDisabledNeverFires() {
        let controller = LowPowerAutoDisableController()
        XCTAssertFalse(
            controller.evaluate(
                battery: battery(percent: 95, connected: true, lowPower: true),
                threshold: 50,
                isEnabled: false
            )
        )
    }

    func testNotReadyHelperLeavesTheCycleArmed() {
        let controller = LowPowerAutoDisableController()
        XCTAssertFalse(
            controller.evaluate(
                battery: battery(percent: 80, connected: true, lowPower: true),
                threshold: 50,
                isEnabled: true,
                isHelperReady: false
            )
        )
        // The same cycle still fires once the helper becomes usable.
        XCTAssertTrue(
            controller.evaluate(
                battery: battery(percent: 80, connected: true, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
    }

    func testUnknownBatteryNeitherFiresNorResetsTheCycle() {
        let controller = LowPowerAutoDisableController()
        XCTAssertTrue(
            controller.evaluate(
                battery: battery(percent: 60, connected: false, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
        // An unreadable snapshot must not end the cycle…
        XCTAssertFalse(
            controller.evaluate(battery: noBattery(), threshold: 50, isEnabled: true)
        )
        // …so the user manually switching it back on stays respected.
        XCTAssertFalse(
            controller.evaluate(
                battery: battery(percent: 60, connected: false, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
        // Falling below the threshold is what rearms it.
        XCTAssertFalse(
            controller.evaluate(
                battery: battery(percent: 40, connected: false, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
        XCTAssertTrue(
            controller.evaluate(
                battery: battery(percent: 60, connected: false, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
    }

    func testAlreadyOffConsumesTheCycleWithoutAWrite() {
        let controller = LowPowerAutoDisableController()
        XCTAssertFalse(
            controller.evaluate(
                battery: battery(percent: 70, connected: true, lowPower: false),
                threshold: 50,
                isEnabled: true
            )
        )
        // The user turns it on again in the same cycle: the automation must not
        // fight the user by switching it straight back off.
        XCTAssertFalse(
            controller.evaluate(
                battery: battery(percent: 70, connected: true, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
    }

    func testPowerSourceDoesNotMatter() {
        let onPower = LowPowerAutoDisableController()
        XCTAssertTrue(
            onPower.evaluate(
                battery: battery(percent: 60, connected: true, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
        let onBattery = LowPowerAutoDisableController()
        XCTAssertTrue(
            onBattery.evaluate(
                battery: battery(percent: 60, connected: false, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
    }

    func testFallingBelowTheThresholdRearmsTheCycle() {
        let controller = LowPowerAutoDisableController()
        XCTAssertTrue(
            controller.evaluate(
                battery: battery(percent: 60, connected: true, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
        XCTAssertFalse(
            controller.evaluate(
                battery: battery(percent: 40, connected: false, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
        XCTAssertTrue(
            controller.evaluate(
                battery: battery(percent: 60, connected: true, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
    }

    func testResetRearmsTheCycle() {
        let controller = LowPowerAutoDisableController()
        XCTAssertTrue(
            controller.evaluate(
                battery: battery(percent: 90, connected: true, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
        controller.reset()
        XCTAssertTrue(
            controller.evaluate(
                battery: battery(percent: 90, connected: true, lowPower: true),
                threshold: 50,
                isEnabled: true
            )
        )
    }

    private func battery(
        percent: Int,
        connected: Bool,
        lowPower: Bool = false
    ) -> BatteryStatus {
        BatteryStatus(
            rawPercentage: percent,
            isPresent: true,
            isCharging: false,
            isLowPowerMode: lowPower,
            isConnectedToPower: connected
        )
    }

    private func noBattery() -> BatteryStatus {
        BatteryStatus(
            rawPercentage: nil,
            isPresent: false,
            isCharging: false,
            isLowPowerMode: false,
            isConnectedToPower: false
        )
    }
}
