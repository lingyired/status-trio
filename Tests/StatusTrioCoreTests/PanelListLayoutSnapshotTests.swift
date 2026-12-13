import XCTest
@testable import StatusTrioCore

/// Covers the persistence and placeholder plumbing that stops the status panel
/// from jumping when it reopens: the layout snapshot model, its bounded
/// `UserDefaults` store, the volume row-height policy, and the mapper giving the
/// volume state a skeleton instead of an empty list.
final class PanelListLayoutSnapshotTests: XCTestCase {
    func testSanitizedClampsHeightsAndCapsRowCount() {
        let snapshot = PanelListLayoutSnapshot(
            rowHeights: [.nan, -3, 500] + Array(repeating: 30, count: 30),
            hasExpansionButton: true,
            showsDeviceList: true
        )

        let sanitized = snapshot.sanitized()

        XCTAssertEqual(sanitized.rowHeights.count, PanelListLayoutSnapshot.maximumRowCount)
        XCTAssertEqual(Array(sanitized.rowHeights.prefix(3)), [0, 0, 400])
        XCTAssertTrue(sanitized.hasExpansionButton)
        XCTAssertTrue(sanitized.showsDeviceList)
    }

    func testSanitizedDropsExpansionWhenThereAreNoRows() {
        let snapshot = PanelListLayoutSnapshot(
            rowHeights: [],
            hasExpansionButton: true,
            showsDeviceList: true
        )

        let sanitized = snapshot.sanitized()

        XCTAssertTrue(sanitized.rowHeights.isEmpty)
        XCTAssertFalse(sanitized.hasExpansionButton)
    }

    func testStoreRoundTripsAndClears() throws {
        let suiteName = "PanelListLayoutSnapshotTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suiteName) }
        let store = PanelListLayoutSnapshotStore(defaults: defaults)

        XCTAssertNil(store.snapshot(for: .volume))

        let snapshot = PanelListLayoutSnapshot(
            rowHeights: [30, 52, 30],
            hasExpansionButton: true,
            showsDeviceList: true
        )
        store.save(snapshot, for: .volume)
        XCTAssertEqual(store.snapshot(for: .volume), snapshot)

        store.save(nil, for: .volume)
        XCTAssertNil(store.snapshot(for: .volume))
    }

    func testStoreTreatsAnEmptySnapshotAsAbsent() throws {
        let suiteName = "PanelListLayoutSnapshotTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suiteName) }
        let store = PanelListLayoutSnapshotStore(defaults: defaults)

        store.save(
            PanelListLayoutSnapshot(rowHeights: [], hasExpansionButton: false, showsDeviceList: false),
            for: .bluetooth
        )

        XCTAssertNil(store.snapshot(for: .bluetooth))
    }

    func testKeysDoNotCollide() throws {
        let suiteName = "PanelListLayoutSnapshotTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suiteName) }
        let store = PanelListLayoutSnapshotStore(defaults: defaults)

        let bluetooth = PanelListLayoutSnapshot(rowHeights: [24, 36], hasExpansionButton: true, showsDeviceList: true)
        let volume = PanelListLayoutSnapshot(rowHeights: [30], hasExpansionButton: false, showsDeviceList: true)
        store.save(bluetooth, for: .bluetooth)
        store.save(volume, for: .volume)

        XCTAssertEqual(store.snapshot(for: .bluetooth), bluetooth)
        XCTAssertEqual(store.snapshot(for: .volume), volume)
    }

