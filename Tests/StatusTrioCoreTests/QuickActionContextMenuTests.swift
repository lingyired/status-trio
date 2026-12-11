import AppKit
import XCTest
@testable import StatusTrioCore

/// #430: the quick-action context menus must keep their full titles. The tile
/// used SwiftUI's `.contextMenu`, whose bridged menu is rebuilt whenever the
/// countdown redraws the tile, and rebuilding an open menu middle-truncated the
/// duration titles. These tests pin the native replacement's content and the
/// event region that opens it.
@MainActor
final class QuickActionContextMenuTests: XCTestCase {
    private func makeLocalization(_ language: String) -> Localization {
        let name = "StatusTrioCoreTests.QuickActionContextMenu.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            fatalError("could not create isolated user defaults suite")
        }
        defaults.removeTestSuite(named: name)
        addTeardownBlock { TestUserDefaults.removeSuite(named: name) }
        return Localization(defaults: defaults, preferredLanguages: [language])
    }

    func testDurationCommandsKeepTheFullTitlesAndTheCurrentCheckmark() {
        let localization = makeLocalization("zh-Hans")
        let commands = QuickActionContextMenu.durationCommands(
            current: .oneHour,
            localization: localization,
            onSelect: { _ in }
        )

        XCTAssertEqual(
            commands.map(\.menuTitle),
            ["30 分钟", "1 小时", "2 小时", "4 小时", "不限"]
        )
        XCTAssertEqual(
            commands.map(\.isSelected),
            [false, true, false, false, false]
        )
        // The old menu showed a middle ellipsis only when the menu narrowed;
        // the native rows start from these exact, untruncated titles.
        XCTAssertFalse(commands.contains { $0.menuTitle.contains("…") })
    }

    func testAppearanceCommandsFollowTheTileOrder() {
        let localization = makeLocalization("zh-Hans")
        let commands = QuickActionContextMenu.appearanceCommands(
            current: .automatic,
            localization: localization,
            onSelect: { _ in }
        )

        XCTAssertEqual(commands.map(\.menuTitle), ["已开启", "已关闭", "自动"])
        XCTAssertEqual(commands.map(\.isSelected), [false, false, true])
    }

    func testMenuItemsCarryTheFullTitlesAndCheckmark() throws {
        let localization = makeLocalization("en")
        let commands = QuickActionContextMenu.durationCommands(
            current: .fourHours,
            localization: localization,
            onSelect: { _ in }
        )
        let menu = QuickActionContextMenu.makeMenu(
            commands: commands,
            layoutDirection: .leftToRight
        )

        XCTAssertEqual(
            menu.items.map(\.title),
            ["30 minutes", "1 hour", "2 hours", "4 hours", "No limit"]
        )
        XCTAssertEqual(
            menu.items.map(\.state),
            [.off, .off, .off, .on, .off]
        )
        XCTAssertEqual(menu.userInterfaceLayoutDirection, .leftToRight)
    }

    func testChoosingAMenuItemRunsItsCommand() throws {
        var chosen: SleepTimerDuration?
        let localization = makeLocalization("en")
        let menu = QuickActionContextMenu.makeMenu(
            commands: QuickActionContextMenu.durationCommands(
                current: .thirtyMinutes,
                localization: localization,
                onSelect: { chosen = $0 }
            ),
            layoutDirection: .leftToRight
        )

        let item = try XCTUnwrap(menu.items.last)
        let action = try XCTUnwrap(item.action)
        let target = try XCTUnwrap(item.target as? NSObject)
        target.perform(action, with: item)

        XCTAssertEqual(chosen, .unlimited)
    }

    func testArabicMenuKeepsItsRightToLeftLayout() {
        let localization = makeLocalization("ar")
        let menu = QuickActionContextMenu.makeMenu(
            commands: QuickActionContextMenu.durationCommands(
                current: .unlimited,
                localization: localization,
                onSelect: { _ in }
            ),
            layoutDirection: localization.resolvedLanguage.nsLayoutDirection
        )

        XCTAssertEqual(menu.userInterfaceLayoutDirection, .rightToLeft)
        XCTAssertFalse(menu.items.contains { $0.title.contains("…") })
    }

    // MARK: - Event region

    private func mouseEvent(
        _ type: NSEvent.EventType,
        modifiers: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        guard
            let event = NSEvent.mouseEvent(
                with: type,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        else {
            fatalError("could not create a mouse event")
        }
        return event
    }

    func testMenuRegionClaimsRightClickAndControlClickOnly() {
        XCTAssertTrue(
            RightClickMenuView.shouldHandle(mouseEvent(.rightMouseDown))
        )
        XCTAssertTrue(
            RightClickMenuView.shouldHandle(
                mouseEvent(.leftMouseDown, modifiers: .control)
            )
        )
        XCTAssertFalse(RightClickMenuView.shouldHandle(mouseEvent(.leftMouseDown)))
        XCTAssertFalse(RightClickMenuView.shouldHandle(mouseEvent(.mouseMoved)))
        XCTAssertFalse(RightClickMenuView.shouldHandle(nil))
    }

    func testMenuRegionIsHitForRightClickAndTransparentForLeftClick() {
        let region = RightClickMenuView(
            frame: NSRect(x: 0, y: 0, width: 60, height: 60)
        )
        let point = NSPoint(x: 30, y: 30)

        region.currentEvent = { self.mouseEvent(.rightMouseDown) }
        XCTAssertTrue(region.hitTest(point) === region)

        region.currentEvent = {
            self.mouseEvent(.leftMouseDown, modifiers: .control)
        }
        XCTAssertTrue(region.hitTest(point) === region)

        region.currentEvent = { self.mouseEvent(.leftMouseDown) }
        XCTAssertNil(region.hitTest(point))

        region.currentEvent = { nil }
        XCTAssertNil(region.hitTest(point))
    }
}
