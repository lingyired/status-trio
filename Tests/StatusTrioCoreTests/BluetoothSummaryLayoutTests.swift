import AppKit
import Combine
import SwiftUI
import XCTest
@testable import StatusTrioCore

/// The Bluetooth row mixes device names and AirPods levels in one line inside
/// a 330-point popover, so its longest states have to be rendered, not assumed.
@MainActor
final class BluetoothSummaryLayoutTests: XCTestCase {
    func testSummaryStatesFitThePopover() async throws {
        let states: [(name: String, authorization: BluetoothAuthorizationStatus, devices: [BluetoothDevice])] = [
            ("permission", .notDetermined, []),
            ("airpods", .allowed, [
                BluetoothDevice(id: "AA", name: "AirPods Pro", kind: .audio, isConnected: true)
            ]),
            ("mixed", .allowed, [
                BluetoothDevice(id: "AA", name: "AirPods Pro", kind: .audio, isConnected: true),
                BluetoothDevice(id: "BB", name: "MX Master 3", kind: .peripheral(.mouse), isConnected: true),
                BluetoothDevice(id: "CC", name: "Magic Keyboard", kind: .peripheral(.keyboard), isConnected: true)
            ]),
            ("none", .allowed, [])
        ]

        let airPodsLevels: [String: BluetoothBatteryLevel] = [
            BluetoothBatteryReader.normalizedAddress("AA"): BluetoothBatteryLevel(
                deviceAddress: "AA", main: nil, left: 80, right: 75, caseLevel: 60)
        ]
        // The longest state the row can draw now that every connected device
        // reports the level the report carries for it: the line has to truncate
        // rather than grow the two-line layout.
        let mixedLevels: [String: BluetoothBatteryLevel] = [
            BluetoothBatteryReader.normalizedAddress("AA"): BluetoothBatteryLevel(
                deviceAddress: "AA", main: nil, left: 80, right: 75, caseLevel: 60),
            BluetoothBatteryReader.normalizedAddress("BB"): BluetoothBatteryLevel(
                deviceAddress: "BB", main: 45, left: nil, right: nil, caseLevel: nil),
            BluetoothBatteryReader.normalizedAddress("CC"): BluetoothBatteryLevel(
                deviceAddress: "CC", main: 90, left: nil, right: nil, caseLevel: nil)
        ]
        let levelsByState: [String: [String: BluetoothBatteryLevel]] = [
            "airpods": airPodsLevels,
            "mixed": mixedLevels
        ]

        for state in states {
            for language in [AppLanguage.english, .simplifiedChinese] {
                let size = try await render(
                    language: language,
                    authorization: state.authorization,
                    devices: state.devices,
                    batteryLevels: levelsByState[state.name] ?? [:],
                    listOptions: BluetoothDeviceListOptions(showsList: false, maxVisibleDevices: 5, order: []),
                    named: "bluetooth-\(language.rawValue)-\(state.name)"
                )
                XCTAssertEqual(size.width, 330, accuracy: 0.5)
                // One summary row: the two-line layout must not grow.
                XCTAssertLessThan(size.height, 120)
            }
        }
    }

    func testRefreshPrecedesPowerAndSettings() {
        XCTAssertEqual(
            BluetoothSummaryActionLayout.trailingActions(
                showsPowerControl: true,
                showsPowerButton: true
            ),
            [.refresh, .radioPower, .settings],
            "refresh must lead the trailing action cluster, followed by power and Settings"
        )
    }

    func testBluetoothActionGlyphsShareTheSummaryVisualCenter() async throws {
        let (hosting, controller) = try await makeHosting(
            language: .english,
            authorization: .allowed,
            devices: [],
            batteryLevels: [:],
            listOptions: BluetoothDeviceListOptions(
                showsList: false,
                maxVisibleDevices: 5,
                order: []
            )
        )
        defer { controller.deactivate() }

        let probe = try XCTUnwrap(SummaryActionAlignmentProbe(hosting))
        let actions = probe.trailingGlyphRects(count: 3, minimumX: 200)
        XCTAssertEqual(actions.count, 3, "refresh, power, and Settings glyphs must render")
        guard actions.count == 3 else { return }

        let contentStart = 14
            + BluetoothPanelMetrics.iconColumnWidth
            + BluetoothPanelMetrics.iconTextSpacing
        let contentCenter = try XCTUnwrap(
            probe.glyphCenterY(from: contentStart, to: actions[0].minX - 10),
            "the Bluetooth title and subtitle must render"
        )

        for (index, name) in ["refresh", "power", "settings"].enumerated() {
            let center = try XCTUnwrap(probe.glyphCenterY(in: actions[index]))
            XCTAssertEqual(
                center,
                contentCenter,
                accuracy: 1,
                "\(name) center \(center) must match the row content center \(contentCenter)"
            )
        }
    }

