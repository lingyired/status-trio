import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarInstanceEditorModelTests: XCTestCase {
    private func scratchStore() -> SettingsStore {
        let suite = "menubar.editor.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return SettingsStore(defaults: defaults)
    }

    private func makeModel() -> (MenuBarInstanceEditorModel, SettingsStore) {
        let store = scratchStore()
        var instance = MenuBarInstance(name: "t")
        instance.top = MenuBarLine(elements: [])
        store.updateMenuBarInstance(instance)
        return (MenuBarInstanceEditorModel(instance: instance, store: store), store)
    }

    private func contents(_ model: MenuBarInstanceEditorModel, _ slot: MenuBarLineSlot) -> [MenuBarElementContent] {
        model.elements(slot: slot).map(\.content)
    }

    func testAddElementsOrder() {
        let (model, _) = makeModel()
        model.addTextElement("CPU ", slot: .top)
        model.addMetricElement(.cpuUsage, slot: .top)
        XCTAssertEqual(contents(model, .top), [.text("CPU "), .metric(.cpuUsage)])
    }

    func testBuiltInNameOverrideRoundTripsThroughDefaultName() {
        let store = scratchStore()
        let localization = Localization(
            defaults: UserDefaults(suiteName: "menubar.editor.naming.\(UUID().uuidString)")!,
            preferredLanguages: ["zh-Hans"]
        )
        var builtIn = MenuBarPreset.cpu.makeBuiltIn(localization: localization)
        store.updateMenuBarInstance(builtIn)
        let model = MenuBarInstanceEditorModel(instance: builtIn, store: store)
        let defaultName = localization.string(.menuBarPresetCPU)

        model.setName("My CPU", defaultPresetName: defaultName)
        XCTAssertEqual(model.instance.nameOverride, "My CPU")

        model.setName(defaultName, defaultPresetName: defaultName)
        XCTAssertNil(model.instance.nameOverride)
        XCTAssertEqual(model.instance.name, defaultName)
    }

    func testElementColorIsIndependentPerElement() {
        let (model, _) = makeModel()
        let metricID = model.addMetricElement(.cpuUsage, slot: .top)!
        let textID = model.addTextElement("CPU", slot: .top)!
        model.setElementColor(.fixed(ColorValue(red: 1, green: 0.2, blue: 0.1)),
                              elementID: metricID, slot: .top)

        let elements = model.elements(slot: .top)
        XCTAssertEqual(elements.first(where: { $0.id == metricID })?.color,
                       .fixed(ColorValue(red: 1, green: 0.2, blue: 0.1)))
        XCTAssertNil(elements.first(where: { $0.id == textID })?.color)
    }

    func testElementFontPersistsForMetricAndText() {
        let (model, store) = makeModel()
        let metricID = model.addMetricElement(.diskCombinedUsagePercent, slot: .top)!
        let textID = model.addTextElement("SSD", slot: .top)!

        model.setElementFontFamily("monospaced", elementID: metricID, slot: .top)
        model.setElementFontFamily("serif", elementID: textID, slot: .top)

        let saved = store.menuBarInstances.instances.first?.top?.elements
        XCTAssertEqual(saved?.first(where: { $0.id == metricID })?.fontFamily, "monospaced")
        XCTAssertEqual(saved?.first(where: { $0.id == textID })?.fontFamily, "serif")

        model.setElementFontFamily(nil, elementID: metricID, slot: .top)
        XCTAssertNil(model.elements(slot: .top).first(where: { $0.id == metricID })?.fontFamily)
    }

    func testMoveElement() {
        let (model, _) = makeModel()
        model.addTextElement("A", slot: .top)
        let id = model.addMetricElement(.cpuUsage, slot: .top)!
        model.moveElement(id: id, to: 0, slot: .top)
        XCTAssertEqual(contents(model, .top), [.metric(.cpuUsage), .text("A")])
    }

    func testRemoveElement() {
        let (model, _) = makeModel()
        let id = model.addTextElement("A", slot: .top)!
        model.addTextElement("B", slot: .top)
        model.removeElement(id: id, slot: .top)
        XCTAssertEqual(contents(model, .top), [.text("B")])
    }

    func testMoveElementAcrossLines() {
        let (model, _) = makeModel()
        let id = model.addMetricElement(.cpuUsage, slot: .top)!
        model.moveElement(id: id, from: .top, to: .bottom)
        XCTAssertEqual(contents(model, .top), [])
        XCTAssertEqual(contents(model, .bottom), [.metric(.cpuUsage)])
    }

    func testIconElement() {
        let (model, _) = makeModel()
        model.addIconElement(MenuBarIconSpec(source: .emoji("🔥")), slot: .top)
        guard case .icon? = model.elements(slot: .top).first?.content else { return XCTFail("expected icon") }
    }

    func testSetFontSizeAndResetToAutomatic() {
        let (model, _) = makeModel()
        model.setFontSize(14, slot: .top)
        XCTAssertEqual(model.instance.top?.fontSize, 14)
        XCTAssertNil(model.instance.bottom?.fontSize)
        model.setFontSize(nil, slot: .top)
        XCTAssertNil(model.instance.top?.fontSize)
    }

    func testSetLeadingIconOnOneRowOnly() {
        let (model, _) = makeModel()
        let icon = MenuBarIconSpec(source: .sfSymbol("arrow.up"))
        model.setLeadingIcon(icon, slot: .top)
        XCTAssertEqual(model.instance.top?.leadingIcon, icon)
        XCTAssertNil(model.instance.bottom?.leadingIcon)
    }

    func testEditorKeepsVisibilityChangedFromTheList() {
        let (model, store) = makeModel()
        var latest = store.menuBarInstances.instances[0]
        latest.isEnabled = false
        store.updateMenuBarInstance(latest)

        model.addTextElement("CPU ", slot: .top)

        XCTAssertFalse(store.menuBarInstances.instances[0].isEnabled)
    }

    func testPreviewUsesRenderer() {
        let (model, _) = makeModel()
        model.addMetricElement(.cpuUsage, slot: .top)
        XCTAssertNotNil(model.previewImage())
    }

    func testEditWritesStore() {
        let (model, store) = makeModel()
        model.addTextElement("X", slot: .top)
        XCTAssertEqual(store.menuBarInstances.instances.first?.top?.elements.map(\.content), [.text("X")])
    }

    func testPaddingClamped() {
        let (model, _) = makeModel()
        model.setPadding(inner: 99, outer: -5)
        XCTAssertEqual(model.instance.innerPadding, 24)
        XCTAssertEqual(model.instance.outerMargin, 0)
    }

    func testAsymmetricLayoutSwitchResetsBothRowFonts() {
        let (model, _) = makeModel()
        model.addMetricElement(.cpuUsage, slot: .top)
        model.addMetricElement(.memoryUsage, slot: .bottom)
        model.setFontSize(15, slot: .top)
        model.setFontSize(14, slot: .bottom)

        model.setLayoutMode(.doubleLineLargeTop)
        XCTAssertNil(model.instance.top?.fontSize)
        XCTAssertNil(model.instance.bottom?.fontSize)

        model.setFontSize(15, slot: .top)
        model.setFontSize(14, slot: .bottom)
        model.setLayoutMode(.doubleLineLargeBottom)
        XCTAssertNil(model.instance.top?.fontSize)
        XCTAssertNil(model.instance.bottom?.fontSize)
    }

    func testLayoutModeSwitchKeepsBottom() {
        let (model, _) = makeModel()
        model.addMetricElement(.gpuUsage, slot: .bottom)
        model.setLayoutMode(.doubleLine)
        model.setLayoutMode(.singleLine)
        XCTAssertNotNil(model.instance.bottom)
        XCTAssertEqual(contents(model, .bottom), [.metric(.gpuUsage)])
    }

    func testBatterySourceColorFollowsLiveBatteryState() {
        let (model, _) = makeModel()
        model.addMetricElement(.batteryLevel, slot: .top)
        guard let element = model.elements(slot: .top).first else {
            return XCTFail("missing battery element")
        }

        // A normally discharging battery paints the ring in the system label
        // colour, so the inherited colour is the template ink (nil).
        XCTAssertNil(model.dataSourceColor(for: element, darkAppearance: true))

        model.updateLiveBattery(
            BatteryStatus(
                rawPercentage: 50,
                isPresent: true,
                isCharging: true,
                isLowPowerMode: false,
                isConnectedToPower: true
            ),
            isHighPowerMode: false
        )
        let charging = model.dataSourceColor(for: element, darkAppearance: true)
        XCTAssertNotNil(charging)

        model.updateLiveBattery(
            BatteryStatus(
                rawPercentage: 8,
                isPresent: true,
                isCharging: false,
                isLowPowerMode: false,
                isConnectedToPower: false
            ),
            isHighPowerMode: false
        )
        let critical = model.dataSourceColor(for: element, darkAppearance: true)
        XCTAssertNotNil(critical)
        XCTAssertNotEqual(charging, critical)
    }

    func testDataSourceColorIsNilForMetricsWithoutColor() {
        let (model, _) = makeModel()
        model.addMetricElement(.wifiConnectionStatus, slot: .top)
        guard let element = model.elements(slot: .top).first else {
            return XCTFail("missing element")
        }
        XCTAssertNil(model.dataSourceColor(for: element, darkAppearance: false))
    }
}
