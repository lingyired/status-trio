import AppKit
import Carbon
import XCTest
@testable import StatusTrioCore

@MainActor
private final class RecordingKeyboardFilter: KeyboardEventFiltering {
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var lastEvents: [CGEventType] = []
    private(set) var lastFiltering = false
    private(set) var receive: ((CGEventType, CGEvent) -> Bool)?
    private(set) var interrupted: (() -> Void)?
    var startResult = true

    func start(
        events: [CGEventType],
        filtering: Bool = false,
        interrupted: @escaping () -> Void,
        receive: @escaping (CGEventType, CGEvent) -> Bool
    ) -> Bool {
        startCount += 1
        lastEvents = events
        lastFiltering = filtering
        self.interrupted = interrupted
        self.receive = receive
        return startResult
    }

    func stop() {
        stopCount += 1
        receive = nil
        interrupted = nil
    }

    func send(_ type: CGEventType, _ event: CGEvent) -> Bool {
        receive?(type, event) ?? false
    }
}

@MainActor
private final class RecordingCleaningScreen: CleaningScreenControlling {
    private(set) var showCount = 0
    private(set) var hideCount = 0
    private(set) var keyboardCleaningUpdates: [Bool] = []
    private(set) var isShown = false
    var showResult = true

    func show(
        localization: Localization,
        keyboardCleaningActive: Bool,
        onExit: @escaping () -> Void
    ) -> Bool {
        showCount += 1
        isShown = showResult
        return showResult
    }

    func updateKeyboardCleaning(_ isActive: Bool) {
        keyboardCleaningUpdates.append(isActive)
    }

    func updateDisplay() {}

    func hide() {
        hideCount += 1
        isShown = false
    }
}

@MainActor
private final class RecordingKeyboardHint: CleaningKeyboardHinting {
    private(set) var shownTexts: [String] = []
    private(set) var hideCount = 0

    func show(text: String) {
        shownTexts.append(text)
    }

    func hide() {
        hideCount += 1
    }
}

@MainActor
final class PersonalQuickActionsTests: XCTestCase {
    private struct Harness {
        let actions: PersonalActions
        let keyboard: RecordingKeyboardFilter
        let screen: RecordingCleaningScreen
        let hint: RecordingKeyboardHint
        let localization: Localization
    }

    private func makeHarness() throws -> Harness {
        let name = "StatusTrioCoreTests.PersonalQuickActions.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { TestUserDefaults.removeSuite(named: name) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["zh-Hans"])
        let keyboard = RecordingKeyboardFilter()
        let screen = RecordingCleaningScreen()
        let hint = RecordingKeyboardHint()
        let actions = PersonalActions(
            screen: screen,
            keyboard: keyboard,
            keyboardHint: hint,
            permissionProvider: { true }
        )
        return Harness(
            actions: actions,
            keyboard: keyboard,
            screen: screen,
            hint: hint,
            localization: localization
        )
    }