    func testPowerToggleIsHiddenWhenItsSettingIsOff() {
        XCTAssertEqual(
            BluetoothSummaryActionLayout.trailingActions(
                showsPowerControl: false,
                showsPowerButton: true
            ),
            [.refresh, .settings]
        )
        XCTAssertEqual(
            BluetoothSummaryActionLayout.trailingActions(
                showsPowerControl: true,
                showsPowerButton: false
            ),
            [.refresh, .settings],
            "an unavailable private symbol hides only the power button"
        )
    }

    func testRefreshIsDisabledUnlessBluetoothCanReadDevices() {
        for availability in [
            BluetoothAvailability.idle,
            .initializing,
            .authorizationNotDetermined,
            .authorizationDenied,
            .authorizationRestricted,
            .poweredOff,
            .unavailable,
            .failed
        ] {
            XCTAssertFalse(
                BluetoothSummaryActionAvailability.isRefreshEnabled(
                    availability: availability,
                    radioPowerIsChanging: false
                ),
                "\(availability) must not offer a refresh that cannot read devices"
            )
        }

        XCTAssertTrue(
            BluetoothSummaryActionAvailability.isRefreshEnabled(
                availability: .available,
                radioPowerIsChanging: false
            )
        )
        XCTAssertFalse(
            BluetoothSummaryActionAvailability.isRefreshEnabled(
                availability: .available,
                radioPowerIsChanging: true
            )
        )
    }

    func testRefreshStillRunsTheDeviceAndMobileBatteryActions() {
        var calls: [String] = []
        let refresh = BluetoothSummaryActionAvailability.refreshAction(
            refreshDevices: { calls.append("devices") },
            refreshMobileBatteries: { calls.append("mobile") }
        )

        refresh()

        XCTAssertEqual(calls, ["devices", "mobile"])
    }

    /// A component-battery device moves its levels onto a second line, while an
    /// ordinary whole-device level stays inline. The charging case is still drawn
    /// as a single glyph, so the second line is one caption line tall and no
    /// more: the level-bearing list comes out exactly the one extra line taller
    /// than the same list with nothing to draw, and the inline mouse row adds
    /// nothing. A level that wrapped into two visual lines — a raw word, or a
    /// glyph that broke the line — would push the delta well past one line.
    func testComponentDeviceAddsOneLineWhileInlineDeviceStaysPut() async throws {
        let devices = [
            BluetoothDevice(id: "AA", name: "AirPods Pro", kind: .audio, isConnected: true),
            BluetoothDevice(id: "BB", name: "MX Master 3", kind: .peripheral(.mouse), isConnected: true)
        ]
        let levels: [String: BluetoothBatteryLevel] = [
            BluetoothBatteryReader.normalizedAddress("AA"): BluetoothBatteryLevel(
                deviceAddress: "AA", main: nil, left: 80, right: 75, caseLevel: 60),
            BluetoothBatteryReader.normalizedAddress("BB"): BluetoothBatteryLevel(
                deviceAddress: "BB", main: 45, left: nil, right: nil, caseLevel: nil)
        ]
        let options = BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 5, order: [])

        let levelsShown = try await render(
            language: .english,
            authorization: .allowed,
            devices: devices,
            batteryLevels: levels,
            listOptions: options,
            named: "bluetooth-list-levels"
        )
        let levelsHidden = try await render(
            language: .english,
            authorization: .allowed,
            devices: devices,
            listOptions: options,
            named: "bluetooth-list-no-levels"
        )

