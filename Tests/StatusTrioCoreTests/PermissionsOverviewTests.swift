import XCTest
@testable import StatusTrioCore

@MainActor
final class PermissionsOverviewTests: XCTestCase {
    @MainActor
    private final class Harness {
        var locationAccess: WiFiNameAccess = .notDetermined
        var bluetoothAccess: BluetoothAuthorizationStatus = .notDetermined
        var accessibilityGranted: Bool = false
        var helperAvailable: Bool = false
        var helperReady: Bool = false
        var helperRequiresApproval: Bool = false
        var helperStatus: PrivilegedHelperStatus = .notRegistered

        var locationRequestResult: WiFiNameAccessRequestResult = .requested
        var events: [String] = []
        var deferRefreshCompletion: Bool = false
        var pendingRefreshCompletions: [@MainActor () -> Void] = []

        func makeController() -> PermissionsOverviewController {
            let backend = PermissionsOverviewBackend(
                readLocationAccess: { [unowned self] in self.locationAccess },
                readBluetoothAccess: { [unowned self] in self.bluetoothAccess },
                readAccessibilityGranted: { [unowned self] in self.accessibilityGranted },
                readPrivilegedHelper: { [unowned self] in
                    (self.helperAvailable, self.helperReady, self.helperRequiresApproval, self.helperStatus)
                },
                requestLocation: { [unowned self] in
                    self.events.append("requestLocation")
                    return self.locationRequestResult
                },
                openLocationSettings: { [unowned self] in self.events.append("openLocationSettings") },
                requestBluetooth: { [unowned self] in self.events.append("requestBluetooth") },
                openBluetoothSettings: { [unowned self] in self.events.append("openBluetoothSettings") },
                requestAccessibility: { [unowned self] in
                    self.events.append("requestAccessibility")
                    return self.accessibilityGranted
                },
                openAccessibilitySettings: { [unowned self] in self.events.append("openAccessibilitySettings") },
                openLoginItemsSettings: { [unowned self] in self.events.append("openLoginItemsSettings") },
                enablePrivilegedHelper: { [unowned self] in
                    self.events.append("enablePrivilegedHelper")
                    self.helperStatus = .requiresApproval
                    self.helperRequiresApproval = true
                },
                refreshSystemServices: { [unowned self] completion in
                    self.events.append("refreshServices")
                    if self.deferRefreshCompletion {
                        self.pendingRefreshCompletions.append(completion)
                    } else {
                        completion()
                    }
                }
            )
            return PermissionsOverviewController(backend: backend)
        }
    }

    func testSnapshotCountsAllFourPermissionsIncludingPrivilegedHelper() {
        let harness = Harness()
        harness.locationAccess = .authorized
        harness.bluetoothAccess = .notDetermined
        harness.accessibilityGranted = false
        harness.helperAvailable = false

        let controller = harness.makeController()
        XCTAssertEqual(controller.snapshot.grantedCount, 1)
        XCTAssertEqual(controller.snapshot.totalCount, 4)
        XCTAssertFalse(controller.snapshot.allGranted)
        XCTAssertTrue(controller.snapshot.hasActionableUngranted)
        XCTAssertEqual(controller.snapshot.location, .granted)
        XCTAssertEqual(controller.snapshot.bluetooth, .notDetermined)
        XCTAssertEqual(controller.snapshot.accessibility, .deniedOrManual)
        XCTAssertEqual(controller.snapshot.privilegedHelper, .unavailable)
    }

