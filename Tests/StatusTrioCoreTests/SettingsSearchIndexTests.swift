import XCTest
@testable import StatusTrioCore

/// Covers the sidebar search: an empty query is inert, page and setting matches
/// both work in the current language, matching is case/diacritic-insensitive,
/// and page results always outrank setting results.
@MainActor
final class SettingsSearchIndexTests: XCTestCase {

    private func makeLocalization(_ languages: [String]) throws -> Localization {
        let suite = "SettingsSearchIndexTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return Localization(defaults: defaults, preferredLanguages: languages)
    }

    private func results(
        _ query: String,
        _ localization: Localization
    ) -> [SettingsSearchIndex.Result] {
        SettingsSearchIndex.search(
            query,
            localize: { localization.string($0) },
            pageTitle: { $0.title(localization) }
        )
    }

    // MARK: - Empty query

    func testEmptyOrWhitespaceQueryReturnsNoResults() throws {
        let zh = try makeLocalization(["zh-Hans"])
        XCTAssertTrue(results("", zh).isEmpty)
        XCTAssertTrue(results("   ", zh).isEmpty)
        XCTAssertTrue(results("\n\t ", zh).isEmpty)
    }

    // MARK: - Setting matches (Simplified Chinese)

    func testFindsSettingByLocalizedTitle() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let matches = results("语言", zh)
        XCTAssertTrue(
            containsSetting(matches, .settingsLanguage),
            "搜索“语言”应能找到通用页的语言设置"
        )
    }

    func testFindsSettingByExactVisibleLabel() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let matches = results("图标渲染范围", zh)
        XCTAssertTrue(containsSetting(matches, .settingsIconSize))
    }

    // MARK: - Page matches

    func testFindsPageByLocalizedTitle() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let matches = results("蓝牙", zh)
        XCTAssertTrue(matches.contains(.page(.bluetooth)))
    }

    func testFindsPageByLanguageNeutralKeyword() throws {
        // "wifi" is not in the Chinese page title (蓝牙/网络), it comes from the
        // page keyword list.
        let zh = try makeLocalization(["zh-Hans"])
        XCTAssertTrue(results("wifi", zh).contains(.page(.network)))
        XCTAssertTrue(results("gpu", zh).contains(.page(.monitor)))
    }

    func testPageResultsComeBeforeSettingResults() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let matches = results("电池", zh)
        XCTAssertEqual(matches.first, .page(.battery))
        let firstSetting = matches.firstIndex { $0.entry != nil }
        let lastPage = matches.lastIndex { $0.entry == nil }
        if let firstSetting, let lastPage {
            XCTAssertLessThan(lastPage, firstSetting, "页面结果应排在设置项结果之前")
        }
    }

    // MARK: - English localization

    func testMatchesInEnglishLocalization() throws {
        let en = try makeLocalization(["en"])
        XCTAssertEqual(en.resolvedLanguage, .english)
        XCTAssertTrue(containsSetting(results("Language", en), .settingsLanguage))
        XCTAssertTrue(results("battery", en).contains(.page(.battery)))
        // Case-insensitive keyword/prefix matching.
        XCTAssertTrue(results("WIFI", en).contains(.page(.network)))
    }

    // MARK: - Normalization

    func testNormalizationIgnoresCaseAndDiacritics() {
        XCTAssertEqual(
            SettingsSearchIndex.normalized("WiFi"),
            SettingsSearchIndex.normalized("wifi")
        )
        XCTAssertEqual(
            SettingsSearchIndex.normalized("É"),
            SettingsSearchIndex.normalized("e")
        )
        XCTAssertEqual(SettingsSearchIndex.normalized("  abc  "), "abc")
    }

    // MARK: - Index integrity

    func testEntryIDsAreUnique() {
        let ids = SettingsSearchIndex.entries.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "搜索索引里有重复条目")
    }

    func testEveryEntryTargetsASearchableNonAboutPage() {
        for entry in SettingsSearchIndex.entries {
            XCTAssertNotEqual(entry.section, .about, "\(entry.id) 指向“关于”页")
            XCTAssertTrue(
                SettingsSearchIndex.pageSections.contains(entry.section),
                "\(entry.id) 指向的页面不可搜索"
            )
        }
    }

    func testPageSectionsExcludeAbout() {
        XCTAssertFalse(SettingsSearchIndex.pageSections.contains(.about))
        XCTAssertEqual(
            SettingsSearchIndex.pageSections.count,
            SettingsView.Section.allCases.count - 1
        )
    }

    func testNoResultsForGibberish() throws {
        let zh = try makeLocalization(["zh-Hans"])
        XCTAssertTrue(results("zzzzqqqq", zh).isEmpty)
    }

    // MARK: - Helpers

    private func containsSetting(
        _ results: [SettingsSearchIndex.Result],
        _ key: LocalizationKey
    ) -> Bool {
        results.contains { result in
            if case .setting(let entry) = result { return entry.title == key }
            return false
        }
    }
}
