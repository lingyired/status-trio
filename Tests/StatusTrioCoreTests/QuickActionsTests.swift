import AppKit
import Combine
import SwiftUI
import XCTest
@testable import StatusTrioCore

// MARK: - Fakes

private final class QuickActionsSystemAssertion: SystemSleepAsserting {
    var acquireResult = true
    private(set) var acquireCount = 0
    private(set) var releaseCount = 0
    private(set) var isHeld = false

    func acquire() -> Bool {
        acquireCount += 1
        if acquireResult { isHeld = true }
        return acquireResult
    }

    func release() {
        guard isHeld else { return }
        isHeld = false
        releaseCount += 1
    }
}

private final class QuickActionsDisplayAssertion: DisplaySleepAsserting {
    func acquire() -> Bool { true }
    func release() {}
}

private final class QuickActionsDisableSleepClient: DisableSleepClienting, @unchecked Sendable {
    var disableSleep = false
    var version = 3

    func protocolVersion() async throws -> Int { version }
    func readDisableSleep() async throws -> Bool { disableSleep }
    func setDisableSleep(_ enabled: Bool) async throws -> Bool {
        disableSleep = enabled
        return enabled
    }
}

private final class QuickActionsHelperReadiness: HelperReadinessProviding {
    let isReady: Bool
    private let subject: CurrentValueSubject<Bool, Never>
    private let recovery = PassthroughSubject<Void, Never>()

    var readinessPublisher: AnyPublisher<Bool, Never> { subject.eraseToAnyPublisher() }
    var recoveryProbePublisher: AnyPublisher<Void, Never> { recovery.eraseToAnyPublisher() }

    init(isReady: Bool) {
        self.isReady = isReady
        subject = CurrentValueSubject(isReady)
    }

    func setBackgroundRecoveryNeeded(_ needed: Bool) {}
    func refreshStatus() {}
}

private final class QuickActionsOwnership: SleepOwnershipStoring {
    var ownsDisableSleep = false
}

final class QuickActionsLowPowerClient: LowPowerModeClienting, @unchecked Sendable {
    func readLowPowerMode() async throws -> Bool { false }
    func setLowPowerMode(_ enabled: Bool) async throws -> Bool { enabled }
}

final class QuickActionsHighPowerClient: HighPowerModeClienting, @unchecked Sendable {
    var version = 3
    var supported = true
    var highPowerMode = false

    func protocolVersion() async throws -> Int { version }
    func highPowerModeSupported() async throws -> Bool { supported }
    func readHighPowerMode() async throws -> Bool { highPowerMode }
    func setHighPowerMode(_ enabled: Bool) async throws -> Bool {
        highPowerMode = enabled
        return enabled
    }
    func canReadLowPowerMode() async -> Bool { true }
}

// MARK: - Configuration and migration

