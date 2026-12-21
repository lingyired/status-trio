import XCTest
@testable import StatusTrioCore

/// Covers the sidebar search: an empty query is inert, page and setting matches
/// both work in the current language, matching is case/diacritic-insensitive,
/// and exact results outrank broad matches.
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

    func testAutoJoinSearchRevealsMenuBarGroupSwitch() throws {
        let localization = try makeLocalization(["en"])
        let match = results(localization.string(.menuBarGroupsAutoJoin), localization).first
        XCTAssertEqual(match?.section, .menuBarGroups)
        XCTAssertEqual(match?.entry?.reveal, "menubar.groups.autoJoinToggle")
    }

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

    func testExactPageTitleIsStillFirst() throws {
        let zh = try makeLocalization(["zh-Hans"])
        XCTAssertEqual(results("电池", zh).first, .page(.battery))
    }

    func testExactSettingBeatsPageKeyword() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let matches = results("语言", zh)
        XCTAssertEqual(matches.first?.entry?.title, .settingsLanguage)
        XCTAssertTrue(matches.contains(.page(.general)))
    }

    func testSpecificMetricBeatsBroadSelectorKeywords() throws {
        let zh = try makeLocalization(["zh-Hans"])
        for query in ["cpu温度", "CPU，温度"] {
            let matches = results(query, zh)
            let temperature = try XCTUnwrap(matches.firstIndex { $0.entry?.title == .hardwareMonitorTemperature })
            let selector = try XCTUnwrap(matches.firstIndex { $0.entry?.title == .menuBarEditorMetrics })
            XCTAssertLessThan(temperature, selector, "Specific metric should outrank its general picker for \(query)")
        }
    }

    func testCommonTermsFindSpecificSettingsAcrossSupportedSearchLanguages() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let hant = try makeLocalization(["zh-Hant"])
        let en = try makeLocalization(["en"])
        XCTAssertEqual(results("网速单位", zh).first?.entry?.title, .hardwareMonitorSettingsSpeedUnit)
        XCTAssertEqual(results("網速單位", hant).first?.entry?.title, .hardwareMonitorSettingsSpeedUnit)
        XCTAssertEqual(results("network speed unit", en).first?.entry?.title, .hardwareMonitorSettingsSpeedUnit)
        XCTAssertEqual(results("开机启动", zh).first?.entry?.title, .settingsLaunchAtLogin)
        XCTAssertEqual(results("LAN IP", en).first?.entry?.title, .settingsNetworkShowLocalIP)
    }

    func testDeveloperOnlyBatteryControlsAreNotInGlobalSearch() throws {
        let zh = try makeLocalization(["zh-Hans"])
        for key in [LocalizationKey.settingsBatterySimulateNoBattery, .settingsBatteryChargingEffectTest] {
            XCTAssertFalse(SettingsSearchIndex.entries.contains { $0.title == key })
            XCTAssertFalse(containsSetting(results(zh.string(key), zh), key))
        }
    }

    func testSearchSessionReusesTitlesUntilLanguageChanges() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let en = try makeLocalization(["en"])
        let session = SettingsSearchIndex.Session()
        var lookups = 0
        func search(_ query: String, using localization: Localization) -> [SettingsSearchIndex.Result] {
            session.search(
                query,
                language: localization.resolvedLanguage,
                localize: { key in
                    lookups += 1
                    return localization.string(key)
                },
                pageTitle: { section in
                    lookups += 1
                    return section.title(localization)
                }
            )
        }

        XCTAssertTrue(search(" ", using: zh).isEmpty)
        XCTAssertEqual(lookups, 0)
        XCTAssertEqual(search("语言", using: zh), results("语言", zh))
        let chineseLookups = lookups
        XCTAssertGreaterThan(chineseLookups, 0)
        XCTAssertEqual(search("CPU，温度", using: zh), results("CPU，温度", zh))
        XCTAssertEqual(search("CPU，温度", using: zh), results("CPU，温度", zh))
        XCTAssertEqual(lookups, chineseLookups, "queries and redraws reuse the same prepared titles")

        XCTAssertEqual(search("CPU，温度", using: en), results("CPU，温度", en))
        XCTAssertGreaterThan(lookups, chineseLookups)
        XCTAssertEqual(search("Language", using: en).first?.entry?.title, .settingsLanguage)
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

    func testRenamedDockAndMenuBarPageIsSearchable() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let en = try makeLocalization(["en"])
        XCTAssertTrue(results("显示位置与程序坞", zh).contains(.page(.dock)))
        XCTAssertTrue(results("菜单栏", zh).contains(.page(.dock)))
        XCTAssertTrue(results("Display Position & Dock", en).contains(.page(.dock)))
        XCTAssertTrue(results("menubar", en).contains(.page(.dock)))
    }

    func testRenamedMenuBarTextLayoutPageIsSearchable() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let en = try makeLocalization(["en"])
        XCTAssertEqual(zh.string(.settingsTabMenuBarInstances), "菜单栏文字布局")
        XCTAssertEqual(en.string(.settingsTabMenuBarInstances), "Menu Bar Text Layout")
        XCTAssertTrue(results("菜单栏文字布局", zh).contains(.page(.menuBarInstances)))
        XCTAssertTrue(results("菜单栏文字", zh).contains(.page(.menuBarInstances)))
        XCTAssertTrue(results("文字布局", zh).contains(.page(.menuBarInstances)))
        XCTAssertTrue(results("Menu Bar Text Layout", en).contains(.page(.menuBarInstances)))
        XCTAssertTrue(results("text layout", en).contains(.page(.menuBarInstances)))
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

    func testWiFiSpellingAndFullwidthPunctuationFindTheSameResults() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let wifi = results("wifi", zh)
        XCTAssertTrue(wifi.contains(.page(.network)))
        for variant in ["Wi-Fi", "Wi‑Fi", "Wi Fi", "Ｗｉ－Ｆｉ"] {
            XCTAssertEqual(results(variant, zh), wifi, variant)
        }
        XCTAssertEqual(SettingsSearchIndex.normalized("CPU，  温度"), "cpu 温度")
        XCTAssertTrue(results("；---", zh).isEmpty)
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

    func testMetricLibrarySearchRoutesToItsPaletteAnchor() throws {
        let zh = try makeLocalization(["zh-Hans"])
        let match = try XCTUnwrap(results("cpu温度", zh).first {
            $0.section == .menuBarInstances && $0.entry?.title == .menuBarEditorMetrics
        })
        XCTAssertEqual(match.entry?.reveal, SettingsSearchIndex.menuBarMetricPaletteReveal)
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

// MARK: - Main-icon-only reveals

extension SettingsSearchIndexTests {
    func testMainIconChargingEffectEntriesCarryMainIconTargets() throws {
        let expectations: [(LocalizationKey, String)] = [
            (
                .settingsBatteryMenuBarChargingEffect,
                SettingsRevealAnchor.appIconChargingEffectsMenuBar
            ),
            (
                .settingsBatteryDockChargingEffect,
                SettingsRevealAnchor.appIconChargingEffectsDock
            ),
            (
                .settingsBatteryChargingBoltHeartbeat,
                SettingsRevealAnchor.appIconChargingEffectsBoltHeartbeat
            ),
        ]
        for (title, anchor) in expectations {
            let entry = try XCTUnwrap(
                SettingsSearchIndex.entries.first { $0.title == title },
                "\(title.rawValue) should be searchable"
            )
            XCTAssertEqual(entry.section, .appIcon)
            XCTAssertEqual(entry.reveal, "appIcon.segment.ring")
            let mainIcon = try XCTUnwrap(
                entry.mainIcon,
                "\(title.rawValue) must select the main icon"
            )
            XCTAssertEqual(mainIcon.segment, IconEditorSegment.ring.rawValue)
            XCTAssertEqual(mainIcon.anchor, anchor)
            XCTAssertEqual(mainIcon.sourceAnchor, SettingsRevealAnchor.appIconRingContent)
            XCTAssertEqual(mainIcon.resolvedAnchor(for: .systemBattery), anchor)
            XCTAssertEqual(
                mainIcon.resolvedAnchor(for: .airPodsBattery),
                SettingsRevealAnchor.appIconRingContent
            )
            XCTAssertEqual(
                mainIcon.resolvedAnchor(for: .hardwareMonitor),
                SettingsRevealAnchor.appIconRingContent
            )
        }
    }

    func testMainIconChargingEffectEntriesShowTheSystemBatteryPrerequisite() throws {
        let zh = try makeLocalization(["zh-Hans"])
        for key in [
            LocalizationKey.settingsBatteryMenuBarChargingEffect,
            .settingsBatteryDockChargingEffect,
            .settingsBatteryChargingBoltHeartbeat,
        ] {
            let entry = try XCTUnwrap(SettingsSearchIndex.entries.first { $0.title == key })
            let prerequisite = try XCTUnwrap(entry.prerequisite)
            XCTAssertEqual(prerequisite.parent, .settingsRingContentRowTitle)
            XCTAssertEqual(prerequisite.option, .settingsRingContentSystemBattery)
            let text = zh.format(
                .settingsSearchPrerequisite,
                zh.string(prerequisite.parent),
                zh.string(prerequisite.option)
            )
            XCTAssertTrue(
                text.contains(zh.string(.settingsRingContentSystemBattery)),
                "the search row names the required system battery option: \(text)"
            )
        }
    }
}
