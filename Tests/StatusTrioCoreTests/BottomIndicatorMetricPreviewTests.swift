import XCTest
@testable import StatusTrioCore

final class BottomIndicatorMetricPreviewTests: XCTestCase {
    func testPrimaryAdaptiveMetricColourUsesPrimaryRole() {
        for style in [VolumeDisplayStyle.dots, .arc] {
            let footer = BottomIndicatorMetricPreview.footerBar(
                metric: .cpuUsage,
                style: style,
                strokeScale: 1,
                baseColor: .primaryAdaptive
            )
            XCTAssertEqual(footer.colorRole, .primary)
        }
    }

    func testConcreteMetricColourKeepsItsAlpha() {
        let custom = IconRGBA(red: 0, green: 0, blue: 0, alpha: 0.4)
        let footer = BottomIndicatorMetricPreview.footerBar(
            metric: .cpuUsage,
            style: .arc,
            strokeScale: 1,
            baseColor: custom
        )
        XCTAssertEqual(footer.colorRole, .custom(custom))
    }
}
