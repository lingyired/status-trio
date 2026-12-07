import AppKit
import Carbon
import XCTest
@testable import StatusTrioCore

@MainActor
final class PersonalQuickActionsTests: XCTestCase {
    func testKeyDisplayFiltersModifiersAndLeavesMouseClicksOffByDefault() throws {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Return), keyDown: true))
        let mouseLabels = (left: "Left", right: "Right", other: "Click")
        var configuration = KeyDisplayConfiguration()
        XCTAssertNil(KeystrokeLabel.make(type: .keyDown, event: event, configuration: configuration, mouseLabels: mouseLabels))
        for (flags, symbol): (CGEventFlags, String) in [
            (.maskCommand, "⌘"), (.maskAlternate, "⌥"), (.maskControl, "⌃"), (.maskShift, "⇧"),
            ([.maskCommand, .maskShift], "⇧⌘"), ([.maskAlternate, .maskCommand], "⌥⌘")
        ] {
            event.flags = flags
            XCTAssertEqual(KeystrokeLabel.make(type: .keyDown, event: event, configuration: configuration, mouseLabels: mouseLabels), "\(symbol) ↩")
        }
        event.flags = .maskControl
        XCTAssertEqual(KeystrokeLabel.make(type: .keyDown, event: event, configuration: configuration, mouseLabels: mouseLabels), "⌃ ↩")
        configuration.mode = .command
        XCTAssertNil(KeystrokeLabel.make(type: .keyDown, event: event, configuration: configuration, mouseLabels: mouseLabels))
        event.flags = .maskCommand
        XCTAssertEqual(KeystrokeLabel.make(type: .keyDown, event: event, configuration: configuration, mouseLabels: mouseLabels), "⌘ ↩")
        XCTAssertNil(KeystrokeLabel.make(type: .leftMouseDown, event: event, configuration: configuration, mouseLabels: mouseLabels))
        configuration.showsMouse = true
        XCTAssertEqual(KeystrokeLabel.make(type: .leftMouseDown, event: event, configuration: configuration, mouseLabels: mouseLabels), "⌘ Left")
    }

    func testKeyDisplayConfigurationPersistsAndTransfersWithoutEnablingListening() throws {
        let name = "StatusTrioCoreTests.KeyDisplay.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { TestUserDefaults.removeSuite(named: name) }
        let store = SettingsStore(defaults: defaults)
        store.keyDisplayConfiguration.corner = .right
        store.keyDisplayConfiguration.duration = 3.5
        store.keyDisplayConfiguration.textColor = IconRGBA(red: 1, green: 0, blue: 0, alpha: 1)
        let previous = store.keyDisplayConfiguration
        let saved = SettingsPreferenceCatalog.snapshot(store)
        store.keyDisplayConfiguration = KeyDisplayConfiguration()
        SettingsPreferenceCatalog.apply(saved, to: store)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.keyDisplayConfiguration, previous)
        XCTAssertFalse(reloaded.quickActionIDs.contains(.keyDisplay))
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
        XCTAssertEqual(view.shortcutHint, "键盘清洁已开启，按 ⌃⌥⇧⌘ + Return 退出屏幕清洁")

        view.keyboardCleaningActive = false
        XCTAssertEqual(view.shortcutHint, "按 ⌘W 退出")
    }

    func testCameraCopiesImageInNativeAndInteroperableFormats() throws {
        let source = NSPasteboard.withUniqueName()
        let destination = NSPasteboard.withUniqueName()
        defer {
            source.releaseGlobally()
            destination.releaseGlobally()
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.setColor(.systemBlue, atX: 0, y: 0)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        source.declareTypes([.png], owner: nil)
        XCTAssertTrue(source.setData(png, forType: .png))

        let actions = PersonalActions(destination: destination)
        XCTAssertTrue(actions.readSelection(from: source))
        XCTAssertEqual(actions.message, .personalCopied)
        for type: NSPasteboard.PasteboardType in [.png, .tiff] {
            let data = try XCTUnwrap(destination.data(forType: type))
            XCTAssertEqual(NSBitmapImageRep(data: data)?.pixelsWide, 2)
        }
    }

    func testInvalidCameraDataLeavesExistingClipboardInPlace() {
        let source = NSPasteboard.withUniqueName()
        let destination = NSPasteboard.withUniqueName()
        defer {
            source.releaseGlobally()
            destination.releaseGlobally()
        }
        source.declareTypes([.png], owner: nil)
        destination.declareTypes([.string], owner: nil)
        XCTAssertTrue(source.setData(Data([1, 2, 3]), forType: .png))
        XCTAssertTrue(destination.setString("previous clipboard contents", forType: .string))

        let actions = PersonalActions(destination: destination)
        XCTAssertFalse(actions.readSelection(from: source))
        XCTAssertEqual(actions.message, .personalCaptureFailed)
        XCTAssertEqual(destination.string(forType: .string), "previous clipboard contents")
    }

    func testDockOnlyAcceptsAPlainShortClickNearThePressLocation() throws {
        let start = CGPoint(x: 100, y: 200)
        let event = try XCTUnwrap(CGEvent(
            mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: start, mouseButton: .left
        ))
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        let pressTime: UInt64 = 1_000_000_000
        event.timestamp = pressTime + 100_000_000
        XCTAssertTrue(DockMinimizer.isClickRelease(event, from: start, at: pressTime))

        event.flags = .maskCommand
        XCTAssertFalse(DockMinimizer.isClickRelease(event, from: start, at: pressTime))
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 2)
        XCTAssertFalse(DockMinimizer.isClickRelease(event, from: start, at: pressTime))
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.timestamp = pressTime + 400_000_000
        XCTAssertFalse(DockMinimizer.isClickRelease(event, from: start, at: pressTime))
        event.timestamp = pressTime + 100_000_000
        XCTAssertFalse(DockMinimizer.isClickRelease(event, from: CGPoint(x: 150, y: 200), at: pressTime))
    }
}
