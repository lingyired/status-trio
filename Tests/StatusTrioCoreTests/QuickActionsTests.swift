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

private final class QuickActionsLowPowerClient: LowPowerModeClienting, @unchecked Sendable {
    func readLowPowerMode() async throws -> Bool { false }
    func setLowPowerMode(_ enabled: Bool) async throws -> Bool { enabled }
}

private final class QuickActionsHighPowerClient: HighPowerModeClienting, @unchecked Sendable {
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

    func testFreshInstallShowsAllFiveInDefaultOrder() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(store.quickActionIDs, QuickActionID.defaultOrder)
        XCTAssertEqual(
            suite.defaults.stringArray(forKey: SettingsStore.quickActionIDsDefaultsKey),
            QuickActionID.defaultOrder.map(\.rawValue)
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
        XCTAssertTrue(store.isQuickActionEnabled(.keepSystemAwake))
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
        XCTAssertEqual(
            suite.defaults.stringArray(forKey: SettingsStore.quickActionIDsDefaultsKey),
            ["highPowerMode", "lowPowerMode"]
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

    func testAddingAnActionInsertsItAtItsDefaultOrderPosition() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)
        store.setQuickAction(.keepSystemAwake, enabled: false)
        XCTAssertEqual(
            store.quickActionIDs,
            [.keepScreenAwake, .lidSleepOff, .lowPowerMode, .highPowerMode]
        )

        store.setQuickAction(.keepSystemAwake, enabled: true)
        XCTAssertEqual(store.quickActionIDs, QuickActionID.defaultOrder)

        store.setQuickAction(.lowPowerMode, enabled: false)
        store.setQuickAction(.lowPowerMode, enabled: true)
        XCTAssertEqual(store.quickActionIDs, QuickActionID.defaultOrder)
    }