@MainActor
final class QuickActionsConfigurationTests: XCTestCase {
    private func makeSuite() -> (defaults: UserDefaults, name: String) {
        let name = "StatusTrioCoreTests.QuickActions.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            fatalError("could not create isolated user defaults suite")
        }
        defaults.removeTestSuite(named: name)
        addTeardownBlock { TestUserDefaults.removeSuite(named: name) }
        return (defaults, name)
    }

    func testFreshInstallEnablesTheFourDefaultsButListsTheWholeCatalog() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(store.quickActionIDs, QuickActionID.defaultEnabledOrder)
        XCTAssertEqual(store.quickActionOrder, QuickActionID.catalogOrder)
        XCTAssertFalse(store.isQuickActionEnabled(.keepSystemAwake))
        XCTAssertEqual(
            suite.defaults.stringArray(forKey: SettingsStore.quickActionIDsDefaultsKey),
            QuickActionID.defaultEnabledOrder.map(\.rawValue)
        )
        XCTAssertEqual(
            suite.defaults.stringArray(forKey: SettingsStore.quickActionOrderDefaultsKey),
            QuickActionID.catalogOrder.map(\.rawValue)
        )
        XCTAssertEqual(
            suite.defaults.integer(forKey: SettingsStore.quickActionConfigurationVersionDefaultsKey),
            SettingsStore.quickActionConfigurationVersion
        )
    }

    func testMigrationHonoursLegacyVisibilitySwitches() {
        let suite = makeSuite()
        suite.defaults.set(false, forKey: SettingsStore.showsKeepScreenButtonDefaultsKey)
        suite.defaults.set(true, forKey: SettingsStore.showsLidSleepButtonDefaultsKey)
        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertFalse(store.isQuickActionEnabled(.keepScreenAwake))
        XCTAssertTrue(store.isQuickActionEnabled(.lidSleepOff))
        XCTAssertFalse(store.isQuickActionEnabled(.keepSystemAwake))
        XCTAssertTrue(store.isQuickActionEnabled(.lowPowerMode))
        XCTAssertTrue(store.isQuickActionEnabled(.highPowerMode))
        // The migrated list is persisted, so the legacy keys are not consulted
        // again on the next launch.
        XCTAssertEqual(
            suite.defaults.stringArray(forKey: SettingsStore.quickActionIDsDefaultsKey),
            store.quickActionIDs.map(\.rawValue)
        )
    }

    func testStoredListWinsAndSanitizesUnknownAndDuplicates() {
        let suite = makeSuite()
        suite.defaults.set(
            ["highPowerMode", "removedAction", "lowPowerMode", "highPowerMode"],
            forKey: SettingsStore.quickActionIDsDefaultsKey
        )
        // A legacy "off" switch must not remove an action from a stored list.
        suite.defaults.set(false, forKey: SettingsStore.showsKeepScreenButtonDefaultsKey)
        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(store.quickActionIDs, [.highPowerMode, .lowPowerMode])
        XCTAssertEqual(store.quickActionOrder.prefix(2), [.highPowerMode, .lowPowerMode])
        XCTAssertEqual(Set(store.quickActionOrder), Set(QuickActionID.catalogOrder))
        XCTAssertEqual(
            suite.defaults.stringArray(forKey: SettingsStore.quickActionIDsDefaultsKey),
            ["highPowerMode", "lowPowerMode"]
        )
        XCTAssertEqual(
            suite.defaults.stringArray(forKey: SettingsStore.quickActionOrderDefaultsKey),
            store.quickActionOrder.map(\.rawValue)
        )
    }

    func testVersionOneEnabledListMigratesIntoTheSingleOrder() {
        let suite = makeSuite()
        suite.defaults.set(["highPowerMode", "keepScreenAwake"], forKey: SettingsStore.quickActionIDsDefaultsKey)
        let store = SettingsStore(defaults: suite.defaults)

        XCTAssertEqual(store.quickActionIDs, [.highPowerMode, .keepScreenAwake])
        XCTAssertEqual(store.quickActionOrder.prefix(2), [.highPowerMode, .keepScreenAwake])
        XCTAssertEqual(Set(store.quickActionOrder), Set(QuickActionID.catalogOrder))
        XCTAssertEqual(
            suite.defaults.integer(forKey: SettingsStore.quickActionConfigurationVersionDefaultsKey),
            SettingsStore.quickActionConfigurationVersion
        )
    }

    func testEmptyStoredListStaysEmpty() {
        let suite = makeSuite()
        suite.defaults.set([String](), forKey: SettingsStore.quickActionIDsDefaultsKey)
        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(store.quickActionIDs.isEmpty)
    }

    func testLegacyBridgePropertiesReadAndWriteTheList() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)

        store.showsKeepScreenButton = false
        store.showsLidSleepButton = false
        XCTAssertFalse(store.isQuickActionEnabled(.keepScreenAwake))
        XCTAssertFalse(store.isQuickActionEnabled(.lidSleepOff))
        XCTAssertFalse(store.showsKeepScreenButton)
        XCTAssertFalse(store.showsLidSleepButton)

        store.showsKeepScreenButton = true
        XCTAssertTrue(store.isQuickActionEnabled(.keepScreenAwake))
        XCTAssertEqual(store.quickActionIDs.first, .keepScreenAwake)
        XCTAssertEqual(
            suite.defaults.stringArray(forKey: SettingsStore.quickActionIDsDefaultsKey),
            store.quickActionIDs.map(\.rawValue)
        )
    }

    func testUncheckingKeepsItsPlaceAndRecheckingRestoresIt() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)

        store.setQuickAction(.keepScreenAwake, enabled: false)
        XCTAssertEqual(
            store.quickActionIDs,
            [.lidSleepOff, .lowPowerMode, .highPowerMode]
        )
        // The single list keeps every action in place, checked or not.
        XCTAssertEqual(store.quickActionOrder, QuickActionID.catalogOrder)

        store.setQuickAction(.keepScreenAwake, enabled: true)
        XCTAssertEqual(store.quickActionIDs, QuickActionID.defaultEnabledOrder)
        XCTAssertEqual(store.quickActionOrder, QuickActionID.catalogOrder)
    }

    func testCleanScreenIsOptionalAndOffByDefault() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(QuickActionID.optionalOrder.contains(.cleanScreen))
        XCTAssertFalse(QuickActionID.defaultEnabledOrder.contains(.cleanScreen))
        XCTAssertFalse(store.quickActionIDs.contains(.cleanScreen))
        store.setQuickAction(.cleanScreen, enabled: true)
        XCTAssertTrue(store.quickActionIDs.contains(.cleanScreen))
    }

    func testCleanKeyboardIsOptionalAndOffByDefault() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertTrue(QuickActionID.optionalOrder.contains(.cleanKeyboard))
        XCTAssertFalse(QuickActionID.defaultEnabledOrder.contains(.cleanKeyboard))
        XCTAssertFalse(store.quickActionIDs.contains(.cleanKeyboard))
        store.setQuickAction(.cleanKeyboard, enabled: true)
        XCTAssertTrue(store.quickActionIDs.contains(.cleanKeyboard))
        XCTAssertEqual(QuickActionID.cleanKeyboard.interaction, .instantToggle)
        XCTAssertEqual(QuickActionID.cleanKeyboard.symbolName, "keyboard")
    }

    func testReorderingMovesTheWholeListAndKeepsTheEnabledSubsetInOrder() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)
        store.moveQuickActions(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(
            store.quickActionOrder,
            [
                .keepSystemAwake, .lidSleepOff, .keepScreenAwake, .lowPowerMode,
                .highPowerMode, .appearanceMode, .nightShift, .lockScreen, .screenSaver,
                .cleanScreen, .cleanKeyboard
            ]
        )
        XCTAssertEqual(
            store.quickActionIDs,
            [.lidSleepOff, .keepScreenAwake, .lowPowerMode, .highPowerMode]
        )

        let reloaded = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reloaded.quickActionOrder, store.quickActionOrder)
        XCTAssertEqual(reloaded.quickActionIDs, store.quickActionIDs)
    }

    func testReorderingWithUncheckedActionsKeepsThemInTheList() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)
        store.setQuickAction(.lidSleepOff, enabled: false)

        store.moveQuickActions(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        XCTAssertEqual(
            Array(store.quickActionOrder.prefix(3)),
            [.keepSystemAwake, .keepScreenAwake, .lidSleepOff]
        )
        XCTAssertEqual(store.quickActionIDs, [.keepScreenAwake, .lowPowerMode, .highPowerMode])
    }

    func testHidingThePanelSectionKeepsTheActionList() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)
        let original = store.quickActionIDs

        store.setPopupSection(.quickActions, enabled: false)
        XCTAssertEqual(store.quickActionIDs, original)
        XCTAssertFalse(store.enabledPopupSections.contains(.quickActions))

        store.setPopupSection(.quickActions, enabled: true)
        XCTAssertEqual(store.quickActionIDs, original)
    }

    func testSanitizerDropsUnknownValuesAndKeepsOrder() {
        XCTAssertEqual(
            QuickActionConfiguration.sanitized(["lidSleepOff", "bogus", "keepScreenAwake", "lidSleepOff"]),
            [.lidSleepOff, .keepScreenAwake]
        )
        XCTAssertEqual(QuickActionConfiguration.sanitized([]), [])
    }
}