    func testGuidedAuthorizationAdvancesSeriallyThroughCorePermissions() {
        let harness = Harness()
        harness.helperAvailable = true
        let controller = harness.makeController()

        controller.startGuidedAuthorization()
        XCTAssertEqual(harness.events, ["requestLocation"])
        XCTAssertEqual(controller.guidedStep, .awaiting(.location))

        harness.locationAccess = .authorized
        controller.reloadSnapshotAndAdvanceIfNeeded(fromActivation: false)
        XCTAssertEqual(harness.events, ["requestLocation", "requestBluetooth"])
        XCTAssertEqual(controller.guidedStep, .awaiting(.bluetooth))

        harness.bluetoothAccess = .allowed
        controller.reloadSnapshotAndAdvanceIfNeeded(fromActivation: false)
        XCTAssertEqual(
            harness.events,
            ["requestLocation", "requestBluetooth", "enablePrivilegedHelper", "openLoginItemsSettings"]
        )
        XCTAssertEqual(controller.guidedStep, .awaiting(.privilegedHelper))

        harness.helperReady = true
        harness.helperStatus = .enabled
        harness.helperRequiresApproval = false
        controller.handleApplicationDidBecomeActive()
        XCTAssertEqual(
            harness.events,
            [
                "requestLocation",
                "requestBluetooth",
                "enablePrivilegedHelper",
                "openLoginItemsSettings",
                "refreshServices",
                "requestAccessibility",
                "openAccessibilitySettings"
            ]
        )
        XCTAssertEqual(controller.guidedStep, .awaiting(.accessibility))

        harness.accessibilityGranted = true
        controller.handleApplicationDidBecomeActive()
        XCTAssertEqual(controller.guidedStep, .idle)
        XCTAssertTrue(controller.snapshot.allGranted)
    }

    func testGuidedAuthorizationSkipsGrantedAndOpensSettingsForDenied() {
        let harness = Harness()
        harness.locationAccess = .authorized
        harness.bluetoothAccess = .denied
        harness.accessibilityGranted = true
        harness.helperAvailable = false
        let controller = harness.makeController()

        controller.startGuidedAuthorization()
        XCTAssertEqual(harness.events, ["openBluetoothSettings"])
        XCTAssertEqual(controller.guidedStep, .awaiting(.bluetooth))

        harness.bluetoothAccess = .allowed
        controller.handleApplicationDidBecomeActive()
        XCTAssertEqual(controller.guidedStep, .idle)
        XCTAssertEqual(controller.snapshot.grantedCount, 3)
        XCTAssertEqual(controller.snapshot.totalCount, 4)
        XCTAssertFalse(controller.snapshot.allGranted)
        XCTAssertFalse(controller.snapshot.hasActionableUngranted)
    }

    func testIndividualRowActionsDispatchExpectedOperations() {
        let harness = Harness()
        harness.locationAccess = .denied
        harness.bluetoothAccess = .notDetermined
        harness.helperAvailable = true
        let controller = harness.makeController()

        controller.performAction(for: .location)
        controller.performAction(for: .bluetooth)
        controller.performAction(for: .privilegedHelper)
        controller.performAction(for: .privilegedHelper)

        XCTAssertEqual(
            harness.events,
            [
                "openLocationSettings",
                "requestBluetooth",
                "enablePrivilegedHelper",
                "openLoginItemsSettings"
            ]
        )
        XCTAssertEqual(controller.snapshot.privilegedHelper, .requiresApproval)
    }

    func testRefreshTracksInFlightStateAndReloadsSnapshotOnCompletion() {
        let harness = Harness()
        harness.deferRefreshCompletion = true
        let controller = harness.makeController()

        var completionCount = 0
        controller.refresh {
            completionCount += 1
        }
        XCTAssertTrue(controller.isRefreshing)
        XCTAssertEqual(harness.events, ["refreshServices"])
        XCTAssertEqual(completionCount, 0)

        harness.locationAccess = .authorized
        harness.accessibilityGranted = true
        harness.pendingRefreshCompletions.removeFirst()()

        XCTAssertFalse(controller.isRefreshing)
        XCTAssertEqual(completionCount, 1)
        XCTAssertEqual(controller.snapshot.grantedCount, 2)
        XCTAssertEqual(controller.snapshot.totalCount, 4)
        XCTAssertEqual(controller.snapshot.location, .granted)
        XCTAssertEqual(controller.snapshot.accessibility, .granted)
    }
}