    func testVolumeMetricsDistinguishListeningControlRows() {
        let plain = PanelAudioDeviceRow(
            key: PanelAudioDeviceID(id: 1, uid: "a"),
            name: "Speakers",
            symbol: .symbol(name: "speaker.wave.2.fill", variableValue: nil, fallback: nil),
            selected: true,
            enabled: true,
            accessibilityLabel: "Speakers"
        )
        let controllable = PanelAudioDeviceRow(
            key: PanelAudioDeviceID(id: 2, uid: "b"),
            name: "AirPods",
            symbol: .symbol(name: "airpods", variableValue: nil, fallback: nil),
            selected: false,
            enabled: true,
            accessibilityLabel: "AirPods",
            listeningModeAddress: "aa:bb:cc:dd:ee:ff",
            listeningMode: BluetoothListeningModePresentation(
                availableModes: [.noiseCancellation, .transparency],
                selectedMode: .noiseCancellation
            )
        )

        XCTAssertEqual(VolumeDeviceRowMetrics.estimatedHeight(for: plain), VolumeDeviceRowMetrics.singleLineHeight)
        XCTAssertEqual(
            VolumeDeviceRowMetrics.estimatedHeight(for: controllable),
            VolumeDeviceRowMetrics.singleLineHeight + VolumeDeviceRowMetrics.listeningModeExtraHeight
        )
        XCTAssertEqual(
            VolumeDeviceRowMetrics.rowHeights(for: [plain, controllable]),
            [
                Double(VolumeDeviceRowMetrics.singleLineHeight),
                Double(VolumeDeviceRowMetrics.singleLineHeight + VolumeDeviceRowMetrics.listeningModeExtraHeight),
            ]
        )
    }

    func testVolumeMetricsReserveTheReleasedAirPodsFallback() {
        let base = PanelAudioDeviceRow(
            key: PanelAudioDeviceID(id: 7, uid: "aa-bb-cc-dd-ee-ff:output"),
            name: "AirPods Pro",
            symbol: .symbol(name: "airpodspro", variableValue: nil, fallback: nil),
            selected: true,
            enabled: true,
            accessibilityLabel: "AirPods Pro"
        )

        var inline = base
        inline.supportsAirPodsSystemControls = true
        inline.airPodsSpatialSupported = true
        XCTAssertGreaterThan(
            VolumeDeviceRowMetrics.estimatedHeight(for: inline),
            VolumeDeviceRowMetrics.singleLineHeight,
            "Inline Spatial / Conversation is not a single-line row"
        )

        var inlineBoth = inline
        inlineBoth.airPodsConversationSupported = true
        XCTAssertGreaterThan(
            VolumeDeviceRowMetrics.estimatedHeight(for: inlineBoth),
            VolumeDeviceRowMetrics.estimatedHeight(for: inline),
            "Two inline groups stack"
        )

        var caption = base
        caption.supportsAirPodsSystemControls = true
        caption.listeningModeUnavailableText = "Listening mode unavailable"
        XCTAssertGreaterThan(
            VolumeDeviceRowMetrics.estimatedHeight(for: caption),
            VolumeDeviceRowMetrics.singleLineHeight
        )
        var longCaption = caption
        longCaption.listeningModeUnavailableText = String(
            repeating: "Das Hörgerät unterstützt diesen Modus gerade nicht. ",
            count: 4
        )
        XCTAssertGreaterThan(
            VolumeDeviceRowMetrics.estimatedHeight(for: longCaption),
            VolumeDeviceRowMetrics.estimatedHeight(for: caption),
            "A wrapped caption is taller than a short one"
        )

        var vendor = base
        vendor.expectsBluetoothListeningControl = true
        XCTAssertEqual(
            VolumeDeviceRowMetrics.estimatedHeight(for: vendor),
            VolumeDeviceRowMetrics.singleLineHeight + VolumeDeviceRowMetrics.listeningModeExtraHeight,
            "Vendor placeholders keep their existing listening row height"
        )
    }