    func testReorderingPersistsAcrossStoreInstances() {
        let suite = makeSuite()
        let store = SettingsStore(defaults: suite.defaults)
        store.moveQuickActions(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(
            store.quickActionIDs,
            [.keepSystemAwake, .lidSleepOff, .keepScreenAwake, .lowPowerMode, .highPowerMode]
        )

        let reloaded = SettingsStore(defaults: suite.defaults)
        XCTAssertEqual(reloaded.quickActionIDs, store.quickActionIDs)
        XCTAssertEqual(reloaded.availableQuickActions(in: .keepAwake), [])
        XCTAssertEqual(reloaded.availableQuickActions(in: .powerMode), [])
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


@MainActor
final class QuickActionShortcutCatalogTests: XCTestCase {
    func testSystemShortcutActionsAreInTheLibraryButNotEnabledByDefault() {
        XCTAssertEqual(
            QuickActionID.shortcutActions,
            [.appearanceMode, .nightShift, .focusMode]
        )
        XCTAssertEqual(
            QuickActionCategory.system.actions,
            [.appearanceMode, .nightShift, .focusMode]
        )
        XCTAssertFalse(QuickActionID.defaultOrder.contains(.appearanceMode))
        XCTAssertFalse(QuickActionID.defaultOrder.contains(.nightShift))
        XCTAssertFalse(QuickActionID.defaultOrder.contains(.focusMode))
    }

    func testNightShiftShortcutRequiresMacOS133OrLater() {
        XCTAssertFalse(QuickActionShortcutSupport.isSupported(
            .nightShift,
            osVersion: OperatingSystemVersion(majorVersion: 13, minorVersion: 2, patchVersion: 0)
        ))
        XCTAssertTrue(QuickActionShortcutSupport.isSupported(
            .nightShift,
            osVersion: OperatingSystemVersion(majorVersion: 13, minorVersion: 3, patchVersion: 0)
        ))
        XCTAssertTrue(QuickActionShortcutSupport.isSupported(
            .appearanceMode,
            osVersion: OperatingSystemVersion(majorVersion: 13, minorVersion: 0, patchVersion: 0)
        ))
        XCTAssertTrue(QuickActionShortcutSupport.isSupported(
            .focusMode,
            osVersion: OperatingSystemVersion(majorVersion: 13, minorVersion: 0, patchVersion: 0)
        ))
    }

    func testSystemShortcutNamesAreStableAndUnique() {
        let names = QuickActionID.shortcutActions.compactMap(\.shortcutName)
        XCTAssertEqual(names, [
            "Status Trio Appearance",
            "Status Trio Night Shift",
            "Status Trio Focus"
        ])
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testSystemShortcutTileExplainsWhenItsShortcutIsMissing() {
        let suiteName = "StatusTrioCoreTests.QuickActionShortcutCatalog"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let control = SleepControlController(
            assertion: QuickActionsDisplayAssertion(),
            systemAssertion: QuickActionsSystemAssertion(),
            client: QuickActionsDisableSleepClient(),
            helperReadiness: QuickActionsHelperReadiness(isReady: true),
            ownership: QuickActionsOwnership()
        )
        let tile = QuickActionTilePresentation.make(
            action: .nightShift,
            control: control,
            lowPowerMode: LowPowerModeController(
                client: QuickActionsLowPowerClient(),
                initialIsLowPowerMode: false
            ),
            highPowerMode: HighPowerModeController(
                client: QuickActionsHighPowerClient(),
                platformSupported: false
            ),
            helperIsReady: true,
            controlsLowPowerMode: true,
            isConnectedToPower: true,
            suppressedPowerMode: nil,
            localization: localization,
            now: Date(),
            shortcutStatus: .missing
        )
        XCTAssertEqual(tile?.subtitle, "Create Shortcut")
        XCTAssertTrue(tile?.showsMenuHint ?? false)
        XCTAssertFalse(tile?.isOn ?? true)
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

    private func makeSleepControl(now: Date = Date()) -> SleepControlController {
        SleepControlController(
            assertion: QuickActionsDisplayAssertion(),
            systemAssertion: QuickActionsSystemAssertion(),
            client: QuickActionsDisableSleepClient(),
            helperReadiness: QuickActionsHelperReadiness(isReady: true),
            ownership: QuickActionsOwnership(),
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

    func testGridLaysOutAsSquareTilesWithinThePanelWidth() throws {
        ensureLocalization()
        let control = makeSleepControl()
        let view = QuickActionsCardView(
            control: control,
            lowPowerMode: lowPower(isOn: false),
            highPowerMode: HighPowerModeController(
                client: QuickActionsHighPowerClient(),
                platformSupported: true
            ),
            actions: QuickActionID.defaultOrder,
            controlsLowPowerMode: true,
            helperIsReady: true,
            isConnectedToPower: true
        )
        .padding(.horizontal, 14)
        .frame(width: 330)
        .environmentObject(localization)
        .environment(\.panelCardSurfaceStyle, .glass)
        .environment(\.colorScheme, .dark)

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        XCTAssertEqual(size.width, 330, accuracy: 0.5, "the grid must not overflow the panel")
        // Four drawable actions (High Power is hidden without a probe + helper
        // support) make two square rows plus the 8 pt grid spacing.
        XCTAssertGreaterThan(size.height, 190)
        XCTAssertLessThan(size.height, 260)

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
                    control: control,
                    lowPowerMode: lowPower(isOn: true),
                    highPowerMode: HighPowerModeController(
                        client: QuickActionsHighPowerClient(),
                        platformSupported: true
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

    func testGridUsesThreeColumnsAtThePanelWidth() {
        // 330 pt panel minus the summary's 14 pt leading/trailing padding.
        XCTAssertEqual(QuickActionGridLayout.columnCount(forWidth: 302), 3)
        XCTAssertEqual(QuickActionGridLayout.columnCount(forWidth: 190), 2)
        XCTAssertEqual(QuickActionGridLayout.columnCount(forWidth: 90), 1)
        let tileWidth = QuickActionGridLayout.tileWidth(forWidth: 302)
        XCTAssertEqual(tileWidth, (302 - 16) / 3, accuracy: 0.01)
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
        let control = SleepControlController(
            assertion: QuickActionsDisplayAssertion(),
            systemAssertion: QuickActionsSystemAssertion(),
            client: QuickActionsDisableSleepClient(),
            helperReadiness: QuickActionsHelperReadiness(isReady: true),
            ownership: QuickActionsOwnership()
        )
        return QuickActionsSectionView(
            store: store,
            sleepControl: control,
            lowPowerMode: LowPowerModeController(
                client: QuickActionsLowPowerClient(),
                initialIsLowPowerMode: false
            ),
            highPowerMode: HighPowerModeController(
                client: QuickActionsHighPowerClient(),
                platformSupported: true
            )
        )
        .environmentObject(localization)
        .environment(\.colorScheme, .light)
    }

    func testPageRendersEnabledListAndLibraryAtTheSettingsWidth() throws {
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
