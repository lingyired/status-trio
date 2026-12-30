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
    private(set) var shown: [(text: String, sticky: Bool)] = []
    private(set) var hideCount = 0

    var shownTexts: [String] { shown.map(\.text) }

    func show(text: String, sticky: Bool) {
        shown.append((text, sticky))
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

    private func makeHarness(
        permissionProvider: @escaping () -> Bool = { true },
        escapeHoldDuration: Duration = KeyboardCleaningExit.holdDuration
    ) throws -> Harness {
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
            permissionProvider: permissionProvider,
            escapeHoldDuration: escapeHoldDuration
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
        isRepeat: Bool = false,
        keyDown: Bool = true
    ) throws -> CGEvent {
        let event = try XCTUnwrap(
            CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown)
        )
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        return event
    }

    /// A function-row key (brightness, volume, playback, Mission Control…)
    /// arrives as `NX_SYSDEFINED` with subtype 8, not as an ordinary key event.
    private func systemDefinedEvent(subtype: Int16 = 8, keyType: Int32 = 2) throws -> CGEvent {
        let data1 = (Int(keyType) << 16) | (0xA << 8)
        let nsEvent = try XCTUnwrap(NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: subtype,
            data1: data1,
            data2: -1
        ))
        return try XCTUnwrap(nsEvent.cgEvent)
    }

    private func pointerEvent(_ type: CGEventType) throws -> CGEvent {
        let mouseType: CGEventType
        switch type {
        case .scrollWheel:
            return try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                          wheelCount: 1, wheel1: 10, wheel2: 0, wheel3: 0))
        case .mouseMoved: mouseType = .mouseMoved
        case .leftMouseDown: mouseType = .leftMouseDown
        case .leftMouseUp: mouseType = .leftMouseUp
        case .rightMouseDown: mouseType = .rightMouseDown
        default: mouseType = .leftMouseDragged
        }
        return try XCTUnwrap(CGEvent(
            mouseEventSource: nil, mouseType: mouseType,
            mouseCursorPosition: .zero, mouseButton: .left
        ))
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    private func wait(milliseconds: Int) {
        let waited = expectation(description: "waited \(milliseconds) ms")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
            waited.fulfill()
        }
        wait(for: [waited], timeout: 2)
    }

    func testKeyboardCleaningExitRecognizesEscapeOnly() throws {
        XCTAssertTrue(KeyboardCleaningExit.isEscape(
            try keyEvent(keyCode: CGKeyCode(kVK_Escape))
        ))
        // The old four-modifier Return is now just another swallowed key.
        XCTAssertFalse(KeyboardCleaningExit.isEscape(
            try keyEvent(
                keyCode: CGKeyCode(kVK_Return),
                flags: [.maskCommand, .maskAlternate, .maskControl, .maskShift]
            )
        ))
    }

    func testCleaningScreenHintFollowsKeyboardCleaningState() throws {
        let name = "StatusTrioCoreTests.CleaningScreen.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { TestUserDefaults.removeSuite(named: name) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["zh-Hans"])
        var view = CleaningScreenView(localization: localization, keyboardCleaningActive: false, exit: {})

        XCTAssertEqual(view.shortcutHint, "按 ⌘W 退出")

        view.keyboardCleaningActive = true
        XCTAssertEqual(view.shortcutHint, "键盘清洁已开启，按住 Esc 3 秒退出清洁")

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

    func testKeyboardCleaningSwallowsNormalKeysAndChords() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        XCTAssertEqual(harness.keyboard.startCount, 1)
        XCTAssertEqual(
            harness.keyboard.lastEvents,
            [.keyDown, .keyUp, .flagsChanged, .systemDefined]
        )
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
            try keyEvent(
                flags: [.maskCommand, .maskAlternate, .maskControl, .maskShift],
                isRepeat: true
            )
        ))

        drainMainQueue()

        XCTAssertEqual(harness.keyboard.stopCount, 0)
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        XCTAssertTrue(harness.hint.shownTexts.contains { $0.contains("Esc 3 秒") })
    }

    func testHoldingEscapeForTheHoldDurationStopsCleaning() throws {
        let harness = try makeHarness(escapeHoldDuration: .milliseconds(80))
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(keyCode: CGKeyCode(kVK_Escape))
        ))
        XCTAssertEqual(harness.keyboard.stopCount, 0)

        wait(milliseconds: 150)

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertEqual(harness.hint.hideCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))

        harness.actions.stopKeyboardCleaning()
        XCTAssertEqual(harness.keyboard.stopCount, 1)
    }

    func testReleasingEscapeBeforeTheHoldCancelsExit() throws {
        let harness = try makeHarness(escapeHoldDuration: .milliseconds(120))
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(keyCode: CGKeyCode(kVK_Escape))
        ))
        // Release immediately: the hold task is already scheduled by the
        // keyDown handler, and any fixed wait here can exceed the 120 ms hold
        // on a loaded CI runner before the keyUp is sent.
        XCTAssertTrue(harness.keyboard.send(
            .keyUp,
            try keyEvent(keyCode: CGKeyCode(kVK_Escape), keyDown: false)
        ))
        wait(milliseconds: 180)

        XCTAssertEqual(harness.keyboard.stopCount, 0)
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        harness.actions.stopKeyboardCleaning()
    }

    func testHoldingEscapeEndsBothCleaningModesOnce() throws {
        let harness = try makeHarness(escapeHoldDuration: .milliseconds(80))
        harness.actions.toggle(.cleanScreen, localization: harness.localization)
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertTrue(harness.screen.isShown)
        XCTAssertTrue(harness.actions.isOn(.cleanScreen))
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))

        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(keyCode: CGKeyCode(kVK_Escape))
        ))
        XCTAssertEqual(harness.keyboard.stopCount, 0)
        XCTAssertEqual(harness.screen.hideCount, 0)

        wait(milliseconds: 150)

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertEqual(harness.screen.hideCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))
        XCTAssertFalse(harness.actions.isOn(.cleanScreen))
    }

    func testPanelDismissalKeepsBothModesUntilExplicitKeyboardToggle() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanScreen, localization: harness.localization)
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        harness.actions.quickActionsDidDisappear()
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        XCTAssertTrue(harness.hint.shown.isEmpty)
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertEqual(harness.hint.hideCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))
        XCTAssertTrue(harness.actions.isOn(.cleanScreen))
        XCTAssertEqual(harness.screen.hideCount, 0)
        XCTAssertEqual(harness.screen.keyboardCleaningUpdates.last, false)

        harness.actions.stopKeyboardCleaning()
        XCTAssertEqual(harness.keyboard.stopCount, 1)
    }

    func testPanelDismissalKeepsF8AndPlaybackBlockedUntilExplicitToggle() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        harness.actions.quickActionsDidDisappear()
        XCTAssertEqual(harness.keyboard.stopCount, 0)
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        XCTAssertTrue(try XCTUnwrap(harness.hint.shown.last).text.contains("Esc 3 秒"))
        XCTAssertTrue(harness.keyboard.send(.keyDown, try keyEvent(keyCode: CGKeyCode(kVK_F8))))
        XCTAssertTrue(harness.keyboard.send(.keyUp, try keyEvent(keyCode: CGKeyCode(kVK_F8), keyDown: false)))
        XCTAssertTrue(harness.keyboard.send(.systemDefined, try systemDefinedEvent(subtype: 8, keyType: 16)))

        harness.actions.refreshPermissions()
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)
        XCTAssertFalse(harness.keyboard.send(.systemDefined, try systemDefinedEvent(subtype: 8, keyType: 16)))
        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))
    }

    func testRevokingAccessibilityEndsCleaningWhilePanelIsClosed() throws {
        var granted = true
        let harness = try makeHarness(permissionProvider: { granted })
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)
        harness.actions.quickActionsDidDisappear()
        granted = false
        harness.actions.refreshPermissions()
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
        let harness = try makeHarness(escapeHoldDuration: .milliseconds(80))
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(keyCode: CGKeyCode(kVK_ANSI_A))
        ))
        XCTAssertTrue(harness.keyboard.send(
            .keyDown,
            try keyEvent(keyCode: CGKeyCode(kVK_Escape))
        ))

        harness.actions.stopKeyboardCleaning()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)
        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertEqual(harness.keyboard.startCount, 2)

        wait(milliseconds: 150)

        XCTAssertEqual(harness.keyboard.stopCount, 1)
        XCTAssertTrue(harness.actions.isOn(.cleanKeyboard))
        XCTAssertTrue(harness.hint.shownTexts.isEmpty)
    }

    func testKeyboardCleaningSwallowsFunctionRowSystemEventsOnly() throws {
        let harness = try makeHarness()
        harness.actions.toggle(.cleanKeyboard, localization: harness.localization)

        // Brightness (2), volume (0) and play/pause (16) all share subtype 8.
        for keyType in [Int32(2), 0, 16] {
            XCTAssertTrue(harness.keyboard.send(
                .systemDefined, try systemDefinedEvent(subtype: 8, keyType: keyType)
            ))
        }
        // Power, sleep, restart and shutdown use the same event type but must
        // keep working while the keyboard is being cleaned.
        for subtype in [Int16(1), 11, 12, 13] {
            XCTAssertFalse(harness.keyboard.send(
                .systemDefined, try systemDefinedEvent(subtype: subtype)
            ))
        }
    }

    func testKeyboardCleaningBlocksPointerOnlyWhenOptionEnabled() throws {
        var blocksPointer = false
        let harness = try makeHarness()

        harness.actions.toggle(
            .cleanKeyboard, localization: harness.localization, blocksPointer: blocksPointer
        )
        XCTAssertFalse(harness.keyboard.lastEvents.contains(.leftMouseDown))
        XCTAssertFalse(harness.keyboard.lastEvents.contains(.scrollWheel))
        XCTAssertFalse(harness.keyboard.send(.leftMouseDown, try pointerEvent(.leftMouseDown)))
        XCTAssertTrue(harness.hint.shownTexts.allSatisfy { !$0.contains("触控板") })
        harness.actions.stopKeyboardCleaning()

        blocksPointer = true
        harness.actions.toggle(
            .cleanKeyboard, localization: harness.localization, blocksPointer: blocksPointer
        )
        XCTAssertTrue(harness.keyboard.lastEvents.contains(.leftMouseDown))
        XCTAssertTrue(harness.keyboard.lastEvents.contains(.leftMouseUp))
        XCTAssertTrue(harness.keyboard.lastEvents.contains(.mouseMoved))
        XCTAssertTrue(harness.keyboard.lastEvents.contains(.scrollWheel))
        XCTAssertTrue(harness.keyboard.lastEvents.contains(.rightMouseDown))
        XCTAssertTrue(harness.keyboard.send(.leftMouseDown, try pointerEvent(.leftMouseDown)))
        XCTAssertTrue(harness.keyboard.send(.leftMouseUp, try pointerEvent(.leftMouseUp)))
        XCTAssertTrue(harness.keyboard.send(.mouseMoved, try pointerEvent(.mouseMoved)))
        XCTAssertTrue(harness.keyboard.send(.scrollWheel, try pointerEvent(.scrollWheel)))
        // The keyboard still uses the same swallowed events with the pointer
        // blocked; exit is the hold gesture, covered above.
        XCTAssertTrue(harness.keyboard.send(
            .keyDown, try keyEvent(keyCode: CGKeyCode(kVK_ANSI_A))
        ))
        harness.actions.stopKeyboardCleaning()
        XCTAssertFalse(harness.actions.isOn(.cleanKeyboard))
    }

    func testBlockedPointerHintIsStickyAndVisibleBeforeAnyKeyPress() throws {
        let harness = try makeHarness()
        harness.actions.toggle(
            .cleanKeyboard, localization: harness.localization, blocksPointer: true
        )

        let initial = try XCTUnwrap(harness.hint.shown.first)
        XCTAssertTrue(initial.sticky)
        XCTAssertTrue(initial.text.contains("触控板与鼠标已屏蔽"))
        XCTAssertTrue(initial.text.contains("Esc 3 秒"))
        harness.actions.quickActionsDidDisappear()
        XCTAssertEqual(harness.hint.shown.count, 1)

        XCTAssertTrue(harness.keyboard.send(
            .keyDown, try keyEvent(keyCode: CGKeyCode(kVK_ANSI_A))
        ))
        drainMainQueue()
        XCTAssertEqual(harness.hint.shown.count, 2)
        XCTAssertTrue(harness.hint.shown.last?.sticky ?? false)

        harness.actions.stopKeyboardCleaning()
        XCTAssertEqual(harness.hint.hideCount, 1)
    }
}