    func testVolumeMetricsDoNotInventAListeningRowWhenTheMasterSwitchIsOff() {
        // With listening controls off the mapper hands over no listening state,
        // but Spatial / Conversation may still be inline. That must be counted
        // as the group block, never as a capsule line.
        var row = PanelAudioDeviceRow(
            key: PanelAudioDeviceID(id: 8, uid: "aa-bb-cc-dd-ee-ff:output"),
            name: "AirPods Pro",
            symbol: .symbol(name: "airpodspro", variableValue: nil, fallback: nil),
            selected: true,
            enabled: true,
            accessibilityLabel: "AirPods Pro"
        )
        row.supportsAirPodsSystemControls = true
        row.airPodsSpatialSupported = true
        XCTAssertEqual(
            VolumeDeviceRowMetrics.estimatedHeight(for: row),
            ceil(VolumeDeviceRowMetrics.singleLineHeight
                + VolumeDeviceRowMetrics.inlineExtraGroupsHeight(for: row))
        )
    }

    func testSkeletonExtraBarsOnlyForTallFallbackRows() {
        XCTAssertEqual(PanelListSkeleton.extraBarCount(for: 30, twoLineThreshold: 30), 0)
        XCTAssertEqual(PanelListSkeleton.extraBarCount(for: 52, twoLineThreshold: 40), 0,
                       "A listening capsule row keeps the two-bar skeleton")
        XCTAssertEqual(PanelListSkeleton.extraBarCount(for: 78, twoLineThreshold: 40), 1)
        XCTAssertEqual(PanelListSkeleton.extraBarCount(for: 120, twoLineThreshold: 40), 2)
        XCTAssertEqual(PanelListSkeleton.extraBarCount(for: 400, twoLineThreshold: 40), 2,
                       "The extra bars are capped")
        XCTAssertEqual(PanelListSkeleton.extraBarCount(for: 36, twoLineThreshold: 30), 0,
                       "Bluetooth rows keep their existing skeleton")
    }

    /// The height signature must follow only what changes a row's height:
    /// layout kind, groups, caption text, width, language and bold text. Volume
    /// or selection changes must leave a cached measurement valid.
    func testLayoutSignatureTracksOnlyHeightAffectingChanges() {
        let key = PanelAudioDeviceID(id: 12, uid: "aa-bb-cc-dd-ee-ff:output")
        let base = PanelAudioDeviceRow(
            key: key,
            name: "AirPods Pro",
            symbol: .symbol(name: "airpodspro", variableValue: nil, fallback: nil),
            selected: true,
            enabled: true,
            accessibilityLabel: "AirPods Pro"
        )
        func signature(
            _ row: PanelAudioDeviceRow,
            width: CGFloat = VolumeDeviceRowMetrics.contentWidth,
            language: String = "en",
            bold: Bool = false
        ) -> OutputDeviceRowLayoutSignature {
            .resolve(for: row, width: width, language: language, boldText: bold)
        }
        let baseline = signature(base)

        // Unrelated presentation changes keep the same signature.
        var deselected = base
        deselected.volumeText = "42%"
        deselected.helpText = "Switch to AirPods Pro"
        XCTAssertEqual(signature(deselected), baseline)
        let otherSelection = PanelAudioDeviceRow(
            key: key, name: "AirPods Pro",
            symbol: .symbol(name: "airpodspro", variableValue: nil, fallback: nil),
            selected: false, enabled: true, accessibilityLabel: "AirPods Pro"
        )
        XCTAssertEqual(signature(otherSelection), baseline)

        // A layout change retires the measurement.
        var capsule = base
        capsule.listeningMode = BluetoothListeningModePresentation(
            availableModes: [.noiseCancellation, .transparency],
            selectedMode: .noiseCancellation
        )
        XCTAssertNotEqual(signature(capsule), baseline, "fast discovery -> settled fallback")

        var inline = base
        inline.supportsAirPodsSystemControls = true
        inline.airPodsSpatialSupported = true
        XCTAssertNotEqual(signature(inline), baseline, "inline fallback differs from no groups")

        var caption = inline
        caption.airPodsSpatialSupported = false
        caption.airPodsConversationSupported = false
        caption.listeningModeUnavailableText = "Listening mode unavailable"
        var longerCaption = caption
        longerCaption.listeningModeUnavailableText = String(
            repeating: "Das Hörgerät unterstützt diesen Modus gerade nicht. ", count: 3
        )
        XCTAssertNotEqual(signature(longerCaption), signature(caption), "caption text")

        XCTAssertNotEqual(signature(base, language: "de"), baseline, "language")
        XCTAssertNotEqual(signature(base, width: 240), baseline, "width")
        XCTAssertNotEqual(signature(base, bold: true), baseline, "bold text")
    }