        XCTAssertEqual(levelsShown.width, 330, accuracy: 0.5)
        // Only the component row grows the list; the inline row keeps its height.
        XCTAssertGreaterThan(
            levelsShown.height,
            levelsHidden.height,
            "a component device's levels have to take their own line"
        )
        // One extra caption line — the delta `BluetoothDeviceRowMetrics` models as
        // componentHeight - inlineHeight — and not the runaway of a wrapped run.
        XCTAssertEqual(
            levelsShown.height - levelsHidden.height,
            BluetoothDeviceRowMetrics.componentHeight - BluetoothDeviceRowMetrics.inlineHeight,
            accuracy: 1,
            "the second line is exactly one line tall; the level must not wrap"
        )
    }

    /// With the list on, the row grows by the visible device rows and the
    /// expansion control — in both a narrow-glyph and a wide-glyph language.
    func testDeviceListGrowsTheRowWithoutWideningIt() async throws {
        let devices = (1...6).map { index in
            BluetoothDevice(
                id: "AA:00:00:00:00:0\(index)",
                name: "Device \(index)",
                kind: .audio,
                isConnected: index <= 2
            )
        }
        let options = BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 3, order: [])

        for language in [AppLanguage.english, .simplifiedChinese] {
            let withList = try await render(
                language: language,
                authorization: .allowed,
                devices: devices,
                listOptions: options,
                named: "bluetooth-list-\(language.rawValue)"
            )
            let withoutList = try await render(
                language: language,
                authorization: .allowed,
                devices: devices,
                listOptions: BluetoothDeviceListOptions(showsList: false, maxVisibleDevices: 3, order: []),
                named: "bluetooth-nolist-\(language.rawValue)"
            )
            // A zero limit hides every device row while keeping the expansion
            // control, so this render isolates the rows from the control: the
            // height difference above it can only come from the rows themselves.
            let expandOnly = try await render(
                language: language,
                authorization: .allowed,
                devices: devices,
                listOptions: BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 0, order: []),
                named: "bluetooth-list-expandonly-\(language.rawValue)"
            )

            XCTAssertEqual(withList.width, 330, accuracy: 0.5)
            XCTAssertGreaterThan(
                withList.height,
                withoutList.height,
                "the list must add the device rows in \(language.rawValue)"
            )
            XCTAssertGreaterThan(
                withList.height,
                expandOnly.height + 20,
                "the device rows themselves must add height in \(language.rawValue): "
                    + "the expansion control alone is not the list"
            )
        }
    }

    /// No paired devices means no list: the row keeps its own message and its
    /// original height.
    func testEmptyDeviceListDoesNotChangeTheRow() async throws {        let options = BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 3, order: [])

        let withSettingOn = try await render(
            language: .english,
            authorization: .allowed,
            devices: [],
            listOptions: options,
            named: "bluetooth-list-empty"
        )

        XCTAssertEqual(withSettingOn.width, 330, accuracy: 0.5)
        XCTAssertLessThan(withSettingOn.height, 120)
    }

    /// Powering the radio off must collapse the device list to the powered-off
    /// row even though devices are still in memory. The cache exists so a reopen
    /// draws last-known rows instantly, but that only makes sense while the
    /// radio is reachable: after power-off monitoring is suspended and no read
    /// will overwrite them, so the cached connected rows (with their blue
    /// marker) would otherwise stay on screen until the radio turns back on.
    func testPoweringOffCollapsesTheDeviceList() async throws {
        let devices = [
            BluetoothDevice(
                id: "AA", name: "AirPods Pro",
                kind: .audio, isConnected: true
            ),
            BluetoothDevice(
                id: "BB", name: "MX Master 3",
                kind: .peripheral(.mouse), isConnected: true
            ),
        ]
        let listOn = BluetoothDeviceListOptions(
            showsList: true, maxVisibleDevices: 3, order: []
        )

        let withListRadioOn = try await render(
            language: .english,
            authorization: .allowed,
            devices: devices,
            listOptions: listOn,
            radioPower: .on,
            showsBatteryLevels: false,
            named: "bluetooth-radio-on-list"
        )
        let radioOff = try await render(
            language: .english,
            authorization: .allowed,
            devices: devices,
            listOptions: listOn,
            radioPower: .off,
            showsBatteryLevels: false,
            named: "bluetooth-radio-off-list"
        )
        let noListRadioOn = try await render(
            language: .english,
            authorization: .allowed,
            devices: devices,
            listOptions: BluetoothDeviceListOptions(
                showsList: false, maxVisibleDevices: 3, order: []
            ),
            radioPower: .on,
            showsBatteryLevels: false,
            named: "bluetooth-radio-on-nolist"
        )

        // The radio-off row collapses to the same single-line powered-off row
        // as hiding the list entirely: the in-memory connected devices must not
        // keep rendering a device list while the radio shows powered off.
        XCTAssertEqual(radioOff.height, noListRadioOn.height, accuracy: 1.5)
        XCTAssertLessThan(
            radioOff.height, withListRadioOn.height,
            "powering off must collapse the device list, not render cached connected devices"
        )
    }

    func testAppleMasterDoesNotPromoteNearbyBLEReadingsToOwnedRows() async throws {
        let paired = BluetoothDevice(
            id: "AA:00:00:00:00:01", name: "Temperature Sensor",
            kind: .unknown, isConnected: false
        )
        let options = BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 5, order: [])
        let pairedOnly = try await makeHosting(
            language: .english, authorization: .allowed, devices: [paired],
            batteryLevels: [:], listOptions: options
        )
        defer { pairedOnly.1.deactivate() }
        let withNearbyBroadcast = try await makeHosting(
            language: .english, authorization: .allowed, devices: [paired],
            batteryLevels: [:], listOptions: options,
            nearbyDevices: [NearbyBluetoothBatteryDevice(
                id: UUID(), name: "Temperature Sensor", batteryLevel: 0,
                model: nil, manufacturer: "Apple Inc.", lastUpdated: Date()
            )],
            showsAppleDevicesAndBattery: true
        )
        defer { withNearbyBroadcast.1.deactivate() }

        XCTAssertEqual(withNearbyBroadcast.0.fittingSize.height, pairedOnly.0.fittingSize.height, accuracy: 1)
    }

    /// The panel has no scroll view of its own, so the rows take a bound: a list
    /// too long for the panel scrolls inside it instead of growing the popover
    /// past the screen, and a list that fits does not scroll at all.
    ///
    /// Whether the scroll view *overflows* is not visible from here — the harness
    /// lays out a hosting view with no window, so the content rect it reports is
    /// already clipped to the bound. What is checked instead is the bound itself:
    /// a scroll view exists, it stops at the list's own height, and the panel
    /// grows nothing like the 27 extra rows it is showing.
    func testALongDeviceListScrollsInsideThePanel() async throws {
        let options = BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 30, order: [])
        let longDevices = (1...30).map(summaryDevice)
        let shortDevices = (1...3).map(summaryDevice)

        let longSize = try await render(
            language: .english,
            authorization: .allowed,
            devices: longDevices,
            listOptions: options,
            named: "bluetooth-long-list"
        )
        let shortSize = try await render(
            language: .english,
            authorization: .allowed,
            devices: shortDevices,
            listOptions: options,
            named: "bluetooth-short-list"
        )
        XCTAssertGreaterThan(
            longSize.height,
            shortSize.height,
            "the rows beyond the short list still have to render"
        )
        XCTAssertLessThan(
            longSize.height,
            430,
            "the panel has to stay within its bound however many devices it lists"
        )

        let (hosting, controller) = try await makeHosting(
            language: .english,
            authorization: .allowed,
            devices: longDevices,
            batteryLevels: [:],
            listOptions: options
        )
        defer { controller.deactivate() }
        hosting.layoutSubtreeIfNeeded()

        let scrolling = try XCTUnwrap(
            firstScrollView(in: hosting),
            "the rows have to be scrollable: the popover cannot grow to fit them"
        )
        XCTAssertLessThanOrEqual(
            scrolling.frame.height,
            BluetoothDeviceList.maximumRowsHeight + 1,
            "the rows have to stop at the list's own bound"
        )
    }

    /// A list that fits must not create a scroll view at all. Its scroller is
    /// what flashed while a collapse animated, on a Mac with six devices that
    /// never needed scrolling: the animated frame shrinks through the moment the
    /// content is still taller than it. Below the bound there is no scroll view,
    /// so there is nothing to flash.
    func testAListThatFitsCreatesNoScrollView() async throws {
        for visible in [5, 6, 12] {
            let (hosting, controller) = try await makeHosting(
                language: .english,
                authorization: .allowed,
                devices: (1...visible).map(summaryDevice),
                batteryLevels: [:],
                listOptions: BluetoothDeviceListOptions(
                    showsList: true,
                    maxVisibleDevices: visible,
                    order: []
                )
            )
            defer { controller.deactivate() }
            hosting.layoutSubtreeIfNeeded()

            XCTAssertNil(
                firstScrollView(in: hosting),
                "\(visible) rows fit inside the bound, so nothing should scroll"
            )
        }

        // One row past it, and the rows do scroll.
        let (hosting, controller) = try await makeHosting(
            language: .english,
            authorization: .allowed,
            devices: (1...13).map(summaryDevice),
            batteryLevels: [:],
            listOptions: BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 13, order: [])
        )
        defer { controller.deactivate() }
        hosting.layoutSubtreeIfNeeded()

        XCTAssertNotNil(
            firstScrollView(in: hosting),
            "13 rows pass the bound, so they have to scroll"
        )
    }

    private func summaryDevice(_ index: Int) -> BluetoothDevice {        BluetoothDevice(
            id: String(format: "AA:00:00:00:00:%02X", index),
            name: "Device \(index)",
            kind: .audio,
            isConnected: true
        )
    }

    /// The first `NSScrollView` under a rendered view, which is how SwiftUI backs
    /// a `ScrollView`.
    private func firstScrollView(in view: NSView) -> NSScrollView? {
        var pending = view.subviews
        while let next = pending.popLast() {
            if let scrollView = next as? NSScrollView { return scrollView }
            pending.append(contentsOf: next.subviews)
        }
        return nil
    }

    /// The list row must truncate a long device name, not wrap it: the popover
    /// has a fixed width, so a wrapped row would double its height and push the
    /// panel taller. The old assertions could not catch that — the view is
    /// built with `.frame(width: 330)`, so `fittingSize.width` is always 330 and
    /// the height assertions are direction-only. Rendering the same list with a
    /// short and a very long name makes the no-wrap requirement falsifiable: a
    /// wrapped row cannot keep the same height.
    func testLongDeviceNameTruncatesInsteadOfWrapping() async throws {
        let shortNames = (1...3).map { index in
            BluetoothDevice(
                id: "AA:00:00:00:00:0\(index)",
                name: "Device \(index)",
                kind: .audio,
                isConnected: index == 1
            )
        }
        let longNames = (1...3).map { index in
            BluetoothDevice(
                id: "AA:00:00:00:00:0\(index)",
                name: "Supercalifragilistic AirPods Max Pro Ultra Wireless Headphones \(index)",
                kind: .audio,
                isConnected: index == 1
            )
        }
        let options = BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 3, order: [])

        for language in [AppLanguage.english, .simplifiedChinese] {
            let short = try await render(
                language: language,
                authorization: .allowed,
                devices: shortNames,
                listOptions: options,
                named: "bluetooth-short-names-\(language.rawValue)"
            )
            let long = try await render(
                language: language,
                authorization: .allowed,
                devices: longNames,
                listOptions: options,
                named: "bluetooth-long-names-\(language.rawValue)"
            )

            XCTAssertEqual(short.width, 330, accuracy: 0.5)
            XCTAssertEqual(long.width, 330, accuracy: 0.5)
            XCTAssertEqual(
                short.height,
                long.height,
                accuracy: 1,
                "a long device name must truncate, not wrap, in \(language.rawValue): "
                    + "short \(short.height), long \(long.height)"
            )
        }
    }

    /// Exactly as many devices as the limit: everything fits, so the Expand
    /// control must not appear. The check compares the render against the same
    /// two rows with the expansion control forced on (a zero limit keeps the
    /// control and drops the rows), which is only valid if the control really
    /// adds height — so that side is pinned here too.
    func testListAtTheLimitRendersWithoutAnExpansionControl() async throws {
        let devices = (1...2).map { index in
            BluetoothDevice(
                id: "AA:00:00:00:00:0\(index)",
                name: "Device \(index)",
                kind: .audio,
                isConnected: true
            )
        }
        let moreDevices = (1...5).map { index in
            BluetoothDevice(
                id: "AA:00:00:00:00:0\(index)",
                name: "Device \(index)",
                kind: .audio,
                isConnected: true
            )
        }

        for language in [AppLanguage.english, .simplifiedChinese] {
            let atLimit = try await render(
                language: language,
                authorization: .allowed,
                devices: devices,
                listOptions: BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 2, order: []),
                named: "bluetooth-at-limit-\(language.rawValue)"
            )
            let overTheLimit = try await render(
                language: language,
                authorization: .allowed,
                devices: moreDevices,
                listOptions: BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 2, order: []),
                named: "bluetooth-over-limit-\(language.rawValue)"
            )
            let controlOnly = try await render(
                language: language,
                authorization: .allowed,
                devices: devices,
                listOptions: BluetoothDeviceListOptions(showsList: true, maxVisibleDevices: 0, order: []),
                named: "bluetooth-at-limit-control-only-\(language.rawValue)"
            )

            XCTAssertEqual(atLimit.width, 330, accuracy: 0.5)
            XCTAssertGreaterThan(
                overTheLimit.height,
                atLimit.height,
                "both renders show the same two rows, so the extra height can only be the "
                    + "expansion control, which must appear when the list overflows the limit "
                    + "and must be absent when it does not, in \(language.rawValue)"
            )
            // The same check from the other side: `maxVisibleDevices == 0` over
            // these two devices shows no rows at all, so this height is the
            // ordinary row plus the expansion control alone. The two fitting
            // rows are taller than that, which is what proves no control leaked
            // into the at-limit render.
            XCTAssertGreaterThan(
                atLimit.height,
                controlOnly.height,
                "two fitting rows must stay taller than the rows-free expansion control "
                    + "in \(language.rawValue)"
            )
        }
    }

    /// The device rows must line up under the section's own icon: the row's icon
    /// column has to match the summary row's, or every device glyph sits a few
    /// points left of the Bluetooth glyph and every name left of the title. This
    /// measures the rendered text leading of the title against the first row's,
    /// which is the property the eye checks.
    func testDeviceRowsLineUpWithTheSectionTitle() async throws {
        let devices = [
            BluetoothDevice(
                id: "AA:00:00:00:00:01",
                name: "Device 1",
                kind: .audio,
                isConnected: true
            )
        ]

        for language in [AppLanguage.english, .simplifiedChinese] {
            let leadings = try await textLineLeadings(
                language: language,
                authorization: .allowed,
                devices: devices,
                listOptions: BluetoothDeviceListOptions(
                    showsList: true,
                    maxVisibleDevices: 5,
                    order: []
                )
            )

            let title = try XCTUnwrap(leadings.first, "the title line must render")
            let firstRow = try XCTUnwrap(
                leadings.dropFirst().first,
                "the first device row must render"
            )
            XCTAssertEqual(
                firstRow,
                title,
                accuracy: 1.5,
                "a device row's name must start where the section title starts in \(language.rawValue)"
            )
        }
    }

    private func render(
        language: AppLanguage,
        authorization: BluetoothAuthorizationStatus,
        devices: [BluetoothDevice],
        batteryLevels: [String: BluetoothBatteryLevel] = [:],
        listOptions: BluetoothDeviceListOptions = .standard,
        radioPower: BluetoothRadioPower = .on,
        showsBatteryLevels: Bool = true,
        named name: String
    ) async throws -> NSSize {
        let (hosting, controller) = try await makeHosting(
            language: language,
            authorization: authorization,
            devices: devices,
            batteryLevels: batteryLevels,
            listOptions: listOptions,
            showsBatteryLevels: showsBatteryLevels,
            radioPower: radioPower
        )
        defer { controller.deactivate() }

        if let directory = ProcessInfo.processInfo.environment["STATUS_TRIO_BLUETOOTH_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try png.write(to: url.appendingPathComponent("\(name).png"))
        }
        return hosting.fittingSize
    }

    /// Builds the panel's Bluetooth row with its layout settled, so a test can
    /// measure what actually rendered instead of what the code intended.
    /// Issue #314: the Wi-Fi and Bluetooth summary rows sit one above the
    /// other, so their trailing action glyphs must fall on the same vertical
    /// columns even though the middle button is a caption-weight chevron on one
    /// row and a body-weight refresh arrow on the other.
    func testWiFiAndBluetoothTrailingActionsShareColumns() async throws {
        let (bluetoothHosting, controller) = try await makeHosting(
            language: .english,
            authorization: .allowed,
            devices: [],
            batteryLevels: [:],
            listOptions: BluetoothDeviceListOptions(
                showsList: false,
                maxVisibleDevices: 5,
                order: []
            )
        )
        defer { controller.deactivate() }

        let bluetooth = try XCTUnwrap(SummaryActionAlignmentProbe(bluetoothHosting))
        let bluetoothActions = bluetooth.trailingGlyphRects(count: 3, minimumX: 150)
        XCTAssertEqual(bluetoothActions.count, 3, "refresh, power and Settings must render")

        let wifi = try renderWiFiRow()
        let wifiActions = wifi.trailingGlyphRects(count: 3, minimumX: 150)
        XCTAssertEqual(wifiActions.count, 3, "chevron, power and Settings must render")

        guard bluetoothActions.count == 3, wifiActions.count == 3 else { return }

        // Both clusters are right-anchored: gear, power, then the row's own
        // leading action (refresh on Bluetooth, chevron on Wi-Fi).
        let names = ["gear", "power", "leading action"]
        let bluetoothColumns = Array(bluetoothActions.reversed())
        let wifiColumns = Array(wifiActions.reversed())
        for index in 0..<3 {
            XCTAssertEqual(
                bluetoothColumns[index].midX, wifiColumns[index].midX, accuracy: 0.5,
                "the \(names[index]) must sit in the same column on the Wi-Fi and Bluetooth rows"
            )
        }
    }

    private func renderWiFiRow() throws -> SummaryActionAlignmentProbe {
        let suite = "StatusTrioCoreTests.BluetoothSummary.WiFi.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])

        let view = NetworkStatusView(
            showsWiFiPowerControl: true,
            wifiPowerIsOn: true,
            wifiPowerCanSet: true,
            wifiPowerRequiresConfirmation: false,
            wifiPowerFailed: false,
            state: PanelSummaryState(
                title: "Example Network",
                subtitle: "192.168.1.20 · 5 GHz",
                measurements: nil,
                symbol: .symbol(name: "wifi", variableValue: nil, fallback: nil),
                tint: .secondary,
                accessibilityLabel: "Network",
                accessibilityValue: "Connected",
                showsSettings: true,
                intent: .wifiDetails
            ),
            onOpenWiFiDetails: { _ in },
            onOpenWiredDetails: {},
            onRequestNameAccess: {},
            onOpenWiFiSettings: {},
            onOpenNetworkSettings: {},
            onOpenLocationSettings: {}
        )
        .padding(14)
        .frame(width: 330)
        .background(Color(white: 0.96))
        .environmentObject(localization)
        .environment(\.colorScheme, .light)

        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        return try XCTUnwrap(SummaryActionAlignmentProbe(hosting))
    }

    private func makeHosting(
        language: AppLanguage,
        authorization: BluetoothAuthorizationStatus,
        devices: [BluetoothDevice],
        batteryLevels: [String: BluetoothBatteryLevel],
        listOptions: BluetoothDeviceListOptions,
        nearbyDevices: [NearbyBluetoothBatteryDevice] = [],
        showsBatteryLevels: Bool = true,
        showsAppleDevicesAndBattery: Bool = false,
        showsPowerControl: Bool = true,
        radioPower: BluetoothRadioPower = .on
    ) async throws -> (NSView, BluetoothDeviceController) {
        let suite = "StatusTrioCoreTests.BluetoothSummary.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        localization.setPreference(.language(language))

        let notifications = NotificationCenter()
        let nearbyScanner = SummaryNearbyBatteryScanner()
        let controller = BluetoothDeviceController(
            worker: SummaryBluetoothDeviceReader(result: .success(devices)),
            stateMonitor: SummaryBluetoothStateMonitor(
                authorization: authorization,
                managerState: authorization == .allowed ? .poweredOn : .unknown
            ),
            batteryReader: SummaryBluetoothBatteryReader(result: batteryLevels),
            notificationCenter: notifications,
            workspaceNotificationCenter: notifications,
            nearbyBatteryScanner: nearbyScanner
        )
        if !nearbyDevices.isEmpty {
            controller.configureNearbyBLEDevices(
                enabled: true,
                knownIDs: Set(nearbyDevices.map(\.id)),
                hiddenIDs: []
            )
            controller.holdVisibleSurface(BluetoothDeviceController.popoverSurfaceToken)
            controller.holdVisibleSurface(BluetoothDeviceController.bluetoothSummarySurfaceToken)
            controller.setVisibleNearbyBLEDevices(
                Set(nearbyDevices.map(\.id)),
                for: "bluetooth.summary.layout.test"
            )
        }
        let devicesWaiter = SummaryPublishedStateWaiter(
            controller.$devices,
            description: "devices to publish \(devices.count) fixture device(s)"
        ) { $0 == devices }
        let expectedAvailability: BluetoothAvailability = switch authorization {
        case .allowed: .available
        case .notDetermined: .authorizationNotDetermined
        case .denied: .authorizationDenied
        case .restricted: .authorizationRestricted
        }
        let availabilityWaiter = SummaryPublishedStateWaiter(
            controller.$availability,
            description: "availability to publish \(expectedAvailability)"
        ) { $0 == expectedAvailability }
        let batteryLevelsWaiter = SummaryPublishedStateWaiter(
            controller.$batteryLevels,
            description: "batteryLevels to publish \(batteryLevels.count) fixture level(s)"
        ) { $0 == batteryLevels }
        let nearbyDevicesWaiter = SummaryPublishedStateWaiter(
            controller.$nearbyBatteryDevices,
            description: "nearbyBatteryDevices to publish \(nearbyDevices.count) fixture device(s)"
        ) { $0 == nearbyDevices }
        // A connected AirPods row reserves its battery line until the first read
        // settles. Layout tests measure the settled row, so wait for that too —
        // otherwise the placeholder line can still be on screen.
        let batteryReadCompletedWaiter = SummaryPublishedStateWaiter(
            controller.$hasCompletedBatteryRead,
            description: "the first battery read to complete"
        ) { $0 }

        if authorization == .allowed {
            controller.activate()
        } else {
            controller.prepareForPresentation()
        }
        try await devicesWaiter.wait()
        try await availabilityWaiter.wait()
        if !nearbyDevices.isEmpty {
            nearbyScanner.publish(nearbyDevices)
            try await nearbyDevicesWaiter.wait()
        }

        let view = BluetoothStatusView(
            controller: controller,
            radioPower: BluetoothRadioPowerController(
                backend: SummaryBluetoothRadioPowerBackend(power: radioPower)
            ),
            mobileBatteryController: MobileBatteryController(),
            showsBatteryLevels: showsBatteryLevels,
            showsAppleDevicesAndBattery: showsAppleDevicesAndBattery,
            trustedAppleDeviceMetadata: [],
            listOptions: listOptions,
            showsRadioPowerControl: showsPowerControl,
            onRequestAuthorization: {},
            onOpenBluetoothSettings: {},
            onOpenBluetoothPermissionSettings: {},
            onSetRadioPower: { _ in }
        )
        .padding(14)
        .frame(width: 330)
        .background(Color(white: 0.96))
        .environmentObject(localization)
        .environment(\.colorScheme, .light)

        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        if !batteryLevels.isEmpty {
            try await batteryLevelsWaiter.wait()
        } else if showsBatteryLevels,
                  authorization == .allowed,
                  devices.contains(where: \.isConnected) {
            try await batteryReadCompletedWaiter.wait()
        }
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        return (hosting, controller)
    }

    /// Where each rendered text line starts, in points, skipping the section's
    /// icon column: index 0 is the title line and the rest are the device rows.
    /// This is how a test sees the alignment the eye sees.
    private func textLineLeadings(
        language: AppLanguage,
        authorization: BluetoothAuthorizationStatus,
        devices: [BluetoothDevice],
        listOptions: BluetoothDeviceListOptions
    ) async throws -> [CGFloat] {
        let (hosting, controller) = try await makeHosting(
            language: language,
            authorization: authorization,
            devices: devices,
            batteryLevels: [:],
            listOptions: listOptions
        )
        defer { controller.deactivate() }

        let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / hosting.bounds.width
        // Past the icon column (the harness pads the panel by 14 points), so the
        // scan only ever measures text.
        let textStart = Int((14 + BluetoothPanelMetrics.iconColumnWidth) * scale) + 1

        func isDark(_ x: Int, _ y: Int) -> Bool {
            guard let color = bitmap.colorAt(x: x, y: y) else { return false }
            let luminance = 0.299 * color.redComponent
                + 0.587 * color.greenComponent
                + 0.114 * color.blueComponent
            return luminance < 0.55
        }

        var bands: [[(y: Int, leftmost: Int)]] = []
        var lineIsOpen = false
        for y in 0..<bitmap.pixelsHigh {
            var hasText = false
            var probe = textStart
            while probe < bitmap.pixelsWide {
                if isDark(probe, y) {
                    hasText = true
                    break
                }
                probe += 4
            }

            guard hasText else {
                lineIsOpen = false
                continue
            }

            var leftmost = textStart
            while leftmost < bitmap.pixelsWide, !isDark(leftmost, y) {
                leftmost += 1
            }
            if lineIsOpen {
                bands[bands.count - 1].append((y, leftmost))
            } else {
                bands.append([(y, leftmost)])
                lineIsOpen = true
            }
        }

        // The line's leading edge is the band's leftmost pixel, not its top row's:
        // the top row only catches the tallest glyphs, whose own leading edge sits
        // well inside the line. Bands of a row or two are antialiasing slivers,
        // not text lines.
        return bands
            .filter { $0.count >= 4 }
            .map { band in
                let leftmost = band.map(\.leftmost).min() ?? textStart
                return CGFloat(leftmost) / scale
            }
    }
}

