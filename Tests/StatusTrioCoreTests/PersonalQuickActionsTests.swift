import AppKit
import Carbon
import XCTest
@testable import StatusTrioCore

@MainActor
final class PersonalQuickActionsTests: XCTestCase {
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
        XCTAssertEqual(view.shortcutHint, "键盘清洁已开启，按 ⌃⌥⇧⌘ + Return 退出屏幕清洁")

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
}
