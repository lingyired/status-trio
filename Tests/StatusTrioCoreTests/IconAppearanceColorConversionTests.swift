import SwiftUI
import XCTest
@testable import StatusTrioCore

final class IconAppearanceColorConversionTests: XCTestCase {
    func testPrimaryAdaptiveResolvesToSwiftUIPrimary() {
        XCTAssertEqual(
            IconAppearanceColorConversion.resolvedColor(from: .primaryAdaptive),
            Color.primary
        )
    }

    func testConcreteColourKeepsItsAlpha() {
        let translucent = IconRGBA(red: 0, green: 0, blue: 0, alpha: 0.4).normalized()
        XCTAssertEqual(
            IconAppearanceColorConversion.resolvedColor(from: translucent),
            IconAppearanceColorConversion.color(from: translucent)
        )
    }
}
