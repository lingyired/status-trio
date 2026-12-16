import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarInstanceRowSummaryTests: XCTestCase {
    private func makeLocalization(_ language: String = "zh-Hans") -> Localization {
        let suite = "menubar.row.summary.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return Localization(defaults: defaults, preferredLanguages: [language])
    }

    private func instance(
        layout: MenuBarLayoutMode,
        top: Int,
        bottom: Int
    ) -> MenuBarInstance {
        MenuBarInstance(
            name: "Test",
            layoutMode: layout,
            top: MenuBarLine(elements: (0..<top).map { _ in
                MenuBarElement(content: .text("x"))
            }),
            bottom: MenuBarLine(elements: (0..<bottom).map { _ in
                MenuBarElement(content: .text("x"))
            })
        )
    }

    func testSummaryCountsBothLines() {
        let zh = makeLocalization()
        XCTAssertEqual(
            MenuBarInstanceRowSummary.text(
                for: instance(layout: .singleLine, top: 1, bottom: 0),
                localization: zh
            ),
            "单行 · 1 项"
        )
        XCTAssertEqual(
            MenuBarInstanceRowSummary.text(
                for: instance(layout: .doubleLine, top: 1, bottom: 1),
                localization: zh
            ),
            "双行 · 2 项"
        )
    }

    /// Every double-line variant reads as "double line"; the preview shows the
    /// actual large-top/large-bottom shape.
    func testLargeVariantsStayDoubleLine() {
        let zh = makeLocalization()
        for layout in [MenuBarLayoutMode.doubleLineLargeTop, .doubleLineLargeBottom] {
            XCTAssertEqual(
                MenuBarInstanceRowSummary.text(
                    for: instance(layout: layout, top: 1, bottom: 3),
                    localization: zh
                ),
                "双行 · 4 项"
            )
        }
    }

    func testEnglishSummaryStaysShort() {
        let en = makeLocalization("en")
        XCTAssertEqual(
            MenuBarInstanceRowSummary.text(
                for: instance(layout: .doubleLineLargeBottom, top: 1, bottom: 1),
                localization: en
            ),
            "Double line · 2 items"
        )
    }
}
