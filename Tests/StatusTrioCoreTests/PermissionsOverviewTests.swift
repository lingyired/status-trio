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
        var helperEnabled: Bool = false
        var helperReady: Bool = false
        var helperRequiresApproval: Bool = false
        var helperStatus: PrivilegedHelperStatus = .notRegistered

        var locationRequestResult: WiFiNameAccessRequestResult = .requested
        var events: [String] = []
        var deferRefreshCompletion: Bool = false
        var pendingRefreshCompletions: [@MainActor () -> Void] = []
        var enabledFeatures: [HelperDependentFeature] = []
        var removalSucceeds: Bool = true

        func makeController() -> PermissionsOverviewController {
            let backend = PermissionsOverviewBackend(
                readLocationAccess: { [unowned self] in self.locationAccess },
                readBluetoothAccess: { [unowned self] in self.bluetoothAccess },
                readAccessibilityGranted: { [unowned self] in self.accessibilityGranted },
                readPrivilegedHelper: { [unowned self] in
                    (
                        self.helperAvailable,
                        self.helperEnabled,
                        self.helperReady,
                        self.helperRequiresApproval,
                        self.helperStatus
                    )
                },
                requestLocation: { [unowned self] in
                    self.events.append("requestLocation")
                    return self.locationRequestResult
                },
                openLocationSettings: { [unowned self] in self.events.append("openLocationSettings") },
                requestBluetooth: { [unowned self] in self.events.append("requestBluetooth") },
                openBluetoothSettings: { [unowned self] in self.events.append("openBluetoothSettings") },
                openAccessibilitySettings: { [unowned self] in self.events.append("openAccessibilitySettings") },
                openLoginItemsSettings: { [unowned self] in self.events.append("openLoginItemsSettings") },
                enablePrivilegedHelper: { [unowned self] in
                    self.events.append("enablePrivilegedHelper")
                    self.helperEnabled = true
                    self.helperStatus = .requiresApproval
                    self.helperRequiresApproval = true
                },
                enabledHelperDependentFeatures: { [unowned self] in
                    return self.enabledFeatures
                },
                removePrivilegedHelper: { [unowned self] in
                    self.events.append("removePrivilegedHelper")
                    guard self.removalSucceeds else { return false }
                    self.helperEnabled = false
                    self.helperRequiresApproval = false
                    self.helperStatus = .notRegistered
                    self.enabledFeatures = []
                    return true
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
        controller.reloadSnapshotAndAdvanceIfNeeded()
        XCTAssertEqual(harness.events, ["requestLocation", "requestBluetooth"])
        XCTAssertEqual(controller.guidedStep, .awaiting(.bluetooth))

        harness.bluetoothAccess = .allowed
        controller.reloadSnapshotAndAdvanceIfNeeded()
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
        controller.performAction(for: .accessibility)
        controller.performAction(for: .privilegedHelper)
        controller.performAction(for: .privilegedHelper)

        XCTAssertEqual(
            harness.events,
            [
                "openLocationSettings",
                "requestBluetooth",
                "openAccessibilitySettings",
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

    func testActivationWithoutStateChangeDoesNotAdvanceOrOpenNextPermission() {
        let harness = Harness()
        let controller = harness.makeController()

        controller.startGuidedAuthorization()
        XCTAssertEqual(controller.guidedStep, .awaiting(.location))
        harness.events.removeAll()

        // Simulates switching away and back without answering the location prompt.
        controller.handleApplicationDidBecomeActive()

        XCTAssertEqual(controller.guidedStep, .awaiting(.location))
        XCTAssertEqual(harness.events, ["refreshServices"])
    }

    func testPromptDeniedAdvancesToNextPermission() {
        let harness = Harness()
        harness.helperAvailable = false
        let controller = harness.makeController()

        controller.startGuidedAuthorization()
        XCTAssertEqual(controller.guidedStep, .awaiting(.location))

        harness.locationAccess = .denied
        controller.reloadSnapshotAndAdvanceIfNeeded()
        XCTAssertEqual(controller.guidedStep, .awaiting(.bluetooth))
        XCTAssertEqual(harness.events, ["requestLocation", "requestBluetooth"])

        harness.bluetoothAccess = .denied
        controller.reloadSnapshotAndAdvanceIfNeeded()
        XCTAssertEqual(controller.guidedStep, .awaiting(.accessibility))
        XCTAssertEqual(harness.events, ["requestLocation", "requestBluetooth", "openAccessibilitySettings"])
    }

    func testRepeatedRefreshDoesNotSkipNewlyAwaitedStep() {
        let harness = Harness()
        harness.locationAccess = .authorized
        harness.bluetoothAccess = .denied
        harness.accessibilityGranted = false
        harness.helperAvailable = false
        let controller = harness.makeController()

        controller.startGuidedAuthorization()
        XCTAssertEqual(controller.guidedStep, .awaiting(.bluetooth))
        XCTAssertEqual(harness.events, ["openBluetoothSettings"])

        harness.bluetoothAccess = .allowed
        controller.reloadSnapshotAndAdvanceIfNeeded()
        XCTAssertEqual(controller.guidedStep, .awaiting(.accessibility))
        XCTAssertEqual(harness.events, ["openBluetoothSettings", "openAccessibilitySettings"])

        // A late refresh completion from the same activation must not skip accessibility.
        controller.reloadSnapshotAndAdvanceIfNeeded()
        controller.handleApplicationDidBecomeActive()
        XCTAssertEqual(controller.guidedStep, .awaiting(.accessibility))
        XCTAssertFalse(harness.events.contains("enablePrivilegedHelper"))
    }

    func testCancelGuidedAuthorizationReturnsToIdle() {
        let harness = Harness()
        harness.helperAvailable = true
        let controller = harness.makeController()

        controller.startGuidedAuthorization()
        XCTAssertEqual(controller.guidedStep, .awaiting(.location))
        controller.cancelGuidedAuthorization()
        XCTAssertEqual(controller.guidedStep, .idle)
        XCTAssertFalse(controller.isGuiding)

        harness.events.removeAll()
        controller.handleApplicationDidBecomeActive()
        XCTAssertEqual(harness.events, ["refreshServices"])
        XCTAssertEqual(controller.guidedStep, .idle)
    }

    func testLocationNotNeededWithoutGrantStillOpensSettings() {
        let harness = Harness()
        harness.locationRequestResult = .notNeeded
        let controller = harness.makeController()

        controller.startGuidedAuthorization()
        XCTAssertEqual(harness.events, ["requestLocation", "openLocationSettings"])
        XCTAssertEqual(controller.guidedStep, .awaiting(.location))
    }

    func testGrantedHelperRowOffersRemovalInsteadOfPause() async {
        let harness = Harness()
        harness.locationAccess = .authorized
        harness.bluetoothAccess = .allowed
        harness.accessibilityGranted = true
        harness.helperAvailable = true
        harness.helperEnabled = true
        harness.helperReady = true
        harness.helperStatus = .enabled
        let controller = harness.makeController()
        XCTAssertTrue(controller.snapshot.allGranted)

        controller.performAction(for: .location)
        controller.performAction(for: .bluetooth)
        controller.performAction(for: .accessibility)
        controller.performAction(for: .privilegedHelper)

        XCTAssertEqual(
            harness.events,
            [
                "openLocationSettings",
                "openBluetoothSettings",
                "openAccessibilitySettings"
            ]
        )
        XCTAssertTrue(harness.helperEnabled)
        XCTAssertEqual(controller.snapshot.privilegedHelper, .granted)
        XCTAssertEqual(controller.snapshot.grantedCount, 4)
        XCTAssertTrue(controller.snapshot.privilegedHelperRegistered)

        XCTAssertTrue(controller.snapshot.privilegedHelperRegistered)
        let removed = await controller.removePrivilegedHelper()
        XCTAssertTrue(removed)
        XCTAssertEqual(harness.events.last, "removePrivilegedHelper")
        XCTAssertFalse(harness.helperEnabled)
        XCTAssertEqual(controller.snapshot.privilegedHelper, .notDetermined)
        XCTAssertFalse(controller.snapshot.privilegedHelperRegistered)
    }

    func testHelperRemovalShortcutIsHiddenWithoutSystemRegistration() {
        let harness = Harness()
        harness.helperAvailable = true
        let controller = harness.makeController()

        XCTAssertFalse(controller.snapshot.privilegedHelperRegistered)
    }

    func testRemovalConfirmationListsOnlyEnabledDependentFeatures() {
        let harness = Harness()
        harness.enabledFeatures = [.lowPowerModeControl, .legacyChargeLimit]
        let controller = harness.makeController()

        XCTAssertEqual(
            controller.enabledHelperDependentFeatures(),
            [.lowPowerModeControl, .legacyChargeLimit]
        )
        XCTAssertEqual(
            controller.helperDependentFeatures,
            [.lowPowerModeControl, .legacyChargeLimit]
        )
    }

    func testFailedHelperRemovalReportsFailureAndKeepsRegistration() async {
        let harness = Harness()
        harness.helperAvailable = true
        harness.helperStatus = .enabled
        harness.helperEnabled = true
        harness.removalSucceeds = false
        let controller = harness.makeController()

        let removed = await controller.removePrivilegedHelper()

        XCTAssertFalse(removed)
        XCTAssertTrue(controller.snapshot.privilegedHelperRegistered)
        XCTAssertEqual(controller.snapshot.privilegedHelper, .granted)
    }

    func testLiveBackendRemovalDisablesEnabledFeaturesBeforeUnregistering() async throws {
        let name = "PermissionsOverviewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        let service = FakePrivilegedHelperService(status: .enabled)
        let helper = PrivilegedHelperManager(service: service)
        let backend = PermissionsOverviewBackend.live(
            statusStore: nil,
            helper: helper,
            settings: settings,
            legacyChargeLimit: nil
        )

        settings.controlsLowPowerMode = false
        settings.setQuickAction(.lidSleepOff, enabled: false)
        XCTAssertEqual(backend.enabledHelperDependentFeatures(), [])

        settings.controlsLowPowerMode = true
        settings.setQuickAction(.lidSleepOff, enabled: true)
        XCTAssertEqual(
            backend.enabledHelperDependentFeatures(),
            [.lowPowerModeControl, .lidSleepPrevention]
        )

        let removed = await backend.removePrivilegedHelper()

        XCTAssertTrue(removed)
        XCTAssertFalse(settings.controlsLowPowerMode)
        XCTAssertFalse(settings.isQuickActionEnabled(.lidSleepOff))
        XCTAssertEqual(service.recoveryUnregisterCallCount, 1)
    }
}
