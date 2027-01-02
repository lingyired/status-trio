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
        let instance = MenuBarInstance(name: "t", top: MenuBarLine(elements: []))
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

        let saved = store.menuBarInstances.instances.first?.content.lines?.top?.elements
        XCTAssertEqual(saved?.first(where: { $0.id == metricID })?.fontFamily, "monospaced")
        XCTAssertEqual(saved?.first(where: { $0.id == textID })?.fontFamily, "serif")

        model.setElementFontFamily(nil, elementID: metricID, slot: .top)
        XCTAssertNil(model.elements(slot: .top).first(where: { $0.id == metricID })?.fontFamily)
    }

    func testElementStyleOverridesPersistAndClear() {
        let (model, store) = makeModel()
        let id = model.addMetricElement(.systemPower, slot: .top)!

        model.setElementFontSize(15, elementID: id, slot: .top)
        model.setElementBold(true, elementID: id, slot: .top)
        model.setElementMonospacedDigits(false, elementID: id, slot: .top)

        let saved = store.menuBarInstances.instances.first?.content.lines?.top?
            .elements.first { $0.id == id }
        XCTAssertEqual(saved?.fontSize, 15)
        XCTAssertEqual(saved?.isBold, true)
        XCTAssertEqual(saved?.usesMonospacedDigits, false)

        model.setElementFontSize(nil, elementID: id, slot: .top)
        model.setElementBold(nil, elementID: id, slot: .top)
        model.setElementMonospacedDigits(nil, elementID: id, slot: .top)
        let cleared = model.elements(slot: .top).first { $0.id == id }
        XCTAssertNil(cleared?.fontSize)
        XCTAssertNil(cleared?.isBold)
        XCTAssertNil(cleared?.usesMonospacedDigits)
    }

    func testElementFontSizeClampsToTheSharedRange() {
        let (model, _) = makeModel()
        let id = model.addTextElement("x", slot: .top)!
        model.setElementFontSize(99, elementID: id, slot: .top)
        XCTAssertEqual(model.elements(slot: .top).first { $0.id == id }?.fontSize, 18)
        model.setElementFontSize(2, elementID: id, slot: .top)
        XCTAssertEqual(model.elements(slot: .top).first { $0.id == id }?.fontSize, 8)
    }

    func testUseRowFontClearsOnlyTheSelectedElementsTypography() throws {
        let (model, store) = makeModel()
        let top = try XCTUnwrap(model.addMetricElement(.inputPower, slot: .top))
        let bottom = try XCTUnwrap(model.addMetricElement(.systemPower, slot: .bottom))
        let unit = try XCTUnwrap(model.addTextElement("W", slot: .bottom))
        model.setElementBold(true, elementID: top, slot: .top)
        model.setElementColor(.systemDefault, elementID: bottom, slot: .bottom)
        model.setElementMonospacedDigits(false, elementID: bottom, slot: .bottom)
        model.setMonospacedDigits(true, slot: .bottom)
        XCTAssertEqual(model.fontOverrides(slot: .bottom).map(\.id), [bottom])
        XCTAssertEqual(model.fontOverrides(slot: .bottom).first?.usesMonospacedDigits, false)

        model.setElementFontSize(11, elementID: bottom, slot: .bottom)
        model.setElementFontFamily("serif", elementID: bottom, slot: .bottom)
        model.setElementBold(false, elementID: bottom, slot: .bottom)
        model.setElementFontSize(8, elementID: unit, slot: .bottom)
        model.useRowFont(elementID: bottom, slot: .bottom)

        let saved = try XCTUnwrap(store.menuBarInstances.instances.first?.content.lines)
        XCTAssertEqual(saved.top?.elements.first?.isBold, true)
        XCTAssertEqual(saved.bottom?.elements.first, MenuBarElement(
            id: bottom, content: .metric(.systemPower), color: .systemDefault
        ))
        XCTAssertEqual(saved.bottom?.usesMonospacedDigits, true)
        XCTAssertEqual(model.fontOverrides(slot: .bottom).map(\.id), [unit])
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
        XCTAssertEqual(model.lineContent.top?.fontSize, 14)
        XCTAssertNil(model.lineContent.bottom?.fontSize)
        model.setFontSize(nil, slot: .top)
        XCTAssertNil(model.lineContent.top?.fontSize)
    }

    func testSetLeadingIconOnOneRowOnly() {
        let (model, _) = makeModel()
        let icon = MenuBarIconSpec(source: .sfSymbol("arrow.up"))
        model.setLeadingIcon(icon, slot: .top)
        XCTAssertEqual(model.lineContent.top?.leadingIcon, icon)
        XCTAssertNil(model.lineContent.bottom?.leadingIcon)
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
        XCTAssertEqual(store.menuBarInstances.instances.first?.content.lines?.top?.elements.map(\.content), [.text("X")])
    }

    // MARK: - Shared interaction edits

    private func lineInstance(
        innerPadding: Double = 0,
        outerMargin: Double = 4
    ) -> MenuBarInstance {
        MenuBarInstance(
            name: "t",
            top: MenuBarLine(elements: []),
            innerPadding: innerPadding,
            outerMargin: outerMargin
        )
    }

    /// The editor adopts the interaction group's edits through
    /// `applyInteractionChange`; the group owns the clamps the old
    /// `setPadding` / `setMinimumWidth` setters used.
    func testInnerPaddingEditClampsToTheSliderRange() {
        let instance = lineInstance(innerPadding: 12, outerMargin: 9)
        XCTAssertEqual(
            MenuBarInstanceInteractionEdits.innerPadding(99, in: instance).content.lines?.innerPadding,
            24,
            "an oversized padding must clamp to the slider maximum"
        )
        XCTAssertEqual(
            MenuBarInstanceInteractionEdits.innerPadding(-5, in: instance).content.lines?.innerPadding,
            0,
            "a negative padding must clamp to the slider minimum"
        )
    }

    /// A half-point gap would move the second row off the device pixel grid, so
    /// the edit rounds instead of keeping the slider's fractional value.
    func testLineSpacingEditRoundsAndClamps() {
        let instance = lineInstance(innerPadding: 0)
        XCTAssertEqual(
            MenuBarInstanceInteractionEdits.lineSpacing(3.4, in: instance).content.lines?.lineSpacing,
            3
        )
        XCTAssertEqual(
            MenuBarInstanceInteractionEdits.lineSpacing(99, in: instance).content.lines?.lineSpacing,
            8
        )
        XCTAssertEqual(
            MenuBarInstanceInteractionEdits.lineSpacing(-1.6, in: instance).content.lines?.lineSpacing,
            -2
        )
        XCTAssertEqual(
            MenuBarInstanceInteractionEdits.lineSpacing(-99, in: instance).content.lines?.lineSpacing,
            -3
        )
        XCTAssertEqual(MenuBarLineContent.clampedLineSpacing(.nan), 0)
        XCTAssertEqual(MenuBarLineContent.clampedLineSpacing(-.infinity), 0)
    }

    func testMinimumWidthEditUsesTheSameClampAndZeroMeansUnset() {
        let instance = lineInstance(innerPadding: 12, outerMargin: 9)
        let cases: [(input: Double, expected: Double?)] = [
            (0, nil),
            (10, 20),
            (500, 400),
            (120, 120),
        ]
        for testCase in cases {
            XCTAssertEqual(
                MenuBarInstanceInteractionEdits
                    .minimumWidth(testCase.input, in: instance)
                    .content.lines?.minimumWidth,
                testCase.expected,
                "minimum width \(testCase.input)"
            )
        }
    }

    func testInteractionEditsKeepTheFieldsTheyDoNotOwn() {
        var instance = lineInstance(innerPadding: 12, outerMargin: 9)
        instance.clickAction = .panel("cpu")
        instance.hoverAction = .panel("gpu")
        instance.rightClick = .quickAction("toggleSleep")

        let padded = MenuBarInstanceInteractionEdits.innerPadding(99, in: instance)
        XCTAssertEqual(padded.content.lines?.innerPadding, 24)
        XCTAssertEqual(
            padded.content.lines?.outerMargin,
            9,
            "editing the inner padding must not rewrite the outer margin"
        )
        XCTAssertEqual(padded.clickAction, .panel("cpu"))
        XCTAssertEqual(padded.hoverAction, .panel("gpu"))
        XCTAssertEqual(padded.rightClick, .quickAction("toggleSleep"))

        let clicked = MenuBarInstanceInteractionEdits.click(.panel("memory"), in: instance)
        XCTAssertEqual(clicked.clickAction, .panel("memory"))
        XCTAssertEqual(clicked.hoverAction, .panel("gpu"), "the click edit must not rewrite hover")
        XCTAssertEqual(clicked.rightClick, .quickAction("toggleSleep"))
        XCTAssertEqual(clicked.content, instance.content, "the click edit must leave the line alone")
    }

    func testClickEditWritesPresentationTogether() {
        let instance = lineInstance(innerPadding: 12, outerMargin: 9)
        let detail = MenuBarInstanceInteractionEdits.click(
            .panel("battery"),
            presentation: .withSummary,
            in: instance
        )
        XCTAssertEqual(detail.clickAction, .panel("battery"))
        XCTAssertEqual(detail.detailPresentation, .withSummary)

        // Selecting the summary or an external action cannot keep a stale
        // "summary + detail" choice.
        let summary = MenuBarInstanceInteractionEdits.click(
            .panel("summary"),
            presentation: .withSummary,
            in: detail
        )
        XCTAssertEqual(summary.clickAction, .panel("summary"))
        XCTAssertEqual(summary.detailPresentation, .detailOnly)

        let detailOnly = MenuBarInstanceInteractionEdits.click(
            .panel("battery"),
            presentation: .detailOnly,
            in: detail
        )
        XCTAssertEqual(detailOnly.detailPresentation, .detailOnly)
    }

    func testApplyInteractionChangeWritesTheStoreAndKeepsTheListVisibility() throws {
        let store = scratchStore()
        let instance = lineInstance(innerPadding: 12, outerMargin: 9)
        store.updateMenuBarInstance(instance)
        let model = MenuBarInstanceEditorModel(instance: instance, store: store)

        // The list owns the visibility switch, so hide the instance after the
        // editor took its copy; the write-back must not turn it back on.
        var hidden = instance
        hidden.isEnabled = false
        store.updateMenuBarInstance(hidden)

        model.applyInteractionChange(
            MenuBarInstanceInteractionEdits.click(.panel("memory"), in: model.instance)
        )

        let stored = try XCTUnwrap(store.menuBarInstances.instances.first { $0.id == instance.id })
        XCTAssertEqual(stored.clickAction, .panel("memory"), "applyInteractionChange must persist through the store")
        XCTAssertFalse(stored.isEnabled, "the list's visibility switch must win over the editor's copy")
    }

    func testAsymmetricLayoutSwitchResetsBothRowFonts() {
        let (model, _) = makeModel()
        model.addMetricElement(.cpuUsage, slot: .top)
        model.addMetricElement(.memoryUsage, slot: .bottom)
        model.setFontSize(15, slot: .top)
        model.setFontSize(14, slot: .bottom)

        model.setLayoutMode(.doubleLineLargeTop)
        XCTAssertNil(model.lineContent.top?.fontSize)
        XCTAssertNil(model.lineContent.bottom?.fontSize)

        model.setFontSize(15, slot: .top)
        model.setFontSize(14, slot: .bottom)
        model.setLayoutMode(.doubleLineLargeBottom)
        XCTAssertNil(model.lineContent.top?.fontSize)
        XCTAssertNil(model.lineContent.bottom?.fontSize)
    }

    func testLayoutModeSwitchKeepsBottom() {
        let (model, _) = makeModel()
        model.addMetricElement(.gpuUsage, slot: .bottom)
        model.setLayoutMode(.doubleLine)
        model.setLayoutMode(.singleLine)
        XCTAssertNotNil(model.lineContent.bottom)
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
