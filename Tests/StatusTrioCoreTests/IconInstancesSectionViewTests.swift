import AppKit
import SwiftUI
import XCTest
@testable import StatusTrioCore

/// The App Icon page: the main icon plus its ring instances in one list, and a
/// segmented editor for whichever row is selected.
///
/// The model tests own the mutation rules (selection after add/delete, the
/// 20-icon ceiling, the main row's immutability). The rendered tests own the
/// page shape: segment count per row kind, the appearance-only groups, the
/// empty/full states and the shared-appearance notice an instance must show.
@MainActor
final class IconInstancesSectionViewTests: XCTestCase {
    // MARK: - Fixtures

    private func makeSuite() -> (defaults: UserDefaults, name: String) {
        let name = "StatusTrioCoreTests.IconInstancesSectionView.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private func clear(_ suite: (defaults: UserDefaults, name: String)) {
        suite.defaults.removePersistentDomain(forName: suite.name)
    }

    private func makeLocalization(_ defaults: UserDefaults, _ language: String = "en") -> Localization {
        Localization(defaults: defaults, preferredLanguages: [language])
    }

    private func makeStore(_ defaults: UserDefaults) -> SettingsStore {
        SettingsStore(defaults: defaults)
    }

    private func makeStatusStore() -> SystemStatusStore {
        SystemStatusStore(
            batteryMonitor: IconInstancesBatteryMonitorStub(),
            wifiMonitor: IconInstancesWiFiMonitorStub(),
            volumeMonitor: IconInstancesVolumeMonitorStub()
        )
    }

    private func ringInstance(
        name: String = "Ring",
        enabled: Bool = true,
        fields: IconLayerFields? = nil,
        store: SettingsStore
    ) -> MenuBarInstance {
        MenuBarInstance(
            name: name,
            isEnabled: enabled,
            content: .ring(fields ?? IconLayerFields(settings: store))
        )
    }

    private func lineInstance(name: String = "Text") -> MenuBarInstance {
        MenuBarInstance(name: name, content: .lines(MenuBarLineContent()))
    }

    private func previewItem(
        id: UUID,
        isEnabled: Bool,
        isSelected: Bool = false
    ) -> IconPreviewItem {
        IconPreviewItem(
            id: id,
            scene: IconSceneState(),
            isSelected: isSelected,
            isEnabled: isEnabled,
            name: "Ring"
        )
    }

    private func model(
        _ store: SettingsStore,
        _ localization: Localization
    ) -> IconInstancesListModel {
        IconInstancesListModel(store: store, localization: localization)
    }

    /// The strip's view of one ring instance, exactly as the page passes it.
    private func previewInstance(
        _ instance: MenuBarInstance,
        store: SettingsStore
    ) -> IconPreviewInstance {
        IconPreviewInstance(
            id: instance.id,
            name: instance.name,
            fields: instance.content.ring ?? IconLayerFields(settings: store),
            isEnabled: instance.isEnabled
        )
    }

    /// A card wired the way the App Icon page wires it, with the playback and
    /// the strip's scene cache injected so the charging frames are deterministic
    /// and the resolved scenes stay inspectable after the call.
    private func makePreviewCard(
        store: SettingsStore,
        statusStore: SystemStatusStore,
        instances: [IconPreviewInstance],
        playback: ChargingEffectPreviewPlayback,
        cache: IconPreviewSceneCache = IconPreviewSceneCache()
    ) -> StatusIconPreviewCard {
        StatusIconPreviewCard(
            store: store,
            statusStore: statusStore,
            isDarkBackground: .constant(true),
            previewRingInstances: instances,
            previewPlaybackOverride: playback,
            previewSceneCacheOverride: cache
        )
    }

    // MARK: - List model

    func testRowsStartWithTheMainIconAndListOnlyRingInstancesInStoreOrder() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let first = ringInstance(name: "First", store: store)
        let line = lineInstance()
        let second = ringInstance(name: "Second", store: store)
        for instance in [first, line, second] {
            store.updateMenuBarInstance(instance)
        }

