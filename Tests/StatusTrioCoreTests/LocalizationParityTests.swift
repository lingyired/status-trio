import XCTest
@testable import StatusTrioCore

/// Guards the shipped translations. Every `*.lproj/Localizable.strings` must
/// declare exactly the same keys as the English base file and keep the same
/// format placeholders, so a half-translated language cannot ship silently.
final class LocalizationParityTests: XCTestCase {
    private struct Entry: Equatable {
        let key: String
        let value: String
        let line: Int
    }

    private enum LocalizationError: Error, CustomStringConvertible {
        case unreadable(URL)
        case unparsableLine(language: String, line: Int, text: String)
        case duplicatedKey(language: String, key: String)

        var description: String {
            switch self {
            case .unreadable(let url):
                "cannot read \(url.path)"
            case .unparsableLine(let language, let line, let text):
                "\(language).lproj line \(line) is not a key/value pair: \(text)"
            case .duplicatedKey(let language, let key):
                "\(language).lproj declares \(key) more than once"
            }
        }
    }

    private static var pairPattern: Regex<(Substring, Substring, Substring)> {
        /^"((?:[^"\\]|\\.)+)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$/
    }

    private static var placeholderPattern: Regex<Substring> {
        /%[@dfs]|%%/
    }

    // MARK: - Tests

    func testPreviewDataEditActionIsModeNeutralInEveryLanguage() throws {
        let expectedByLanguage = [
            "ar": "تعديل بيانات المعاينة…",
            "de": "Vorschaudaten bearbeiten…",
            "en": "Edit Preview Data…",
            "es": "Editar datos de vista previa…",
            "fr": "Modifier les données de l’aperçu…",
            "it": "Modifica dati di anteprima…",
            "ja": "プレビューデータを編集…",
            "ko": "미리보기 데이터 편집…",
            "pt-BR": "Editar dados da prévia…",
            "ru": "Изменить данные предпросмотра…",
            "zh-Hans": "编辑预览数据…",
            "zh-Hant": "編輯預覽資料…"
        ]
        XCTAssertEqual(Set(expectedByLanguage.keys), Set(AppLanguage.allCases.map(\.rawValue)))
        for language in AppLanguage.allCases {
            let values = Dictionary(uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) })
            XCTAssertEqual(values[LocalizationKey.iconPreviewEditData.rawValue], expectedByLanguage[language.rawValue],
                           "The panel launcher must describe preview data without implying a switch to simulated mode.")
        }
    }

    func testEveryLanguageDeclaresExactlyTheEnglishKeys() throws {
        let baseKeys = try entries(for: .english).map(\.key)
        XCTAssertFalse(baseKeys.isEmpty, "en.lproj must define the base key list")
        let baseSet = Set(baseKeys)

        for language in AppLanguage.allCases where language != .english {
            let keys = try entries(for: language).map(\.key)
            let missing = baseSet.subtracting(keys)
            let extra = Set(keys).subtracting(baseSet)
            XCTAssertTrue(
                missing.isEmpty,
                "\(language.rawValue).lproj is missing \(missing.sorted())"
            )
            XCTAssertTrue(
                extra.isEmpty,
                "\(language.rawValue).lproj declares unknown keys \(extra.sorted())"
            )
            XCTAssertEqual(
                keys.count,
                baseKeys.count,
                "\(language.rawValue).lproj declares \(keys.count) keys, expected \(baseKeys.count)"
            )
        }
    }

    func testEveryLanguageKeepsTheEnglishFormatPlaceholders() throws {
        let base = try entries(for: .english)

        for language in AppLanguage.allCases where language != .english {
            let translated = Dictionary(
                try entries(for: language).map { ($0.key, $0.value) },
                uniquingKeysWith: { first, _ in first }
            )

            for entry in base {
                guard let value = translated[entry.key] else { continue }
                XCTAssertEqual(
                    placeholders(in: value),
                    placeholders(in: entry.value),
                    "\(language.rawValue).lproj changes the placeholders of \(entry.key)"
                )
            }
        }
    }

    func testIconVisibilityAndTextInstanceTerminologyAreLocalized() throws {
        let keys = [
            "settings.appIcon.showInDock",
            "settings.appIcon.showInMenuBar",
            "settings.appIcon.showInMenuBar.hint",
            "settings.appIcon.showMenuBarTextInstances",
            "menubar.groups.kindRingChip",
            "menubar.groups.kindTextChip",
            "menubar.groups.kindText",
        ]
        let expectedTextLabel: [AppLanguage: String] = [
            .english: "Menu-bar text instance",
            .simplifiedChinese: "菜单栏文字实例",
            .traditionalChinese: "選單列文字實例",
        ]
        let expectedChip: [AppLanguage: (ring: String, text: String)] = [
            .english: ("Icon", "Text"),
            .simplifiedChinese: ("图标", "文字"),
            .traditionalChinese: ("圖示", "文字"),
        ]
        let expectedTabTitle: [AppLanguage: String] = [
            .english: "Display Position & Dock",
            .simplifiedChinese: "显示位置与程序坞",
            .traditionalChinese: "顯示位置與 Dock",
        ]

        for language in AppLanguage.allCases {
            let values = Dictionary(
                uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) }
            )
            for key in keys {
                XCTAssertFalse(
                    (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "\(language.rawValue).lproj: \(key) is missing or empty"
                )
            }
            if let expected = expectedTextLabel[language] {
                XCTAssertEqual(values["menubar.groups.kindText"], expected)
            }
            if let expected = expectedChip[language] {
                XCTAssertEqual(values["menubar.groups.kindRingChip"], expected.ring)
                XCTAssertEqual(values["menubar.groups.kindTextChip"], expected.text)
            }
            if let expected = expectedTabTitle[language] {
                XCTAssertEqual(values["settings.tab.dock"], expected)
            }
        }
    }

    func testPersonalHotspotSectionIsLocalizedInEveryLanguage() throws {
        let key = LocalizationKey.wifiPersonalHotspot.rawValue
        for language in AppLanguage.allCases {
            let values = Dictionary(uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) })
            XCTAssertFalse(
                (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                "\(language.rawValue).lproj must translate \(key)"
            )
        }
    }

    func testAudioInputTranslationsAreNotEmpty() throws {
        let keys = LocalizationKey.allCases.map(\.rawValue).filter {
            $0.hasPrefix("audioInput.") || $0 == "settings.popup.order.audioInput"
        }
        XCTAssertFalse(keys.isEmpty)
        XCTAssertEqual(keys.count, 24, "Expected the audio-input order key and all 23 audioInput keys")
        for language in AppLanguage.allCases {
            let values = Dictionary(uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) })
            for key in keys {
                XCTAssertFalse(
                    (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "\(language.rawValue).lproj: \(key) is empty"
                )
            }
        }
    }

    func testBrightnessCompatibilityCopyIsTranslatedInEveryLanguage() throws {
        let keys = [
            "settings.tab.brightness",
            "settings.brightness.group.title",
            "settings.brightness.description",
            "settings.brightness.empty",
            "settings.brightness.builtIn",
            "settings.brightness.internalBackend.description",
            "settings.brightness.externalBackend.description",
            "settings.brightness.backend.betterDisplayNeeded",
            "settings.brightness.compatibility.title",
            "settings.brightness.compatibility.description",
            "settings.brightness.compatibility.link"
        ]
        XCTAssertEqual(keys.count, 11)

        for language in AppLanguage.allCases {
            let values = Dictionary(
                uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) }
            )
            for key in keys {
                XCTAssertFalse(
                    (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "\(language.rawValue).lproj: \(key) is missing or empty"
                )
            }
        }
    }

    /// DDC brightness and volume through BetterDisplay are free features, so the
    /// copy must say the free version is enough. Otherwise users read the
    /// BetterDisplay pointer as "buy Pro".
    func testBetterDisplayCopySaysTheFreeVersionIsEnough() throws {
        let expectations: [(AppLanguage, String)] = [
            (.english, "free"),
            (.simplifiedChinese, "免费"),
            (.traditionalChinese, "免費")
        ]
        for (language, marker) in expectations {
            let values = Dictionary(
                uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) }
            )
            for key in [
                "settings.brightness.compatibility.description",
                "settings.audio.externalVolume.footnote"
            ] {
                let value = (values[key] ?? "").lowercased()
                XCTAssertTrue(
                    value.contains(marker.lowercased()),
                    "\(language.rawValue).lproj: \(key) must mention that the free version is enough"
                )
            }
        }
    }

    func testTelemetryConsentTranslationsArePresentInEveryLanguage() throws {
        let keys = [
            "settings.analytics.title",
            "settings.analytics.description",
            "settings.analytics.privacyDetails",
            "onboarding.analytics.title",
            "onboarding.analytics.description",
            "onboarding.analytics.toggle"
        ]

        for language in AppLanguage.allCases {
            let values = Dictionary(uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) })
            for key in keys {
                XCTAssertFalse(
                    (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "\(language.rawValue).lproj: \(key) is missing or empty"
                )
            }
        }
    }

    /// The 2026-12-12 zh-Hant review pinned Taiwan terminology: UI chrome is
    /// 「圖示」 not 「圖像」, previews are 「預覽」 not 「預試」, the Dock keeps its
    /// English name, and macOS power modes are 「低耗電／高耗電模式」 while the
    /// battery option itself stays 「高電量」. Keep the reviewed vocabulary
    /// from drifting back.
    func testTraditionalChineseUsesTheReviewedTerminology() throws {
        let values = Dictionary(
            uniqueKeysWithValues: try entries(for: .traditionalChinese).map { ($0.key, $0.value) }
        )

        let expected = [
            "menu.openMenuBarSettings": "開啟選單列設定",
            "settings.launchAtLogin": "登入時啟動",
            "settings.bluetooth.iconChoice": "藍牙音訊圖示",
            "icon.designer.title": "圖示設計工具",
            "icon.designer.guide": "圖示指南",
            "icon.designer.source.pinnedBluetooth": "固定藍牙圖示",
            "network.action.shareInternet": "網際網路共享…",
            "hardware.detail.wired": "固定記憶體",
            "settings.tab.dock": "顯示位置與 Dock",
            "settings.appIconPlacement.dockOnly": "僅顯示於 Dock",
            "menubar.editor.center": "置中",
            "menubar.editor.fontSize": "字型大小",
            "menubar.editor.fontFamily": "字型",
            "menubar.editor.useRowFont": "使用列字型",
            "menubar.editor.layout": "版面配置",
            "settings.hardwareRing.layout": "版面配置",
            "settings.localPlugins.title": "本機 JSON 外掛",
            "settings.about.social.title": "追蹤作者，歡迎按讚與留言",
            "settings.about.donate.title": "贊助作者",
            "settings.tab.collection": "資料採集頻率",
            "collection.group.presets": "採集模式",
            "settings.battery.group.powerModes": "電力模式",
            "battery.powerMode.title": "電力模式",
            "battery.powerMode.low": "低耗電",
            "battery.powerMode.high": "高電量",
            "quickActions.action.lowPowerMode": "低耗電模式",
            "quickActions.action.highPowerMode": "高耗電模式",
            "wifi.connected": "已連線",
            "wifi.notConnected": "未連線",
            "bluetooth.connected": "已連線",
            "bluetooth.notConnected": "未連線",
            "menubar.metric.diskRead": "磁碟讀取",
            "menubar.metric.diskWrite": "磁碟寫入",
            "menubar.metric.diskTotal": "磁碟總速率"
        ]
        for (key, value) in expected {
            XCTAssertEqual(values[key], value, "zh-Hant \(key) must keep the reviewed wording")
        }

        for banned in ["預試", "程式塢", "低電量模式", "高電量模式"] {
            let offenders = values.filter { $0.value.contains(banned) }.keys.sorted()
            XCTAssertTrue(offenders.isEmpty, "zh-Hant must not contain \(banned): \(offenders)")
        }
    }

    func testTelemetryConsentControlAndPrivacyLinkUseTheirOwnCopy() throws {
        let expected: [String: (toggle: String, privacy: String)] = [
            "ar": ("مشاركة بيانات الاستخدام المجهولة", "التفاصيل"),
            "de": ("Anonyme Nutzungsdaten teilen", "Datenschutzhinweise"),
            "en": ("Share anonymous usage data", "Privacy details"),
            "es": ("Compartir datos de uso anónimos", "Detalles de privacidad"),
            "fr": ("Partager des données d’utilisation anonymes", "Détails sur la confidentialité"),
            "it": ("Condividi dati di utilizzo anonimi", "Dettagli sulla privacy"),
            "ja": ("匿名の利用状況データを共有", "プライバシーの詳細"),
            "ko": ("익명 사용 데이터 공유", "개인정보 세부 정보"),
            "pt-BR": ("Compartilhar dados de uso anônimos", "Detalhes de privacidade"),
            "ru": ("Делиться анонимными данными об использовании", "Подробнее о конфиденциальности"),
            "zh-Hans": ("分享匿名使用数据", "隐私详情"),
            "zh-Hant": ("分享匿名使用資料", "隱私權詳細資料")
        ]

        for language in AppLanguage.allCases {
            let values = Dictionary(uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) })
            let copy = try XCTUnwrap(expected[language.rawValue])
            XCTAssertEqual(values["onboarding.analytics.toggle"], copy.toggle, "\(language.rawValue) toggle copy")
            XCTAssertEqual(values["settings.analytics.privacyDetails"], copy.privacy, "\(language.rawValue) privacy link copy")
        }
    }

    func testIconDesignerControlTranslationsArePresentInEveryLanguage() throws {
        let keys = LocalizationKey.allCases.map(\.rawValue).filter { $0.hasPrefix("iconDesigner.control.") }
        XCTAssertGreaterThanOrEqual(keys.count, 30, "Designer control labels must be explicitly catalogued")
        for language in AppLanguage.allCases {
            let values = Dictionary(uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) })
            for key in keys {
                XCTAssertFalse(
                    (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "\(language.rawValue).lproj: \(key) is missing or empty"
                )
            }
        }
    }

    func testDeviceSettingsDesignerEntriesAndMacBatteryClarificationAreLocalized() throws {
        let keys = [
            LocalizationKey.settingsBatteryMacBehavior.rawValue,
            LocalizationKey.settingsBatteryMacBehaviorDescription.rawValue,
            LocalizationKey.settingsBatteryDesignerEntry.rawValue,
            LocalizationKey.settingsNetworkDesignerEntry.rawValue,
            LocalizationKey.settingsBluetoothDesignerEntry.rawValue,
            LocalizationKey.settingsAudioDesignerEntry.rawValue
        ]

        for language in AppLanguage.allCases {
            let values = Dictionary(uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) })
            for key in keys {
                let value = try XCTUnwrap(values[key], "\(language.rawValue).lproj is missing \(key)")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertNotEqual(value, key)
            }
        }
    }

    func testEveryLocalizedValueDiffersFromItsKeyPlaceholder() throws {
        for language in AppLanguage.allCases {
            for entry in try entries(for: language) {
                XCTAssertNotEqual(
                    entry.value,
                    entry.key,
                    "\(language.rawValue).lproj leaves \(entry.key) as a raw key at line \(entry.line)"
                )
            }
        }
    }

    /// The 2026-10-16 input-source / global-network strings are separate
    /// controls with distinct meaning. A generator bug once wrote the help
    /// sentence into all three keys; pin the exact control labels for en and
    /// zh-Hans, and require distinct, non-empty values for the rest.
    func testInputSourceAndGlobalNetworkStringsKeepTheirControlMeaning() throws {
        let expected: [String: (toggle: String, available: String, shortLabel: String, liveNotice: String)] = [
            "en": (
                toggle: "Prioritize the network icon when the network is down",
                available: "Input source available",
                shortLabel: "Sample short label",
                liveNotice: "Live input source comes from macOS; simulated values never change the real input source."
            ),
            "zh-Hans": (
                toggle: "网络异常时优先显示网络图标",
                available: "输入法可用",
                shortLabel: "样例短标签",
                liveNotice: "实时输入法来自 macOS；模拟值不会更改真实输入法。"
            ),
        ]
        let keys = [
            "iconDesigner.control.networkProblemsOverride",
            "iconPreviewData.inputSource.available",
            "iconPreviewData.inputSource.shortLabel",
            "iconPreviewData.inputSource.liveNotice",
        ]

        for language in AppLanguage.allCases {
            let values = Dictionary(uniqueKeysWithValues: try entries(for: language).map { ($0.key, $0.value) })
            for key in keys {
                let value = try XCTUnwrap(values[key], "\(language.rawValue).lproj is missing \(key)")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let copy = expected[language.rawValue] {
                XCTAssertEqual(values["iconDesigner.control.networkProblemsOverride"], copy.toggle,
                               "\(language.rawValue) toggle label")
                XCTAssertEqual(values["iconPreviewData.inputSource.available"], copy.available,
                               "\(language.rawValue) availability label")
                XCTAssertEqual(values["iconPreviewData.inputSource.shortLabel"], copy.shortLabel,
                               "\(language.rawValue) short-label caption")
                XCTAssertEqual(values["iconPreviewData.inputSource.liveNotice"], copy.liveNotice,
                               "\(language.rawValue) live notice")
            } else {
                XCTAssertNotEqual(
                    values["iconPreviewData.inputSource.available"],
                    values["iconPreviewData.inputSource.liveNotice"],
                    "\(language.rawValue) must not reuse the live-notice sentence as the availability label"
                )
                XCTAssertNotEqual(
                    values["iconDesigner.control.networkProblemsOverride"],
                    values["iconDesigner.control.networkProblemsOverride.help"],
                    "\(language.rawValue) must not reuse the help sentence as the toggle label"
                )
            }
        }
    }

    // MARK: - Parsing

    private func entries(for language: AppLanguage) throws -> [Entry] {
        let url = Self.resourcesDirectory
            .appendingPathComponent("\(language.rawValue).lproj")
            .appendingPathComponent("Localizable.strings")

        guard let contents = try? String(contentsOf: url, encoding: .utf8) else {
            throw LocalizationError.unreadable(url)
        }

        var result: [Entry] = []
        var seen = Set<String>()

        for (index, rawLine) in contents.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("/*") || line.hasPrefix("*") || line.hasPrefix("//") {
                continue
            }

            guard let match = line.wholeMatch(of: Self.pairPattern) else {
                throw LocalizationError.unparsableLine(
                    language: language.rawValue,
                    line: index + 1,
                    text: line
                )
            }

            let key = String(match.output.1)
            guard seen.insert(key).inserted else {
                throw LocalizationError.duplicatedKey(language: language.rawValue, key: key)
            }

            result.append(Entry(key: key, value: String(match.output.2), line: index + 1))
        }

        return result
    }

    private func placeholders(in value: String) -> [String] {
        value.matches(of: Self.placeholderPattern).map { String(value[$0.range]) }.sorted()
    }

    private static var resourcesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/StatusTrioCore/Resources")
    }
}