private enum SummaryPublishedStateError: Error, CustomStringConvertible {
    case timedOut(description: String, lastValue: String)

    var description: String {
        switch self {
        case let .timedOut(description, lastValue):
            return "Timed out after 2 seconds waiting for \(description); last value: \(lastValue)"
        }
    }
}

@MainActor
private final class SummaryPublishedStateWaiter<Value: Sendable> {
    private let description: String
    private let predicate: @MainActor (Value) -> Bool
    private let timeout: Duration
    private var latestValue = "<none published>"
    private var finished = false
    private var cancellation: AnyCancellable?
    private var continuation: CheckedContinuation<Void, any Error>?
    private var timeoutTask: Task<Void, Never>?

    init(
        _ publisher: Published<Value>.Publisher,
        description: String,
        timeout: Duration = .seconds(2),
        predicate: @escaping @MainActor (Value) -> Bool
    ) {
        self.description = description
        self.predicate = predicate
        self.timeout = timeout
        cancellation = publisher.sink { [weak self] value in
            Task { @MainActor [weak self] in
                self?.receive(value)
            }
        }
    }

    func wait() async throws {
        guard !finished else { return }
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            timeoutTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await Task.sleep(for: self.timeout)
                } catch {
                    return
                }
                self.timeOut()
            }
        }
    }

    private func receive(_ value: Value) {
        guard !finished else { return }
        latestValue = String(describing: value)
        guard predicate(value) else { return }
        finished = true
        cancellation?.cancel()
        cancellation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume()
    }

    private func timeOut() {
        guard !finished else { return }
        finished = true
        cancellation?.cancel()
        cancellation = nil
        timeoutTask = nil
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume(
            throwing: SummaryPublishedStateError.timedOut(
                description: description,
                lastValue: latestValue
            )
        )
    }
}

