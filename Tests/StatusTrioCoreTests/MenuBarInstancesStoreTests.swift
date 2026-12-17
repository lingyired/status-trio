import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarInstancesStoreTests: XCTestCase {
    private func scratchDefaults() -> UserDefaults {
        let suite = "menubar.store.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func storedState(
        in defaults: UserDefaults
    ) throws -> MenuBarInstancesPersistenceState {
        let data = try XCTUnwrap(
            defaults.data(forKey: SettingsStore.menuBarInstancesV3DefaultsKey)
        )
        return try JSONDecoder().decode(
            MenuBarInstancesPersistenceState.self,
            from: data
        )
    }

    private func writeState(
        _ state: MenuBarInstancesPersistenceState,
        to defaults: UserDefaults
    ) throws {
        defaults.set(
            try JSONEncoder().encode(state),
            forKey: SettingsStore.menuBarInstancesV3DefaultsKey
        )
    }

    private func storedLegacyConfiguration(
        in defaults: UserDefaults
    ) throws -> MenuBarInstancesConfiguration {
        let data = try XCTUnwrap(
            defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey)
        )
        return try JSONDecoder().decode(
            MenuBarInstancesConfiguration.self,
            from: data
        )
    }

    private func storedLegacySchemaVersion(
        in defaults: UserDefaults
    ) throws -> Int {
        let data = try XCTUnwrap(
            defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey)
        )
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        return try XCTUnwrap(object["schemaVersion"] as? Int)
    }

    private func removingNestedContent(from data: Data) throws -> Data {
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        var root = object
        var instances = try XCTUnwrap(root["instances"] as? [[String: Any]])
        for index in instances.indices {
            instances[index].removeValue(forKey: "content")
        }
        root["instances"] = instances
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func removingLegacyTopLevelFields(from data: Data) throws -> Data {
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        var root = object
        var instances = try XCTUnwrap(root["instances"] as? [[String: Any]])
        let legacyKeys = [
            "layoutMode", "top", "bottom", "leadingIcon", "lineSpacing",
            "innerPadding", "outerMargin", "minimumWidth",
        ]
        for index in instances.indices {
            for key in legacyKeys {
                instances[index].removeValue(forKey: key)
            }
        }
        root["instances"] = instances
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func writeInterruptedState(
        configuration: MenuBarInstancesConfiguration,
        previous: MenuBarInstancesConfiguration,
        to defaults: UserDefaults
    ) throws {
        try writeState(
            MenuBarInstancesPersistenceState(
                configuration: configuration,
                previousLegacyProjection: previous,
                pendingLegacyProjection: configuration.legacyProjection
            ),
            to: defaults
        )
    }

    private func writeFlatLegacy(
        _ instances: [MenuBarInstance],
        to defaults: UserDefaults
    ) throws {
        let projection = MenuBarInstancesConfiguration(
            instances: instances
        ).legacyProjection
        defaults.set(
            try removingNestedContent(
                from: JSONEncoder().encode(projection)
            ),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )
    }

    private func fixedInstance(
        id: String,
        name: String,
        elementID: String,
        metric: MenuBarMetricID = .cpuUsage
    ) -> MenuBarInstance {
        MenuBarInstance(
            id: UUID(uuidString: id)!,
            name: name,
            layoutMode: .singleLine,
            top: MenuBarLine(elements: [
                MenuBarElement(
                    id: UUID(uuidString: elementID)!,
                    content: .text("CPU "),
                    fontSize: 14,
                    isBold: true,
                    usesMonospacedDigits: false
                ),
                MenuBarElement(content: .metric(metric)),
            ])
        )
    }

    private func mergedNames(
        baseline: [String],
        legacy: [String]
    ) throws -> [String] {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instances = baseline.enumerated().map { index, name in
            fixedInstance(
                id: String(
                    format: "%08x-1111-1111-1111-111111111111",
                    index + 1
                ),
                name: name,
                elementID: String(
                    format: "AAAAAAAA-0000-0000-0000-%012x",
                    index + 1
                )
            )
        }
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: instances
        )
        let storedLegacy = try storedLegacyConfiguration(in: defaults)
        let byName = Dictionary(
            uniqueKeysWithValues: storedLegacy.instances.map {
                ($0.name, $0)
            }
        )
        var nextID = 900
        var legacyInstances: [MenuBarInstance] = []
        for name in legacy {
            if let existing = byName[name] {
                legacyInstances.append(existing)
            } else {
                legacyInstances.append(
                    fixedInstance(
                        id: String(
                            format: "%08x-2222-2222-2222-222222222222",
                            nextID
                        ),
                        name: name,
                        elementID: String(
                            format: "BBBBBBBB-0000-0000-0000-%012x",
                            nextID
                        )
                    )
                )
                nextID += 1
            }
        }
        let oldBuild = MenuBarInstancesConfiguration(
            schemaVersion: storedLegacy.schemaVersion,
            instances: legacyInstances
        )
        defaults.set(
            try removingNestedContent(
                from: JSONEncoder().encode(oldBuild)
            ),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )
        return SettingsStore(defaults: defaults).menuBarInstances.instances
            .map(\.name)
    }

    func testDefaultEmpty() {
        let store = SettingsStore(defaults: scratchDefaults())
        XCTAssertTrue(store.menuBarInstances.instances.isEmpty)
        XCTAssertEqual(store.menuBarInstances.schemaVersion, 3)
    }

    func testPersistAndReload() {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instance = MenuBarInstance.default()
        store.updateMenuBarInstance(instance)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.count, 1)
        XCTAssertEqual(reloaded.menuBarInstances.instances.first?.id, instance.id)
    }

    func testSameRoundedFontSizeDoesNotRewriteCompatibilityState() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instance = MenuBarInstance.default()
        store.updateMenuBarInstance(instance)
        let stored = try XCTUnwrap(store.menuBarInstances.instances.first)
        let model = MenuBarInstanceEditorModel(instance: stored, store: store)

        model.setFontSize(12, slot: .top)
        let saved = try storedState(in: defaults)
        let legacyData = defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey)
        for _ in 0..<10 { model.setFontSize(12, slot: .top) }

        XCTAssertEqual(try storedState(in: defaults).previousLegacyStamp, saved.previousLegacyStamp)
        XCTAssertEqual(defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey), legacyData)
        model.setFontSize(13, slot: .top)
        XCTAssertNotEqual(try storedState(in: defaults).previousLegacyStamp, saved.previousLegacyStamp)
        XCTAssertEqual(store.menuBarInstances.instances.first?.content.lines?.top?.fontSize, 13)
    }

    func testDeleteRemoves() {
        let store = SettingsStore(defaults: scratchDefaults())
        let a = MenuBarInstance.default()
        let b = MenuBarInstance.default()
        store.updateMenuBarInstance(a)
        store.updateMenuBarInstance(b)
        store.deleteMenuBarInstance(id: a.id)
        XCTAssertEqual(store.menuBarInstances.instances.map(\.id), [b.id])
    }

    func testMoveReordersAndPersists() {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let a = MenuBarInstance(name: "a", top: MenuBarLine(segments: [.metric(.cpuUsage)]))
        let b = MenuBarInstance(name: "b", top: MenuBarLine(segments: [.metric(.gpuUsage)]))
        store.updateMenuBarInstance(a)
        store.updateMenuBarInstance(b)
        XCTAssertEqual(store.menuBarInstances.instances.map(\.name), ["a", "b"])
        store.moveMenuBarInstance(from: 0, to: 1)
        XCTAssertEqual(store.menuBarInstances.instances.map(\.name), ["b", "a"])

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.map(\.name), ["b", "a"])
    }

    func testCorruptDataFallsBackToEmpty() {
        let defaults = scratchDefaults()
        defaults.set(Data("not json".utf8), forKey: SettingsStore.menuBarInstancesDefaultsKey)
        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.menuBarInstances.instances.isEmpty)
    }

    func testWritesReadableV1ProjectionAndV3FullState() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let text = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Text",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration.primaryMetric = .gpuUsage
        let ring = MenuBarInstance(
            id: UUID(uuidString: "99999999-9999-9999-9999-999999999999")!,
            name: "Battery Ring",
            content: .ring(ringFields)
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [text, ring]
        )

        let legacyData = try XCTUnwrap(
            defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey)
        )
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: legacyData) as? [String: Any]
        )
        let legacyInstances = try XCTUnwrap(
            object["instances"] as? [[String: Any]]
        )
        XCTAssertEqual(legacyInstances.count, 2)
        XCTAssertEqual(legacyInstances[0]["layoutMode"] as? String, "singleLine")
        XCTAssertNotNil(legacyInstances[0]["top"])
        XCTAssertEqual(legacyInstances[1]["layoutMode"] as? String, "singleLine")
        let ringTop = try XCTUnwrap(
            legacyInstances[1]["top"] as? [String: Any]
        )
        let ringElements = try XCTUnwrap(
            ringTop["elements"] as? [[String: Any]]
        )
        let ringText = try XCTUnwrap(
            ringElements[0]["content"] as? [String: Any]
        )
        XCTAssertEqual(ringText["text"] as? String, "Battery Ring")

        let state = try storedState(in: defaults)
        XCTAssertNil(state.pendingLegacyProjection)
        XCTAssertEqual(
            state.configuration.instances.first { $0.id == ring.id }?.content.ring,
            ringFields
        )
        XCTAssertEqual(
            state.previousLegacyProjection.instances.map(\.id),
            [text.id, ring.id]
        )
    }

    func testLegacyEditReorderAndDeleteMergeWithoutRevivingRing() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let textID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let textElementID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
        let deletedID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let ringID = UUID(uuidString: "99999999-9999-9999-9999-999999999999")!
        let text = fixedInstance(
            id: textID.uuidString,
            name: "Text",
            elementID: textElementID.uuidString
        )
        let deleted = fixedInstance(
            id: deletedID.uuidString,
            name: "Delete me",
            elementID: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
        )
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration.primaryMetric = .gpuUsage
        ringFields.centerMetric = .memoryUsage
        let ring = MenuBarInstance(
            id: ringID,
            name: "Battery Ring",
            content: .ring(ringFields)
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [text, deleted, ring]
        )

        let conservativeLegacyData = try XCTUnwrap(
            defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey)
        )
        let flatData = try removingNestedContent(from: conservativeLegacyData)
        var root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: flatData) as? [String: Any]
        )
        var instances = try XCTUnwrap(root["instances"] as? [[String: Any]])
        instances.removeAll {
            $0["id"] as? String == deletedID.uuidString
        }
        let textIndex = try XCTUnwrap(
            instances.firstIndex { $0["id"] as? String == textID.uuidString }
        )
        var textObject = instances[textIndex]
        var top = try XCTUnwrap(textObject["top"] as? [String: Any])
        var elements = try XCTUnwrap(top["elements"] as? [[String: Any]])
        let editedIndex = try XCTUnwrap(
            elements.firstIndex {
                $0["id"] as? String == textElementID.uuidString
            }
        )
        var content = try XCTUnwrap(
            elements[editedIndex]["content"] as? [String: Any]
        )
        content["text"] = "EDITED "
        elements[editedIndex]["content"] = content
        top["elements"] = elements
        textObject["top"] = top
        instances.remove(at: textIndex)
        instances.append(textObject)
        root["instances"] = instances
        defaults.set(
            try JSONSerialization.data(withJSONObject: root),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.map(\.id),
            [ringID, textID]
        )
        let mergedText = try XCTUnwrap(
            reloaded.menuBarInstances.instances.first { $0.id == textID }
        )
        let mergedElements = try XCTUnwrap(
            mergedText.content.lines?.top?.elements
        )
        XCTAssertEqual(mergedElements.count, 2)
        XCTAssertEqual(mergedElements[0].id, textElementID)
        XCTAssertEqual(mergedElements[0].content, .text("EDITED "))
        XCTAssertEqual(mergedElements[0].fontSize, 14)
        XCTAssertEqual(mergedElements[0].isBold, true)
        XCTAssertEqual(mergedElements[0].usesMonospacedDigits, false)
        let mergedRing = try XCTUnwrap(
            reloaded.menuBarInstances.instances.first { $0.id == ringID }
        )
        XCTAssertEqual(mergedRing.content.ring, ringFields)

        let repairedLegacy = try storedLegacyConfiguration(in: defaults)
        XCTAssertEqual(repairedLegacy.instances.map(\.id), [ringID, textID])
        let repairedText = try XCTUnwrap(
            repairedLegacy.instances.first { $0.id == textID }
        )
        XCTAssertEqual(
            repairedText.content.lines?.top?.elements.first?.content,
            .text("EDITED ")
        )
    }

    func testMergeKeepsV3OnlyInstanceMissingFromTheLegacyProjection() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let text = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Original",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(text)
        let savedState = try storedState(in: defaults)

        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration.primaryMetric = .gpuUsage
        let ring = MenuBarInstance(
            id: UUID(uuidString: "99999999-9999-9999-9999-999999999999")!,
            name: "New ring",
            content: .ring(ringFields)
        )
        let fullWithNewRing = MenuBarInstancesConfiguration(
            instances: [text, ring]
        )
        let projectionWithoutRing = MenuBarInstancesConfiguration(
            instances: [text]
        ).legacyProjection
        try writeState(
            MenuBarInstancesPersistenceState(
                configuration: fullWithNewRing,
                previousLegacyProjection: savedState.previousLegacyProjection,
                pendingLegacyProjection: projectionWithoutRing
            ),
            to: defaults
        )

        var legacyEdited = text
        legacyEdited.name = "Edited while downgraded"
        let legacyData = try removingNestedContent(
            from: JSONEncoder().encode(
                MenuBarInstancesConfiguration(instances: [legacyEdited]).legacyProjection
            )
        )
        defaults.set(
            legacyData,
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.map(\.id),
            [text.id, ring.id]
        )
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.first?.name,
            "Edited while downgraded"
        )
        let preservedRing = try XCTUnwrap(
            reloaded.menuBarInstances.instances.last
        )
        XCTAssertEqual(preservedRing.content.ring, ringFields)
    }

    func testInterruptedPendingWriteThenLegacyEditKeepsNewOnlyRing() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let textID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let text = fixedInstance(
            id: textID.uuidString,
            name: "Original",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(text)
        let savedState = try storedState(in: defaults)

        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration.primaryMetric = .gpuUsage
        let ring = MenuBarInstance(
            id: UUID(uuidString: "99999999-9999-9999-9999-999999999999")!,
            name: "New ring",
            content: .ring(ringFields)
        )
        let fullWithRing = MenuBarInstancesConfiguration(instances: [text, ring])
        // The v3 intermediate was written, but the old key still points at the
        // committed projection without the ring.
        try writeState(
            MenuBarInstancesPersistenceState(
                configuration: fullWithRing,
                previousLegacyProjection: savedState.previousLegacyProjection,
                pendingLegacyProjection: fullWithRing.legacyProjection
            ),
            to: defaults
        )

        var editedText = text
        editedText.name = "Edited while downgraded"
        let legacyData = try removingNestedContent(
            from: JSONEncoder().encode(
                MenuBarInstancesConfiguration(instances: [editedText])
                    .legacyProjection
            )
        )
        defaults.set(
            legacyData,
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.map(\.id),
            [textID, ring.id]
        )
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.first?.name,
            "Edited while downgraded"
        )
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.last?.content.ring,
            ringFields
        )
    }

    func testInterruptedPendingElementAdditionThenLegacyEditKeepsNewElement() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let textID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let text = fixedInstance(
            id: textID.uuidString,
            name: "Original",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        let originalElements = try XCTUnwrap(text.content.lines?.top?.elements)
        XCTAssertEqual(originalElements.count, 2)
        store.updateMenuBarInstance(text)
        let savedState = try storedState(in: defaults)

        let newElementID = UUID(uuidString: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD")!
        var full = text
        guard case .lines(var fullLines) = full.content,
              var fullTop = fullLines.top else {
            return XCTFail("expected a text instance")
        }
        fullTop.elements.append(
            MenuBarElement(id: newElementID, content: .text("NEW "))
        )
        fullLines.top = fullTop
        full.content = .lines(fullLines)
        let fullWithElement = MenuBarInstancesConfiguration(instances: [full])
        try writeState(
            MenuBarInstancesPersistenceState(
                configuration: fullWithElement,
                previousLegacyProjection: savedState.previousLegacyProjection,
                pendingLegacyProjection: fullWithElement.legacyProjection
            ),
            to: defaults
        )

        var edited = text
        guard case .lines(var editedLines) = edited.content,
              var editedTop = editedLines.top else {
            return XCTFail("expected a text instance")
        }
        editedTop.elements[0].content = .text("EDITED ")
        editedLines.top = editedTop
        edited.content = .lines(editedLines)
        let legacyData = try removingNestedContent(
            from: JSONEncoder().encode(
                MenuBarInstancesConfiguration(instances: [edited])
                    .legacyProjection
            )
        )
        defaults.set(
            legacyData,
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        let mergedElements = try XCTUnwrap(
            reloaded.menuBarInstances.instances.first?
                .content.lines?.top?.elements
        )
        XCTAssertEqual(
            mergedElements.map(\.id),
            originalElements.map(\.id) + [newElementID]
        )
        XCTAssertEqual(mergedElements.first?.content, .text("EDITED "))
        XCTAssertEqual(mergedElements.last?.content, .text("NEW "))
    }

    func testPendingEditToAAndLegacyEditToBKeepBoth() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instanceA = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "A",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        let instanceB = fixedInstance(
            id: "22222222-2222-2222-2222-222222222222",
            name: "B",
            elementID: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB",
            metric: .gpuUsage
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [instanceA, instanceB]
        )
        let savedState = try storedState(in: defaults)

        var pendingA = instanceA
        pendingA.name = "A pending"
        try writeInterruptedState(
            configuration: MenuBarInstancesConfiguration(
                instances: [pendingA, instanceB]
            ),
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        var legacyB = instanceB
        legacyB.name = "B legacy"
        try writeFlatLegacy([instanceA, legacyB], to: defaults)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.map(\.name),
            ["A pending", "B legacy"]
        )
    }

    func testLegacyRenameKeepsPendingFontAndLayoutChanges() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instance = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Original",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(instance)
        let savedState = try storedState(in: defaults)

        var pending = instance
        pending.name = "Pending rename"
        guard case .lines(var lines) = pending.content,
              var top = lines.top else {
            return XCTFail("expected a text instance")
        }
        top.fontSize = 14
        lines.layoutMode = .doubleLine
        lines.top = top
        lines.bottom = MenuBarLine(elements: [
            MenuBarElement(content: .metric(.gpuUsage))
        ])
        lines.innerPadding = 6
        pending.content = .lines(lines)

        try writeInterruptedState(
            configuration: MenuBarInstancesConfiguration(instances: [pending]),
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        var legacy = instance
        legacy.name = "Legacy rename"
        try writeFlatLegacy([legacy], to: defaults)

        let reloaded = SettingsStore(defaults: defaults)
        let merged = try XCTUnwrap(reloaded.menuBarInstances.instances.first)
        XCTAssertEqual(merged.name, "Legacy rename")
        let mergedLines = try XCTUnwrap(merged.content.lines)
        XCTAssertEqual(mergedLines.layoutMode, .doubleLine)
        XCTAssertEqual(mergedLines.top?.fontSize, 14)
        XCTAssertEqual(mergedLines.top?.elements.first?.fontSize, 14)
        XCTAssertEqual(
            mergedLines.bottom?.elements.first?.content,
            .metric(.gpuUsage)
        )
        XCTAssertEqual(mergedLines.innerPadding, 6)
    }

    func testLegacyEditKeepsPendingDetailPresentation() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instance = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Original",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(instance)
        let savedState = try storedState(in: defaults)

        var pending = instance
        pending.clickAction = .panel("battery")
        pending.detailPresentation = .withSummary
        try writeInterruptedState(
            configuration: MenuBarInstancesConfiguration(instances: [pending]),
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        var legacy = instance
        legacy.name = "Legacy rename"
        try writeFlatLegacy([legacy], to: defaults)

        let reloaded = SettingsStore(defaults: defaults)
        let merged = try XCTUnwrap(reloaded.menuBarInstances.instances.first)
        XCTAssertEqual(merged.name, "Legacy rename")
        XCTAssertEqual(merged.detailPresentation, .withSummary)
    }

    func testValidatedResetsPresentationWhenClickActionIsNotDetail() {
        var instance = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Summary",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        instance.clickAction = .panel("summary")
        instance.detailPresentation = .withSummary

        let validated = MenuBarInstancesConfiguration(instances: [instance])
            .validated().config
        XCTAssertEqual(validated.instances.first?.detailPresentation, .detailOnly)
    }

    func testValidatedKeepsPresentationForDetailRoute() {
        var instance = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Battery",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        instance.clickAction = .panel("battery")
        instance.detailPresentation = .withSummary

        let validated = MenuBarInstancesConfiguration(instances: [instance])
            .validated().config
        XCTAssertEqual(validated.instances.first?.detailPresentation, .withSummary)
    }

    func testLegacyCrossRowMoveKeepsPendingElementStyles() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instanceID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let movedID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
        let otherID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!
        let metricID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000003")!
        let instance = MenuBarInstance(
            id: instanceID,
            name: "Cross row",
            layoutMode: .doubleLine,
            top: MenuBarLine(elements: [
                MenuBarElement(id: movedID, content: .text("TOP ")),
                MenuBarElement(id: otherID, content: .text("OTHER ")),
            ]),
            bottom: MenuBarLine(elements: [
                MenuBarElement(id: metricID, content: .metric(.cpuUsage)),
            ])
        )
        store.updateMenuBarInstance(instance)
        let savedState = try storedState(in: defaults)

        var pending = instance
        guard case .lines(var pendingLines) = pending.content,
              var pendingTop = pendingLines.top,
              let pendingIndex = pendingTop.elements.firstIndex(
                  where: { $0.id == movedID }
              ) else {
            return XCTFail("expected a two-line text fixture")
        }
        pendingTop.elements[pendingIndex].fontSize = 17
        pendingTop.elements[pendingIndex].isBold = true
        pendingTop.elements[pendingIndex].usesMonospacedDigits = false
        pendingLines.top = pendingTop
        pending.content = .lines(pendingLines)
        try writeInterruptedState(
            configuration: MenuBarInstancesConfiguration(instances: [pending]),
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        var legacy = instance
        guard case .lines(var legacyLines) = legacy.content,
              var legacyTop = legacyLines.top,
              var legacyBottom = legacyLines.bottom,
              let legacyIndex = legacyTop.elements.firstIndex(
                  where: { $0.id == movedID }
              ) else {
            return XCTFail("expected a two-line text fixture")
        }
        let moved = legacyTop.elements.remove(at: legacyIndex)
        legacyBottom.elements.insert(moved, at: 0)
        legacyLines.top = legacyTop
        legacyLines.bottom = legacyBottom
        legacy.content = .lines(legacyLines)
        try writeFlatLegacy([legacy], to: defaults)

        let reloaded = SettingsStore(defaults: defaults)
        let merged = try XCTUnwrap(reloaded.menuBarInstances.instances.first)
        let lines = try XCTUnwrap(merged.content.lines)
        XCTAssertEqual(lines.top?.elements.map(\.id), [otherID])
        XCTAssertEqual(lines.bottom?.elements.map(\.id), [movedID, metricID])
        let movedElement = try XCTUnwrap(
            lines.bottom?.elements.first { $0.id == movedID }
        )
        XCTAssertEqual(movedElement.content, .text("TOP "))
        XCTAssertEqual(movedElement.fontSize, 17)
        XCTAssertEqual(movedElement.isBold, true)
        XCTAssertEqual(movedElement.usesMonospacedDigits, false)
        XCTAssertEqual(
            [lines.top, lines.bottom]
                .flatMap { $0?.elements ?? [] }
                .filter { $0.id == movedID }
                .count,
            1
        )
    }

    func testPendingCrossRowMoveSurvivesLegacyFieldEdit() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instanceID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
        let movedID = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000001")!
        let otherID = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000002")!
        let metricID = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000003")!
        let instance = MenuBarInstance(
            id: instanceID,
            name: "Pending move",
            layoutMode: .doubleLine,
            top: MenuBarLine(elements: [
                MenuBarElement(id: movedID, content: .text("TOP ")),
                MenuBarElement(id: otherID, content: .text("OTHER ")),
            ]),
            bottom: MenuBarLine(elements: [
                MenuBarElement(id: metricID, content: .metric(.cpuUsage)),
            ])
        )
        store.updateMenuBarInstance(instance)
        let savedState = try storedState(in: defaults)

        var pending = instance
        guard case .lines(var pendingLines) = pending.content,
              var pendingTop = pendingLines.top,
              var pendingBottom = pendingLines.bottom,
              let pendingIndex = pendingTop.elements.firstIndex(
                  where: { $0.id == movedID }
              ) else {
            return XCTFail("expected a two-line text fixture")
        }
        var moved = pendingTop.elements.remove(at: pendingIndex)
        moved.content = .text("PENDING ")
        moved.fontSize = 16
        moved.isBold = false
        moved.usesMonospacedDigits = true
        pendingBottom.elements.append(moved)
        pendingLines.top = pendingTop
        pendingLines.bottom = pendingBottom
        pending.content = .lines(pendingLines)
        try writeInterruptedState(
            configuration: MenuBarInstancesConfiguration(instances: [pending]),
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        var legacy = instance
        guard case .lines(var legacyLines) = legacy.content,
              var legacyTop = legacyLines.top,
              let legacyIndex = legacyTop.elements.firstIndex(
                  where: { $0.id == movedID }
              ) else {
            return XCTFail("expected a two-line text fixture")
        }
        legacyTop.elements[legacyIndex].content = .text("LEGACY ")
        legacyTop.elements[legacyIndex].color = .fixed(
            ColorValue(red: 0.1, green: 0.2, blue: 0.3)
        )
        legacyTop.elements[legacyIndex].fontFamily = "Menlo"
        legacyLines.top = legacyTop
        legacy.content = .lines(legacyLines)
        try writeFlatLegacy([legacy], to: defaults)

        let reloaded = SettingsStore(defaults: defaults)
        let merged = try XCTUnwrap(reloaded.menuBarInstances.instances.first)
        let lines = try XCTUnwrap(merged.content.lines)
        XCTAssertEqual(lines.top?.elements.map(\.id), [otherID])
        XCTAssertEqual(lines.bottom?.elements.map(\.id), [metricID, movedID])
        let movedElement = try XCTUnwrap(
            lines.bottom?.elements.first { $0.id == movedID }
        )
        XCTAssertEqual(movedElement.content, .text("LEGACY "))
        XCTAssertEqual(
            movedElement.color,
            .fixed(ColorValue(red: 0.1, green: 0.2, blue: 0.3))
        )
        XCTAssertEqual(movedElement.fontFamily, "Menlo")
        XCTAssertEqual(movedElement.fontSize, 16)
        XCTAssertEqual(movedElement.isBold, false)
        XCTAssertEqual(movedElement.usesMonospacedDigits, true)
        XCTAssertEqual(
            [lines.top, lines.bottom]
                .flatMap { $0?.elements ?? [] }
                .filter { $0.id == movedID }
                .count,
            1
        )
    }

    func testLegacyMoveOutKeepsPendingOrderOfRemainingElements() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let movedID = UUID(uuidString: "DDDDDDDD-0000-0000-0000-000000000001")!
        let firstID = UUID(uuidString: "DDDDDDDD-0000-0000-0000-000000000002")!
        let secondID = UUID(uuidString: "DDDDDDDD-0000-0000-0000-000000000003")!
        let metricID = UUID(uuidString: "DDDDDDDD-0000-0000-0000-000000000004")!
        let instance = MenuBarInstance(
            id: UUID(uuidString: "88888888-8888-8888-8888-888888888888")!,
            name: "Move out",
            layoutMode: .doubleLine,
            top: MenuBarLine(elements: [
                MenuBarElement(id: movedID, content: .text("X ")),
                MenuBarElement(id: firstID, content: .text("A ")),
                MenuBarElement(id: secondID, content: .text("B ")),
            ]),
            bottom: MenuBarLine(elements: [
                MenuBarElement(id: metricID, content: .metric(.cpuUsage)),
            ])
        )
        store.updateMenuBarInstance(instance)
        let savedState = try storedState(in: defaults)

        var pending = instance
        guard case .lines(var pendingLines) = pending.content,
              var pendingTop = pendingLines.top,
              var pendingBottom = pendingLines.bottom else {
            return XCTFail("expected a two-line text fixture")
        }
        let moved = pendingTop.elements.removeFirst()
        pendingTop.elements.insert(moved, at: pendingTop.elements.endIndex)
        pendingTop.elements.swapAt(0, 1)
        pendingBottom.elements = [MenuBarElement(
            id: metricID,
            content: .metric(.cpuUsage)
        )]
        pendingLines.top = pendingTop
        pendingLines.bottom = pendingBottom
        pending.content = .lines(pendingLines)
        try writeInterruptedState(
            configuration: MenuBarInstancesConfiguration(instances: [pending]),
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        var legacy = instance
        guard case .lines(var legacyLines) = legacy.content,
              var legacyTop = legacyLines.top,
              var legacyBottom = legacyLines.bottom else {
            return XCTFail("expected a two-line text fixture")
        }
        let legacyMoved = legacyTop.elements.removeFirst()
        legacyBottom.elements.append(legacyMoved)
        legacyLines.top = legacyTop
        legacyLines.bottom = legacyBottom
        legacy.content = .lines(legacyLines)
        try writeFlatLegacy([legacy], to: defaults)

        let reloaded = SettingsStore(defaults: defaults)
        let merged = try XCTUnwrap(reloaded.menuBarInstances.instances.first)
        let lines = try XCTUnwrap(merged.content.lines)
        XCTAssertEqual(lines.top?.elements.map(\.id), [secondID, firstID])
        XCTAssertEqual(lines.bottom?.elements.map(\.id), [metricID, movedID])
    }

    func testPendingInstanceOrderSurvivesWhenLegacyDidNotReorder() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instanceA = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "A",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        let instanceB = fixedInstance(
            id: "22222222-2222-2222-2222-222222222222",
            name: "B",
            elementID: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB",
            metric: .gpuUsage
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [instanceA, instanceB]
        )
        let savedState = try storedState(in: defaults)

        var pendingA = instanceA
        pendingA.name = "A pending"
        try writeInterruptedState(
            configuration: MenuBarInstancesConfiguration(
                instances: [instanceB, pendingA]
            ),
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        var legacyB = instanceB
        legacyB.name = "B legacy"
        try writeFlatLegacy([instanceA, legacyB], to: defaults)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.map(\.name),
            ["B legacy", "A pending"]
        )
    }

    func testLegacyReorderWinsOverFullInstanceOrder() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instanceA = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "A",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        let instanceB = fixedInstance(
            id: "22222222-2222-2222-2222-222222222222",
            name: "B",
            elementID: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB",
            metric: .gpuUsage
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [instanceA, instanceB]
        )
        let savedState = try storedState(in: defaults)

        var pendingA = instanceA
        pendingA.name = "A pending"
        try writeInterruptedState(
            configuration: MenuBarInstancesConfiguration(
                instances: [pendingA, instanceB]
            ),
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        var legacyB = instanceB
        legacyB.name = "B legacy"
        try writeFlatLegacy([legacyB, instanceA], to: defaults)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.map(\.name),
            ["B legacy", "A pending"]
        )
    }

    func testLegacyReorderKeepsNewOnlyFullInstance() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let instanceA = fixedInstance(
            id: "55555555-5555-5555-5555-555555555555",
            name: "A",
            elementID: "CCCCCCCC-0000-0000-0000-000000000001"
        )
        let instanceB = fixedInstance(
            id: "66666666-6666-6666-6666-666666666666",
            name: "B",
            elementID: "CCCCCCCC-0000-0000-0000-000000000002",
            metric: .gpuUsage
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [instanceA, instanceB]
        )
        let savedState = try storedState(in: defaults)

        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration.primaryMetric = .memoryUsage
        let ring = MenuBarInstance(
            id: UUID(uuidString: "77777777-7777-7777-7777-777777777777")!,
            name: "New ring",
            content: .ring(ringFields)
        )
        try writeInterruptedState(
            configuration: MenuBarInstancesConfiguration(
                instances: [instanceA, instanceB, ring]
            ),
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        var legacyB = instanceB
        legacyB.name = "B legacy"
        try writeFlatLegacy([legacyB, instanceA], to: defaults)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.map(\.id),
            [instanceB.id, instanceA.id, ring.id]
        )
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.first?.name,
            "B legacy"
        )
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.last?.content.ring,
            ringFields
        )
    }

    func testMalformedNonEmptyLegacyArrayCannotEraseTheV3Snapshot() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        let ring = MenuBarInstance(name: "Ring", content: .ring(ringFields))
        store.updateMenuBarInstance(ring)

        let malformed = Data("""
        {
          "schemaVersion": 3,
          "instances": [
            {
              "id": "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA",
              "name": "broken"
            }
          ]
        }
        """.utf8)
        defaults.set(
            malformed,
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.first?.id, ring.id)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.first?.content.ring,
            ringFields
        )
        let repaired = try storedLegacyConfiguration(in: defaults)
        XCTAssertEqual(repaired.instances.first?.id, ring.id)
    }

    func testUnknownLegacyElementCannotEraseTheV3Snapshot() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let text = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Text",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(text)

        var root = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: XCTUnwrap(
                    defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey)
                )
            ) as? [String: Any]
        )
        var instances = try XCTUnwrap(root["instances"] as? [[String: Any]])
        var top = try XCTUnwrap(instances[0]["top"] as? [String: Any])
        top["elements"] = [[
            "id": "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB",
            "content": ["type": "metric", "metric": "futureMetric"],
        ]]
        instances[0]["top"] = top
        root["instances"] = instances
        defaults.set(
            try JSONSerialization.data(withJSONObject: root),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        let elements = try XCTUnwrap(
            reloaded.menuBarInstances.instances.first?
                .content.lines?.top?.elements
        )
        XCTAssertEqual(
            elements.map(\.content),
            [.text("CPU "), .metric(.cpuUsage)]
        )
        let repaired = try storedLegacyConfiguration(in: defaults)
        XCTAssertEqual(
            repaired.instances.first?.content.lines?.top?.elements.count,
            2
        )
    }

    func testAllUnknownLegacyInstancesCannotEraseTheV3Snapshot() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        let ring = MenuBarInstance(name: "Ring", content: .ring(ringFields))
        store.updateMenuBarInstance(ring)

        let malformed = Data("""
        {
          "schemaVersion": 3,
          "instances": [{
            "id": "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA",
            "name": "future",
            "isEnabled": true,
            "layoutMode": "futureLayout",
            "top": {"elements": []}
          }]
        }
        """.utf8)
        defaults.set(
            malformed,
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.first?.id, ring.id)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.first?.content.ring,
            ringFields
        )
        XCTAssertEqual(
            try storedLegacyConfiguration(in: defaults).instances.first?.id,
            ring.id
        )
    }

    func testLegitimateEmptyLegacyArrayStillDeletesAllInstances() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        store.menuBarInstances = MenuBarInstancesConfiguration(instances: [
            fixedInstance(
                id: "11111111-1111-1111-1111-111111111111",
                name: "Text",
                elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
            ),
            MenuBarInstance(
                name: "Ring",
                content: .ring(.classic)
            ),
        ])
        defaults.set(
            try JSONEncoder().encode(MenuBarInstancesConfiguration(instances: [])),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertTrue(reloaded.menuBarInstances.instances.isEmpty)
        XCTAssertTrue(
            try storedLegacyConfiguration(in: defaults).instances.isEmpty
        )
    }

    func testInterruptedBeforeLegacyWriteCompletesTheProjection() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let original = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Original",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(original)
        let stateBeforeSave = try storedState(in: defaults)
        var changed = original
        changed.name = "Changed"
        let changedConfiguration = MenuBarInstancesConfiguration(
            instances: [changed]
        )
        try writeState(
            MenuBarInstancesPersistenceState(
                configuration: changedConfiguration,
                previousLegacyProjection: stateBeforeSave.previousLegacyProjection,
                pendingLegacyProjection: changedConfiguration.legacyProjection
            ),
            to: defaults
        )
        // Deliberately leave menuBarInstances.v1 on the previous projection.

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.first?.name, "Changed")
        XCTAssertEqual(
            try storedLegacyConfiguration(in: defaults).instances.first?.name,
            "Changed"
        )
        let completed = try storedState(in: defaults)
        XCTAssertNil(completed.pendingLegacyProjection)
        XCTAssertEqual(
            completed.previousLegacyProjection.instances,
            changedConfiguration.legacyProjection.instances
        )
    }

    func testInterruptedAfterLegacyWriteClearsPendingState() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let original = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Original",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(original)
        let stateBeforeSave = try storedState(in: defaults)
        var changed = original
        changed.name = "Changed"
        let changedConfiguration = MenuBarInstancesConfiguration(
            instances: [changed]
        )
        let pending = changedConfiguration.legacyProjection
        try writeState(
            MenuBarInstancesPersistenceState(
                configuration: changedConfiguration,
                previousLegacyProjection: stateBeforeSave.previousLegacyProjection,
                pendingLegacyProjection: pending
            ),
            to: defaults
        )
        defaults.set(
            try JSONEncoder().encode(pending),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.first?.name, "Changed")
        let completed = try storedState(in: defaults)
        XCTAssertNil(completed.pendingLegacyProjection)
        XCTAssertEqual(
            completed.previousLegacyProjection.instances,
            pending.instances
        )
    }

    func testInterruptedAfterLegacyWriteThenLegacyDeleteOfNewRowIsNotUndone() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let first = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "A",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(first)
        let stateA = try storedState(in: defaults)
        let stampA = try XCTUnwrap(stateA.previousLegacyStamp)

        let second = fixedInstance(
            id: "22222222-2222-2222-2222-222222222222",
            name: "B",
            elementID: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
        )
        store.updateMenuBarInstance(second)
        let stateAB = try storedState(in: defaults)
        let stampAB = try XCTUnwrap(stateAB.previousLegacyStamp)
        XCTAssertGreaterThan(stampAB, stampA)
        XCTAssertEqual(
            try storedLegacySchemaVersion(in: defaults),
            stampAB
        )

        try writeState(
            MenuBarInstancesPersistenceState(
                configuration: stateAB.configuration,
                previousLegacyProjection: stateA.previousLegacyProjection,
                pendingLegacyProjection: stateAB.previousLegacyProjection,
                previousLegacyStamp: stampA,
                pendingLegacyStamp: stampAB
            ),
            to: defaults
        )
        // The old build saw B, deleted it, and preserved pending's stamp.
        var oldBuildProjection = try storedLegacyConfiguration(in: defaults)
        oldBuildProjection.instances.removeAll { $0.id == second.id }
        oldBuildProjection = oldBuildProjection.validated().config
        XCTAssertEqual(oldBuildProjection.instances.map(\.id), [first.id])
        XCTAssertEqual(oldBuildProjection.schemaVersion, stampAB)
        defaults.set(
            try removingNestedContent(
                from: JSONEncoder().encode(oldBuildProjection)
            ),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.map(\.id), [first.id])
        XCTAssertEqual(
            try storedLegacyConfiguration(in: defaults).instances.map(\.id),
            [first.id]
        )
        let completed = try storedState(in: defaults)
        XCTAssertNil(completed.pendingLegacyProjection)
        XCTAssertEqual(
            completed.previousLegacyProjection.instances.map(\.id),
            [first.id]
        )
    }

    func testStampedInterruptedBeforeLegacyWriteCompletesTheProjection() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let original = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Original",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(original)
        let stateBeforeSave = try storedState(in: defaults)
        let stampBeforeSave = try XCTUnwrap(stateBeforeSave.previousLegacyStamp)
        let legacyBeforeSave = try XCTUnwrap(
            defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey)
        )

        var changed = original
        changed.name = "Changed"
        store.updateMenuBarInstance(changed)
        let stateChanged = try storedState(in: defaults)
        let stampChanged = try XCTUnwrap(stateChanged.previousLegacyStamp)
        XCTAssertGreaterThan(stampChanged, stampBeforeSave)
        try writeState(
            MenuBarInstancesPersistenceState(
                configuration: stateChanged.configuration,
                previousLegacyProjection: stateBeforeSave.previousLegacyProjection,
                pendingLegacyProjection: stateChanged.previousLegacyProjection,
                previousLegacyStamp: stampBeforeSave,
                pendingLegacyStamp: stampChanged
            ),
            to: defaults
        )
        // Deliberately leave menuBarInstances.v1 on the previous projection.
        defaults.set(
            legacyBeforeSave,
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.first?.name, "Changed")
        XCTAssertEqual(
            try storedLegacyConfiguration(in: defaults).instances.first?.name,
            "Changed"
        )
        XCTAssertEqual(
            try storedLegacySchemaVersion(in: defaults),
            stampChanged
        )
        let completed = try storedState(in: defaults)
        XCTAssertNil(completed.pendingLegacyProjection)
        XCTAssertEqual(completed.previousLegacyStamp, stampChanged)
    }

    func testStampedInterruptedAfterLegacyWriteClearsPendingState() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let original = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Original",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(original)
        let stateBeforeSave = try storedState(in: defaults)
        let stampBeforeSave = try XCTUnwrap(stateBeforeSave.previousLegacyStamp)

        var changed = original
        changed.name = "Changed"
        store.updateMenuBarInstance(changed)
        let stateChanged = try storedState(in: defaults)
        let stampChanged = try XCTUnwrap(stateChanged.previousLegacyStamp)
        try writeState(
            MenuBarInstancesPersistenceState(
                configuration: stateChanged.configuration,
                previousLegacyProjection: stateBeforeSave.previousLegacyProjection,
                pendingLegacyProjection: stateChanged.previousLegacyProjection,
                previousLegacyStamp: stampBeforeSave,
                pendingLegacyStamp: stampChanged
            ),
            to: defaults
        )
        // menuBarInstances.v1 already holds pending's stamped projection.

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.first?.name, "Changed")
        XCTAssertEqual(
            try storedLegacySchemaVersion(in: defaults),
            stampChanged
        )
        let completed = try storedState(in: defaults)
        XCTAssertNil(completed.pendingLegacyProjection)
        XCTAssertEqual(completed.previousLegacyStamp, stampChanged)
    }

    func testOldBuildDeleteOfLastRowAfterStampedWrite() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let text = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Text",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.updateMenuBarInstance(text)
        let saved = try storedState(in: defaults)
        let stamp = try XCTUnwrap(saved.previousLegacyStamp)

        var oldBuildProjection = try storedLegacyConfiguration(in: defaults)
        oldBuildProjection.instances.removeAll()
        oldBuildProjection = oldBuildProjection.validated().config
        XCTAssertEqual(oldBuildProjection.schemaVersion, stamp)
        defaults.set(
            try removingNestedContent(
                from: JSONEncoder().encode(oldBuildProjection)
            ),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertTrue(reloaded.menuBarInstances.instances.isEmpty)
        XCTAssertTrue(
            try storedLegacyConfiguration(in: defaults).instances.isEmpty
        )
        let completed = try storedState(in: defaults)
        XCTAssertNil(completed.pendingLegacyProjection)
        XCTAssertTrue(completed.previousLegacyProjection.instances.isEmpty)
    }

    func testInvalidLegacyKeyDoesNotEraseTheV3Snapshot() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        let ring = MenuBarInstance(name: "Ring", content: .ring(ringFields))
        store.updateMenuBarInstance(ring)
        defaults.set(
            Data("not json".utf8),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarInstances.instances.first?.id, ring.id)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.first?.content.ring,
            ringFields
        )
        let repaired = try storedLegacyConfiguration(in: defaults)
        XCTAssertEqual(repaired.instances.first?.id, ring.id)
        XCTAssertFalse(repaired.instances.first?.content.isRing ?? true)
    }

    func testOnlyFlatLegacyKeyMigratesIntoBothKeys() throws {
        let defaults = scratchDefaults()
        let text = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Legacy",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        let flatData = try removingNestedContent(
            from: JSONEncoder().encode(
                MenuBarInstancesConfiguration(instances: [text]).legacyProjection
            )
        )
        defaults.set(flatData, forKey: SettingsStore.menuBarInstancesDefaultsKey)

        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.menuBarInstances.schemaVersion, 3)
        XCTAssertEqual(store.menuBarInstances.instances.first?.id, text.id)
        XCTAssertEqual(
            store.menuBarInstances.instances.first?
                .content.lines?.top?.elements.first?.content,
            .text("CPU ")
        )
        XCTAssertNotNil(
            defaults.data(forKey: SettingsStore.menuBarInstancesV3DefaultsKey)
        )
        let legacyData = try XCTUnwrap(
            defaults.data(forKey: SettingsStore.menuBarInstancesDefaultsKey)
        )
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: legacyData) as? [String: Any]
        )
        let instances = try XCTUnwrap(object["instances"] as? [[String: Any]])
        XCTAssertNotNil(instances.first?["top"])
        let state = try storedState(in: defaults)
        let stamp = try XCTUnwrap(state.previousLegacyStamp)
        XCTAssertEqual(try storedLegacySchemaVersion(in: defaults), stamp)
    }

    func testOnlyUnreleasedNestedKeyPreservesRing() throws {
        let defaults = scratchDefaults()
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration.primaryMetric = .gpuUsage
        let ring = MenuBarInstance(name: "Ring", content: .ring(ringFields))
        let nested = try removingLegacyTopLevelFields(
            from: JSONEncoder().encode(MenuBarInstancesConfiguration(instances: [ring]))
        )
        defaults.set(nested, forKey: SettingsStore.menuBarInstancesDefaultsKey)

        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.menuBarInstances.instances.first?.id, ring.id)
        XCTAssertEqual(
            store.menuBarInstances.instances.first?.content.ring,
            ringFields
        )
        let legacy = try storedLegacyConfiguration(in: defaults)
        XCTAssertEqual(
            legacy.instances.first?.content.lines?.top?.elements.first?.content,
            .text("Ring")
        )
    }

    func testOutOfRangeLegacySchemaVersionDoesNotTrapStampGeneration() throws {
        let defaults = scratchDefaults()
        let text = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Legacy",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        defaults.set(
            try removingNestedContent(
                from: JSONEncoder().encode(
                    MenuBarInstancesConfiguration(
                        schemaVersion: Int.max,
                        instances: [text]
                    ).legacyProjection
                )
            ),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.menuBarInstances.instances.map(\.id), [text.id])
        let state = try storedState(in: defaults)
        let stamp = try XCTUnwrap(state.previousLegacyStamp)
        XCTAssertGreaterThanOrEqual(stamp, 1_000_000)
        XCTAssertEqual(try storedLegacySchemaVersion(in: defaults), stamp)
    }

    func testSavingInMemoryStampNormalizesV3SnapshotSchema() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let text = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "Exported",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            schemaVersion: 1_000_001,
            instances: [text]
        )

        let state = try storedState(in: defaults)
        XCTAssertEqual(state.configuration.schemaVersion, 3)
        XCTAssertEqual(
            state.previousLegacyProjection.schemaVersion,
            3
        )
        XCTAssertNotEqual(try storedLegacySchemaVersion(in: defaults), 3)
    }

    func testLegacyInsertBeforeKnownInstancePreservesOrderAndV3Fields() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let aID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let bID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let deletedID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let cID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!

        var a = fixedInstance(
            id: aID.uuidString,
            name: "A",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        a.clickAction = .panel("battery")
        a.detailPresentation = .withSummary
        guard case .lines(var aLines) = a.content,
              var aTop = aLines.top else {
            return XCTFail("expected a text instance")
        }
        aTop.fontSize = 17
        aTop.isBold = false
        aTop.usesMonospacedDigits = true
        aLines.top = aTop
        a.content = .lines(aLines)

        let deleted = fixedInstance(
            id: deletedID.uuidString,
            name: "Deleted",
            elementID: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC"
        )
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration.primaryMetric = .gpuUsage
        let b = MenuBarInstance(
            id: bID,
            name: "B Ring",
            content: .ring(ringFields),
            clickAction: .panel("battery"),
            detailPresentation: .withSummary
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [a, deleted, b]
        )

        let savedLegacy = try storedLegacyConfiguration(in: defaults)
        let oldStamp = savedLegacy.schemaVersion
        let legacyA = try XCTUnwrap(
            savedLegacy.instances.first { $0.id == aID }
        )
        let legacyB = try XCTUnwrap(
            savedLegacy.instances.first { $0.id == bID }
        )
        let c = fixedInstance(
            id: cID.uuidString,
            name: "C",
            elementID: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD"
        )
        let oldBuild = MenuBarInstancesConfiguration(
            schemaVersion: oldStamp,
            instances: [c, legacyA, legacyB]
        )
        defaults.set(
            try removingNestedContent(
                from: JSONEncoder().encode(oldBuild)
            ),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.map(\.id),
            [cID, aID, bID]
        )
        XCTAssertFalse(
            reloaded.menuBarInstances.instances.contains {
                $0.id == deletedID
            }
        )

        let mergedA = try XCTUnwrap(
            reloaded.menuBarInstances.instances.first { $0.id == aID }
        )
        XCTAssertEqual(mergedA.clickAction, .panel("battery"))
        XCTAssertEqual(mergedA.detailPresentation, .withSummary)
        XCTAssertEqual(mergedA.content.lines?.top?.fontSize, 17)
        XCTAssertEqual(mergedA.content.lines?.top?.isBold, false)
        XCTAssertEqual(
            mergedA.content.lines?.top?.usesMonospacedDigits,
            true
        )

        let mergedB = try XCTUnwrap(
            reloaded.menuBarInstances.instances.first { $0.id == bID }
        )
        XCTAssertEqual(mergedB.content.ring, ringFields)
        XCTAssertEqual(mergedB.detailPresentation, .withSummary)

        let repairedLegacy = try storedLegacyConfiguration(in: defaults)
        XCTAssertEqual(
            repairedLegacy.instances.map(\.id),
            [cID, aID, bID]
        )
        XCTAssertGreaterThan(repairedLegacy.schemaVersion, oldStamp)
        XCTAssertEqual(
            try storedLegacySchemaVersion(in: defaults),
            repairedLegacy.schemaVersion
        )
        let state = try storedState(in: defaults)
        XCTAssertEqual(
            state.configuration.instances.map(\.id),
            [cID, aID, bID]
        )
        XCTAssertEqual(
            state.previousLegacyProjection.instances.map(\.id),
            [cID, aID, bID]
        )
        XCTAssertEqual(
            state.previousLegacyStamp,
            repairedLegacy.schemaVersion
        )
        XCTAssertNil(state.pendingLegacyProjection)
    }

    func testLegacyInsertionPlacesSegmentsAroundSurvivingInstances() throws {
        XCTAssertEqual(
            try mergedNames(baseline: ["A", "B"], legacy: ["C", "A", "B"]),
            ["C", "A", "B"]
        )
        XCTAssertEqual(
            try mergedNames(
                baseline: ["A", "B"],
                legacy: ["A", "C", "D", "B"]
            ),
            ["A", "C", "D", "B"]
        )
        XCTAssertEqual(
            try mergedNames(baseline: ["A", "B"], legacy: ["A", "B", "C"]),
            ["A", "B", "C"]
        )
        XCTAssertEqual(
            try mergedNames(baseline: ["A", "B"], legacy: ["C", "D"]),
            ["C", "D"]
        )
        XCTAssertEqual(
            try mergedNames(
                baseline: ["A", "B", "E"],
                legacy: ["A", "C", "B"]
            ),
            ["A", "C", "B"]
        )
    }

    func testInterruptedSaveThenLegacyInsertKeepsPendingV3Fields() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let aID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let bID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let cID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!

        let a = fixedInstance(
            id: aID.uuidString,
            name: "A",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        var ringFields = IconLayerFields.classic
        ringFields.outerRingContent = .hardwareMonitor
        ringFields.hardwareRingConfiguration.primaryMetric = .gpuUsage
        let b = MenuBarInstance(
            id: bID,
            name: "B Ring",
            content: .ring(ringFields),
            clickAction: .panel("battery"),
            detailPresentation: .withSummary
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [a, b]
        )
        let savedState = try storedState(in: defaults)

        var pendingA = a
        pendingA.name = "Pending A"
        let pending = MenuBarInstancesConfiguration(
            instances: [pendingA, b]
        )
        try writeInterruptedState(
            configuration: pending,
            previous: savedState.previousLegacyProjection,
            to: defaults
        )

        let c = fixedInstance(
            id: cID.uuidString,
            name: "C",
            elementID: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD"
        )
        let oldBuild = MenuBarInstancesConfiguration(
            schemaVersion: savedState.previousLegacyProjection.schemaVersion,
            instances: [
                c,
                savedState.previousLegacyProjection.instances[0],
                savedState.previousLegacyProjection.instances[1],
            ]
        )
        defaults.set(
            try removingNestedContent(
                from: JSONEncoder().encode(oldBuild)
            ),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(
            reloaded.menuBarInstances.instances.map(\.id),
            [cID, aID, bID]
        )
        let mergedA = try XCTUnwrap(
            reloaded.menuBarInstances.instances.first { $0.id == aID }
        )
        XCTAssertEqual(mergedA.name, "Pending A")
        let mergedB = try XCTUnwrap(
            reloaded.menuBarInstances.instances.first { $0.id == bID }
        )
        XCTAssertEqual(mergedB.content.ring, ringFields)
        XCTAssertEqual(mergedB.detailPresentation, .withSummary)
    }

    func testLegacyInsertionIsStableAcrossRepeatedLoads() throws {
        let defaults = scratchDefaults()
        let store = SettingsStore(defaults: defaults)
        let a = fixedInstance(
            id: "11111111-1111-1111-1111-111111111111",
            name: "A",
            elementID: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        )
        let b = fixedInstance(
            id: "22222222-2222-2222-2222-222222222222",
            name: "B",
            elementID: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
        )
        store.menuBarInstances = MenuBarInstancesConfiguration(
            instances: [a, b]
        )
        let savedLegacy = try storedLegacyConfiguration(in: defaults)
        let c = fixedInstance(
            id: "44444444-4444-4444-4444-444444444444",
            name: "C",
            elementID: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD"
        )
        let oldBuild = MenuBarInstancesConfiguration(
            schemaVersion: savedLegacy.schemaVersion,
            instances: [c, savedLegacy.instances[0], savedLegacy.instances[1]]
        )
        defaults.set(
            try removingNestedContent(
                from: JSONEncoder().encode(oldBuild)
            ),
            forKey: SettingsStore.menuBarInstancesDefaultsKey
        )

        let first = SettingsStore(defaults: defaults)
        XCTAssertEqual(first.menuBarInstances.instances.map(\.name), ["C", "A", "B"])
        let second = SettingsStore(defaults: defaults)
        XCTAssertEqual(second.menuBarInstances.instances.map(\.name), ["C", "A", "B"])
        XCTAssertEqual(
            try storedLegacyConfiguration(in: defaults).instances.map(\.id),
            [c.id, a.id, b.id]
        )
    }
}