        let list = model(store, localization)
        XCTAssertEqual(list.rows.count, 3, "the main row plus both ring rows, never the text row")
        XCTAssertEqual(list.rows.first?.id, .main)
        XCTAssertEqual(
            list.ringInstances.map(\.id),
            [first.id, second.id],
            "ring rows keep the store's order"
        )
        XCTAssertEqual(list.selection, .main, "the page opens on the main icon")
    }

    func testAddRingInstanceCopiesTheMainIconSnapshotNamesItAndSelectsIt() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        store.outerRingContent = .hardwareMonitor
        store.bottomIndicatorSource = .wifi
        let snapshot = IconLayerFields(settings: store)
        let list = model(store, localization)

        let id = list.addRingInstance()
        let added = try? XCTUnwrap(id.flatMap { list.instance(for: .instance($0)) })
        XCTAssertNotNil(added)
        guard let added else { return }

        XCTAssertEqual(added.name, "Ring 1")
        XCTAssertEqual(added.content.ring, snapshot, "a new ring starts from the main icon's layers")
        XCTAssertEqual(added.isEnabled, true)
        XCTAssertEqual(list.selection, .instance(added.id), "adding selects the new row")
        XCTAssertEqual(store.menuBarInstances.instances.last?.id, added.id)

        XCTAssertEqual(list.addRingInstance().flatMap { list.instance(for: .instance($0)) }?.name, "Ring 2")
    }

    func testAddStopsAtTheTwentyInstanceLimit() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let list = model(store, localization)

        for _ in 0..<MenuBarInstancesConfiguration.maximumInstances {
            XCTAssertNotNil(list.addRingInstance())
        }
        XCTAssertEqual(store.menuBarInstances.instances.count, 20)
        XCTAssertFalse(list.canAdd)
        XCTAssertNil(list.addRingInstance(), "a full list must not create a 21st instance")
        XCTAssertEqual(store.menuBarInstances.instances.count, 20)
    }

    func testDeleteSelectsTheNextRowThenThePreviousThenTheMainIcon() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let first = ringInstance(name: "First", store: store)
        let second = ringInstance(name: "Second", store: store)
        let third = ringInstance(name: "Third", store: store)
        for instance in [first, second, third] {
            store.updateMenuBarInstance(instance)
        }
        let list = model(store, localization)

        list.selection = .instance(second.id)
        list.delete(.instance(second.id))
        XCTAssertEqual(list.selection, .instance(third.id), "deleting picks the next row")

        list.delete(.instance(third.id))
        XCTAssertEqual(list.selection, .instance(first.id), "the last row falls back to its predecessor")

        list.delete(.instance(first.id))
        XCTAssertEqual(list.selection, .main, "deleting the only ring falls back to the main icon")
        XCTAssertEqual(list.rows.count, 1)
    }

    func testMainRowCannotBeDeletedDisabledOrRenamed() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let ring = ringInstance(store: store)
        store.updateMenuBarInstance(ring)
        let list = model(store, localization)

        list.delete(.main)
        list.setEnabled(.main, false)
        list.rename(.main, to: "Renamed")

        XCTAssertEqual(list.rows.count, 2)
        XCTAssertEqual(store.menuBarInstances.instances.count, 1)
        XCTAssertEqual(store.menuBarInstances.instances.first?.isEnabled, true)
        XCTAssertEqual(store.menuBarInstances.instances.first?.name, "Ring")
    }

    // MARK: - Reorder

    /// `onMove` indices are row indices in `rows`, so the main row shifts every
    /// ring index by one. A drag is a reorder of the ring rows only: the text
    /// row keeps its relative place and the store keeps owning the order.
    func testMovingARingRowReordersOnlyTheRingRows() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let first = ringInstance(name: "First", store: store)
        let text = lineInstance()
        let second = ringInstance(name: "Second", store: store)
        let third = ringInstance(name: "Third", store: store)
        for instance in [first, text, second, third] {
            store.updateMenuBarInstance(instance)
        }
        let list = model(store, localization)
        list.selection = .instance(second.id)

        XCTAssertEqual(list.rows.map(\.id), [.main, .instance(first.id), .instance(second.id), .instance(third.id)])

        // Drop the first ring past the second one: destination 3 is the
        // pre-removal insertion index for "after the next row".
        list.move(from: 1, to: 3)

        XCTAssertEqual(
            list.ringInstances.map(\.id),
            [second.id, first.id, third.id],
            "the dragged ring keeps its new slot in the stored order"
        )
        XCTAssertEqual(list.rows.first?.id, .main, "the main icon stays the first row")
        XCTAssertEqual(list.selection, .instance(second.id), "a reorder must not change the selection")
        XCTAssertEqual(
            store.menuBarInstances.instances.filter { !$0.content.isRing }.map(\.id),
            [text.id],
            "the text row is never dropped or duplicated"
        )
    }

    func testMainRowCannotBeMoved() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let first = ringInstance(name: "First", store: store)
        let second = ringInstance(name: "Second", store: store)
        for instance in [first, second] {
            store.updateMenuBarInstance(instance)
        }
        let list = model(store, localization)
        let before = store.menuBarInstances.instances.map(\.id)

        list.move(from: 0, to: 2)

        XCTAssertEqual(store.menuBarInstances.instances.map(\.id), before)
        XCTAssertEqual(list.rows.first?.id, .main)
    }

    func testDraggingARingAboveTheMainIconMakesItTheFirstRing() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let first = ringInstance(name: "First", store: store)
        let second = ringInstance(name: "Second", store: store)
        let third = ringInstance(name: "Third", store: store)
        for instance in [first, second, third] {
            store.updateMenuBarInstance(instance)
        }
        let list = model(store, localization)

        list.move(from: 3, to: 0)

        XCTAssertEqual(
            list.ringInstances.map(\.id),
            [third.id, first.id, second.id],
            "a ring dropped above the main row lands first instead of replacing it"
        )
        XCTAssertEqual(list.rows.first?.id, .main)
    }

    func testMoveUpAndDownStepOneRingAtATime() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let first = ringInstance(name: "First", store: store)
        let second = ringInstance(name: "Second", store: store)
        let third = ringInstance(name: "Third", store: store)
        for instance in [first, second, third] {
            store.updateMenuBarInstance(instance)
        }
        let list = model(store, localization)

        // The row menu's "move down" passes `index + 2`, the same convention
        // the Menu Bar Text Layout page uses for its own menu items.
        list.move(from: 1, to: 3)
        XCTAssertEqual(list.ringInstances.map(\.id), [second.id, first.id, third.id])

        list.move(from: 2, to: 4)
        XCTAssertEqual(
            list.ringInstances.map(\.id),
            [second.id, third.id, first.id],
            "one step down from a middle row moves it past exactly one ring"
        )

        list.move(from: 3, to: 2)
        XCTAssertEqual(list.ringInstances.map(\.id), [second.id, first.id, third.id])
    }

    func testRenameAndEnableWriteThroughTheStore() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let ring = ringInstance(name: "Ring", store: store)
        store.updateMenuBarInstance(ring)
        let list = model(store, localization)
        let id = IconInstanceRowID.instance(ring.id)

        list.rename(id, to: "  Battery ring  ")
        XCTAssertEqual(list.instance(for: id)?.name, "Battery ring")

        list.rename(id, to: "   ")
        XCTAssertEqual(list.instance(for: id)?.name, "Battery ring", "an empty name is not persisted")

        list.setEnabled(id, false)
        XCTAssertEqual(list.instance(for: id)?.isEnabled, false)
        XCTAssertEqual(store.menuBarInstances.instances.first?.isEnabled, false)
    }

    func testDuplicateCopiesTheRingLayersAndSelectsTheCopy() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        var fields = IconLayerFields(settings: store)
        fields.outerRingContent = .airPodsBattery
        let ring = ringInstance(name: "AirPods", fields: fields, store: store)
        store.updateMenuBarInstance(ring)
        let list = model(store, localization)

        let copyID = list.duplicate(.instance(ring.id))
        let copy = try? XCTUnwrap(copyID.flatMap { list.instance(for: .instance($0)) })
        XCTAssertNotNil(copy)
        guard let copy else { return }
        XCTAssertNotEqual(copy.id, ring.id)
        XCTAssertEqual(copy.content.ring, fields)
        XCTAssertEqual(copy.name, "Ring 1")
        XCTAssertEqual(list.selection, .instance(copy.id))
    }

    func testRowSummaryKeyIsTheArcContentOrDisabled() {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .airPodsBattery
        XCTAssertEqual(
            IconInstanceRowSummary.key(isEnabled: true, outerRingContent: fields.outerRingContent),
            .settingsRingContentAirPodsBattery
        )
        fields.outerRingContent = .hardwareMonitor
        XCTAssertEqual(
            IconInstanceRowSummary.key(isEnabled: true, outerRingContent: fields.outerRingContent),
            .settingsRingContentHardwareMonitor
        )
        XCTAssertEqual(
            IconInstanceRowSummary.key(isEnabled: false, outerRingContent: fields.outerRingContent),
            .settingsAppIconRowDisabled
        )
    }

    // MARK: - Segments and editor context

    func testMainIconHasFourSegmentsAndAnInstanceHasFive() {
        XCTAssertEqual(
            IconEditorSegment.mainIconSegments,
            [.appearance, .ring, .middle, .bottom],
            "the main icon owns the appearance segment"
        )
        XCTAssertEqual(
            IconEditorSegment.instanceSegments,
            [.appearance, .ring, .middle, .bottom, .interaction],
            "an instance owns its appearance; interaction comes last"
        )
        XCTAssertEqual(IconEditorSegment.segments(forMainIcon: true), IconEditorSegment.mainIconSegments)
        XCTAssertEqual(IconEditorSegment.segments(forMainIcon: false), IconEditorSegment.instanceSegments)
    }

    func testSegmentTitlesResolveInEveryLanguage() throws {
        for language in AppLanguage.allCases {
            let suite = makeSuite()
            defer { clear(suite) }
            let localization = makeLocalization(suite.defaults, language.rawValue)
            for segment in IconEditorSegment.allCases {
                let title = segment.title(localization)
                XCTAssertFalse(title.isEmpty, "\(segment) has no title for \(language.rawValue)")
                XCTAssertFalse(title.hasPrefix("settings."), "\(segment) fell back to its key")
            }
        }
    }

    func testSelectingAnInstanceReplacesTheEditedContext() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        var firstFields = IconLayerFields(settings: store)
        firstFields.outerRingContent = .airPodsBattery
        let first = ringInstance(fields: firstFields, store: store)
        var secondFields = IconLayerFields(settings: store)
        secondFields.outerRingContent = .hardwareMonitor
        let second = ringInstance(fields: secondFields, store: store)
        store.updateMenuBarInstance(first)
        store.updateMenuBarInstance(second)
        let list = model(store, localization)

        let mainBox = IconInstancesEditorContextFactory.mainIcon(store: store)
        XCTAssertTrue(mainBox.context is SettingsIconEditorContext)
        XCTAssertTrue(mainBox.context.showsSharedAppearanceControls)

        list.selection = .instance(first.id)
        let firstBox = try XCTUnwrap(list.selectedInstance.flatMap {
            IconInstancesEditorContextFactory.instance($0, store: store)
        })
        XCTAssertTrue(firstBox.context is InstanceIconEditorContext)
        XCTAssertFalse(firstBox.context.showsSharedAppearanceControls)
        XCTAssertEqual(firstBox.context.fields, firstFields)

        list.selection = .instance(second.id)
        let secondBox = try XCTUnwrap(list.selectedInstance.flatMap {
            IconInstancesEditorContextFactory.instance($0, store: store)
        })
        XCTAssertFalse(firstBox === secondBox, "each selection gets a fresh box")
        XCTAssertEqual(secondBox.context.fields, secondFields)
    }

    func testInstanceEditorWritesBackThroughTheStoreWithoutTouchingTheMainIcon() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let ring = ringInstance(store: store)
        store.updateMenuBarInstance(ring)
        let mainFieldsBefore = IconLayerFields(settings: store)
        let list = model(store, localization)
        list.selection = .instance(ring.id)

        let box = try XCTUnwrap(list.selectedInstance.flatMap {
            IconInstancesEditorContextFactory.instance($0, store: store)
        })
        box.context.outerRingContent = .hardwareMonitor

        XCTAssertEqual(
            store.menuBarInstances.instances.first(where: { $0.id == ring.id })?.content.ring?.outerRingContent,
            .hardwareMonitor
        )
        XCTAssertEqual(IconLayerFields(settings: store), mainFieldsBefore, "the main icon is untouched")
        XCTAssertEqual(
            store.menuBarInstances.instances.first(where: { $0.id == ring.id })?.isEnabled,
            ring.isEnabled
        )
    }

    // MARK: - Rendered page

    func testTheListStartsWithOnlyTheMainRow() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)

        let page = renderPage(
            store: store,
            localization: localization,
            pendingRingID: nil
        )
        // The system `List` materialises its rows lazily, so the page-level
        // test covers the chrome and the model covers the rows themselves.
        // The main icon is always in the list, so there is no "empty" state to
        // show: the only rows are the main icon until a ring is added.
        XCTAssertEqual(
            IconInstancesListModel(store: store, localization: localization).rows.count,
            1
        )
        XCTAssertFalse(
            page.rowAnchors.contains("appIcon.editor.nameRow"),
            "the main icon has a fixed name"
        )
        XCTAssertTrue(
            page.rowAnchors.contains("appIcon.editor.preview"),
            "the live preview belongs to the editor column, like the Menu Bar Text Layout page"
        )
        XCTAssertTrue(page.rowAnchors.contains("appIcon.importRings"))
        XCTAssertTrue(page.rowAnchors.contains("appIcon.exportRings"))
        XCTAssertFalse(page.rowAnchors.contains("appIcon.limitHint"))
    }

    func testFullStateShowsTheLimitHint() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        for index in 0..<MenuBarInstancesConfiguration.maximumInstances {
            store.updateMenuBarInstance(ringInstance(name: "Ring \(index)", store: store))
        }

        let page = renderPage(store: store, localization: localization, pendingRingID: nil)
        XCTAssertTrue(page.rowAnchors.contains("appIcon.limitHint"))
        XCTAssertFalse(page.rowAnchors.contains("appIcon.emptyState"))
    }

    func testMainIconShowsTheAppearanceSegmentAndSharedAppearanceGroups() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)

        let page = renderPage(store: store, localization: localization, pendingRingID: nil)
        XCTAssertEqual(page.segmentLabels, ["Appearance", "Arc", "Middle Icon", "Bottom"])
        XCTAssertTrue(page.rowAnchors.contains("appIcon.appearanceGroup"))
        XCTAssertFalse(page.rowAnchors.contains("appIcon.sharedAppearanceHint"))
    }

    /// The 26 pt strip is a selector, not size feedback. The appearance
    /// segment's slider keeps a real-size preview, and its anchor carries the
    /// size so a store edit must move it.
    func testAppearanceSegmentSizePreviewFollowsTheStoredIconSize() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)

        store.setIconSizeFromSlider(20)
        let small = renderPage(store: store, localization: localization, pendingRingID: nil)
        XCTAssertTrue(small.rowAnchors.contains("appIcon.sizePreview.20"))
        XCTAssertFalse(small.rowAnchors.contains("appIcon.sizePreview.32"))

        store.setIconSizeFromSlider(32)
        let large = renderPage(store: store, localization: localization, pendingRingID: nil)
        XCTAssertTrue(large.rowAnchors.contains("appIcon.sizePreview.32"))
        XCTAssertFalse(large.rowAnchors.contains("appIcon.sizePreview.20"))
    }

    func testInstancePageHasFiveSegmentsAndShowsItsOwnAppearance() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let ring = ringInstance(store: store)
        store.updateMenuBarInstance(ring)

        let page = renderPage(store: store, localization: localization, pendingRingID: ring.id)
        XCTAssertEqual(
            page.segmentLabels,
            ["Appearance", "Arc", "Middle Icon", "Bottom", "Interaction"]
        )
        XCTAssertTrue(
            page.rowAnchors.contains("appIcon.editor.instance.\(ring.id.uuidString)"),
            "the deep link selects the ring's editor row"
        )
        XCTAssertTrue(
            page.rowAnchors.contains("appIcon.editor.nameRow"),
            "the instance editor owns a name row"
        )
        XCTAssertTrue(page.rowAnchors.contains("appIcon.sharedAppearanceHint"))
        XCTAssertTrue(
            page.rowAnchors.contains("appIcon.appearanceGroup"),
            "an instance edits its own size, stroke and symbol scales"
        )
        XCTAssertFalse(page.rowAnchors.contains("appIcon.chargingEffects"))
    }

    /// The notice names the main shared controls the instance editor hides,
    /// including the plugin sources gated behind the same flag. It deliberately
    /// does not enumerate every global setting (network caps live in the main
    /// icon editor and are listed in `docs/settings/settings-inventory.md`), so
    /// this test pins the named items rather than claiming completeness. The two
    /// shipped-primary languages are the ones a text regression would most
    /// likely touch; the other locales are covered by the localization tests.
    func testSharedAppearanceNoticeNamesTheMainSharedControls() {
        let suite = makeSuite()
        defer { clear(suite) }

        for (language, required) in [
            ("en", ["charging effect", "metric colors", "plugin sources"]),
            ("zh-Hans", ["充电效果", "指标颜色", "插件来源"]),
        ] {
            let localization = makeLocalization(suite.defaults, language)
            let hint = localization.string(.settingsAppIconSharedAppearanceHint)
            for needle in required {
                XCTAssertTrue(
                    hint.lowercased().contains(needle.lowercased()),
                    "\(language) notice is missing “\(needle)”: \(hint)"
                )
            }
        }
    }

    // MARK: - Interaction segment

    /// A ring instance has no line to pad or size: its width comes from the
    /// rendered image. Its interaction segment therefore keeps only the click
    /// menu.
    func testRingInteractionGroupHidesTheLineSpacingRows() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let ring = ringInstance(store: store)

        let group = renderInteractionGroup(
            instance: ring,
            showsLineSpacingRows: false,
            localization: localization
        )
        XCTAssertTrue(group.rowAnchors.contains("menubar.interaction.group"))
        XCTAssertTrue(
            group.rowAnchors.contains("menubar.interaction.click"),
            "a ring instance still configures its click menu"
        )
        XCTAssertFalse(group.rowAnchors.contains("menubar.interaction.innerPadding"))
        XCTAssertFalse(group.rowAnchors.contains("menubar.interaction.minimumWidth"))
        XCTAssertFalse(group.rowAnchors.contains("menubar.interaction.minimumWidthHint"))
    }

    /// The text-instance editor keeps every row it had before the interaction
    /// group moved into its own view.
    func testTextInstanceInteractionGroupKeepsTheLineSpacingRows() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)

        let group = renderInteractionGroup(
            instance: lineInstance(),
            showsLineSpacingRows: true,
            localization: localization
        )
        XCTAssertTrue(group.rowAnchors.contains("menubar.interaction.innerPadding"))
        XCTAssertTrue(group.rowAnchors.contains("menubar.interaction.minimumWidth"))
        XCTAssertTrue(group.rowAnchors.contains("menubar.interaction.minimumWidthHint"))
        XCTAssertTrue(
            group.rowAnchors.contains("menubar.interaction.lineSpacing"),
            "a two-line text instance can adjust the gap between its rows"
        )
        XCTAssertTrue(group.rowAnchors.contains("menubar.interaction.click"))
    }

    /// A single-line instance has no gap to adjust, so the row disappears
    /// instead of offering a value that cannot change anything.
    func testSingleLineInstanceHidesTheLineSpacingRow() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        var instance = lineInstance()
        if case .lines(var lines) = instance.content {
            lines.layoutMode = .singleLine
            instance.content = .lines(lines)
        }

        let group = renderInteractionGroup(
            instance: instance,
            showsLineSpacingRows: true,
            localization: localization
        )
        XCTAssertFalse(group.rowAnchors.contains("menubar.interaction.lineSpacing"))
        XCTAssertTrue(group.rowAnchors.contains("menubar.interaction.innerPadding"))
    }

    /// The ring page's interaction segment wires its group straight into the
    /// store. Rendering alone cannot see that closure, so this invokes the
    /// exact `onChange` the page hands to the group and asserts the stored
    /// instance changed; an empty write-back would fail this test.
    func testRingInteractionSegmentWritesTheClickActionThroughItsHandler() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        var ring = ringInstance(store: store)
        ring.clickAction = .none
        ring.hoverAction = .panel("cpu")
        ring.rightClick = .quickAction("toggleSleep")
        store.updateMenuBarInstance(ring)

        let group = MenuBarInstanceInteractionGroup(
            ringInstance: ring,
            localization: localization,
            store: store
        )
        group.onChange(MenuBarInstanceInteractionEdits.click(.panel("gpu"), in: ring))

        let stored = try XCTUnwrap(store.menuBarInstances.instances.first { $0.id == ring.id })
        XCTAssertEqual(
            stored.clickAction,
            .panel("gpu"),
            "the page's onChange must write the click action through the store"
        )
        XCTAssertEqual(stored.hoverAction, .panel("cpu"))
        XCTAssertEqual(stored.rightClick, .quickAction("toggleSleep"))
        XCTAssertEqual(
            stored.content,
            ring.content,
            "changing activation must leave the ring layers alone"
        )
    }

    /// Choosing the last segment must not drop the ring row selection: the
    /// editor's identity anchor stays on the same instance.
    func testSwitchingToTheInteractionSegmentKeepsTheSelectedRingInstance() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let ring = ringInstance(store: store)
        store.updateMenuBarInstance(ring)

        let page = renderPage(store: store, localization: localization, pendingRingID: ring.id)
        let control = try XCTUnwrap(
            page.hostingView.descendants().compactMap { $0 as? NSSegmentedControl }.first
        )
        XCTAssertEqual(control.segmentCount, 5)

        control.selectedSegment = 4
        control.sendAction(control.action, to: control.target)
        page.hostingView.layoutSubtreeIfNeeded()

        XCTAssertTrue(page.rowAnchors.contains("menubar.interaction.group"))
        XCTAssertTrue(
            page.rowAnchors.contains("menubar.interaction.rightClick"),
            "every instance can choose what a right-click does"
        )
        XCTAssertTrue(
            page.rowAnchors.contains("appIcon.editor.instance.\(ring.id.uuidString)"),
            "the editor still edits the same ring instance after the segment change"
        )
    }

    func testInstanceRingSegmentHidesTheSharedSpeedCapAndMetricColorControls() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)

        var fields = IconLayerFields(settings: store)
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration.layout = .single
        fields.hardwareRingConfiguration.secondaryMetric = nil
        fields.hardwareRingConfiguration.primaryMetric = .downloadSpeed
        store.outerRingContent = .hardwareMonitor
        store.hardwareRingConfiguration = fields.hardwareRingConfiguration
        let ring = ringInstance(fields: fields, store: store)
        store.updateMenuBarInstance(ring)

        let mainPage = renderRingPage(
            box: IconInstancesEditorContextFactory.mainIcon(store: store),
            store: store,
            localization: localization
        )
        XCTAssertTrue(mainPage.rowAnchors.contains("appIcon.speedCap"))
        XCTAssertTrue(mainPage.rowAnchors.contains("appIcon.metricColor"))

        let instancePage = renderRingPage(
            box: IconInstancesEditorContextFactory.instance(ring, store: store),
            store: store,
            localization: localization
        )
        XCTAssertTrue(instancePage.rowAnchors.contains("appIcon.ringContent"))
        XCTAssertFalse(
            instancePage.rowAnchors.contains("appIcon.speedCap"),
            "the speed cap is shared by every icon"
        )
        XCTAssertFalse(
            instancePage.rowAnchors.contains("appIcon.metricColor"),
            "the metric colour palette is shared by every icon"
        )
    }

    func testPageHostsAtTheMinimumWindowWidthWithoutDroppingTheList() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        store.updateMenuBarInstance(ringInstance(store: store))

        let page = renderPage(
            store: store,
            localization: localization,
            pendingRingID: nil,
            width: SettingsView.minimumWidth - SettingsView.sidebarWidth
        )
        // The list column keeps its 200–252 pt budget at the narrowest window,
        // so the ring editor next to it still has a usable column.
        let listWidths = page.hostingView.descendants()
            .compactMap { $0 as? NSScrollView }
            .map(\.frame.width)
            .filter { $0 >= 200 }
        XCTAssertTrue(
            listWidths.contains { $0 <= 252 },
            "expected the list column between 200 and 252 pt, found \(listWidths)"
        )
    }

    // MARK: - Preview strip

    func testPreviewStripShowsTheMainIconAndEveryRingInstance() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let enabled = ringInstance(name: "Enabled", store: store)
        let disabled = ringInstance(name: "Disabled", enabled: false, store: store)
        let text = lineInstance()
        for instance in [enabled, disabled, text] {
            store.updateMenuBarInstance(instance)
        }

        let page = renderPage(store: store, localization: localization, pendingRingID: nil)
        let anchors = page.rowAnchors
        let itemAnchors = anchors.filter { $0.hasPrefix("appIcon.preview.item.") }

        XCTAssertEqual(itemAnchors.count, 3, "the main icon plus both ring instances")
        XCTAssertTrue(
            anchors.contains("appIcon.preview.item.\(IconPreviewItem.mainIconID.uuidString)")
        )
        XCTAssertTrue(anchors.contains("appIcon.preview.item.\(enabled.id.uuidString)"))
        XCTAssertTrue(anchors.contains("appIcon.preview.item.\(disabled.id.uuidString)"))
        XCTAssertFalse(
            anchors.contains("appIcon.preview.item.\(text.id.uuidString)"),
            "text instances keep their own Menu Bar Text Layout page"
        )
        XCTAssertTrue(
            anchors.contains("appIcon.preview.selected.\(IconPreviewItem.mainIconID.uuidString)"),
            "the page opens on the main icon"
        )
        XCTAssertTrue(
            anchors.contains("appIcon.preview.disabled.\(disabled.id.uuidString)"),
            "a disabled instance stays in the strip, faded"
        )
        XCTAssertFalse(anchors.contains("appIcon.preview.disabled.\(enabled.id.uuidString)"))

        // At most one state anchor per item: the identity anchor above plus one
        // of selected/disabled/placeholder. No row leaves an empty identifier.
        let stateAnchors = anchors.filter {
            $0.hasPrefix("appIcon.preview.selected.")
                || $0.hasPrefix("appIcon.preview.disabled.")
                || $0.hasPrefix("appIcon.preview.placeholder.")
        }
        XCTAssertEqual(stateAnchors.count, 2, "only the main icon and the disabled row carry a state")
        XCTAssertFalse(stateAnchors.contains(""))

        XCTAssertEqual(IconPreviewStrip.disabledOpacity, 0.4)
        XCTAssertEqual(IconPreviewStrip.opacity(for: previewItem(id: enabled.id, isEnabled: true)), 1)
        XCTAssertEqual(
            IconPreviewStrip.opacity(for: previewItem(id: disabled.id, isEnabled: false)),
            0.4
        )
        XCTAssertEqual(IconPreviewStrip.spacing, 8)
        XCTAssertGreaterThanOrEqual(IconPreviewStrip.defaultItemSize, 24)
        XCTAssertLessThanOrEqual(IconPreviewStrip.defaultItemSize, 28)
    }

    func testPreviewStripShowsOnlyTheMainIconWhenThereAreNoInstances() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)

        let page = renderPage(store: store, localization: localization, pendingRingID: nil)
        let itemAnchors = page.rowAnchors.filter { $0.hasPrefix("appIcon.preview.item.") }

        XCTAssertEqual(
            itemAnchors,
            ["appIcon.preview.item.\(IconPreviewItem.mainIconID.uuidString)"]
        )
    }

    /// The thumbnail → row mapping and the page's selection → highlight path.
    ///
    /// This does not dispatch a mouse event: a headless `NSHostingView` exposes
    /// no SwiftUI accessibility elements, so the `Button` action path remains a
    /// code-review item. These assertions cover the routing step that action
    /// calls and the rendered highlight that follows the selection.
    func testPreviewThumbnailIDsMapToRowsAndTheStripFollowsTheSelection() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let first = ringInstance(name: "First", store: store)
        let second = ringInstance(name: "Second", store: store)
        store.updateMenuBarInstance(first)
        store.updateMenuBarInstance(second)

        let list = model(store, localization)
        XCTAssertEqual(list.selection, .main, "the page opens on the main icon")
        list.selectPreviewIcon(id: second.id)
        XCTAssertEqual(
            list.selection,
            .instance(second.id),
            "selecting the second thumbnail selects the second row"
        )
        list.selectPreviewIcon(id: IconPreviewItem.mainIconID)
        XCTAssertEqual(list.selection, .main, "the main thumbnail selects the main row")

        let page = renderPage(
            store: store,
            localization: localization,
            pendingRingID: second.id
        )
        let anchors = page.rowAnchors
        XCTAssertTrue(
            anchors.contains("appIcon.preview.selected.\(second.id.uuidString)"),
            "the strip follows the list selection"
        )
        XCTAssertFalse(anchors.contains("appIcon.preview.selected.\(first.id.uuidString)"))
        XCTAssertFalse(
            anchors.contains("appIcon.preview.selected.\(IconPreviewItem.mainIconID.uuidString)"),
            "only one thumbnail carries the selection outline"
        )
    }

    func testSelectPreviewIconIgnoresAnUnknownInstanceID() {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let ring = ringInstance(store: store)
        store.updateMenuBarInstance(ring)

        let list = model(store, localization)
        list.selectPreviewIcon(id: ring.id)
        XCTAssertEqual(list.selection, .instance(ring.id))

        list.selectPreviewIcon(id: UUID())
        XCTAssertEqual(
            list.selection,
            .instance(ring.id),
            "a stale thumbnail id must not select a row that no longer exists"
        )
    }

    /// The same strip, laid out again with the selection moved: the outline must
    /// move with it instead of staying on the previous thumbnail.
    func testSelectionMovesTheStripHighlightWhenTheSameStripIsLaidOutAgain() {
        let mainID = IconPreviewItem.mainIconID
        let ringID = UUID()

        func items(selected: UUID) -> [IconPreviewItem] {
            [
                previewItem(id: mainID, isEnabled: true, isSelected: selected == mainID),
                previewItem(id: ringID, isEnabled: true, isSelected: selected == ringID)
            ]
        }

        let page = renderStrip(items(selected: mainID))
        XCTAssertTrue(page.rowAnchors.contains("appIcon.preview.selected.\(mainID)"))
        XCTAssertFalse(page.rowAnchors.contains("appIcon.preview.selected.\(ringID)"))

        page.hostingView.rootView = AnyView(
            IconPreviewStrip(
                items: items(selected: ringID),
                isDarkBackground: true,
                phase: nil,
                onSelect: { _ in }
            )
        )
        page.hostingView.layoutSubtreeIfNeeded()

        XCTAssertTrue(page.rowAnchors.contains("appIcon.preview.selected.\(ringID)"))
        XCTAssertFalse(page.rowAnchors.contains("appIcon.preview.selected.\(mainID)"))
    }

    /// SwiftUI evaluates `ViewThatFits` on its DisplayLink layout thread. The
    /// strip's `ForEach` content closure must therefore build a resolved
    /// thumbnail without entering the view's MainActor context; #451 trapped
    /// at that closure's entry on macOS 15.8.
    func testPreviewStripThumbnailContentRunsOffTheMainActor() async {
        let id = UUID()
        let resolved = IconPreviewResolvedItem(
            item: previewItem(id: id, isEnabled: true, isSelected: true),
            image: nil,
            itemSize: IconPreviewStrip.defaultItemSize,
            onSelect: { _ in }
        )
        let builtOffMainActor = await Task.detached {
            _ = IconPreviewStrip.thumbnail(for: resolved)
            return true
        }.value
        XCTAssertTrue(builtOffMainActor)
        let thumbnail = IconPreviewStrip.thumbnail(for: resolved)
        XCTAssertEqual(thumbnail.resolved.id, id)
        XCTAssertEqual(thumbnail.resolved.item.name, "Ring")
        XCTAssertNil(thumbnail.resolved.image)
    }

    /// Three body evaluations of unchanged data must reuse the cache: the
    /// charging animation runs at 20 Hz and a strip can hold 20 instances.
    func testPreviewScenesAreResolvedOncePerDataKey() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = makeStore(suite.defaults)
        let enabled = ringInstance(name: "Enabled", store: store)
        let disabled = ringInstance(name: "Disabled", enabled: false, store: store)
        let instances = [enabled, disabled].map { instance in
            IconPreviewInstance(
                id: instance.id,
                name: instance.name,
                fields: instance.content.ring ?? IconLayerFields(settings: store),
                isEnabled: instance.isEnabled
            )
        }
        let key = IconPreviewSceneDataKey(
            store: ObjectIdentifier(store),
            instances: instances,
            liveInputs: .empty,
            mainSnapshot: .placeholder,
            settingsRevision: 0,
            isHighPowerMode: false,
            inputSource: nil
        )
        let cache = IconPreviewSceneCache()
        var mainBuilds = 0
        var ringBuilds = 0

        func items(selectedID: UUID) -> [IconPreviewItem] {
            cache.items(
                key: key,
                selectedID: selectedID,
                mainName: "Main",
                buildMainScene: {
                    mainBuilds += 1
                    return IconSceneState()
                },
                buildRingScene: { _ in
                    ringBuilds += 1
                    return IconSceneState()
                }
            )
        }

        for _ in 0..<3 {
            XCTAssertEqual(items(selectedID: IconPreviewItem.mainIconID).count, 3)
        }
        XCTAssertEqual(mainBuilds, 1, "three body evaluations resolve one main scene")
        XCTAssertEqual(ringBuilds, 2, "one scene per instance, not one per body")
        XCTAssertEqual(cache.sceneBuilds, 3)

        XCTAssertEqual(items(selectedID: instances[0].id).count, 3)
        XCTAssertEqual(mainBuilds, 1, "a selection change repaints, it does not re-resolve")
        XCTAssertEqual(ringBuilds, 2)

        var changed = key
        changed.settingsRevision = 1
        let rebuilt = cache.items(
            key: changed,
            selectedID: IconPreviewItem.mainIconID,
            mainName: "Main",
            buildMainScene: {
                mainBuilds += 1
                return IconSceneState()
            },
            buildRingScene: { _ in
                ringBuilds += 1
                return IconSceneState()
            }
        )
        XCTAssertEqual(rebuilt.count, 3)
        XCTAssertEqual(mainBuilds, 2, "a settings change rebuilds every scene")
        XCTAssertEqual(ringBuilds, 4)
        XCTAssertEqual(cache.sceneBuilds, 6)
    }

    /// The App Icon page is the only place the charging preview can be started,
    /// and the strip replaces the single status icon there. A playing preview
    /// must therefore hand the strip's main thumbnail the same synthetic
    /// charging snapshot as the bar: without it the thumbnail has no effect
    /// ring, the renderer drops the phase, and the effect disappears from the
    /// only page that offers it.
    func testChargingPreviewGivesTheStripMainThumbnailAChargingEffect() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = makeStore(suite.defaults)
        let instance = ringInstance(name: "Ring", store: store)
        store.updateMenuBarInstance(instance)
        let instances = [previewInstance(instance, store: store)]
        var playback = ChargingEffectPreviewPlayback()
        let startedAt = Date()
        playback.start(at: startedAt)
        let card = makePreviewCard(
            store: store,
            statusStore: makeStatusStore(),
            instances: instances,
            playback: playback
        )

        let frame = card.chargingPreviewFrame(
            playback: playback,
            at: startedAt.addingTimeInterval(0.1)
        )
        XCTAssertNotNil(frame.phase, "the playback window supplies a phase")
        XCTAssertEqual(frame.status.battery.rawPercentage, 62, "the bar draws the charging test snapshot")
        let mainSnapshot = frame.mainSnapshot
        XCTAssertTrue(mainSnapshot.battery.isCharging)

        // The regression this pins: resolving the thumbnail from the live
        // snapshot — what the strip did while the effect played — leaves it
        // without an effect ring, and the renderer then ignores the phase.
        let liveItems = card.previewStripItems(
            instances: instances,
            mainSnapshot: card.barSnapshot,
            mainName: "Main"
        )
        XCTAssertNil(
            try XCTUnwrap(liveItems.first).scene.outerRing?.effect,
            "the live snapshot is not charging, so it cannot animate the phase"
        )

        let items = card.previewStripItems(
            instances: instances,
            mainSnapshot: mainSnapshot,
            mainName: "Main"
        )
        let main = try XCTUnwrap(items.first)
        XCTAssertEqual(main.id, IconPreviewItem.mainIconID)
        XCTAssertNotNil(main.scene.outerRing, "the charging snapshot draws a battery ring")
        XCTAssertNotNil(
            main.scene.outerRing?.effect,
            "the phase needs a charging effect ring to animate on the strip's main thumbnail"
        )
    }

    /// Card level, not `IconPreviewSceneCache` in isolation: two phase frames of
    /// one playback go through the card's own strip resolution (and its data
    /// key), and must reuse the single scene the first frame resolved.
    func testPlaybackPhaseFramesReuseTheCardStripScenes() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = makeStore(suite.defaults)
        let first = ringInstance(name: "First", store: store)
        let second = ringInstance(name: "Second", store: store)
        store.updateMenuBarInstance(first)
        store.updateMenuBarInstance(second)
        let instances = [
            previewInstance(first, store: store),
            previewInstance(second, store: store)
        ]
        var playback = ChargingEffectPreviewPlayback()
        let startedAt = Date()
        playback.start(at: startedAt)
        let cache = IconPreviewSceneCache()
        let card = makePreviewCard(
            store: store,
            statusStore: makeStatusStore(),
            instances: instances,
            playback: playback,
            cache: cache
        )

        let openingFrame = card.chargingPreviewFrame(
            playback: playback,
            at: startedAt.addingTimeInterval(0.05)
        )
        let laterFrame = card.chargingPreviewFrame(
            playback: playback,
            at: startedAt.addingTimeInterval(0.35)
        )
        XCTAssertNotEqual(openingFrame.phase, laterFrame.phase, "the two frames are different phases")

        let opened = card.previewStripItems(
            instances: instances,
            mainSnapshot: openingFrame.mainSnapshot,
            mainName: "Main"
        )
        XCTAssertEqual(cache.sceneBuilds, 3, "the card resolves the main icon plus both rings once")
        let later = card.previewStripItems(
            instances: instances,
            mainSnapshot: laterFrame.mainSnapshot,
            mainName: "Main"
        )
        XCTAssertEqual(
            cache.sceneBuilds,
            3,
            "a phase frame re-rasterises with the new phase; it must not re-resolve a scene"
        )
        XCTAssertEqual(opened.map(\.scene), later.map(\.scene))
    }

    /// The development charging test turns the bar's live status into a charging
    /// one. The strip's main thumbnail has to resolve from that same snapshot,
    /// or the still effect would be missing there as well.
    func testChargingTestSnapshotGivesTheStripMainThumbnailAnEffectRing() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = makeStore(suite.defaults)
        store.setChargingEffectTestEnabled(true)
        let instance = ringInstance(name: "Ring", store: store)
        store.updateMenuBarInstance(instance)
        let instances = [previewInstance(instance, store: store)]
        let card = makePreviewCard(
            store: store,
            statusStore: makeStatusStore(),
            instances: instances,
            playback: ChargingEffectPreviewPlayback()
        )

        XCTAssertTrue(card.barSnapshot.battery.isCharging, "the test switch forces a charging battery")
        let items = card.previewStripItems(
            instances: instances,
            mainSnapshot: card.barSnapshot,
            mainName: "Main"
        )
        let main = try XCTUnwrap(items.first)
        XCTAssertNotNil(
            main.scene.outerRing?.effect,
            "the test-mode charging snapshot must reach the strip's main thumbnail"
        )
    }

    /// The overflow path must reserve a classic scroller's space: the scroller
    /// takes real height out of the scroll view, which would clip the 26 pt
    /// thumbnails the strip is sized for. Overlay scrollers float over content.
    func testOverflowStripReservesRoomForAClassicScrollerOnly() {
        let itemSize = IconPreviewStrip.defaultItemSize
        let overlayHeight = IconPreviewStrip.overflowHeight(itemSize: itemSize, style: .overlay)

        XCTAssertEqual(
            overlayHeight,
            itemSize + 6,
            "an overlay scroller floats above the row and reserves nothing"
        )
        XCTAssertEqual(IconPreviewStrip.scrollBarAllowance(for: .overlay), 0)

        let classicHeight = IconPreviewStrip.overflowHeight(itemSize: itemSize, style: .legacy)
        let classicInset = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        XCTAssertGreaterThan(classicHeight, overlayHeight)
        XCTAssertGreaterThanOrEqual(
            classicHeight - classicInset,
            itemSize + 6,
            "the classic scroller must not squeeze the row below the thumbnails' height"
        )
    }

    func testDeletingTheSelectedInstanceRemovesItsThumbnailAndSelectsTheMainIcon() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let ring = ringInstance(name: "Only", store: store)
        store.updateMenuBarInstance(ring)

        let list = model(store, localization)
        list.selection = .instance(ring.id)
        let before = renderPage(
            store: store,
            localization: localization,
            pendingRingID: ring.id
        )
        XCTAssertTrue(before.rowAnchors.contains("appIcon.preview.item.\(ring.id.uuidString)"))
        XCTAssertTrue(before.rowAnchors.contains("appIcon.preview.selected.\(ring.id.uuidString)"))

        list.delete(.instance(ring.id))
        XCTAssertEqual(list.selection, .main, "the last instance falls back to the main icon")

        let after = renderPage(store: store, localization: localization, pendingRingID: nil)
        XCTAssertFalse(
            after.rowAnchors.contains("appIcon.preview.item.\(ring.id.uuidString)"),
            "a deleted instance leaves the strip"
        )
        XCTAssertTrue(
            after.rowAnchors.contains("appIcon.preview.selected.\(IconPreviewItem.mainIconID.uuidString)")
        )
    }

    func testDuplicatingAnInstanceAddsItsThumbnailToTheStrip() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let original = ringInstance(name: "Original", store: store)
        store.updateMenuBarInstance(original)

        let list = model(store, localization)
        let copyID = try XCTUnwrap(list.duplicate(.instance(original.id)))

        let page = renderPage(
            store: store,
            localization: localization,
            pendingRingID: copyID
        )
        XCTAssertTrue(page.rowAnchors.contains("appIcon.preview.item.\(original.id.uuidString)"))
        XCTAssertTrue(page.rowAnchors.contains("appIcon.preview.item.\(copyID.uuidString)"))
        XCTAssertTrue(page.rowAnchors.contains("appIcon.preview.selected.\(copyID.uuidString)"))
    }

    func testPreviewStripKeepsAPlaceholderWhenTheRasterCannotBeDrawn() throws {
        let main = previewItem(id: IconPreviewItem.mainIconID, isEnabled: true, isSelected: true)
        let ring = previewItem(id: UUID(), isEnabled: true)
        let page = renderStrip([main, ring], itemSize: 0)
        let anchors = page.rowAnchors

        XCTAssertTrue(
            anchors.contains("appIcon.preview.item.\(main.id.uuidString)"),
            "a failed raster must not drop the row"
        )
        XCTAssertTrue(
            anchors.contains("appIcon.preview.placeholder.\(main.id.uuidString)"),
            "an invalid size draws a placeholder instead of vanishing"
        )
        XCTAssertTrue(anchors.contains("appIcon.preview.placeholder.\(ring.id.uuidString)"))

        // A placeholder is the item's one state anchor even for the selected
        // main icon: identity plus one state, never a pile of empty anchors.
        let previewAnchors = anchors.filter { $0.hasPrefix("appIcon.preview.") }
        XCTAssertEqual(previewAnchors.count, 4)
        XCTAssertFalse(anchors.contains("appIcon.preview.selected.\(main.id.uuidString)"))
    }

    // MARK: - Sample previews

    /// The strip is the App Icon page's design preview: even with an empty
    /// collected status it shows the deterministic sample instead of "--".
    func testPreviewStripUsesSampleDataWhenCollectedStatusIsEmpty() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = makeStore(suite.defaults)
        let ring = ringInstance(name: "Ring", store: store)
        store.updateMenuBarInstance(ring)
        let instances = [previewInstance(ring, store: store)]
        let statusStore = makeStatusStore()
        let card = makePreviewCard(
            store: store,
            statusStore: statusStore,
            instances: instances,
            playback: ChargingEffectPreviewPlayback()
        )

        XCTAssertEqual(statusStore.snapshot.wifi.state, .unavailable, "precondition: no collection")
        XCTAssertEqual(card.barSnapshot.battery.rawPercentage, 82)
        XCTAssertEqual(card.barSnapshot.wifi.state, .connected)
        XCTAssertEqual(card.barSnapshot.wifi.rssi, -52)
        XCTAssertEqual(card.barSnapshot.volume.scalar, 0.65)
        XCTAssertEqual(card.barSnapshot.volume.currentDevice?.name, "AirPods Pro")

        let items = card.previewStripItems(
            instances: instances,
            mainSnapshot: card.barSnapshot,
            mainName: "Main"
        )
        XCTAssertEqual(items.count, 2, "the main icon plus the ring instance")
        let main = try XCTUnwrap(items.first)
        XCTAssertNotNil(main.scene.center, "the sample status fills the centre")
        let ringItem = try XCTUnwrap(items.last)
        XCTAssertNotNil(ringItem.scene.outerRing, "the sample battery fills the ring")
        if case let .text(text)? = ringItem.scene.outerRing?.accessory {
            XCTAssertNotEqual(text.text, "--", "the ring preview must not fall back to a dash")
        }
        if case let .text(text)? = main.scene.outerRing?.accessory {
            XCTAssertNotEqual(text.text, "--", "the main preview must not fall back to a dash")
        }
    }

    // MARK: - Menu bar instances page

    func testMenuBarInstancesPageListsOnlyTextInstances() {
        let suite = makeSuite()
        defer { clear(suite) }
        let store = makeStore(suite.defaults)
        let text = lineInstance()
        store.updateMenuBarInstance(text)
        store.updateMenuBarInstance(ringInstance(store: store))

        let list = MenuBarInstancesListModel(store: store)
        XCTAssertEqual(list.instances.map(\.id), [text.id])
        XCTAssertTrue(list.canAdd, "hidden ring instances still count toward the total, not the text list")
    }

    // MARK: - Rendering helpers

    @MainActor
    private struct RenderedPage {
        let hostingView: NSHostingView<AnyView>

        var rowAnchors: Set<String> {
            Set(
                hostingView.descendants()
                    .map { $0.accessibilityIdentifier() }
                    .filter { !$0.isEmpty }
            )
        }

        var segmentLabels: [String] {
            hostingView.descendants()
                .compactMap { $0 as? NSSegmentedControl }
                .first?
                .segmentLabels ?? []
        }
    }

    private func renderStrip(
        _ items: [IconPreviewItem],
        itemSize: CGFloat = IconPreviewStrip.defaultItemSize
    ) -> RenderedPage {
        let strip = IconPreviewStrip(
            items: items,
            isDarkBackground: true,
            phase: nil,
            itemSize: itemSize,
            onSelect: { _ in }
        )
        let hostingView = NSHostingView(rootView: AnyView(strip))
        hostingView.frame = NSRect(x: 0, y: 0, width: 320, height: 40)
        hostingView.layoutSubtreeIfNeeded()
        return RenderedPage(hostingView: hostingView)
    }

    private func renderRingPage(
        box: IconEditorContextBox,
        store: SettingsStore,
        localization: Localization
    ) -> RenderedPage {
        IconInstanceSceneBuilder.installedEnvironment = .installed(
            liveInputs: { .empty },
            registry: { BuiltinIconPlugins.makeRegistry() }
        )
        defer { IconInstanceSceneBuilder.installedEnvironment = .builtin }

        let statusStore = makeStatusStore()
        let page = AppIconRingView(
            store: store,
            context: box,
            statusStore: statusStore,
            bluetoothDevices: statusStore.bluetoothDevices,
            hasBattery: true,
            showsRingContentTitle: false
        )
        .environmentObject(localization)
        .environmentObject(ChargingEffectClock())

        let hostingView = NSHostingView(rootView: AnyView(page))
        hostingView.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsView.width - SettingsView.sidebarWidth,
            height: SettingsView.height
        )
        hostingView.layoutSubtreeIfNeeded()
        return RenderedPage(hostingView: hostingView)
    }

    private func renderInteractionGroup(
        instance: MenuBarInstance,
        showsLineSpacingRows: Bool,
        localization: Localization
    ) -> RenderedPage {
        let group = MenuBarInstanceInteractionGroup(
            instance: instance,
            localization: localization,
            showsLineSpacingRows: showsLineSpacingRows,
            onChange: { _ in }
        )
        let hostingView = NSHostingView(rootView: AnyView(group))
        hostingView.frame = NSRect(x: 0, y: 0, width: 400, height: 360)
        hostingView.layoutSubtreeIfNeeded()
        return RenderedPage(hostingView: hostingView)
    }


    private func renderRow(
        _ row: IconInstanceRow,
        store: SettingsStore,
        localization: Localization
    ) -> RenderedPage {
        let view = IconInstanceListRow(
            row: row,
            store: store,
            localization: localization,
            isEnabled: row.isMain ? nil : .constant(true)
        ) {
            Image(systemName: "ellipsis.circle")
        }
        .environmentObject(localization)
        let hosting = NSHostingView(rootView: AnyView(view))
        hosting.frame = NSRect(x: 0, y: 0, width: 300, height: 60)
        hosting.layoutSubtreeIfNeeded()
        return RenderedPage(hostingView: hosting)
    }

    private func renderPage(
        store: SettingsStore,
        localization: Localization,
        pendingRingID: UUID?,
        width: CGFloat = SettingsView.width - SettingsView.sidebarWidth
    ) -> RenderedPage {
        IconInstanceSceneBuilder.installedEnvironment = .installed(
            liveInputs: { .empty },
            registry: { BuiltinIconPlugins.makeRegistry() }
        )
        defer { IconInstanceSceneBuilder.installedEnvironment = .builtin }

        let page = IconInstancesSectionView(
            store: store,
            statusStore: makeStatusStore(),
            localization: localization,
            previewIsDark: .constant(true),
            onShowIconGuide: {},
            peekPendingMenuBarInstanceID: { pendingRingID },
            consumePendingMenuBarInstance: { pendingRingID }
        )
        .environmentObject(localization)
        .environmentObject(ChargingEffectClock())

        let hostingView = NSHostingView(rootView: AnyView(page))
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: SettingsView.height)
        hostingView.layoutSubtreeIfNeeded()
        return RenderedPage(hostingView: hostingView)
    }

    func testExportCarriesOnlyRingInstances() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let ring = ringInstance(name: "Ring", store: store)
        store.updateMenuBarInstance(ring)
        store.updateMenuBarInstance(lineInstance())

        let list = model(store, localization)
        XCTAssertEqual(list.ringInstancesForExport.map(\.id), [ring.id])

        let data = try MenuBarInstanceTransfer.encodeAll(list.ringInstancesForExport)
        let decoded = try MenuBarInstanceTransfer.decodeAllLenient(data).instances
        XCTAssertEqual(decoded.count, 1)
        XCTAssertTrue(decoded.allSatisfy { $0.content.isRing })
    }

    func testImportKeepsOnlyRingInstancesAndSelectsTheFirstOne() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        let list = model(store, localization)

        let incomingRing = ringInstance(name: "Imported", store: store)
        let outgoing = list.importRingInstances([lineInstance(), incomingRing])

        XCTAssertEqual(outgoing.importedIDs, [incomingRing.id])
        XCTAssertEqual(outgoing.rejectedKindCount, 1)
        XCTAssertEqual(list.ringInstances.map(\.id), [incomingRing.id])
        XCTAssertEqual(list.selection, .instance(incomingRing.id))
    }

    func testImportSkipsDuplicatesAndRespectsTheSharedCeiling() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        for index in 0..<MenuBarInstancesConfiguration.maximumInstances {
            store.updateMenuBarInstance(ringInstance(name: "Ring \(index)", store: store))
        }
        let existing = store.menuBarInstances.instances[0]
        let list = model(store, localization)

        let outcome = list.importRingInstances([existing, ringInstance(name: "Extra", store: store)])
        XCTAssertTrue(outcome.importedIDs.isEmpty)
        XCTAssertEqual(outcome.duplicateCount, 1)
        XCTAssertEqual(outcome.overLimitCount, 1)
    }

    func testMainAndInstanceRowsRenderThumbnailAndMenuAnchors() throws {
        let suite = makeSuite()
        defer { clear(suite) }
        let localization = makeLocalization(suite.defaults)
        let store = makeStore(suite.defaults)
        store.updateMenuBarInstance(ringInstance(name: "First", store: store))

        // Rendered directly: a `List` does not build its rows in a headless pass.
        let mainRow = renderRow(.main, store: store, localization: localization)
        XCTAssertTrue(
            mainRow.rowAnchors.contains("appIcon.row.main.thumbnail"),
            "the main row renders its own icon, not a blank plate"
        )

        let ring = store.menuBarInstances.instances[0]
        let ringRow = renderRow(.instance(ring), store: store, localization: localization)
        XCTAssertTrue(
            ringRow.rowAnchors.contains("appIcon.row.instance.\(ring.id.uuidString).thumbnail"),
            "instance rows keep their own rendered thumbnail"
        )
    }

}

private extension NSSegmentedControl {
    var segmentLabels: [String] {
        (0..<segmentCount).map { label(forSegment: $0) ?? "" }
    }
}

@MainActor
private extension NSView {
    func descendants() -> [NSView] {
        subviews + subviews.flatMap { $0.descendants() }
    }
}

// MARK: - Monitor stubs

@MainActor
private final class IconInstancesBatteryMonitorStub: BatteryMonitoring {
    let updates: AsyncStream<BatteryStatus>

    init() {
        (updates, _) = AsyncStream.makeStream()
    }

    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}

@MainActor
private final class IconInstancesWiFiMonitorStub: WiFiMonitoring {
    let updates: AsyncStream<WiFiStatus>

    init() {
        (updates, _) = AsyncStream.makeStream()
    }

    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func requestNameAccess() -> WiFiNameAccessRequestResult { .notNeeded }
}

@MainActor
private final class IconInstancesVolumeMonitorStub: VolumeMonitoring {
    let updates: AsyncStream<VolumeStatus>

    init() {
        (updates, _) = AsyncStream.makeStream()
    }

    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func setDetailsVisible(_ visible: Bool) {}

}
