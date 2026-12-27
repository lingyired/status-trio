import Foundation
import Combine
import Testing
@testable import StatusTrioCore

struct SettingsTransferValueTests {
    @Test func distinguishesBooleansFromNumbersAndPreservesNestedJSON() throws {
        let data = Data(#"{"enabled":true,"size":24,"unset":null,"list":["one",false]}"#.utf8)
        let value = try JSONDecoder().decode(SettingsTransferValue.self, from: data)
        #expect(value == .object([
            "enabled": .bool(true), "size": .number(24), "unset": .null,
            "list": .array([.string("one"), .bool(false)])
        ]))
        #expect(try JSONDecoder().decode(SettingsTransferValue.self, from: JSONEncoder().encode(value)) == value)
    }
}

struct SettingsTransferDocumentTests {
    @Test func roundTripHasReadableVersionedMetadata() throws {
        let document = SettingsTransferDocument(
            appVersion: "1.9.5", exportedAt: Date(timeIntervalSince1970: 0),
            preferences: ["iconSize": .number(30)]
        )
        let data = try document.encoded()
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("1970-01-01T00:00:00Z"))
        #expect(text.contains("\"schemaVersion\" : 1"))
        #expect(try SettingsTransferDocument.decode(data).preferences["iconSize"] == .number(30))
    }

    @Test func preservesOpaquePluginExtensions() throws {
        let pluginValue = SettingsTransferValue.object([
            "version": .number(1),
            "value": .string("kept")
        ])
        let document = SettingsTransferDocument(
            appVersion: "2.0.0",
            preferences: [:],
            pluginExtensions: ["com.example.plugin": pluginValue]
        )
        let decoded = try SettingsTransferDocument.decode(try document.encoded())
        #expect(decoded.pluginExtensions?["com.example.plugin"] == pluginValue)
    }

    @Test(arguments: [0, 2, 999]) func refusesUnsupportedVersions(_ version: Int) throws {
        let data = Data("{\"schemaVersion\":\(version),\"appVersion\":\"new\",\"exportedAt\":\"2026-11-11T00:00:00Z\",\"preferences\":{}}".utf8)
        #expect(throws: SettingsTransferError.unsupportedVersion(version)) {
            try SettingsTransferDocument.decode(data)
        }
    }

    @Test(arguments: ["{", "[]", "{}", #"{"schemaVersion":true}"#,
                      #"{"schemaVersion":1,"appVersion":"1","exportedAt":"bad","preferences":{}}"#])
    func rejectsMalformedDocuments(_ text: String) {
        #expect(throws: SettingsTransferError.malformedFile) {
            try SettingsTransferDocument.decode(Data(text.utf8))
        }
    }

    @Test func rejectsOversizedInputBeforeDecoding() {
        #expect(throws: SettingsTransferError.fileTooLarge) {
            try SettingsTransferDocument.decode(Data(repeating: 32, count: 2 * 1024 * 1024 + 1))
        }
    }
}

@MainActor
struct SettingsTransferSessionTests {
    private func fixture() throws -> (SettingsStore, Localization, URL, UserDefaults, String) {
        let name = "SettingsTransferSessionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return (store, localization, directory, defaults, name)
    }