// MARK: - Keep-system-awake controller

@MainActor
final class SleepControlSystemAwakeTests: XCTestCase {
    private func make(
        systemAssertion: QuickActionsSystemAssertion = QuickActionsSystemAssertion()
    ) -> (SleepControlController, QuickActionsSystemAssertion) {
        let control = SleepControlController(
            assertion: QuickActionsDisplayAssertion(),
            systemAssertion: systemAssertion,
            client: QuickActionsDisableSleepClient(),
            helperReadiness: QuickActionsHelperReadiness(isReady: true),
            ownership: QuickActionsOwnership()
        )
        return (control, systemAssertion)
    }

    private func battery(connected: Bool, percentage: Int = 50) -> BatteryStatus {
        BatteryStatus(
            rawPercentage: percentage,
            isPresent: true,
            isCharging: false,
            isLowPowerMode: false,
            isConnectedToPower: connected
        )
    }

    func testSystemAssertionTogglesTheSystemState() {
        let (control, assertion) = make()
        control.setSystemSleep(true)
        XCTAssertTrue(control.isPreventingSystemSleep)
        XCTAssertEqual(assertion.acquireCount, 1)
        XCTAssertTrue(assertion.isHeld)

        control.setSystemSleep(false)
        XCTAssertFalse(control.isPreventingSystemSleep)
        XCTAssertEqual(assertion.releaseCount, 1)
    }

    func testRefusedAssertionLeavesTheToggleOffAndReportsAnError() {
        let assertion = QuickActionsSystemAssertion()
        assertion.acquireResult = false
        let (control, _) = make(systemAssertion: assertion)

        control.setSystemSleep(true)
        XCTAssertFalse(control.isPreventingSystemSleep)
        XCTAssertNotNil(control.lastError)
    }

    func testFiniteTimerSetsExpiryAndFiringTurnsItOff() {
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let assertion = QuickActionsSystemAssertion()
        let control = SleepControlController(
            assertion: QuickActionsDisplayAssertion(),
            systemAssertion: assertion,
            client: QuickActionsDisableSleepClient(),
            helperReadiness: QuickActionsHelperReadiness(isReady: true),
            ownership: QuickActionsOwnership(),
            now: { fixed }
        )

        control.setSystemTimer(.oneHour)
        control.setSystemSleep(true)
        XCTAssertEqual(control.systemExpiry, fixed.addingTimeInterval(60 * 60))

        control.systemTimerFired()
        XCTAssertFalse(control.isPreventingSystemSleep)
        XCTAssertNil(control.systemExpiry)
        XCTAssertEqual(assertion.releaseCount, 1)
    }

    func testChangingTheDurationWhileRunningRestartsTheCountdown() {
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let control = SleepControlController(
            assertion: QuickActionsDisplayAssertion(),
            systemAssertion: QuickActionsSystemAssertion(),
            client: QuickActionsDisableSleepClient(),
            helperReadiness: QuickActionsHelperReadiness(isReady: true),
            ownership: QuickActionsOwnership(),
            now: { fixed }
        )
        control.setSystemSleep(true)
        control.setSystemTimer(.oneHour)
        XCTAssertEqual(control.systemExpiry, fixed.addingTimeInterval(60 * 60))

        control.setSystemTimer(.thirtyMinutes)
        XCTAssertEqual(control.systemExpiry, fixed.addingTimeInterval(30 * 60))
        XCTAssertTrue(control.isPreventingSystemSleep)
    }

    func testStopReleasesTheSystemAssertion() {
        let (control, assertion) = make()
        control.setSystemSleep(true)
        control.stop()
        XCTAssertFalse(control.isPreventingSystemSleep)
        XCTAssertEqual(assertion.releaseCount, 1)
    }

    func testBatteryPolicyDoesNotTurnSystemAwakeOff() {
        let (control, _) = make()
        control.setSystemSleep(true)
        control.updatePowerState(battery: battery(connected: false, percentage: 10))
        XCTAssertTrue(control.isPreventingSystemSleep)
    }
}