private final class SummaryBluetoothDeviceReader: BluetoothPairedDeviceReading {
    private let result: BluetoothWorkerResult

    init(result: BluetoothWorkerResult) {
        self.result = result
    }

    func read(completion: @escaping @Sendable (BluetoothWorkerResult) -> Void) {
        completion(result)
    }
}

private final class SummaryBluetoothBatteryReader: BluetoothBatteryReading {
    private let result: [String: BluetoothBatteryLevel]

    init(result: [String: BluetoothBatteryLevel]) {
        self.result = result
    }

    func read(completion: @escaping @Sendable ([String: BluetoothBatteryLevel]?) -> Void) {
        completion(result)
    }
}

@MainActor
private final class SummaryNearbyBatteryScanner: BluetoothLEBatteryScanning {
    var onDevicesChanged: (([NearbyBluetoothBatteryDevice]) -> Void)?
    var onCandidatesChanged: (([NearbyBLEDeviceCandidate]) -> Void)?
    var onReadFailures: ((Set<UUID>) -> Void)?
    var onIsScanningChanged: ((Bool) -> Void)?
    var discoveredCandidates: [NearbyBLEDeviceCandidate] = []
    private(set) var isRunning = false
    private(set) var isScanning = false
    private var readTokens: [UUID: DeviceOperationToken] = [:]

