import XCTest
@testable import StatusTrioCore

/// Issue #432: the shared hover wash must mark clickable regions without
/// drowning the content, and only when the control can actually be clicked.
final class PanelHoverHighlightTests: XCTestCase {
    func testOnlyAnEnabledHoveredControlShowsTheWash() {
        XCTAssertEqual(
            PanelHoverHighlight.washOpacity(isHovering: true, isEnabled: true),
            PanelHoverHighlight.hoveredOpacity
        )
        XCTAssertEqual(
            PanelHoverHighlight.washOpacity(isHovering: true, isEnabled: false),
            0,
            "a disabled control must not look clickable"
        )
        XCTAssertEqual(
            PanelHoverHighlight.washOpacity(isHovering: false, isEnabled: true),
            0
        )
        XCTAssertEqual(
            PanelHoverHighlight.washOpacity(isHovering: false, isEnabled: false),
            0
        )
    }

    func testWashGetsBreathingRoomPastTheControlBounds() {
        XCTAssertGreaterThan(
            PanelHoverHighlight.washInset,
            0,
            "the wash must not hug the icon and text"
        )
        XCTAssertLessThanOrEqual(
            PanelHoverHighlight.washInset,
            6,
            "a large inset would bleed into neighbouring rows"
        )
    }

    func testLiquidGlassHighlightIsUsedOnlyOnAGlassPanel() {
        XCTAssertTrue(
            PanelHoverHighlight.usesLiquidGlass(cardStyle: .glass),
            "a Liquid Glass panel should give the hover native glass texture"
        )
        XCTAssertFalse(PanelHoverHighlight.usesLiquidGlass(cardStyle: .material))
        XCTAssertFalse(PanelHoverHighlight.usesLiquidGlass(cardStyle: .solid))
    }

    func testWashStaysSubordinateToTheContentAndPressedDims() {
        XCTAssertGreaterThan(PanelHoverHighlight.hoveredOpacity, 0)
        XCTAssertLessThan(
            PanelHoverHighlight.hoveredOpacity,
            0.2,
            "the wash is a highlight under text and glyphs, not a filled button"
        )
        XCTAssertLessThan(PanelHoverHighlight.pressedOpacity, 1)
        XCTAssertGreaterThan(PanelHoverHighlight.pressedOpacity, 0)
    }
}