    private func keyEvent(
        keyCode: CGKeyCode = CGKeyCode(kVK_Return),
        flags: CGEventFlags = [],
        isRepeat: Bool = false
    ) throws -> CGEvent {
        let event = try XCTUnwrap(
            CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true)
        )
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        return event
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    func testCleaningScreenExitRequiresReturnAndAllFourModifiers() throws {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Return), keyDown: true))
        event.flags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        XCTAssertTrue(ScreenExitHotKey.isExitKey(event))

        event.flags.remove(.maskControl)
        XCTAssertFalse(ScreenExitHotKey.isExitKey(event))

        event.flags.insert(.maskControl)
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(kVK_Escape))
        XCTAssertFalse(ScreenExitHotKey.isExitKey(event))
    }

    func testCleaningScreenHintFollowsKeyboardCleaningState() throws {
        let name = "StatusTrioCoreTests.CleaningScreen.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { TestUserDefaults.removeSuite(named: name) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["zh-Hans"])
        var view = CleaningScreenView(localization: localization, keyboardCleaningActive: false, exit: {})

        XCTAssertEqual(view.shortcutHint, "按 ⌘W 退出")

        view.keyboardCleaningActive = true
        XCTAssertEqual(view.shortcutHint, "键盘清洁已开启，按 ⌃⌥⇧⌘ + Return 退出清洁")

        view.keyboardCleaningActive = false
        XCTAssertEqual(view.shortcutHint, "按 ⌘W 退出")
    }

    func testKeyboardCleaningWithoutAccessibilityStaysClickableAndSaysSo() throws {
        let name = "StatusTrioCoreTests.KeyboardPermission.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { TestUserDefaults.removeSuite(named: name) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["zh-Hans"])

        let presentation = QuickActionTilePresentation.permissionNeeded(
            action: .cleanKeyboard, localization: localization
        )
        XCTAssertEqual(presentation.subtitle, "需授权")
        XCTAssertEqual(presentation.accessibilityValue, "需授权")
        // Still clickable: the click is what raises the prompt.
        XCTAssertTrue(presentation.isEnabled)
        XCTAssertNil(presentation.unavailableReason)
        XCTAssertFalse(presentation.isOn)
    }

    func testKeyboardHintSitsCenteredBelowTheMenuBar() {
        let size = CGSize(width: 300, height: 30)
        XCTAssertEqual(
            CleaningKeyboardHint.frame(
                for: size,
                in: CGRect(x: 0, y: 0, width: 1440, height: 875)
            ),
            CGRect(x: 570, y: 833, width: 300, height: 30)
        )
        // A second display keeps its own origin: the notice centers on that
        // screen's usable area, not the main one.
        XCTAssertEqual(
            CleaningKeyboardHint.frame(
                for: size,
                in: CGRect(x: -1920, y: 0, width: 1920, height: 1080)
            ),
            CGRect(x: -1110, y: 1038, width: 300, height: 30)
        )
    }

    func testKeyboardCleaningSwallowsNormalKeysAndIncompleteHotKey() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        XCTAssertEqual(harness.keyboard.startCount, 1)
        XCTAssertEqual(harness.keyboard.lastEvents, [.keyDown, .keyUp, .flagsChanged])
        XCTAssertTrue(harness.keyboard.lastFiltering)

        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(keyCode: CGKeyCode(kVK_ANSI_A))
        ))
        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(flags: [.maskCommand, .maskAlternate, .maskShift])
        ))
        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(flags: .shortcutModifiers, isRepeat: true)
        ))

        drainMainQueue()

        XCTAssertEqual(harness.keyboard.stopCount, 0)
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        XCTAssertTrue(harness.hint.shownTexts.contains { $0.contains(ScreenExitHotKey.label) })
    }

    func testKeyboardCleaningHotKeyDefersStopAndIsIdempotent() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(flags: .shortcutModifiers)
        ))
        XCTAssertEqual(harness.keyboard.stopCount, 0)

        drainMainQueue()

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertEqual(harness.hint.hideCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))

        harness.actions.stopKeyboardCleaning()
        XCTAssertEqual(harness.keyboard.stopCount, 1)
    }

    func testCombinedCleaningHotKeyEndsBothOnce() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanScreen, localization: harness.localization)
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertTrue(harness.screen.isShown)
        XCTAssertTrue(harness.actions.isOn(.cleanScreen))
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))

        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(flags: .shortcutModifiers)
        ))
        XCTAssertEqual(harness.keyboard.stopCount, 0)
        XCTAssertEqual(harness.screen.hideCount, 0)

        drainMainQueue()

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertEqual(harness.screen.hideCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))
        XCTAssertFalse(harness.actions.isOn(.cleanScreen))
    }

    func testPanelCloseStopsOnlyKeyboardCleaningOnce() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanScreen, localization: harness.localization)
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        harness.actions.stopKeyboardCleaning()

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertEqual(harness.hint.hideCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))
        XCTAssertTrue(harness.actions.isOn(.cleanScreen))
        XCTAssertEqual(harness.screen.hideCount, 0)
        XCTAssertEqual(harness.screen.keyboardCleaningUpdates.last, false)

        harness.actions.stopKeyboardCleaning()
        XCTAssertEqual(harness.keyboard.stopCount, 1)
    }

    func testQuickActionsDisappearingStopsKeyboardCleaning() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        harness.actions.quickActionsDidDisappear()

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))
    }

    func testRemovingKeyboardTileStopsKeyboardCleaning() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanScreen, localization: harness.localization)
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        harness.actions.quickActionsVisibilityChanged([.cleanScreen])

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))
        XCTAssertTrue(harness.actions.isOn(.cleanScreen))
        XCTAssertEqual(harness.screen.hideCount, 0)

        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)
        harness.actions.quickActionsVisibilityChanged([.cleanScreen, .cleanKeyboard])

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
    }

    func testTerminationStopsKeyboardCleaningOnce() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        NotificationCenter.default.post(
            name: NSApplication.willTerminateNotification,
            object: nil
        )
        NotificationCenter.default.post(
            name: NSApplication.willTerminateNotification,
            object: nil
        )

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertEqual(harness.hint.hideCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))
    }

    func testStaleHintAndExitCallbacksDoNotAffectRestartedCleaning() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(keyCode: CGKeyCode(kVK_ANSI_A))
        ))
        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(flags: .shortcutModifiers)
        ))

        harness.actions.stopKeyboardCleaning()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)
        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertEqual(harness.keyboard.startCount, 2)

        drainMainQueue()

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        XCTAssertTrue(harness.hint.shownTexts.isEmpty)
    }
}
