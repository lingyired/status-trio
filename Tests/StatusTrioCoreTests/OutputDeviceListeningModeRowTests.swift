import AppKit
import SwiftUI
import XCTest

@testable import StatusTrioCore

/// The AirPods listening-mode control's interaction shape *on the audio output
/// row*, measured the way the rest of the panel layout tests measure: the AppKit
/// views SwiftUI actually hosts (one focus-ring host per `Button`, one
/// `NSProgressIndicator` per animated busy mark). The accessibility tree is empty
/// in this `NSHostingView` harness, so the "capsules stay individually reachable"
/// requirement is proved by the capsules rendering as *separate* buttons, not
/// folded into the row's selection button — a combined element would collapse them
/// to one focus target and draw as one control.
///
/// It also locks the fail-closed rule at the view boundary: a presentation the
/// control is not certain about (fewer than two modes, or none handed in at all)
/// must render the ordinary one-button output row, never a half control.
@MainActor
final class OutputDeviceListeningModeRowTests: XCTestCase {
    /// A current Bluetooth output — the only kind of output row the control ever
    /// attaches to, because only the active AirPods can switch its mode.
    private func currentAirPodsOutput() -> AudioOutputDevice {
        AudioOutputDevice(
            id: 42,
            name: "AirPods Pro",
            isCurrent: true,
            transport: .bluetooth
        )
    }

    private let threeModes: [BluetoothListeningMode] = [.noiseCancellation, .transparency, .adaptive]

    /// A controllable row is the selection button plus one capsule per mode. Three
    /// modes must render four focus-ring controls — proof each capsule is its own
    /// button the keyboard and VoiceOver can land on, not ink inside the primary
    /// button.
    func testControllableRowRendersEachModeAsItsOwnButton() async throws {
        let row = try await render(
            device: currentAirPodsOutput(),
            listeningMode: BluetoothListeningModePresentation(
                availableModes: threeModes,
                selectedMode: .noiseCancellation
            )
        )
        XCTAssertEqual(row.controls.count, 4, "selection button + three capsules")
    }

    /// Fail-closed: a device that supports only one mode has nothing to switch, so
    /// the row must fall back to the ordinary single-button row — no capsule group,
    /// no half control.
    func testSingleModePresentationDrawsNoControl() async throws {
        let row = try await render(
            device: currentAirPodsOutput(),
            listeningMode: BluetoothListeningModePresentation(
                availableModes: [.noiseCancellation],
                selectedMode: .noiseCancellation
            )
        )
        XCTAssertEqual(row.controls.count, 1, "only the selection button; a lone mode is not a switch")
    }

    /// Fail-closed for absence: an output row the controller resolved no control for
    /// (any ordinary or non-current device) is exactly one button. This is the shape
    /// every non-AirPods output keeps.
    func testNilPresentationDrawsNoControl() async throws {
        let row = try await render(
            device: currentAirPodsOutput(),
            listeningMode: nil
        )
        XCTAssertEqual(row.controls.count, 1, "an ordinary output row is a single button")
    }

    /// The in-flight capsule stays its own focusable button. Whether it marks itself
    /// with a spinner or a static dot depends on `@Environment(\.accessibilityReduceMotion)`
    /// — `busyMark` draws a `ProgressView` normally and a static `Circle` under Reduce
    /// Motion — and that key is read-only, so this `NSHostingView` harness inherits
    /// whatever the host has set (CI runners enable Reduce Motion, so no
    /// `NSProgressIndicator` appears there). The marker choice is therefore not a
    /// stable render assertion; what is stable, and what this test exists to lock, is
    /// that a busy capsule is still a separate button the keyboard and VoiceOver can
    /// land on rather than ink folded into another control.
    func testInFlightCapsuleRemainsItsOwnButton() async throws {
        let row = try await render(
            device: currentAirPodsOutput(),
            listeningMode: BluetoothListeningModePresentation(
                availableModes: threeModes,
                selectedMode: .noiseCancellation
            ).changing(to: .transparency)
        )
        XCTAssertEqual(row.controls.count, 4, "the busy capsule is still its own button")
    }

    /// A settled (idle) controllable row draws no spinner at all — the busy mark only
    /// appears while a change is in flight. Guards against the capsules accidentally
    /// carrying a persistent progress indicator.
    func testSettledRowDrawsNoSpinner() async throws {
        let row = try await render(
            device: currentAirPodsOutput(),
            listeningMode: BluetoothListeningModePresentation(
                availableModes: threeModes,
                selectedMode: .noiseCancellation
            )
        )
        XCTAssertEqual(row.spinners, 0, "an idle row has nothing in flight")
    }

    // MARK: - Rendering

    private struct RenderedRow {
        let controls: [NSRect]
        let spinners: Int
        let height: CGFloat
        let reports: [PanelAudioDeviceID: OutputDeviceRowHeightReport]
    }

    /// The row reports its collapsed height through a preference; this reader
    /// keeps the last value so a test can assert what the panel would receive.
    private final class HeightReportBox {
        var reports: [PanelAudioDeviceID: OutputDeviceRowHeightReport] = [:]
    }