    func setAllowedReadDeviceIDs(_ ids: Set<UUID>) -> [UUID: DeviceOperationToken] {
        readTokens = readTokens.filter { ids.contains($0.key) }
        for id in ids where readTokens[id] == nil {
            readTokens[id] = DeviceOperationToken()
        }
        return readTokens
    }
    func setInitialReadCandidateIDs(_ ids: Set<UUID>) -> [UUID: DeviceOperationToken] {
        setAllowedReadDeviceIDs(ids)
    }

    func start() { isRunning = true }
    func refresh() {}
    func stop() {
        isRunning = false
        isScanning = false
    }

    func publish(_ devices: [NearbyBluetoothBatteryDevice]) {
        onDevicesChanged?(devices)
    }
}

@MainActor
private final class SummaryBluetoothStateMonitor: BluetoothStateMonitoring {
    var onStateChange: ((BluetoothAuthorizationStatus, BluetoothManagerState) -> Void)?
    let authorization: BluetoothAuthorizationStatus
    private let managerState: BluetoothManagerState

    init(authorization: BluetoothAuthorizationStatus, managerState: BluetoothManagerState) {
        self.authorization = authorization
        self.managerState = managerState
    }

    func start() {
        onStateChange?(authorization, managerState)
    }

    func stop() {}
}

@MainActor
private final class SummaryBluetoothRadioPowerBackend: BluetoothRadioPowerBacking {
    var isAvailable: Bool { true }
    let power: BluetoothRadioPower

    init(power: BluetoothRadioPower = .on) {
        self.power = power
    }

    func readPower() -> BluetoothRadioPower { power }

    func setPower(_ enabled: Bool) async -> Bool { true }
}
