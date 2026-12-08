import Combine
import XCTest
@testable import StatusTrioCore

@MainActor
final class LocalizationTests: XCTestCase {
    func testLanguageChangeRefreshesAfterResolvedLanguageIsUpdated() {
        let suite = makeSuite()
        defer { clear(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        var observedLanguages: [AppLanguage] = []
        let cancellable = localization.objectWillChange.sink {
            observedLanguages.append(localization.resolvedLanguage)
        }
        defer { cancellable.cancel() }

        localization.setPreference(.language(.german))

        XCTAssertEqual(observedLanguages.last, .german)
    }

    func testManualLanguagePersistsAndResolves() {
        let suite = makeSuite()
        defer { clear(suite) }

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        localization.setPreference(.language(.german))

        XCTAssertEqual(localization.resolvedLanguage, .german)
        XCTAssertEqual(
            Localization(defaults: suite.defaults, preferredLanguages: ["en"]).resolvedLanguage,
            .german
        )
    }

    func testSystemLanguageFollowsInjectedPreferences() {
        let suite = makeSuite()
        defer { clear(suite) }

        let localization = Localization(
            defaults: suite.defaults,
            preferredLanguages: ["zh-TW", "en-US"]
        )

        XCTAssertEqual(localization.preference, .system)
        XCTAssertEqual(localization.resolvedLanguage, .traditionalChinese)
    }

    func testInvalidStoredLanguageFallsBackToSystem() {
        let suite = makeSuite()
        defer { clear(suite) }
        suite.defaults.set("not-a-language", forKey: Localization.defaultsKey)

        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["ja-JP"])

        XCTAssertEqual(localization.preference, .system)
        XCTAssertEqual(localization.resolvedLanguage, .japanese)
    }

    func testEveryLanguageHasEveryNonEmptyKey() throws {
        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))

