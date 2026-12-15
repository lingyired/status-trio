import XCTest
@testable import StatusTrioCore

final class MenuBarInstanceDetailPresentationTests: XCTestCase {
    func testMissingFieldDecodesToDetailOnly() throws {
        let json = #"{"name":"A","layoutMode":"singleLine","top":{"elements":[]}}"#
        let instance = try JSONDecoder().decode(MenuBarInstance.self, from: json.data(using: .utf8)!)
        XCTAssertEqual(instance.detailPresentation, .detailOnly)
    }

    func testWithSummaryRoundTrips() throws {
        var instance = MenuBarInstance.default()
        instance.detailPresentation = .withSummary
        let data = try JSONEncoder().encode(instance)
        let decoded = try JSONDecoder().decode(MenuBarInstance.self, from: data)
        XCTAssertEqual(decoded.detailPresentation, .withSummary)
    }

    func testLegacyDecoderIgnoresUnknownPresentationKey() throws {
        // 模拟旧版本：只读它认识的 key，未知 key 不报错。
        let json = #"{"name":"A","detailPresentation":"withSummary","layoutMode":"singleLine","top":{"elements":[]}}"#
        let instance = try JSONDecoder().decode(MenuBarInstance.self, from: json.data(using: .utf8)!)
        XCTAssertEqual(instance.detailPresentation, .withSummary)
    }
}