    private struct HeightReportReader<Content: View>: View {
        let box: HeightReportBox
        let content: Content

        var body: some View {
            content.onPreferenceChange(OutputDeviceRowHeightKey.self) { box.reports = $0 }
        }
    }

    /// The report a row sends must describe the very height it was laid out
    /// at, under the panel's content width, so the view model can validate it
    /// against the layout signature it derives.
    func testRowHeightReportCarriesMeasuredHeightAndLayoutSignature() async throws {
        var rowState = airPodsRowState(listeningMode: nil)
        rowState.supportsAirPodsSystemControls = true
        rowState.airPodsSpatialSupported = true
        let rendered = try await render(rowState)
        let report = try XCTUnwrap(rendered.reports[rowState.key])
        XCTAssertEqual(report.height, rendered.height, accuracy: 0.5)
        XCTAssertEqual(report.signature.width, VolumeDeviceRowMetrics.contentWidth)
        XCTAssertEqual(
            report.signature.listening,
            OutputDeviceRow.ListeningLayout.resolve(for: rowState)
        )
    }

    /// A settled AirPods row with no control must not keep the disclosure
    /// chevron that only makes sense beside a listening capsule row. The
    /// hardware expectation alone is not a layout hold (#434).
    func testSettledFallbackDrawsNoEmptyDisclosureButton() async throws {
        var rowState = airPodsRowState(listeningMode: nil)
        rowState.supportsAirPodsSystemControls = true
        rowState.airPodsSpatialSupported = true
        rowState.airPodsConversationSupported = true
        rowState.expectsAirPodsListeningControl = true
        rowState.listeningModeIsBeingDiscovered = false
        let row = try await render(rowState)
        XCTAssertEqual(row.controls.count, 1, "selection button only; no empty chevron")
    }

    /// While the fast discovery is genuinely in flight the placeholder and its
    /// chevron are expected, so the layout stays stable until the control or
    /// the settled fallback arrives (#354).
    func testDiscoveringPlaceholderKeepsDisclosureButton() async throws {
        var rowState = airPodsRowState(listeningMode: nil)
        rowState.supportsAirPodsSystemControls = true
        rowState.airPodsSpatialSupported = true
        rowState.airPodsConversationSupported = true
        rowState.expectsAirPodsListeningControl = true
        rowState.listeningModeIsBeingDiscovered = true
        let row = try await render(rowState)
        XCTAssertEqual(row.controls.count, 2, "selection button plus the placeholder's chevron")
    }

    // MARK: - Settled fallback heights (#434)

    /// The settled inline groups are not a single line: the estimate that feeds
    /// the reopen snapshot must reflect the rendered height.
    func testSettledInlineSpatialGroupIsTallerThanOneLine() async throws {
        var rowState = airPodsRowState(listeningMode: nil)
        rowState.supportsAirPodsSystemControls = true
        rowState.airPodsSpatialSupported = true
        rowState.expectsAirPodsListeningControl = true
        let rendered = try await render(rowState)
        XCTAssertGreaterThan(rendered.height, VolumeDeviceRowMetrics.singleLineHeight)
        assertEstimateMatchesRender(rendered, rowState)
    }

    func testSettledInlineConversationGroupIsTallerThanOneLine() async throws {
        var rowState = airPodsRowState(listeningMode: nil)
        rowState.supportsAirPodsSystemControls = true
        rowState.airPodsConversationSupported = true
        rowState.expectsAirPodsListeningControl = true
        let rendered = try await render(rowState)
        XCTAssertGreaterThan(rendered.height, VolumeDeviceRowMetrics.singleLineHeight)
        assertEstimateMatchesRender(rendered, rowState)
    }

    /// Two groups no longer fit on one line at the panel width, so the block
    /// stacks and the estimate must grow with it.
    func testSettledInlineBothGroupsStackTallerThanOneGroup() async throws {
        var one = airPodsRowState(listeningMode: nil)
        one.supportsAirPodsSystemControls = true
        one.airPodsSpatialSupported = true
        one.expectsAirPodsListeningControl = true
        var both = one
        both.airPodsConversationSupported = true

        let oneRow = try await render(one)
        let bothRow = try await render(both)
        XCTAssertGreaterThan(bothRow.height, oneRow.height)
        assertEstimateMatchesRender(bothRow, both)

        // A narrower row keeps the stacked variant, never a shorter one.
        let narrow = try await render(both, width: 260)
        XCTAssertGreaterThanOrEqual(narrow.height, bothRow.height)
    }

    /// The unavailable caption wraps, so a long localized sentence must measure
    /// taller than a short one.
    func testUnavailableCaptionHeightFollowsWrapping() async throws {
        var short = airPodsRowState(listeningMode: nil)
        short.supportsAirPodsSystemControls = true
        short.listeningModeUnavailableText = "Listening mode unavailable"
        var long = short
        long.listeningModeUnavailableText = String(
            repeating: "Das Hörgerät unterstützt diesen Modus gerade nicht. ",
            count: 4
        )

        let shortRow = try await render(short)
        let longRow = try await render(long)
        XCTAssertGreaterThan(shortRow.height, VolumeDeviceRowMetrics.singleLineHeight)
        XCTAssertGreaterThan(longRow.height, shortRow.height)
        assertEstimateMatchesRender(shortRow, short)
        assertEstimateMatchesRender(longRow, long)
    }