// MARK: - Tile presentation

@MainActor
final class QuickActionPresentationTests: XCTestCase {
    private var localization: Localization!

    /// Each test gets an isolated defaults suite, created on first use so the
    /// synchronous XCTest lifecycle never calls a main-actor initializer.
    private func ensureLocalization() {
        guard localization == nil else { return }
        let name = "StatusTrioCoreTests.QuickActionsPresentation.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            fatalError("could not create isolated user defaults suite")
        }
        defaults.removeTestSuite(named: name)
        addTeardownBlock { TestUserDefaults.removeSuite(named: name) }
        localization = Localization(defaults: defaults, preferredLanguages: ["en"])
    }

    private func makeSleepControl(
        now: Date = Date(),
        ownership: any SleepOwnershipStoring = QuickActionsOwnership()
    ) -> SleepControlController {
        SleepControlController(
            assertion: QuickActionsDisplayAssertion(),
            systemAssertion: QuickActionsSystemAssertion(),
            client: QuickActionsDisableSleepClient(),
            helperReadiness: QuickActionsHelperReadiness(isReady: true),
            ownership: ownership,
            now: { now }
        )
    }

    private func lowPower(isOn: Bool) -> LowPowerModeController {
        LowPowerModeController(
            client: QuickActionsLowPowerClient(),
            initialIsLowPowerMode: isOn
        )
    }

    private func makePresentation(
        action: QuickActionID,
        control: SleepControlController,
        low: LowPowerModeController,
        high: HighPowerModeController = HighPowerModeController(
            client: QuickActionsHighPowerClient(),
            platformSupported: true
        ),
        helperIsReady: Bool = true,
        controlsLowPowerMode: Bool = true,
        connected: Bool = true,
        suppressed: PowerModeSelection? = nil,
        now: Date = Date()
    ) -> QuickActionTilePresentation? {
        ensureLocalization()
        return QuickActionTilePresentation.make(
            action: action,
            control: control,
            lowPowerMode: low,
            highPowerMode: high,
            helperIsReady: helperIsReady,
            controlsLowPowerMode: controlsLowPowerMode,
            isConnectedToPower: connected,
            suppressedPowerMode: suppressed,
            appearanceController: SystemAppearanceController(
                access: QuickActionsAppearanceAccess()
            ),
            nightShiftController: NightShiftController(
                client: QuickActionsNightShiftClient()
            ),
            sessionActions: SessionActionController(
                locker: QuickActionsScreenLocker(),
                launcher: QuickActionsScreenSaverLauncher()
            ),
            localization: localization,
            now: now
        )
    }

    func testSystemAwakeTileShowsOffThenNoLimitThenRemaining() {
        let control = makeSleepControl()
        let low = lowPower(isOn: false)

        var tile = makePresentation(action: .keepSystemAwake, control: control, low: low)
        XCTAssertNotNil(tile)
        XCTAssertEqual(tile?.subtitle, "Off")
        XCTAssertFalse(tile?.isOn ?? true)

        control.setSystemSleep(true)
        tile = makePresentation(action: .keepSystemAwake, control: control, low: low)
        XCTAssertEqual(tile?.subtitle, "No limit")
        XCTAssertEqual(tile?.accessibilityValue, "No limit")

        control.setSystemTimer(.oneHour)
        tile = makePresentation(action: .keepSystemAwake, control: control, low: low)
        XCTAssertEqual(tile?.subtitle, "Remaining 1 h 0 min")
        XCTAssertTrue(tile?.showsMenuHint ?? false)
    }

    func testTimedTileShowsThePresetWhileOff() {
        let control = makeSleepControl()
        control.setDisplayTimer(.thirtyMinutes)
        let tile = makePresentation(
            action: .keepScreenAwake,
            control: control,
            low: lowPower(isOn: false)
        )
        XCTAssertEqual(tile?.subtitle, "Default 30m")
        XCTAssertFalse(tile?.isOn ?? true)
    }

    func testTimerPresetsSurviveRelaunchAndDriveTileAndMenu() throws {
        let suite = "StatusTrioCoreTests.QuickActionsPresentation.Presets.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removeTestSuite(named: suite)
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }

        let first = makeSleepControl(
            ownership: UserDefaultsSleepOwnershipStore(defaults: defaults)
        )
        first.setDisplayTimer(.oneHour)
        first.setSystemTimer(.twoHours)
        first.setLidTimer(.fourHours)
        first.stop()

        let reopened = makeSleepControl(
            ownership: UserDefaultsSleepOwnershipStore(defaults: defaults)
        )
        reopened.start()
        defer { reopened.stop() }

        let low = lowPower(isOn: false)
        XCTAssertEqual(reopened.displayTimer, .oneHour)
        XCTAssertEqual(reopened.systemTimer, .twoHours)
        XCTAssertEqual(reopened.lidTimer, .fourHours)
        XCTAssertFalse(reopened.isPreventingDisplaySleep)
        XCTAssertFalse(reopened.isPreventingSystemSleep)
        XCTAssertFalse(reopened.isPreventingLidSleep)

        XCTAssertEqual(
            makePresentation(action: .keepScreenAwake, control: reopened, low: low)?.subtitle,
            "Default 1h"
        )
        XCTAssertEqual(
            makePresentation(action: .keepSystemAwake, control: reopened, low: low)?.subtitle,
            "Default 2\u{2009}h"
        )
        XCTAssertEqual(
            makePresentation(action: .lidSleepOff, control: reopened, low: low)?.subtitle,
            "Default 4\u{2009}h"
        )

        ensureLocalization()
        let menuDurations = [
            reopened.displayTimer,
            reopened.systemTimer,
            reopened.lidTimer
        ]
        let checkedTitles = menuDurations.map { duration in
            QuickActionContextMenu.durationCommands(
                current: duration,
                localization: localization,
                onSelect: { _ in }
            )
            .filter(\.isSelected)
            .map(\.menuTitle)
        }
        XCTAssertEqual(checkedTitles, [["1 hour"], ["2 hours"], ["4 hours"]])
    }

    func testLidTileExplainsWhyItCannotAct() {
        let control = makeSleepControl()
        control.allowsLidSleepOnBattery = false
        control.updatePowerState(battery: BatteryStatus(
            rawPercentage: 40,
            isPresent: true,
            isCharging: false,
            isLowPowerMode: false,
            isConnectedToPower: false
        ))
        let tile = makePresentation(action: .lidSleepOff, control: control, low: lowPower(isOn: false))
        XCTAssertEqual(tile?.unavailableReason, .requiresPower)
        XCTAssertFalse(tile?.isEnabled ?? true)
        XCTAssertEqual(tile?.subtitle, "Needs power")
    }

    func testLowPowerTileIsHiddenWithoutAuthorization() {
        XCTAssertNil(makePresentation(
            action: .lowPowerMode,
            control: makeSleepControl(),
            low: lowPower(isOn: true),
            controlsLowPowerMode: false
        ))
    }

    func testLowPowerTileShowsTheHelperReasonAndRespectsSuppression() {
        let low = lowPower(isOn: true)
        var tile = makePresentation(
            action: .lowPowerMode,
            control: makeSleepControl(),
            low: low,
            helperIsReady: false
        )
        XCTAssertEqual(tile?.unavailableReason, .helperUnavailable)
        XCTAssertFalse(tile?.isEnabled ?? true)

        tile = makePresentation(
            action: .lowPowerMode,
            control: makeSleepControl(),
            low: low,
            suppressed: .low
        )
        XCTAssertFalse(tile?.isOn ?? true, "the replaced Low mode must not stay highlighted")

        tile = makePresentation(
            action: .lowPowerMode,
            control: makeSleepControl(),
            low: low,
            suppressed: .high
        )
        XCTAssertTrue(tile?.isOn ?? false)
        XCTAssertFalse(tile?.showsMenuHint ?? true)
    }

    func testHighPowerTileIsHiddenOnAnUnsupportedMac() async {
        let high = HighPowerModeController(
            client: QuickActionsHighPowerClient(),
            platformSupported: false
        )
        high.setEnabled(true)
        for _ in 0..<100 where !high.hasProbed { await Task.yield() }
        XCTAssertNil(makePresentation(
            action: .highPowerMode,
            control: makeSleepControl(),
            low: lowPower(isOn: false),
            high: high
        ))
    }

    func testHighPowerTileExplainsAHelperUpdate() async {
        let client = QuickActionsHighPowerClient()
        client.version = 1
        let high = HighPowerModeController(client: client, platformSupported: true)
        high.setEnabled(true)
        for _ in 0..<200 where !high.hasProbed { await Task.yield() }

        let tile = makePresentation(
            action: .highPowerMode,
            control: makeSleepControl(),
            low: lowPower(isOn: false),
            high: high
        )
        XCTAssertEqual(tile?.unavailableReason, .helperNeedsUpdate)
        XCTAssertFalse(tile?.isEnabled ?? true)
    }

    func testPanelSectionDropsWhenNoActionCanRender() async {
        let high = HighPowerModeController(
            client: QuickActionsHighPowerClient(),
            platformSupported: false
        )
        high.setEnabled(true)
        for _ in 0..<100 where !high.hasProbed { await Task.yield() }

        XCTAssertFalse(QuickActionTilePresentation.hasVisibleAction(
            actions: [.highPowerMode],
            control: makeSleepControl(),
            lowPowerMode: lowPower(isOn: false),
            highPowerMode: high,
            controlsLowPowerMode: true
        ))
        XCTAssertTrue(QuickActionTilePresentation.hasVisibleAction(
            actions: [.keepScreenAwake],
            control: makeSleepControl(),
            lowPowerMode: lowPower(isOn: false),
            highPowerMode: high,
            controlsLowPowerMode: true
        ))
        XCTAssertFalse(QuickActionTilePresentation.hasVisibleAction(
            actions: [],
            control: makeSleepControl(),
            lowPowerMode: lowPower(isOn: false),
            highPowerMode: high,
            controlsLowPowerMode: true
        ), "an emptied grid must not leave an empty panel section")
    }

    private func makeCard(
        columns: QuickActionColumns,
        tileHeight: QuickActionTileHeight = .loose,
        surface: PanelCardSurfaceStyle = .glass,
        actions: [QuickActionID] = QuickActionID.defaultOrder
    ) -> some View {
        QuickActionsCardView(
            control: makeSleepControl(),
            lowPowerMode: lowPower(isOn: false),
            highPowerMode: HighPowerModeController(
                client: QuickActionsHighPowerClient(),
                platformSupported: true
            ),
            appearance: SystemAppearanceController(access: QuickActionsAppearanceAccess()),
            nightShift: NightShiftController(client: QuickActionsNightShiftClient()),
            sessionActions: SessionActionController(
                locker: QuickActionsScreenLocker(),
                launcher: QuickActionsScreenSaverLauncher()
            ),
            actions: actions,
            columns: columns,
            tileHeight: tileHeight,
            controlsLowPowerMode: true,
            helperIsReady: true,
            isConnectedToPower: true
        )
        .padding(.horizontal, 14)
        .frame(width: 330)
        .environmentObject(localization)
        .environment(\.panelCardSurfaceStyle, surface)
        .environment(\.colorScheme, .dark)
    }

    func testGridLaysOutAsSquareTilesWithinThePanelWidth() throws {
        ensureLocalization()
        let view = makeCard(columns: .four)

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        XCTAssertEqual(size.width, 330, accuracy: 0.5, "the grid must not overflow the panel")
        // Four drawable actions (High Power is hidden without a probe + helper
        // support) fit in one four-column row, matching the hardware ring row.
        XCTAssertGreaterThan(size.height, 60)
        XCTAssertLessThan(size.height, 110)

        // Opt-in visual capture, mirroring the battery layout tests. Kept out of
        // ordinary runs so CI never writes files. The capture uses the classic
        // material branch with a matching AppKit appearance: offscreen
        // NSGlassEffectView has no window to composite against, and a mismatched
        // colorScheme would draw white text on a white cache.
        if let directory = ProcessInfo.processInfo.environment["STATUS_TRIO_QUICK_ACTIONS_SNAPSHOTS"] {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            for (scheme, appearance) in [
                (ColorScheme.light, NSAppearance.Name.aqua),
                (ColorScheme.dark, NSAppearance.Name.darkAqua)
            ] {
                let styled = QuickActionsCardView(
                    control: makeSleepControl(),
                    lowPowerMode: lowPower(isOn: true),
                    highPowerMode: HighPowerModeController(
                        client: QuickActionsHighPowerClient(),
                        platformSupported: true
                    ),
                    appearance: SystemAppearanceController(access: QuickActionsAppearanceAccess()),
                    nightShift: NightShiftController(client: QuickActionsNightShiftClient()),
                    sessionActions: SessionActionController(
                        locker: QuickActionsScreenLocker(),
                        launcher: QuickActionsScreenSaverLauncher()
                    ),
                    actions: QuickActionID.defaultOrder,
                    controlsLowPowerMode: true,
                    helperIsReady: true,
                    isConnectedToPower: true
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(width: 330)
                .environmentObject(localization)
                .environment(\.panelCardSurfaceStyle, .material)
                .environment(\.colorScheme, scheme)
                .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.96))

                let snapshotHosting = NSHostingView(rootView: styled)
                snapshotHosting.appearance = NSAppearance(named: appearance)
                snapshotHosting.frame = NSRect(origin: .zero, size: snapshotHosting.fittingSize)
                snapshotHosting.layoutSubtreeIfNeeded()
                snapshotHosting.frame = NSRect(origin: .zero, size: snapshotHosting.fittingSize)
                snapshotHosting.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(
                    snapshotHosting.bitmapImageRepForCachingDisplay(in: snapshotHosting.bounds)
                )
                snapshotHosting.cacheDisplay(in: snapshotHosting.bounds, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let name = scheme == .dark ? "quick-actions-dark.png" : "quick-actions-light.png"
                try png.write(to: url.appendingPathComponent(name))
            }
        }
    }

    /// #430: the tile's right-click menu is opened by an AppKit region so the
    /// menu is never rebuilt while it is on screen. Every menu-bearing tile
    /// must carry that region, and it must cover a real tile-sized area.
    func testMenuActionsCarryAnAppKitRightClickRegion() {
        ensureLocalization()
        let view = makeCard(
            columns: .four,
            actions: [.keepScreenAwake, .appearanceMode, .lockScreen]
        )

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()

        let regions = descendants(of: hosting).compactMap { $0 as? RightClickMenuView }
        XCTAssertEqual(regions.count, 2, "one region per menu-bearing tile")
        for region in regions {
            XCTAssertGreaterThan(region.frame.width, 20)
            XCTAssertGreaterThan(region.frame.height, 20)
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    func testGridUsesFourOrFiveColumnsAtThePanelWidth() {
        // 330 pt panel minus the summary's 14 pt leading/trailing padding.
        XCTAssertEqual(QuickActionGridLayout.columnCount(forWidth: 302, columns: .four), 4)
        XCTAssertEqual(QuickActionGridLayout.columnCount(forWidth: 302, columns: .five), 5)
        XCTAssertEqual(QuickActionGridLayout.columnCount(forWidth: 190, columns: .four), 2)
        XCTAssertEqual(QuickActionGridLayout.columnCount(forWidth: 90, columns: .four), 1)
        let fourWidth = QuickActionGridLayout.tileWidth(forWidth: 302, columns: .four)
        XCTAssertEqual(fourWidth, (302 - 18) / 4, accuracy: 0.01)
        let fiveWidth = QuickActionGridLayout.tileWidth(forWidth: 302, columns: .five)
        XCTAssertEqual(fiveWidth, (302 - 24) / 5, accuracy: 0.01)
        XCTAssertLessThan(fiveWidth, fourWidth)
    }

    func testShortActionListDrawsOneColumnPerActionAndWidensTheRow() {
        // Fewer visible actions than the configured columns: one column each,
        // so two actions at four columns split the row in half (#419).
        XCTAssertEqual(
            QuickActionGridLayout.columnCount(itemCount: 2, forWidth: 302, columns: .four),
            2
        )
        XCTAssertEqual(
            QuickActionGridLayout.columnCount(itemCount: 3, forWidth: 302, columns: .five),
            3
        )
        XCTAssertEqual(
            QuickActionGridLayout.columnCount(itemCount: 1, forWidth: 302, columns: .four),
            1
        )
        XCTAssertEqual(
            QuickActionGridLayout.equalTileWidth(forWidth: 302, columnCount: 2),
            (302 - 6) / 2,
            accuracy: 0.01,
            "two stretched tiles must split the row, leaving no blank column"
        )
        XCTAssertEqual(
            QuickActionGridLayout.equalTileWidth(forWidth: 302, columnCount: 3),
            (302 - 12) / 3,
            accuracy: 0.01
        )
        // The tile height is the normal square side, not the stretched width.
        let squareSide = QuickActionGridLayout.tileWidth(forWidth: 302, columns: .four)
        XCTAssertEqual(squareSide, (302 - 18) / 4, accuracy: 0.01)
        XCTAssertGreaterThan(
            QuickActionGridLayout.equalTileWidth(forWidth: 302, columnCount: 2),
            squareSide
        )
    }

    func testFullOrOversubscribedActionListKeepsTheConfiguredColumns() {
        // A full row, a short last row and an empty grid all keep the normal
        // columns: only the total matters, not the last row (#419).
        XCTAssertEqual(
            QuickActionGridLayout.columnCount(itemCount: 4, forWidth: 302, columns: .four),
            4
        )
        XCTAssertEqual(
            QuickActionGridLayout.columnCount(itemCount: 5, forWidth: 302, columns: .four),
            4
        )
        XCTAssertEqual(
            QuickActionGridLayout.columnCount(itemCount: 7, forWidth: 302, columns: .five),
            5
        )
        XCTAssertEqual(
            QuickActionGridLayout.columnCount(itemCount: 0, forWidth: 302, columns: .four),
            4
        )
        // A narrow panel still caps the columns to what fits.
        XCTAssertEqual(
            QuickActionGridLayout.columnCount(itemCount: 3, forWidth: 190, columns: .four),
            2
        )
    }

    func testShortActionListKeepsTheTileHeightWhileWidening() throws {
        ensureLocalization()

        func fittedHeight(_ actions: [QuickActionID]) -> CGFloat {
            let hosting = NSHostingView(rootView: makeCard(columns: .four, actions: actions))
            hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
            hosting.layoutSubtreeIfNeeded()
            return hosting.fittingSize.height
        }

        let twoActions = fittedHeight([.keepScreenAwake, .keepSystemAwake])
        let fullRow = fittedHeight(QuickActionID.defaultOrder)

        XCTAssertGreaterThan(twoActions, 40)
        // A square stretched tile would be ~302 pt tall; the row must stay one
        // normal tile high.
        XCTAssertLessThan(twoActions, 110)
        XCTAssertEqual(twoActions, fullRow, accuracy: 0.5)
    }

    func testTileHeightIsIndependentOfColumnCount() throws {
        ensureLocalization()

        func render(
            _ columns: QuickActionColumns,
            _ tileHeight: QuickActionTileHeight,
            snapshotName: String
        ) throws -> CGFloat {
            // Offscreen glass has no window to composite against, so the opt-in
            // capture uses the opaque material branch and a dark backing fill,
            // the same workaround the four-column capture uses.
            // Two visible actions keep every column count to a single row, so
            // the measured height is the tile height, not the row count.
            let styled = makeCard(
                columns: columns,
                tileHeight: tileHeight,
                surface: .material,
                actions: [.keepScreenAwake, .keepSystemAwake]
            )
                .padding(.vertical, 10)
                .background(Color(white: 0.12))
            let hosting = NSHostingView(rootView: styled)
            hosting.appearance = NSAppearance(named: .darkAqua)
            hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
            hosting.layoutSubtreeIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize

            if let directory = ProcessInfo.processInfo.environment["STATUS_TRIO_QUICK_ACTIONS_SNAPSHOTS"] {
                let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let url = URL(fileURLWithPath: directory, isDirectory: true)
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                try png.write(to: url.appendingPathComponent(snapshotName))
            }
            return size.height
        }

        let heights = [
            try render(.two, .loose, snapshotName: "quick-actions-two-columns.png"),
            try render(.three, .loose, snapshotName: "quick-actions-three-columns.png"),
            try render(.four, .loose, snapshotName: "quick-actions-four-columns.png"),
            try render(.five, .loose, snapshotName: "quick-actions-five-columns.png")
        ]
        let reference = try XCTUnwrap(heights.first)
        XCTAssertGreaterThan(reference, 0)
        for height in heights.dropFirst() {
            XCTAssertEqual(height, reference, accuracy: 0.5,
                           "the row height must not depend on the column count")
        }
    }

    func testHeightPresetsOrderFromCompactToLoose() throws {
        ensureLocalization()

        func fittedHeight(_ tileHeight: QuickActionTileHeight) -> CGFloat {
            let hosting = NSHostingView(
                rootView: makeCard(columns: .four, tileHeight: tileHeight)
            )
            hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
            hosting.layoutSubtreeIfNeeded()
            return hosting.fittingSize.height
        }

        let compact = fittedHeight(.compact)
        let standard = fittedHeight(.standard)
        let loose = fittedHeight(.loose)
        XCTAssertEqual(compact, QuickActionTileHeight.compact.points, accuracy: 0.5)
        XCTAssertEqual(standard, QuickActionTileHeight.standard.points, accuracy: 0.5)
        XCTAssertEqual(loose, QuickActionTileHeight.loose.points, accuracy: 0.5)
        XCTAssertLessThan(compact, standard)
        XCTAssertLessThan(standard, loose)
    }

    func testColumnCountSetsWidthOnly() {
        // 302 pt panel width, 6 pt gutter: two columns are widest, five
        // narrowest, and the height stays one preset in every case.
        let widths = QuickActionColumns.allCases.map {
            QuickActionGridLayout.equalTileWidth(forWidth: 302, columnCount: $0.count)
        }
        XCTAssertEqual(widths[0], 148, accuracy: 0.01)
        XCTAssertEqual(widths[1], (302 - 12) / 3, accuracy: 0.01)
        XCTAssertEqual(widths[2], (302 - 18) / 4, accuracy: 0.01)
        XCTAssertEqual(widths[3], (302 - 24) / 5, accuracy: 0.01)
        XCTAssertEqual(QuickActionColumns.allCases.map(\.count), [2, 3, 4, 5])
    }
}

// MARK: - Settings page layout

@MainActor
final class QuickActionsSettingsLayoutTests: XCTestCase {
    private func makeSuite() -> UserDefaults {
        let name = "StatusTrioCoreTests.QuickActionsSettings.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            fatalError("could not create isolated user defaults suite")
        }
        defaults.removeTestSuite(named: name)
        addTeardownBlock { TestUserDefaults.removeSuite(named: name) }
        return defaults
    }

    private func makePage() -> some View {
        let defaults = makeSuite()
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let store = SettingsStore(defaults: defaults)
        return QuickActionsSectionView(store: store)
            .environmentObject(localization)
            .environment(\.colorScheme, .light)
    }

    func testQuickActionColumnsDefaultsToFourAndReloadsStoredValue() {
        let defaults = makeSuite()
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.quickActionColumns, .four)

        store.quickActionColumns = .five
        XCTAssertEqual(SettingsStore(defaults: defaults).quickActionColumns, .five)

        defaults.set("fiveish", forKey: SettingsStore.quickActionColumnsDefaultsKey)
        XCTAssertEqual(
            SettingsStore(defaults: defaults).quickActionColumns,
            .four,
            "an unknown stored value must fall back to the shipped four-column layout"
        )
    }

    func testPageRendersTheSingleActionListAtTheSettingsWidth() throws {
        let hosting = NSHostingView(rootView: AnyView(
            makePage()
                .frame(width: 700, height: 900)
                .background(Color(nsColor: .windowBackgroundColor))
        ))
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.frame = NSRect(x: 0, y: 0, width: 700, height: 900)
        hosting.layoutSubtreeIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        if let directory = ProcessInfo.processInfo.environment["STATUS_TRIO_QUICK_ACTIONS_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try png.write(to: url.appendingPathComponent("quick-actions-settings.png"))
        }
    }
}