    /// A row that is expanded, or still collapsing, must not report its
    /// transient height as the collapsed layout.
    func testCollapsedHeightReportSkipsExpandedAndAnimatingRows() {
        let row = PanelAudioDeviceRow(
            key: PanelAudioDeviceID(id: 13, uid: "aa-bb-cc-dd-ee-ff:output"),
            name: "AirPods Pro",
            symbol: .symbol(name: "airpodspro", variableValue: nil, fallback: nil),
            selected: true,
            enabled: true,
            accessibilityLabel: "AirPods Pro"
        )
        func report(isExpanded: Bool, presented: CGFloat) -> [PanelAudioDeviceID: OutputDeviceRowHeightReport] {
            OutputDeviceRow.collapsedHeightReport(
                for: row, height: 96, width: 302, language: "en", boldText: false,
                isExpanded: isExpanded, disclosurePresentedHeight: presented
            )
        }
        XCTAssertTrue(report(isExpanded: true, presented: 0).isEmpty)
        XCTAssertTrue(report(isExpanded: false, presented: 12).isEmpty,
                      "A collapse animation's residual height is not the collapsed layout")
        XCTAssertEqual(report(isExpanded: false, presented: 0)[row.key]?.height, 96)
    }

    func testVolumeMetricsPreferMeasuredRowHeights() {
        let row = PanelAudioDeviceRow(
            key: PanelAudioDeviceID(id: 9, uid: "aa-bb-cc-dd-ee-ff:output"),
            name: "AirPods Pro",
            symbol: .symbol(name: "airpodspro", variableValue: nil, fallback: nil),
            selected: true,
            enabled: true,
            accessibilityLabel: "AirPods Pro"
        )
        let other = PanelAudioDeviceID(id: 99, uid: "other")

        XCTAssertEqual(
            VolumeDeviceRowMetrics.rowHeights(for: [row], measured: [row.key: 96.4]),
            [97],
            "A measured height wins and rounds up to a whole point"
        )
        XCTAssertEqual(
            VolumeDeviceRowMetrics.rowHeights(for: [row], measured: [other: 96]),
            [Double(VolumeDeviceRowMetrics.estimatedHeight(for: row))],
            "A measurement for another identity is ignored"
        )
    }
}

@MainActor
final class VolumePanelPlaceholderTests: XCTestCase {
    private func makeLocalization() throws -> Localization {
        let suiteName = "VolumePanelPlaceholderTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suiteName) }
        return Localization(defaults: defaults, preferredLanguages: ["en"])
    }

    func testPlaceholderForcesTheListAndCarriesTheSkeleton() throws {
        let localization = try makeLocalization()
        let placeholder = PanelListLayoutSnapshot(
            rowHeights: [30, 30],
            hasExpansionButton: false,
            showsDeviceList: true
        )

        let state = AudioPanelMapper.volume(
            .placeholder,
            controllerAvailable: true,
            deviceListPlaceholder: placeholder,
            localization: localization
        )

        XCTAssertTrue(state.rows.isEmpty)
        XCTAssertTrue(state.showsDeviceList)
        XCTAssertEqual(state.deviceListPlaceholder, placeholder)
    }

    func testWithoutPlaceholderAnEmptyListStaysHidden() throws {
        let localization = try makeLocalization()

        let state = AudioPanelMapper.volume(
            .placeholder,
            controllerAvailable: true,
            localization: localization
        )

        XCTAssertFalse(state.showsDeviceList)
        XCTAssertNil(state.deviceListPlaceholder)
    }
}