    @Test func stagesWithoutMutationThenBacksUpAppliesAndUndoesPublishedState() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        store.iconSize = 22
        store.batteryCriticalThreshold = 17
        localization.setPreference(.language(.english))
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        let data = try SettingsTransferDocument(appVersion: "1.9.5", preferences: [
            "iconSize": .number(32), "language": .string("zh-Hans"),
            "futurePreference": .bool(true), "sharesAnonymousAnalytics": .bool(true),
            "statusPanelShortcut": .object([:])
        ]).encoded()
        var publishedSizes: [Double] = []
        let observation = store.$iconSize.dropFirst().sink { publishedSizes.append($0) }
        let preview = try session.stageImport(data)
        #expect(store.iconSize == 22)
        #expect(localization.preference == .language(.english))
        #expect(preview.warnings.count == 3)
        let backupURL = try session.applyImport()
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
        let backup = try SettingsTransferDocument.decode(Data(contentsOf: backupURL))
        #expect(backup.preferences["iconSize"] == .number(22))
        #expect(backup.preferences["language"] == .string("en"))
        #expect(store.iconSize == 32)
        #expect(store.batteryCriticalThreshold == 17)
        #expect(localization.preference == .language(.simplifiedChinese))
        #expect(!store.sharesAnonymousAnalytics)
        #expect(store.statusPanelShortcut == nil)
        #expect(publishedSizes == [32])
        #expect(session.canUndo)
        try session.undoImport()
        #expect(store.iconSize == 22)
        #expect(localization.preference == .language(.english))
        #expect(!session.canUndo)
        #expect(publishedSizes == [32, 22])
        withExtendedLifetime(observation) {}
    }

    @Test func damagedImportClearsStalePreviewAndDoesNotChangeSettings() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        store.iconSize = 26
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        _ = try session.stageImport(SettingsTransferDocument(appVersion: "1", preferences: ["iconSize": .number(34)]).encoded())
        #expect(throws: SettingsTransferError.malformedFile) { try session.stageImport(Data("oops".utf8)) }
        #expect(session.preview == nil)
        #expect(throws: SettingsTransferError.noPendingImport) { try session.applyImport() }
        #expect(store.iconSize == 26)
        #expect(!session.canUndo)
    }

    @Test func backupFailureLeavesSettingsAndLanguageUntouched() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        try Data("not a directory".utf8).write(to: directory)
        store.iconSize = 26
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        _ = try session.stageImport(SettingsTransferDocument(appVersion: "1", preferences: ["iconSize": .number(34)]).encoded())
        #expect(throws: SettingsTransferError.backupFailed) { try session.applyImport() }
        #expect(store.iconSize == 26)
        #expect(!session.canUndo)
        #expect(session.lastBackupURL == nil)
    }

    @Test func invalidLanguageFallsBackToSystemWithWarningOnlyAfterConfirmation() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        localization.setPreference(.language(.english))
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        let preview = try session.stageImport(SettingsTransferDocument(appVersion: "1", preferences: ["language": .number(1)]).encoded())
        #expect(preview.warnings == ["language"])
        #expect(localization.preference == .language(.english))
        _ = try session.applyImport()
        #expect(localization.preference == .system)
    }

    @Test func wheelStepRoundTripsAndMissingKeyKeepsCurrentValue() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        store.popupScrollWheelStepPercent = 2.5
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        let data = try session.exportData()
        #expect(try SettingsTransferDocument.decode(data).preferences["popupScrollWheelStepPercent"] == .number(2.5))
        store.popupScrollWheelStepPercent = 10
        _ = try session.stageImport(data)
        #expect(store.popupScrollWheelStepPercent == 10)
        _ = try session.applyImport()
        #expect(store.popupScrollWheelStepPercent == 2.5)
        #expect(SettingsStore(defaults: defaults).popupScrollWheelStepPercent == 2.5)
        _ = try session.stageImport(SettingsTransferDocument(appVersion: "old", preferences: [:]).encoded())
        _ = try session.applyImport()
        #expect(store.popupScrollWheelStepPercent == 2.5)
        _ = try session.stageImport(SettingsTransferDocument(appVersion: "bad", preferences: ["popupScrollWheelStepPercent": .number(30)]).encoded())
        _ = try session.applyImport()
        #expect(store.popupScrollWheelStepPercent == 10)
    }

    @Test func bottomIndicatorMetricAndEveryStyleRoundTripThroughAnExportedFile() throws {
        let (source, sourceLocalization, sourceDirectory, sourceDefaults, sourceName) = try fixture()
        let (target, targetLocalization, targetDirectory, targetDefaults, targetName) = try fixture()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceName)
            targetDefaults.removePersistentDomain(forName: targetName)
        }

        source.bottomIndicatorSource = .metric
        source.bottomIndicatorMetric = .gpuUsage
        source.metricBottomIndicatorStyle = .dots
        source.wifiBottomIndicatorStyle = .arc
        source.batteryBottomIndicatorStyle = .arc
        source.volumeDisplayStyle = .dots
        let exporter = SettingsTransferSession(
            store: source, localization: sourceLocalization, backupDirectory: sourceDirectory)
        let importer = SettingsTransferSession(
            store: target, localization: targetLocalization, backupDirectory: targetDirectory)

        let preview = try importer.stageImport(exporter.exportData())
        #expect(preview.warnings.isEmpty)
        _ = try importer.applyImport()
        let reloaded = SettingsStore(defaults: targetDefaults, systemChargeLimit: { nil })
        for store in [target, reloaded] {
            #expect(store.bottomIndicatorSource == .metric)
            #expect(store.bottomIndicatorMetric == .gpuUsage)
            #expect(store.effectiveBottomIndicatorStyle == .dots)
            #expect(store.wifiBottomIndicatorStyle == .arc)
            #expect(store.batteryBottomIndicatorStyle == .arc)
            #expect(store.volumeDisplayStyle == .dots)
        }
    }

    @Test func hardwareCenterSourceAndMetricRoundTripThroughAnExportedFile() throws {
        let (source, sourceLocalization, sourceDirectory, sourceDefaults, sourceName) = try fixture()
        let (target, targetLocalization, targetDirectory, targetDefaults, targetName) = try fixture()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceName)
            targetDefaults.removePersistentDomain(forName: targetName)
        }

        source.connectionCenterSource = .hardwareMetric
        source.connectionCenterMetric = .memoryPressure
        let exporter = SettingsTransferSession(
            store: source, localization: sourceLocalization, backupDirectory: sourceDirectory)
        let importer = SettingsTransferSession(
            store: target, localization: targetLocalization, backupDirectory: targetDirectory)

        let preview = try importer.stageImport(exporter.exportData())
        #expect(preview.warnings.isEmpty)
        _ = try importer.applyImport()

        #expect(target.connectionCenterSource == .hardwareMetric)
        #expect(target.connectionCenterMetric == .memoryPressure)
        #expect(SettingsStore(defaults: targetDefaults).connectionCenterSource == .hardwareMetric)
        #expect(SettingsStore(defaults: targetDefaults).connectionCenterMetric == .memoryPressure)
        let exported = try SettingsTransferDocument.decode(exporter.exportData())
        #expect(exported.preferences["connectionCenterSource"] == .string("hardwareMetric"))
        #expect(exported.preferences["connectionCenterMetric"] == .string("memoryPressure"))
    }

    @Test func importingTemperatureCoversTheCenterMetric() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        store.connectionCenterSource = .hardwareMetric
        store.connectionCenterMetric = .gpuTemperature
        let session = SettingsTransferSession(
            store: store, localization: localization, backupDirectory: directory)
        let document = SettingsTransferDocument(appVersion: "1.12.0", preferences: [
            "connectionCenterSource": .string("hardwareMetric"),
            "connectionCenterMetric": .string("gpuTemperature"),
            "hardwareTemperatureMonitoringEnabled": .bool(false),
        ])
        _ = try session.stageImport(document.encoded())
        _ = try session.applyImport()
        #expect(store.connectionCenterMetric == .gpuUsage)
        #expect(store.iconRuntimePresentationOptions.connectionCenterMetric == .gpuUsage)
    }

    @Test(arguments: ["memoryUsage", "memoryPressure"])
    func memoryUsageAndPressureRoundTripAsSeparateOptions(_ rawValue: String) throws {        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        let document = SettingsTransferDocument(appVersion: "1.10.4", preferences: [
            "bottomIndicatorMetric": .string(rawValue),
            "metricBottomIndicatorStyle": .string("dots"),
        ])
        let preview = try session.stageImport(document.encoded())
        #expect(preview.warnings.isEmpty)
        _ = try session.applyImport()
        #expect(store.bottomIndicatorMetric.rawValue == rawValue)
        #expect(store.metricBottomIndicatorStyle == .dots)
        let exported = try SettingsTransferDocument.decode(session.exportData())
        #expect(exported.preferences["bottomIndicatorMetric"] == .string(rawValue))
        #expect(SettingsStore(defaults: defaults).bottomIndicatorMetric.rawValue == rawValue)
    }

    @Test(arguments: [false, true])
    func importingTemperatureUsesTheImportedMonitoringSetting(_ enablesMonitoring: Bool) throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        store.hardwareTemperatureMonitoringEnabled = false
        store.bottomIndicatorSource = .metric
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)

        _ = try session.stageImport(SettingsTransferDocument(appVersion: "1.10.4", preferences: [
            "bottomIndicatorMetric": .string("gpuTemperature"),
            "hardwareTemperatureMonitoringEnabled": .bool(enablesMonitoring)
        ]).encoded())
        _ = try session.applyImport()
        let expected: BottomIndicatorMetric = enablesMonitoring ? .gpuTemperature : .gpuUsage
        #expect(store.iconRuntimePresentationOptions.bottomIndicatorMetric == expected)
        #expect(defaults.string(forKey: SettingsStore.bottomIndicatorMetricDefaultsKey) == expected.rawValue)
    }

    @Test func backupCanBeImportedByANewSession() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        store.iconSize = 28
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        _ = try session.stageImport(SettingsTransferDocument(appVersion: "1", preferences: ["iconSize": .number(34)]).encoded())
        let url = try session.applyImport()
        let next = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        _ = try next.stageImport(Data(contentsOf: url))
        _ = try next.applyImport()
        #expect(store.iconSize == 28)
    }

    @Test func backupIncludesPendingSliderValuesAndUndoRestoresPreferences() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        store.setIconSizeFromSlider(28)
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        let data = try SettingsTransferDocument(appVersion: "1", preferences: ["iconSize": .number(34)]).encoded()
        _ = try session.stageImport(data)
        let backup = try session.applyImport()
        #expect(try SettingsTransferDocument.decode(Data(contentsOf: backup)).preferences["iconSize"] == .number(28))
        #expect(defaults.double(forKey: SettingsStore.iconSizeDefaultsKey) == 34)
        try session.undoImport()
        #expect(store.iconSize == 28)
        #expect(defaults.double(forKey: SettingsStore.iconSizeDefaultsKey) == 28)
    }

    @Test func warnsAboutUnknownEnvelopeFieldsAndCancellationDoesNotCreateBackup() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        let data = Data(#"{"schemaVersion":1,"appVersion":"1","exportedAt":"2026-11-11T00:00:00Z","preferences":{},"future":true}"#.utf8)
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        let preview = try session.stageImport(data)
        #expect(preview.warnings == ["document.future"])
        session.cancelImport()
        #expect(session.preview == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func exportOmitsPrivatePreferences() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("never-export", forKey: "unrelatedSecret")
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        let data = try session.exportData()
        let document = try SettingsTransferDocument.decode(data)
        #expect(document.preferences["language"] == .string("system"))
        #expect(document.preferences["iconSize"] == .number(24))
        #expect(!String(decoding: data, as: UTF8.self).contains("never-export"))
    }

    @Test func legacyImportPreservesSideDetailsAndReopenPolarity() throws {
        let (store, localization, directory, defaults, name) = try fixture()
        defer { defaults.removePersistentDomain(forName: name) }
        store.showsPanelDetailsAlongside = true
        store.returnsToSummaryOnOpen = true
        let session = SettingsTransferSession(store: store, localization: localization, backupDirectory: directory)
        let data = try SettingsTransferDocument(appVersion: "1.9.5", preferences: [
            "returnsToSummaryOnOpen": .bool(false)
        ]).encoded()

        _ = try session.stageImport(data)
        #expect(store.returnsToSummaryOnOpen == true)
        _ = try session.applyImport()

        #expect(store.showsPanelDetailsAlongside)
        #expect(store.restoresPanelDetailsOnOpen)
        #expect(!store.returnsToSummaryOnOpen)
    }

    @Test func customLiquidGlassAndBoldAllTextRoundTripThroughExportImportAndUndo() throws {
        let (sourceStore, sourceLoc, sourceDir, sourceDefaults, sourceName) = try fixture()
        defer { sourceDefaults.removePersistentDomain(forName: sourceName) }
        sourceStore.panelLiquidGlassLayout = .floatingCards
        sourceStore.panelLiquidGlassTranslucency = 72
        sourceStore.panelLiquidGlassUsesAccentTint = true
        sourceStore.statusPanelBoldAllTextEnabled = true
        sourceStore.statusPanelAllTextWeight = .heavy
        sourceStore.popupPanelSliderScrollTrigger = .clickToSelectOnly

        let exporter = SettingsTransferSession(
            store: sourceStore,
            localization: sourceLoc,
            backupDirectory: sourceDir
        )
        let exported = try exporter.exportData()
        let decoded = try SettingsTransferDocument.decode(exported)
        #expect(decoded.preferences["panelLiquidGlassLayout"] == .string("floatingCards"))
        #expect(decoded.preferences["panelLiquidGlassTranslucency"] == .number(72))
        #expect(decoded.preferences["panelLiquidGlassUsesAccentTint"] == .bool(true))
        #expect(decoded.preferences["statusPanelBoldAllTextEnabled"] == .bool(true))
        #expect(decoded.preferences["statusPanelAllTextWeight"] == .string("heavy"))
        #expect(decoded.preferences["popupPanelSliderScrollTrigger"] == .string("clickToSelectOnly"))

        let (targetStore, targetLoc, targetDir, targetDefaults, targetName) = try fixture()
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        let importer = SettingsTransferSession(
            store: targetStore,
            localization: targetLoc,
            backupDirectory: targetDir
        )
        let preview = try importer.stageImport(exported)
        #expect(preview.warnings.isEmpty)
        _ = try importer.applyImport()

        #expect(targetStore.panelLiquidGlassLayout == .floatingCards)
        #expect(targetStore.panelLiquidGlassTranslucency == 72)
        #expect(targetStore.panelLiquidGlassPreset == .custom)
        #expect(targetStore.panelLiquidGlassUsesAccentTint)
        #expect(targetStore.statusPanelBoldAllTextEnabled)
        #expect(targetStore.statusPanelAllTextWeight == .heavy)
        #expect(targetStore.popupPanelSliderScrollTrigger == .clickToSelectOnly)

        try importer.undoImport()
        #expect(targetStore.panelLiquidGlassLayout == .unified)
        #expect(targetStore.panelLiquidGlassTranslucency == LiquidGlassAppearance.defaultTranslucency)
        #expect(!targetStore.panelLiquidGlassUsesAccentTint)
        #expect(!targetStore.statusPanelBoldAllTextEnabled)
        #expect(targetStore.statusPanelAllTextWeight == .defaultWeight)
        #expect(targetStore.popupPanelSliderScrollTrigger == .hover)
    }

    @Test func systemLiquidGlassPreferenceRoundTripsThroughExportImportAndUndo() throws {
        let (sourceStore, sourceLoc, sourceDir, sourceDefaults, sourceName) = try fixture()
        defer { sourceDefaults.removePersistentDomain(forName: sourceName) }
        sourceStore.panelLiquidGlassTranslucency = 72
        sourceStore.applyLiquidGlassPreset(.system)
        let exporter = SettingsTransferSession(
            store: sourceStore,
            localization: sourceLoc,
            backupDirectory: sourceDir
        )
        let exported = try exporter.exportData()
        let decoded = try SettingsTransferDocument.decode(exported)
        #expect(decoded.preferences["panelLiquidGlassUsesSystemTranslucency"] == .bool(true))

        let (targetStore, targetLoc, targetDir, targetDefaults, targetName) = try fixture()
        defer { targetDefaults.removePersistentDomain(forName: targetName) }
        let importer = SettingsTransferSession(
            store: targetStore,
            localization: targetLoc,
            backupDirectory: targetDir
        )
        _ = try importer.stageImport(exported)
        _ = try importer.applyImport()

        #expect(targetStore.panelLiquidGlassUsesSystemTranslucency)
        #expect(targetStore.panelLiquidGlassPreset == .system)
        #expect(targetStore.panelLiquidGlassTranslucency == 72)

        try importer.undoImport()
        #expect(!targetStore.panelLiquidGlassUsesSystemTranslucency)
        #expect(targetStore.panelLiquidGlassTranslucency == LiquidGlassAppearance.defaultTranslucency)
    }
}