            for key in LocalizationKey.allCases {
                let value = bundle.localizedString(forKey: key.rawValue, value: nil, table: nil)
                XCTAssertFalse(value.isEmpty, "\(language.rawValue) missing \(key.rawValue)")
                XCTAssertNotEqual(value, key.rawValue, "\(language.rawValue) missing \(key.rawValue)")
            }
        }
    }

    func testListeningModeMasterCopyExplainsPartialHuaweiSupportAndPreviewIsTestOnly() throws {
        // The master switch description must set expectations: AirPods plus only
        // *some* HUAWEI models, and a failed switch restores the previous mode.
        let english = try XCTUnwrap(Localization.resourceBundle(for: .english))
        let englishDescription = english.localizedString(
            forKey: LocalizationKey.settingsBluetoothListeningModeDescription.rawValue,
            value: nil,
            table: nil
        )
        XCTAssertTrue(englishDescription.localizedCaseInsensitiveContains("HUAWEI"))
        XCTAssertTrue(englishDescription.localizedCaseInsensitiveContains("some"))
        XCTAssertTrue(englishDescription.localizedCaseInsensitiveContains("AirPods"))

        let chinese = try XCTUnwrap(Localization.resourceBundle(for: .simplifiedChinese))
        let chineseDescription = chinese.localizedString(
            forKey: LocalizationKey.settingsBluetoothListeningModeDescription.rawValue,
            value: nil,
            table: nil
        )
        for term in ["AirPods", "华为", "部分"] {
            XCTAssertTrue(chineseDescription.contains(term), "zh-Hans 缺少 \(term)")
        }

        // The preview switch is a developer-only test aid; its title must say so
        // in every shipped language, so nobody mistakes it for a real control.
        let englishPreviewTitle = english.localizedString(
            forKey: LocalizationKey.settingsBluetoothListeningModePreview.rawValue,
            value: nil,
            table: nil
        )
        XCTAssertTrue(englishPreviewTitle.localizedCaseInsensitiveContains("test"))
        let chinesePreviewTitle = chinese.localizedString(
            forKey: LocalizationKey.settingsBluetoothListeningModePreview.rawValue,
            value: nil,
            table: nil
        )
        XCTAssertTrue(chinesePreviewTitle.contains("测试"))


        // The preview description must be accurate: preview/synthetic rows are
        // UI-test-only and switching them changes nothing on the headphones,
        // while real device rows (HUAWEI included) still act on hardware — with
        // only some HUAWEI models supported and a failed switch reverting. That
        // nuance must survive in every shipped language, not just English.
        let previewTerms: [AppLanguage: (preview: String, huawei: String)] = [
            .english: ("preview", "HUAWEI"),
            .simplifiedChinese: ("预览", "华为"),
            .traditionalChinese: ("預覽", "華為"),
            .japanese: ("プレビュー", "HUAWEI"),
            .korean: ("미리보기", "HUAWEI"),
            .spanish: ("vista previa", "HUAWEI"),
            .french: ("aperçu", "HUAWEI"),
            .german: ("Vorschau", "HUAWEI"),
            .italian: ("anteprima", "HUAWEI"),
            .brazilianPortuguese: ("pré-visualização", "HUAWEI"),
            .russian: ("Предпросмотр", "HUAWEI"),
            .arabic: ("المعاينة", "HUAWEI"),
        ]
        XCTAssertEqual(previewTerms.count, AppLanguage.allCases.count, "每语言都要有预览语义断言")
        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))
            let value = bundle.localizedString(
                forKey: LocalizationKey.settingsBluetoothListeningModePreviewDescription.rawValue,
                value: nil,
                table: nil
            )
            XCTAssertFalse(value.isEmpty, "\(language.rawValue) preview description is empty")
            guard let terms = previewTerms[language] else {
                XCTFail("missing preview-term expectation for \(language.rawValue)")
                continue
            }
            XCTAssertTrue(
                value.localizedCaseInsensitiveContains(terms.preview),
                "\(language.rawValue) preview description must keep preview-only wording"
            )
            XCTAssertTrue(
                value.localizedCaseInsensitiveContains(terms.huawei),
                "\(language.rawValue) preview description must keep the HUAWEI scope"
            )
        }

        // English spells out the distinction between preview rows and real rows.
        let englishPreview = english.localizedString(
            forKey: LocalizationKey.settingsBluetoothListeningModePreviewDescription.rawValue,
            value: nil,
            table: nil
        )
        XCTAssertTrue(englishPreview.localizedCaseInsensitiveContains("preview"))
        XCTAssertTrue(englishPreview.localizedCaseInsensitiveContains("interface testing only"))
        XCTAssertTrue(englishPreview.localizedCaseInsensitiveContains("never changes your headphones"))
        XCTAssertTrue(englishPreview.localizedCaseInsensitiveContains("real device rows"))
        // The scope wording now names the whole supported set rather than HUAWEI
        // alone, so the pinned phrase is the third-party scope itself.
        XCTAssertTrue(englishPreview.localizedCaseInsensitiveContains("some third-party models"))
        XCTAssertTrue(englishPreview.localizedCaseInsensitiveContains("OPPO"))
        XCTAssertTrue(englishPreview.localizedCaseInsensitiveContains("restores the previous mode"))

        let chinesePreview = chinese.localizedString(
            forKey: LocalizationKey.settingsBluetoothListeningModePreviewDescription.rawValue,
            value: nil,
            table: nil
        )
        for term in ["预览", "界面测试", "不会更改耳机", "真实设备", "华为", "部分", "恢复原模式", "OPPO"] {
            XCTAssertTrue(chinesePreview.contains(term), "zh-Hans preview description 缺少 \(term)")
        }
    }

    func testAppleDeviceBatteryCopyDescribesNearbyNamedRowsWithoutConsentInEveryLanguage() throws {
        let english = try XCTUnwrap(Localization.resourceBundle(for: .english))
        let description = english.localizedString(
            forKey: LocalizationKey.settingsAppleDevicesAndBatteryDescription.rawValue,
            value: nil,
            table: nil
        )
        XCTAssertTrue(description.localizedCaseInsensitiveContains("nearby"))
        XCTAssertTrue(description.localizedCaseInsensitiveContains("named"))
        XCTAssertTrue(description.localizedCaseInsensitiveContains("apple"))
        XCTAssertFalse(description.localizedCaseInsensitiveContains("authorized"))
        XCTAssertFalse(description.localizedCaseInsensitiveContains("allow battery"))

        let chinese = try XCTUnwrap(Localization.resourceBundle(for: .simplifiedChinese))
        let chineseDescription = chinese.localizedString(
            forKey: LocalizationKey.settingsAppleDevicesAndBatteryDescription.rawValue,
            value: nil,
            table: nil
        )
        for term in ["Apple", "附近", "名称"] {
            XCTAssertTrue(chineseDescription.contains(term), "Simplified Chinese copy is missing \(term)")
        }
        XCTAssertEqual(
            chinese.localizedString(forKey: LocalizationKey.settingsAppleDevicesAndBattery.rawValue, value: nil, table: nil),
            "显示苹果设备与电量"
        )

        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))
            let localized = bundle.localizedString(
                forKey: LocalizationKey.settingsAppleDevicesAndBatteryDescription.rawValue,
                value: nil,
                table: nil
            )
            XCTAssertFalse(localized.localizedCaseInsensitiveContains("authorized"), "\(language.rawValue) still describes BLE authorization")
            XCTAssertFalse(localized.localizedCaseInsensitiveContains("allow battery"), "\(language.rawValue) still describes BLE authorization")
        }
    }

    func testNaturalScrollingDescriptionMentionsThirdPartyScrollApps() throws {
        let requiredMentions = ["MOS", "Scroll Reverser", "LinearMouse", "Status Trio"]
        let requiredGuidance: [AppLanguage: (scope: String, remedy: String)] = [
            .english: ("after turning this on", "exception/ignore list"),
            .simplifiedChinese: ("如果开启后", "例外/忽略列表"),
            .traditionalChinese: ("如果開啟後", "例外/忽略清單"),
            .japanese: ("オンにした後も", "例外/無視リスト"),
            .korean: ("이 옵션을 켠 후에도", "예외/무시 목록"),
            .spanish: ("tras activar esta opción", "lista de excepciones/omisiones"),
            .french: ("après avoir activé cette option", "liste d’exceptions/d’ignorés"),
            .german: ("nach dem Aktivieren dieser Option", "Ausnahme-/Ignorierliste"),
            .italian: ("dopo aver attivato questa opzione", "elenco di eccezioni/ignorati"),
            .brazilianPortuguese: ("depois de ativar esta opção", "lista de exceções/ignorados"),
            .russian: ("после включения этой опции", "список исключений/игнорирования"),
            .arabic: ("بعد تشغيل هذا الخيار", "قائمة استثناءات/تجاهل")
        ]

        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))
            let value = bundle.localizedString(
                forKey: LocalizationKey.settingsPopupVolumeScrollNaturalDescription.rawValue,
                value: nil,
                table: nil
            )

            for mention in requiredMentions {
                XCTAssertTrue(
                    value.contains(mention),
                    "\(language.rawValue) natural-scrolling description missing \(mention)"
                )
            }

            let guidance = try XCTUnwrap(requiredGuidance[language])
            XCTAssertTrue(
                value.contains(guidance.scope),
                "\(language.rawValue) natural-scrolling description is not scoped to the enabled state"
            )
            XCTAssertTrue(
                value.contains(guidance.remedy),
                "\(language.rawValue) natural-scrolling description is missing exception guidance"
            )
        }
    }

    func testPowerCentreSlotCopyExistsInEveryLanguage() throws {
        let keys: [LocalizationKey] = [
            .batteryTitlePower,
            .batteryTitlePowerUnavailable,
            .batteryDetailsWatt,
            .settingsNetworkCenterSourceBatteryPercentage,
            .settingsNetworkCenterSourcePower,
            .settingsBatteryPowerFlowDiagram,
            .settingsBatteryPowerFlowDiagramDescription,
            .settingsBatteryPowerInfoBar,
            .settingsBatteryPowerInfoBarDescription,
            .powerInfoBarInput,
            .powerInfoBarNoInput,
            .powerInfoBarBattery,
            .powerInfoBarDischarging,
            .powerInfoBarSystem,
            .powerInfoBarNotCharging
        ]
        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))
            for key in keys {
                let value = bundle.localizedString(forKey: key.rawValue, value: nil, table: nil)
                XCTAssertFalse(value.isEmpty, "\(language.rawValue) missing \(key.rawValue)")
                XCTAssertNotEqual(value, key.rawValue, "\(language.rawValue) missing \(key.rawValue)")
            }
        }
    }

    func testEveryParameterizedKeyUsesMatchingPlaceholders() throws {
        let expectedPlaceholderCounts: [LocalizationKey: Int] = [
            .wifiSummaryBand: 1,
            .wifiSummarySignal: 1,
            .wifiSummaryBandAndSignal: 2,
            .menuVersion: 1,
            .menuAbout: 1,
            .menuHide: 1,
            .settingsIconSizeAccessibilityValue: 1,
            .settingsRefreshIntervalValue: 1,
            .settingsAboutVersion: 1,
            .batteryTitle: 1,
            .batteryTitlePower: 1,
            .batteryTimeToFullMinutes: 1,
            .batteryTimeToFullHours: 1,
            .batteryTimeToFullHoursMinutes: 2,
            .batteryTimeToChargeLimitMinutes: 2,
            .batteryTimeToChargeLimitHours: 2,
            .batteryTimeToChargeLimitHoursMinutes: 3,
            .batteryAccessibilityValue: 1,
            .commonParenthetical: 2,
            .commonLabelValue: 2,
            .wifiValueBars: 1,
            .wifiAccessibilityWithSSID: 2,
            .volumeTitle: 1,
            .volumeValue: 2,
            .volumeOutputSwitchTo: 1,
            .accessibilityStatus: 3,
            .accessibilityBattery: 1,
            .accessibilityVolume: 1
        ]

        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))

            for (key, expectedCount) in expectedPlaceholderCounts {
                let value = bundle.localizedString(forKey: key.rawValue, value: nil, table: nil)
                XCTAssertEqual(
                    placeholderCount(in: value),
                    expectedCount,
                    "\(language.rawValue) has wrong placeholders for \(key.rawValue)"
                )
            }
        }
    }

    func testFormattedStringUsesSelectedLanguageLocale() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        localization.setPreference(.language(.simplifiedChinese))

        XCTAssertEqual(
            localization.format(.batteryTitle, 68),
            String(format: "电池 · %d%%", locale: Locale(identifier: "zh-Hans"), 68)
        )
    }

    func testResolvedBundlesAreCachedPerLanguage() {
        let suite = makeSuite()
        defer { clear(suite) }
        var lookupCount = 0
        let localization = Localization(
            defaults: suite.defaults,
            preferredLanguages: ["en"],
            bundleProvider: { language in
                lookupCount += 1
                return Localization.resourceBundle(for: language)
            }
        )

        _ = localization.string(.menuSettings)
        _ = localization.string(.menuQuit)

        XCTAssertEqual(lookupCount, 1)
    }

    func testGermanResourceOverridesEnglish() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = Localization(defaults: suite.defaults, preferredLanguages: ["en"])
        localization.setPreference(.language(.german))

        XCTAssertEqual(localization.string(.menuSettings), "Einstellungen…")
    }

    func testOnlyChineseLanguagesUseTheExtendedAboutLinks() {
        let detected = Set(AppLanguage.allCases.filter(\.isChinese))

        XCTAssertEqual(detected, [.simplifiedChinese, .traditionalChinese])
    }

    func testAboutLinkLabelsStayCompact() throws {
        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))

            let repository = bundle.localizedString(
                forKey: LocalizationKey.settingsAboutRepository.rawValue,
                value: nil,
                table: nil
            )
            XCTAssertEqual(
                repository,
                "GitHub",
                "\(language.rawValue) repository label should stay short"
            )

            let project = bundle.localizedString(
                forKey: LocalizationKey.settingsAboutProject.rawValue,
                value: nil,
                table: nil
            )
            XCTAssertLessThanOrEqual(
                project.count,
                10,
                "\(language.rawValue) project label is too long: \(project)"
            )
        }
    }

    func testAppIconPlacementLabelsStayCompact() throws {
        let optionKeys: [LocalizationKey] = [
            .settingsAppIconPlacementMenuBar,
            .settingsAppIconPlacementDock,
            .settingsAppIconPlacementBoth
        ]

        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))

            for key in optionKeys {
                let value = bundle.localizedString(
                    forKey: key.rawValue,
                    value: nil,
                    table: nil
                )
                XCTAssertFalse(value.isEmpty, "\(language.rawValue) missing \(key.rawValue)")
                XCTAssertLessThanOrEqual(
                    value.count,
                    24,
                    "\(language.rawValue) \(key.rawValue) is too long: \(value)"
                )
            }
        }
    }

    func testDockIconBackgroundLabelsStayCompact() throws {
        let optionKeys: [LocalizationKey] = [
            .settingsDockIconBackgroundSystem,
            .settingsDockIconBackgroundDark,
            .settingsDockIconBackgroundLight
        ]

        for language in AppLanguage.allCases {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))

            for key in optionKeys {
                let value = bundle.localizedString(
                    forKey: key.rawValue,
                    value: nil,
                    table: nil
                )
                XCTAssertFalse(value.isEmpty, "\(language.rawValue) missing \(key.rawValue)")
                XCTAssertLessThanOrEqual(
                    value.count,
                    24,
                    "\(language.rawValue) \(key.rawValue) is too long: \(value)"
                )
            }
        }
    }

    /// The ring-instance page and the menu-bar instance editor it opens use a
    /// batch of new copy plus the shared editor labels those pages show. Guard
    /// that batch in every non-English language: a value identical to English
    /// means the new page still renders English.
    ///
    /// The check is scoped to the feature's keys on purpose. A global
    /// "must differ from English" rule would flag proper nouns and loanwords;
    /// the two per-language exceptions below are words that are genuinely
    /// spelled the same in both languages, not missing translations.
    func testIconInstanceCopyIsLocalizedInEveryNonEnglishLanguage() throws {
        let keys: [LocalizationKey] = [
            .commonSave,
            .menuBarEditorDelete,
            .menuBarEditorDuplicate,
            .menuBarEditorName,
            .menuBarEditorUntitled,
            .menuBarEditorImportRingHint,
            .menuBarEditorInstances,
            .menuBarEditorAddOrSelect,
            .menuBarEditorInstanceLimit,
            .menuBarEditorImportInstance,
            .menuBarEditorImportFailed,
            .menuBarEditorImported,
            .menuBarEditorExportInstance,
            .menuBarEditorExportFailed,
            .menuBarEditorClick,
            .menuBarEditorHover,
            .menuBarEditorNone,
            .menuBarEditorSameAsMain,
            .menuBarEditorSummaryPanel,
            .menuBarEditorAppSettings,
            .menuBarEditorActivityMonitor,
            .menuBarEditorWifiSettings,
            .settingsAppIconAddRing,
            .settingsAppIconEmpty,
            .settingsAppIconLimit,
            .settingsAppIconListTitle,
            .settingsAppIconMainIcon,
            .settingsAppIconRename,
            .settingsAppIconRenameDescription,
            .settingsAppIconRingName,
            .settingsAppIconRowDisabled,
            .settingsAppIconRowMenu,
            .settingsAppIconSharedAppearanceHint,
            .settingsAppIconSegmentArc,
            .settingsAppIconSegmentAppearance,
            .settingsAppIconSegmentInteraction,
            .settingsAppIconSegmentMiddle,
            .settingsAppIconSegmentBottom
        ]

        // Words that are legitimately identical in the two languages.
        let allowedIdentical: [AppLanguage: Set<String>] = [
            .german: [
                "menubar.editor.name",      // German "Name" is the same noun.
                "settings.appIcon.ringName" // "Ring %d" is also the German word.
            ],
            .french: [
                "menubar.editor.instances",            // French "Instances" is the same noun.
                "settings.appIcon.segment.arc",        // French "Arc" is the same noun.
                "settings.appIcon.segment.interaction" // French "Interaction" is the same noun.
            ]
        ]

        let english = try XCTUnwrap(Localization.resourceBundle(for: .english))
        for language in AppLanguage.allCases where language != .english {
            let bundle = try XCTUnwrap(Localization.resourceBundle(for: language))
            for key in keys {
                let value = bundle.localizedString(forKey: key.rawValue, value: nil, table: nil)
                XCTAssertFalse(value.isEmpty, "\(language.rawValue) missing \(key.rawValue)")
                if allowedIdentical[language]?.contains(key.rawValue) == true {
                    continue
                }
                let englishValue = english.localizedString(forKey: key.rawValue, value: nil, table: nil)
                XCTAssertNotEqual(
                    value,
                    englishValue,
                    "\(language.rawValue) still falls back to English for \(key.rawValue)"
                )
            }
        }
    }

    private func placeholderCount(in value: String) -> Int {
        let pattern = #"%(?:\d+\$)?[-+#0 ]*\d*(?:\.\d+)?[d@%]"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.numberOfMatches(in: value, range: range)
            - value.components(separatedBy: "%%").count + 1
    }

    private func makeSuite() -> (defaults: UserDefaults, name: String) {
        let name = "StatusTrioCoreTests.Localization.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removeTestSuite(named: name)
        return (defaults, name)
    }

    private func clear(_ suite: (defaults: UserDefaults, name: String)) {
        suite.defaults.removeTestSuite(named: suite.name)
    }
}
