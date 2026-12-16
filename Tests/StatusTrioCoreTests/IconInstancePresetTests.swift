import XCTest
@testable import StatusTrioCore

@MainActor
final class IconInstancePresetTests: XCTestCase {
    private func makeSuite() -> (defaults: UserDefaults, name: String) {
        let name = "StatusTrioCoreTests.IconInstancePresets.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private func clear(_ suite: (defaults: UserDefaults, name: String)) {
        suite.defaults.removePersistentDomain(forName: suite.name)
    }

    private func makeLocalization(_ language: String) -> Localization {
        let suite = makeSuite()
        return Localization(defaults: suite.defaults, preferredLanguages: [language])
    }

    private func makeStore() -> (store: SettingsStore, suite: (defaults: UserDefaults, name: String)) {
        let suite = makeSuite()
        return (SettingsStore(defaults: suite.defaults), suite)
    }

    private func builtIn(
        _ preset: IconInstancePreset,
        localization: Localization
    ) -> MenuBarInstance {
        preset.makeBuiltIn(localization: localization)
    }

    // MARK: - Bundled templates

    func testBuiltInIconPresetsUseStableNamespacedIDsAndShipDisabled() {
        let localization = makeLocalization("zh-Hans")
        let presets = IconInstancePreset.allCases
        XCTAssertEqual(
            presets.map(\.rawValue),
            [
                "appIcon.cpu",
                "appIcon.batteryPower",
                "appIcon.fanTemperature",
                "appIcon.airPodsInputSource",
            ]
        )
        let instances = presets.map { builtIn($0, localization: localization) }
        for (preset, instance) in zip(presets, instances) {
            XCTAssertEqual(instance.presetID, preset.rawValue)
            XCTAssertEqual(instance.name, localization.string(preset.titleKey))
            XCTAssertNil(instance.nameOverride)
            XCTAssertFalse(instance.isEnabled, "built-in icon presets ship off")
            XCTAssertTrue(instance.content.isRing)
        }
        XCTAssertEqual(Set(instances.map(\.id)).count, presets.count)
        XCTAssertEqual(
            instances.map(\.name),
            ["CPU", "电池与功耗", "风扇与温度", "AirPods 与输入法"]
        )
    }

    func testCPUPresetShowsCPUUsageTemperatureFrequencyInsideAndOut() throws {
        let instance = builtIn(.cpu, localization: makeLocalization("en"))
        let ring = try XCTUnwrap(instance.content.ring)
        let hardware = ring.hardwareRingConfiguration

        XCTAssertEqual(ring.outerRingContent, .hardwareMonitor)
        XCTAssertEqual(hardware.layout, .dual)
        XCTAssertEqual(hardware.primaryMetric, .cpuUsage)
        XCTAssertEqual(hardware.secondaryMetric, .cpuTemperature)
        XCTAssertEqual(ring.connectionCenterSource, .hardwareMetric)
        XCTAssertEqual(ring.centerMetric, .cpuFrequency)
        XCTAssertEqual(ring.bottomIndicatorSource, .metric)
        XCTAssertEqual(ring.bottomIndicatorMetric, .cpuTemperature)
        XCTAssertEqual(ring.metricBottomIndicatorStyle, .arc)
        XCTAssertEqual(instance.clickAction, .panel("cpu"))
        XCTAssertEqual(instance.rightClick, .sameAsMainIcon)
        XCTAssertEqual(instance.detailPresentation, .withSummary)
        XCTAssertEqual(hardware.topContent, .hidden)
    }

    func testBatteryPresetShowsBatteryLevelPowerAndBatteryTemperature() throws {
        let instance = builtIn(.batteryPower, localization: makeLocalization("en"))
        let ring = try XCTUnwrap(instance.content.ring)

        XCTAssertEqual(ring.outerRingContent, .systemBattery)
        XCTAssertEqual(ring.connectionCenterSource, .power)
        XCTAssertEqual(ring.bottomIndicatorSource, .metric)
        XCTAssertEqual(ring.bottomIndicatorMetric, .batteryTemperature)
        XCTAssertEqual(ring.metricBottomIndicatorStyle, .arc)
        XCTAssertTrue(ring.usesBatteryStatusColors)
        XCTAssertEqual(instance.clickAction, .panel("battery"))
        XCTAssertEqual(instance.rightClick, .quickAction("toggleLowPowerMode"))
        XCTAssertEqual(instance.detailPresentation, .withSummary)
        XCTAssertNotEqual(ring.outerRingContent, .hardwareMonitor)
    }

