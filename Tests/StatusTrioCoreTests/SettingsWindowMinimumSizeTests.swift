import AppKit
import XCTest
@testable import StatusTrioCore

@MainActor
final class SettingsWindowMinimumSizeTests: XCTestCase {
    func testContentSizeBelowTheMinimumIsRaised() {
        XCTAssertEqual(
            SettingsWindowController.contentSizeClampedToMinimum(NSSize(width: 700, height: 520)),
            NSSize(width: SettingsView.minimumWidth, height: SettingsView.minimumHeight)
        )
    }

    func testContentSizeAtOrAboveTheMinimumIsUnchanged() {
        XCTAssertEqual(
            SettingsWindowController.contentSizeClampedToMinimum(NSSize(width: 1200, height: 800)),
            NSSize(width: 1200, height: 800)
        )
        XCTAssertEqual(
            SettingsWindowController.contentSizeClampedToMinimum(
                NSSize(width: SettingsView.minimumWidth, height: SettingsView.minimumHeight)
            ),
            NSSize(width: SettingsView.minimumWidth, height: SettingsView.minimumHeight)
        )
    }
}