/// In-memory appearance bridge so presentation tests never touch SkyLight.
final class QuickActionsAppearanceAccess: SystemAppearanceAccessing {
    var isAvailable = true
    var snapshot = SystemAppearanceSnapshot(isDark: false, isAutomatic: false)

    func read() -> SystemAppearanceSnapshot? { snapshot }

    func setDark(_ dark: Bool) -> Bool {
        guard isAvailable else { return false }
        snapshot = SystemAppearanceSnapshot(isDark: dark, isAutomatic: false)
        return true
    }

    func setTheme(_ dark: Bool) -> Bool {
        guard isAvailable else { return false }
        snapshot = SystemAppearanceSnapshot(isDark: dark, isAutomatic: snapshot.isAutomatic)
        return true
    }

    func setAutomatic(_ automatic: Bool) -> Bool {
        guard isAvailable else { return false }
        snapshot = SystemAppearanceSnapshot(isDark: snapshot.isDark, isAutomatic: automatic)
        return true
    }
}

/// In-memory Night Shift client for presentation and controller tests.
@MainActor
final class QuickActionsNightShiftClient: NightShiftClienting {
    var isSupported = true
    var enabled = false
    var failWrites = false

    func readEnabled() -> Bool? { enabled }

    func setEnabled(_ enabled: Bool) -> Bool {
        guard !failWrites else { return false }
        self.enabled = enabled
        return true
    }
}


/// Test doubles for the one-shot session commands.
final class QuickActionsScreenLocker: ScreenLocking {
    var isAvailable = true
    private(set) var lockCount = 0

    func lock() -> Bool {
        lockCount += 1
        return true
    }
}

@MainActor
final class QuickActionsScreenSaverLauncher: ScreenSaverLaunching {
    var isAvailable = true
    var succeeds = true
    private(set) var startCount = 0

    func start() async -> Bool {
        startCount += 1
        return succeeds
    }
}
