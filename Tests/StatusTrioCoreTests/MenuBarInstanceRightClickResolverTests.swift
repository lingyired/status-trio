import XCTest
@testable import StatusTrioCore

/// One instance's right-click resolves to the main icon's action, a named
/// action, or the menu fallback — never to nothing.
final class MenuBarInstanceRightClickResolverTests: XCTestCase {
    func testSameAsMainIconFollowsTheMainSetting() {
        XCTAssertEqual(
            MenuBarInstanceRightClickResolver.action(
                for: .sameAsMainIcon,
                mainAction: .toggleMute
            ),
            .toggleMute
        )
        XCTAssertEqual(
            MenuBarInstanceRightClickResolver.action(
                for: .sameAsMainIcon,
                mainAction: .contextMenu
            ),
            .contextMenu
        )
    }

    func testQuickActionUsesItsStoredAction() {
        XCTAssertEqual(
            MenuBarInstanceRightClickResolver.action(
                for: .quickAction(MenuBarRightClickAction.toggleWiFi.rawValue),
                mainAction: .contextMenu
            ),
            .toggleWiFi
        )
        XCTAssertEqual(
            MenuBarInstanceRightClickResolver.action(
                for: .quickAction(MenuBarRightClickAction.refreshStatus.rawValue),
                mainAction: .toggleMute
            ),
            .refreshStatus,
            "a concrete choice must win over the main icon's setting"
        )
    }

    func testUnknownStoredActionFallsBackToTheMenu() {
        XCTAssertEqual(
            MenuBarInstanceRightClickResolver.action(
                for: .quickAction("something-newer"),
                mainAction: .toggleMute
            ),
            .contextMenu
        )
    }
}
