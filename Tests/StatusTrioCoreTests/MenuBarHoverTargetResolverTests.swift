import XCTest
@testable import StatusTrioCore

final class MenuBarHoverTargetResolverTests: XCTestCase {
    private func target(id: UUID, x: CGFloat) -> MenuBarInstanceHoverTarget {
        MenuBarInstanceHoverTarget(
            instanceID: id,
            routeRaw: "cpu",
            frame: NSRect(x: x, y: 0, width: 40, height: 24),
            button: NSStatusBarButton()
        )
    }

    func testPointerOverInstanceResolvesThatInstance() {
        let a = UUID()
        let b = UUID()
        let targets = [target(id: a, x: 0), target(id: b, x: 40)]
        let kind = MenuBarHoverTargetResolver.kind(
            at: NSPoint(x: 45, y: 12),
            mainRects: [NSRect(x: 80, y: 0, width: 40, height: 24)],
            instanceTargets: targets)
        XCTAssertEqual(kind, .instance(b))
    }

    func testPointerOverMainResolvesMainOnlyOutsideInstanceRects() {
        let a = UUID()
        let targets = [target(id: a, x: 0)]
        XCTAssertEqual(
            MenuBarHoverTargetResolver.kind(
                at: NSPoint(x: 85, y: 12),
                mainRects: [NSRect(x: 80, y: 0, width: 40, height: 24)],
                instanceTargets: targets),
            .mainItem)
        XCTAssertNil(
            MenuBarHoverTargetResolver.kind(
                at: NSPoint(x: 60, y: 12),
                mainRects: [NSRect(x: 80, y: 0, width: 40, height: 24)],
                instanceTargets: targets))
    }

    func testInstanceFrameWinsWhenRectsWouldOverlap() {
        let a = UUID()
        let targets = [target(id: a, x: 60)]
        XCTAssertEqual(
            MenuBarHoverTargetResolver.kind(
                at: NSPoint(x: 85, y: 12),
                mainRects: [NSRect(x: 80, y: 0, width: 40, height: 24)],
                instanceTargets: targets),
            .instance(a))
    }

    func testNoTargetsResolvesNothing() {
        XCTAssertNil(MenuBarHoverTargetResolver.kind(
            at: NSPoint(x: 10, y: 10),
            mainRects: [],
            instanceTargets: []))
    }
}