    func testFanPresetShowsFanSpeedAndCPUTemperature() throws {
        let instance = builtIn(.fanTemperature, localization: makeLocalization("en"))
        let ring = try XCTUnwrap(instance.content.ring)
        let hardware = ring.hardwareRingConfiguration

        XCTAssertEqual(ring.outerRingContent, .hardwareMonitor)
        XCTAssertEqual(hardware.layout, .single)
        XCTAssertEqual(hardware.primaryMetric, .fan)
        XCTAssertEqual(ring.connectionCenterSource, .customIcon)
        XCTAssertEqual(ring.centerCustomIcon?.source, .sfSymbol("fanblades"))
        XCTAssertEqual(ring.bottomIndicatorSource, .metric)
        XCTAssertEqual(ring.bottomIndicatorMetric, .cpuTemperature)
        XCTAssertEqual(ring.metricBottomIndicatorStyle, .arc)
        let temperature = try XCTUnwrap(hardware.overrides[.cpuTemperature])
        XCTAssertEqual(temperature.displayMinimum, 30)
        XCTAssertEqual(temperature.displayMaximum, 100)
        XCTAssertEqual(temperature.warningThreshold, 70)
        XCTAssertEqual(temperature.criticalThreshold, 95)
        XCTAssertEqual(instance.clickAction, .panel("fan"))
        XCTAssertEqual(instance.rightClick, .sameAsMainIcon)
        XCTAssertEqual(instance.detailPresentation, .withSummary)
    }

    func testAirPodsPresetShowsAirPodsBatteryInputSourceAndVolume() throws {
        let instance = builtIn(.airPodsInputSource, localization: makeLocalization("en"))
        let ring = try XCTUnwrap(instance.content.ring)

        XCTAssertEqual(ring.outerRingContent, .airPodsBattery)
        XCTAssertTrue(ring.airPodsRingUsesDualRing)
        XCTAssertEqual(ring.airPodsRingFallback, .battery)
        XCTAssertEqual(ring.connectionCenterSource, .inputSource)
        XCTAssertEqual(ring.inputSourceCaseDisplay, .uppercase)
        XCTAssertEqual(ring.bottomIndicatorSource, .volume)
        XCTAssertEqual(ring.volumeDisplayStyle, .dots)
        XCTAssertEqual(instance.clickAction, .panel("summary"))
        XCTAssertEqual(instance.rightClick, .sameAsMainIcon)
        XCTAssertEqual(instance.detailPresentation, .detailOnly)
    }

    func testPresetNamesFollowTheInterfaceLanguage() {
        let en = makeLocalization("en")
        let zhHans = makeLocalization("zh-Hans")
        let zhHant = makeLocalization("zh-Hant")
        let instance = builtIn(.batteryPower, localization: en)

        XCTAssertEqual(
            MenuBarInstanceNaming.displayName(for: instance, localization: en),
            "Battery & Power"
        )
        XCTAssertEqual(
            MenuBarInstanceNaming.displayName(for: instance, localization: zhHans),
            "电池与功耗"
        )
        XCTAssertEqual(
            MenuBarInstanceNaming.displayName(for: instance, localization: zhHant),
            "電池與功耗"
        )
        XCTAssertEqual(
            MenuBarInstanceNaming.defaultName(for: instance, localization: zhHans),
            "电池与功耗"
        )
        XCTAssertEqual(instance.name, "Battery & Power", "the stored name is not rewritten")
        XCTAssertEqual(
            MenuBarInstanceNaming.editingName(for: instance, localization: zhHans),
            "电池与功耗"
        )
    }

    // MARK: - Seeding

    func testSeederAddsAllFourDisabledBuiltInsOnce() {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")

        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        let instances = store.menuBarInstances.instances
        XCTAssertEqual(instances.count, 4)
        XCTAssertEqual(
            instances.compactMap(\.presetID),
            IconInstancePreset.allCases.map(\.rawValue)
        )
        XCTAssertTrue(instances.allSatisfy(\.content.isRing))
        XCTAssertTrue(instances.allSatisfy { !$0.isEnabled })
        XCTAssertTrue(instances.allSatisfy { $0.nameOverride == nil })
        XCTAssertEqual(
            instances.map(\.name),
            ["CPU", "Battery & Power", "Fan & Temperature", "AirPods & Input Source"]
        )

        var first = instances[0]
        first.isEnabled = true
        store.updateMenuBarInstance(first)
        let snapshot = store.menuBarInstances.instances
        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        XCTAssertEqual(store.menuBarInstances.instances, snapshot)
    }

