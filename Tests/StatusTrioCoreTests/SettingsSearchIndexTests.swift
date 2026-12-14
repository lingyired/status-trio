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

    // MARK: - Multi-token queries

    func testMultiTokenQueryMatchesPageAcrossKeywords() throws {
        let zh = try makeLocalization(["zh-Hans"])
        // "cpu" and "温度" live on different keyword entries of the monitor
        // page; the combined query must still find it.
        XCTAssertTrue(results("cpu 温度", zh).contains(.page(.monitor)))
        // Input without a space is split at the Latin/CJK boundary too.
        XCTAssertTrue(results("cpu温度", zh).contains(.page(.monitor)))
    }

    func testMultiTokenQueryRequiresEveryToken() throws {
        let zh = try makeLocalization(["zh-Hans"])
        // "cpu" matches the monitor page, but "蓝牙" does not, so the combined
        // query must not surface that page.
        XCTAssertFalse(results("cpu 蓝牙", zh).contains(.page(.monitor)))
    }

    func testMultiTokenQueryFindsMetricColourRow() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let matches = results("cpu 温度", zh)
        XCTAssertTrue(
            matches.contains {
                $0.section == .colors && $0.entry?.title == .hardwareMonitorTemperature
            },
            "搜索“cpu 温度”应命中颜色页的 CPU 温度颜色行"
        )
        XCTAssertTrue(
            matches.contains {
                $0.section == .monitor && $0.entry?.title == .hardwareMonitorTemperature
            },
            "也应命中监控页的 CPU 温度颜色行"
        )
        XCTAssertTrue(
            results("cpu 温度 颜色", zh).contains {
                $0.section == .colors && $0.entry?.title == .hardwareMonitorTemperature
            }
        )
    }

    func testMetricQueryFindsEveryMetricSelector() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let matches = results("cpu 温度", zh)
        let selectors: [LocalizationKey] = [
            .settingsHardwareRingPrimaryMetric,
            .settingsHardwareRingSecondaryMetric,
            .settingsHardwareRingTopMetric,
            .settingsMiddleIconMetric,
            .settingsBottomIndicatorMetric,
            .hardwareMonitorSettingsMetrics,
            .menuBarEditorMetrics,
        ]
        for key in selectors {
            XCTAssertTrue(containsSetting(matches, key), "“cpu 温度”应命中指标选择项 \(key.rawValue)")
        }

        let en = try makeLocalization(["en"])
        XCTAssertTrue(
            containsSetting(results("cpu temp", en), .settingsHardwareRingPrimaryMetric),
            "英文 “cpu temp” 也应命中指标选择项"
        )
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

// MARK: - Deep-locate anchors

extension SettingsSearchIndexTests {
    func testEveryEntryCarriesADeepLinkAnchor() {
        let noAnchor = SettingsSearchIndex.entries.filter { $0.reveal == nil }
        XCTAssertTrue(
            noAnchor.isEmpty,
            "搜索条目都应带 reveal 锚点，缺：\(noAnchor.map(\.id))"
        )
    }

    func testRevealAnchorsAreWellFormed() {
        for entry in SettingsSearchIndex.entries {
            guard let reveal = entry.reveal else { continue }
            XCTAssertFalse(reveal.isEmpty, "\(entry.id) 的 reveal 锚点为空")
            XCTAssertEqual(reveal, reveal.trimmingCharacters(in: .whitespacesAndNewlines),
                           "\(entry.id) 的 reveal 锚点含首尾空白")
            XCTAssertTrue(reveal.contains("."), "\(entry.id) 的 reveal 锚点缺少页面前缀：\(reveal)")
        }
    }

    func testAppIconRevealsTargetValidSegments() {
        let segments = Set(IconEditorSegment.allCases.map(\.rawValue))
        for entry in SettingsSearchIndex.entries where entry.section == .appIcon {
            guard let reveal = entry.reveal else { continue }
            let name = reveal.replacingOccurrences(of: "appIcon.segment.", with: "")
            XCTAssertTrue(
                segments.contains(name),
                "\(entry.id) 指向不存在的编辑器分段 \(name)"
            )
        }
    }
}

// MARK: - Group titles & prerequisites

extension SettingsSearchIndexTests {
    func testGroupTitlesAreSearchable() throws {
        let zh = try makeLocalization(["zh-Hans"])
        // "颜色" must surface the monitor colour group AND ≥ one setting row.
        let matches = results("颜色", zh)
        let groupHit = matches.contains { result in
            if case .setting(let entry) = result, entry.isGroup,
               entry.section == .monitor { return true }
            return false
        }
        XCTAssertTrue(groupHit, "搜索“颜色”应能命中系统监控的“颜色”分组")
    }

    func testConditionalEntriesCarryPrerequisite() {
        let conditional = SettingsSearchIndex.entries.filter { $0.prerequisite != nil }
        XCTAssertFalse(conditional.isEmpty, "应有条件性设置带前提提示")
        // The bluetooth icon colour only shows when the middle icon is a device.
        let blue = SettingsSearchIndex.entries.first {
            $0.section == .appIcon && $0.title == .settingsBluetoothIconColor
        }
        XCTAssertNotNil(blue?.prerequisite, "蓝牙图标颜色应带前提提示")
    }

    func testPrerequisiteRenderingFormatHasTwoPlaceholders() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let text = zh.format(.settingsSearchPrerequisite, "中间图标", "蓝牙设备")
        XCTAssertTrue(text.contains("中间图标") && text.contains("蓝牙设备"),
                      "前提提示应插入两个占位符，实际：\(text)")
    }
}