    /// The #354 guarantee survives: during fast discovery the skeleton row and
    /// the real capsule row are the same height.
    func testFastDiscoverySkeletonMatchesRealCapsuleHeight() async throws {
        var skeleton = airPodsRowState(listeningMode: nil)
        skeleton.supportsAirPodsSystemControls = true
        skeleton.airPodsSpatialSupported = true
        skeleton.airPodsConversationSupported = true
        skeleton.expectsAirPodsListeningControl = true
        skeleton.listeningModeIsBeingDiscovered = true

        var arrived = airPodsRowState(listeningMode: BluetoothListeningModePresentation(
            availableModes: threeModes,
            selectedMode: .noiseCancellation
        ))
        arrived.supportsAirPodsSystemControls = true
        arrived.airPodsSpatialSupported = true
        arrived.airPodsConversationSupported = true

        let skeletonRow = try await render(skeleton)
        let arrivedRow = try await render(arrived)
        XCTAssertEqual(skeletonRow.height, arrivedRow.height, accuracy: 1,
                       "The fast-discovery placeholder must keep the capsule row's height")
    }

    /// Once discovery settles, the row is allowed to be taller than the
    /// skeleton: the placeholder is released and the real fallback is drawn.
    func testSettledFallbackIsNotHeldToTheSkeletonHeight() async throws {
        var skeleton = airPodsRowState(listeningMode: nil)
        skeleton.supportsAirPodsSystemControls = true
        skeleton.airPodsSpatialSupported = true
        skeleton.airPodsConversationSupported = true
        skeleton.expectsAirPodsListeningControl = true
        skeleton.listeningModeIsBeingDiscovered = true

        var settled = skeleton
        settled.listeningModeIsBeingDiscovered = false

        let skeletonRow = try await render(skeleton)
        let settledRow = try await render(settled)
        XCTAssertGreaterThan(settledRow.height, skeletonRow.height)
        assertEstimateMatchesRender(settledRow, settled)
    }

    private func assertEstimateMatchesRender(
        _ rendered: RenderedRow,
        _ row: PanelAudioDeviceRow,
        tolerance: CGFloat = 4,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            rendered.height,
            VolumeDeviceRowMetrics.estimatedHeight(for: row),
            accuracy: tolerance,
            "The snapshot estimate must stay within \(tolerance)pt of the real row",
            file: file,
            line: line
        )
    }

    private func airPodsRowState(
        listeningMode: BluetoothListeningModePresentation?
    ) -> PanelAudioDeviceRow {
        let device = currentAirPodsOutput()
        return PanelAudioDeviceRow(
            key: PanelAudioDeviceID(id: device.id, uid: device.uid),
            name: device.name ?? "AirPods Pro",
            symbol: AudioPanelMapper.iconSource(for: device),
            selected: device.isCurrent,
            enabled: true,
            accessibilityLabel: device.name ?? "AirPods Pro",
            listeningModeAddress: listeningMode == nil ? nil : device.uid,
            listeningMode: listeningMode
        )
    }

    private func render(
        device: AudioOutputDevice,
        listeningMode: BluetoothListeningModePresentation?
    ) async throws -> RenderedRow {
        try await render(airPodsRowState(listeningMode: listeningMode))
    }

    private func render(
        _ rowState: PanelAudioDeviceRow,
        width: CGFloat = 330
    ) async throws -> RenderedRow {
        let heightReports = HeightReportBox()
        let suite = "StatusTrioCoreTests.OutputListeningModeRow.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        localization.setPreference(.language(.english))

        let row = OutputDeviceRow(
            state: rowState,
            onSelect: {},
            onSelectListeningMode: { _ in },
            // Never let a row test open a real AirPods channel: the preview
            // model settles reads from a fixture and touches no hardware.
            controlsFactory: { state in
                AirPodsSystemControlsModel(
                    deviceID: state.key,
                    deviceName: state.name,
                    preview: AirPodsSystemSnapshot()
                )
            }
        )
        .padding(.horizontal, 14)
        .frame(width: width)
        .background(Color(white: 0.96))
        .environmentObject(localization)
        .environment(\.colorScheme, .light)

        let hosting = NSHostingView(
            rootView: HeightReportReader(box: heightReports, content: row)
        )
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()

        var controls: [NSRect] = []
        var spinners = 0
        var pending = hosting.subviews
        while let subview = pending.popLast() {
            if String(describing: type(of: subview)).contains("FocusRing") {
                controls.append(subview.convert(subview.bounds, to: hosting))
            }
            if subview is NSProgressIndicator {
                spinners += 1
            }
            pending.append(contentsOf: subview.subviews)
        }
        return RenderedRow(
            controls: controls,
            spinners: spinners,
            height: hosting.fittingSize.height,
            reports: heightReports.reports
        )
    }
}