    func testSeederKeepsUserEditsAndRenamesAcrossRelaunches() throws {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        let cpuID = try XCTUnwrap(store.menuBarInstances.instances.first {
            $0.presetID == IconInstancePreset.cpu.rawValue
        }?.id)
        var cpu = try XCTUnwrap(store.menuBarInstances.instances.first { $0.id == cpuID })
        cpu.isEnabled = true
        cpu.nameOverride = "My CPU"
        cpu.name = "My CPU"
        var ring = try XCTUnwrap(cpu.content.ring)
        ring.outerRingContent = .systemBattery
        cpu.content = .ring(ring)
        store.updateMenuBarInstance(cpu)

        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        let after = try XCTUnwrap(store.menuBarInstances.instances.first { $0.id == cpuID })
        XCTAssertEqual(after.name, "My CPU")
        XCTAssertEqual(after.nameOverride, "My CPU")
        XCTAssertTrue(after.isEnabled)
        XCTAssertEqual(after.content.ring?.outerRingContent, .systemBattery)
        XCTAssertEqual(store.menuBarInstances.instances.count, 4)
    }

    func testSeederAdoptsAnOrdinaryRingWithTheExactPresetBodyAndKeepsItsState() throws {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        let existing = MenuBarInstance(
            name: "CPU",
            isEnabled: true,
            content: IconInstancePreset.cpu.makeInstance().content
        )
        store.updateMenuBarInstance(existing)

        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        let instances = store.menuBarInstances.instances
        XCTAssertEqual(instances.count, 4)
        let cpu = try XCTUnwrap(instances.first { $0.id == existing.id })
        XCTAssertEqual(cpu.presetID, IconInstancePreset.cpu.rawValue)
        XCTAssertEqual(cpu.name, "CPU")
        XCTAssertNil(cpu.nameOverride)
        XCTAssertTrue(cpu.isEnabled, "adoption must not switch an existing instance off")
        XCTAssertEqual(cpu.content, existing.content)
        XCTAssertEqual(instances.last?.presetID, IconInstancePreset.airPodsInputSource.rawValue)
    }

    func testSeederLeavesACoincidentallyNamedCustomRingOrdinaryAndDeletable() {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        let custom = MenuBarInstance(
            name: "CPU",
            isEnabled: true,
            content: .ring(.classic)
        )
        store.updateMenuBarInstance(custom)

        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        let after = store.menuBarInstances.instances
        XCTAssertEqual(after.count, 5)
        let kept = after.first { $0.id == custom.id }
        XCTAssertNotNil(kept)
        XCTAssertNil(kept?.presetID, "a custom ring that only shares the name is not adopted")
        XCTAssertNil(kept?.nameOverride)
        XCTAssertEqual(kept?.content, custom.content)
        XCTAssertEqual(
            after.filter { $0.presetID == IconInstancePreset.cpu.rawValue }.count,
            1
        )
        let ordinaryID = custom.id
        store.deleteMenuBarInstance(id: ordinaryID)
        XCTAssertNil(store.menuBarInstances.instances.first { $0.id == ordinaryID })
    }

    func testSeederAdoptsTheAuthoredLowercaseAirPodsNameAndDisplaysTheCanonicalName() throws {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("zh-Hans")
        let authored = MenuBarInstance(
            name: "airpods 与输入法",
            isEnabled: true,
            content: IconInstancePreset.airPodsInputSource.makeInstance().content
        )
        store.updateMenuBarInstance(authored)

        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        let instances = store.menuBarInstances.instances
        XCTAssertEqual(instances.count, 4)
        let adopted = try XCTUnwrap(instances.first { $0.id == authored.id })
        XCTAssertEqual(adopted.presetID, IconInstancePreset.airPodsInputSource.rawValue)
        XCTAssertNil(adopted.nameOverride)
        XCTAssertTrue(adopted.isEnabled, "adoption keeps the existing switch on")
        XCTAssertEqual(
            MenuBarInstanceNaming.displayName(for: adopted, localization: localization),
            "AirPods 与输入法"
        )
        XCTAssertEqual(
            instances.filter {
                $0.presetID == IconInstancePreset.airPodsInputSource.rawValue
            }.count,
            1
        )
    }

    func testSeederOnlyAdoptsRingInstancesNotTextInstances() {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        let text = MenuBarPreset.cpu.makeInstance()
        XCTAssertFalse(text.content.isRing)
        // The text instance uses a bare name, no presetID, and the same "CPU"
        // name a ring preset would use.
        let ordinaryText = MenuBarInstance(
            name: "CPU",
            content: text.content
        )
        store.updateMenuBarInstance(ordinaryText)

        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        XCTAssertEqual(store.menuBarInstances.instances.count, 5)
        XCTAssertNil(store.menuBarInstances.instances.first { $0.id == ordinaryText.id }?.presetID)
        XCTAssertEqual(
            store.menuBarInstances.instances.filter { $0.presetID == "appIcon.cpu" }.count,
            1
        )
    }

    func testSeederDoesNotExceedTheTwentyInstanceCeiling() {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        for index in 0..<MenuBarInstancesConfiguration.maximumInstances {
            // Row 0 matches CPU's body and name but is an ordinary user ring.
            let matchesTemplate = index == 0
            let name = matchesTemplate ? "CPU" : "Custom \(index)"
            let content = matchesTemplate
                ? IconInstancePreset.cpu.makeInstance().content
                : .ring(.classic)
            store.updateMenuBarInstance(MenuBarInstance(
                name: name,
                isEnabled: true,
                content: content
            ))
        }
        let before = store.menuBarInstances.instances
        XCTAssertEqual(before.count, 20)

        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)

        XCTAssertEqual(store.menuBarInstances.instances, before)
        XCTAssertTrue(store.menuBarInstances.instances.allSatisfy { $0.presetID == nil })
    }

    // MARK: - App Icon list model

    func testBuiltInRingCannotBeDeletedAndStillRestores() throws {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        let list = IconInstancesListModel(store: store, localization: localization)
        let cpu = try XCTUnwrap(list.ringInstances.first {
            $0.presetID == IconInstancePreset.cpu.rawValue
        })
        let id = IconInstanceRowID.instance(cpu.id)

        list.delete(id)
        XCTAssertNotNil(list.instance(for: id), "the store refuses to delete a built-in")

        var edited = cpu
        edited.isEnabled = true
        edited.name = "Custom CPU"
        edited.nameOverride = "Custom CPU"
        var ring = try XCTUnwrap(edited.content.ring)
        ring.outerRingContent = .systemBattery
        edited.content = .ring(ring)
        store.updateMenuBarInstance(edited)
        let orderBefore = store.menuBarInstances.instances.map(\.id)

        let restored = try XCTUnwrap(list.restorePreset(id: id))
        XCTAssertEqual(restored.id, cpu.id)
        XCTAssertEqual(restored.presetID, IconInstancePreset.cpu.rawValue)
        XCTAssertTrue(restored.isEnabled, "restore preserves the user's switch")
        XCTAssertNil(restored.nameOverride)
        XCTAssertEqual(restored.name, "CPU")
        XCTAssertEqual(restored.content.ring, cpu.content.ring, "the template is restored")
        XCTAssertEqual(store.menuBarInstances.instances.map(\.id), orderBefore)
        XCTAssertEqual(store.menuBarInstances.instances.count, 4)
    }

    func testRestoreActionsRefuseOrdinaryRings() throws {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        let ordinary = MenuBarInstance(name: "Mine", content: .ring(.classic))
        store.updateMenuBarInstance(ordinary)
        let list = IconInstancesListModel(store: store, localization: localization)
        let id = IconInstanceRowID.instance(ordinary.id)

        XCTAssertNil(list.restorePreset(id: id))
        XCTAssertNil(list.restoreDefaultName(id: id))
        XCTAssertNil(list.restorePreset(id: .main))
        XCTAssertNil(list.restoreDefaultName(id: .main))
        XCTAssertEqual(list.instance(for: id)?.name, "Mine")
    }

    func testBuiltInRenameWritesOverrideAndRestoresDefaultNameWithoutChangingContent() throws {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        let list = IconInstancesListModel(store: store, localization: localization)
        let battery = try XCTUnwrap(list.ringInstances.first {
            $0.presetID == IconInstancePreset.batteryPower.rawValue
        })
        let id = IconInstanceRowID.instance(battery.id)
        let originalContent = battery.content

        list.rename(id, to: "  Work Battery  ")
        var after = try XCTUnwrap(list.instance(for: id))
        XCTAssertEqual(after.name, "Work Battery")
        XCTAssertEqual(after.nameOverride, "Work Battery")
        XCTAssertEqual(
            MenuBarInstanceNaming.displayName(for: after, localization: makeLocalization("zh-Hans")),
            "Work Battery",
            "an explicit override does not follow the interface language"
        )

        list.rename(id, to: "   ")
        after = try XCTUnwrap(list.instance(for: id))
        XCTAssertEqual(after.name, "Work Battery", "an empty name is not persisted")

        let restoredName = try XCTUnwrap(list.restoreDefaultName(id: id))
        XCTAssertNil(restoredName.nameOverride)
        XCTAssertEqual(restoredName.name, "Battery & Power")
        XCTAssertEqual(restoredName.content, originalContent, "renaming leaves the design alone")
        XCTAssertFalse(restoredName.isEnabled)
        XCTAssertEqual(restoredName.presetID, IconInstancePreset.batteryPower.rawValue)

        list.rename(id, to: "Work Battery")
        list.rename(id, to: "Battery & Power")
        after = try XCTUnwrap(list.instance(for: id))
        XCTAssertNil(after.nameOverride, "typing the localized default clears the override")
        XCTAssertEqual(after.name, "Battery & Power")
    }

    func testImportingAnExportedBuiltInRingProducesAnOrdinaryInstance() throws {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        let list = IconInstancesListModel(store: store, localization: localization)
        let exported = try XCTUnwrap(list.ringInstances.first {
            $0.presetID == IconInstancePreset.cpu.rawValue
        })
        var copy = exported
        copy.id = UUID()
        copy.name = "Imported CPU"
        copy.nameOverride = "Imported CPU"

        let outcome = list.importRingInstances([copy])

        XCTAssertEqual(outcome.importedIDs, [copy.id])
        let imported = try XCTUnwrap(list.instance(for: .instance(copy.id)))
        XCTAssertNil(imported.presetID)
        XCTAssertNil(imported.nameOverride)
        XCTAssertEqual(imported.name, "Imported CPU")
        list.delete(.instance(copy.id))
        XCTAssertNil(list.instance(for: .instance(copy.id)), "an imported preset is deletable")
    }

    func testDuplicatingABuiltInPresetCopiesItsWholeConfigurationAndBecomesOrdinary() throws {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        IconInstancePresetSeeder.ensureBuiltIns(store: store, localization: localization)
        let list = IconInstancesListModel(store: store, localization: localization)
        let battery = try XCTUnwrap(list.ringInstances.first {
            $0.presetID == IconInstancePreset.batteryPower.rawValue
        })

        let copyID = try XCTUnwrap(list.duplicate(.instance(battery.id)))
        let copy = try XCTUnwrap(list.instance(for: .instance(copyID)))

        XCTAssertNotEqual(copy.id, battery.id)
        XCTAssertNil(copy.presetID)
        XCTAssertNil(copy.nameOverride)
        XCTAssertFalse(copy.isBuiltInPreset)
        XCTAssertEqual(copy.name, "Ring 1")
        XCTAssertEqual(copy.content, battery.content)
        XCTAssertEqual(copy.isEnabled, battery.isEnabled, "a disabled preset copies as disabled")
        XCTAssertEqual(copy.clickAction, battery.clickAction)
        XCTAssertEqual(copy.hoverAction, battery.hoverAction)
        XCTAssertEqual(copy.rightClick, .quickAction("toggleLowPowerMode"))
        XCTAssertEqual(copy.detailPresentation, battery.detailPresentation)
        XCTAssertEqual(list.selection, .instance(copy.id))

        list.delete(.instance(copy.id))
        XCTAssertNil(list.instance(for: .instance(copy.id)))
        XCTAssertNotNil(list.instance(for: .instance(battery.id)))
    }

    func testRenamingAnUnnamedOrdinaryRingToTheDisplayPlaceholderPersists() throws {
        let (store, suite) = makeStore()
        defer { clear(suite) }
        let localization = makeLocalization("en")
        let unnamed = MenuBarInstance(name: "", content: .ring(.classic))
        store.updateMenuBarInstance(unnamed)
        let list = IconInstancesListModel(store: store, localization: localization)
        let id = IconInstanceRowID.instance(unnamed.id)
        let untitled = localization.string(.menuBarEditorUntitled)

        list.rename(id, to: untitled)

        XCTAssertEqual(list.instance(for: id)?.name, untitled)
    }
}
