import XCTest
@testable import StatusTrioCore

@MainActor
final class StatusPanelRouteTests: XCTestCase {
    func testOpeningAndLeavingDetailPagesUpdatesRouteAndLifecycleActions() {
        let fixture = PanelStoreFixture()
        var batteryActivations = 0
        var batteryCloses = 0
        var wifiActivations = 0
        var wifiCloses = 0
        var wiredOpens = 0
        var wiredCloses = 0
        let actions = StatusPanelActions(
            batteryStatus: { fixture.store.popupSnapshot.battery },
            activateBatteryDetails: { _ in batteryActivations += 1 },
            closeBatteryDetails: { batteryCloses += 1 },
            wifiNameAccess: { .authorized },
            activateWiFiDetails: { _ in wifiActivations += 1 },
            closeWiFiDetails: { wifiCloses += 1 },
            openWiredDetails: { wiredOpens += 1 },
            closeWiredDetails: { wiredCloses += 1 }
        )
        let panel = fixture.makePanel(actions: actions)
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        defer {
            panel.showSummaryPage()
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        panel.showBatteryPage()
        XCTAssertEqual(panel.route, .battery)
        XCTAssertEqual(batteryActivations, 1)

        panel.showSummaryPage()
        XCTAssertEqual(panel.route, .summary)
        XCTAssertEqual(batteryCloses, 1)

        panel.showWiFiPage(showsDetailsInitially: true)
        XCTAssertEqual(panel.route, .wifi)
        XCTAssertEqual(wifiActivations, 1)
        XCTAssertEqual(
            panel.wifiDisclosure,
            WiFiPanelDisclosureState(showsDetails: true, showsMore: false)
        )

        panel.setWiFiShowsDetails(false)
        panel.setWiFiShowsMore(true)
        XCTAssertEqual(
            panel.wifiDisclosure,
            WiFiPanelDisclosureState(showsDetails: false, showsMore: true)
        )

        panel.showSummaryPage()
        XCTAssertEqual(wifiCloses, 1)

        panel.showWiredPage()
        XCTAssertEqual(panel.route, .ethernet)
        XCTAssertEqual(wiredOpens, 1)

        panel.showSummaryPage()
        XCTAssertEqual(wiredCloses, 1)
    }

    func testGroupedMainIconDoesNotRestoreAdjacentBatteryInstance() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel(actions: StatusPanelActions(store: fixture.store, settings: fixture.settings))
        fixture.settings.returnsToSummaryOnOpen = false
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        panel.start()
        defer {
            panel.showSummaryPage()
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }
        for mode in [InstancePanelMode.detailOnly, .withSummary] {
            panel.setInstancePanelMode(mode)
            panel.showBatteryPage(fromMenuBarInstance: true)
            XCTAssertEqual(panel.route, .battery)
            panel.prepareForGroupedMainIcon()
            panel.prepareForPresentation()
            XCTAssertEqual(panel.route, .summary)
            XCTAssertNil(panel.instancePanelMode)
        }
        panel.showBatteryPage()
        panel.prepareForGroupedMainIcon()
        XCTAssertEqual(panel.route, .battery)
    }

    func testBatteryRouteSurvivesReleasedContentWithoutKeepingCollectionActive() {
        let fixture = PanelStoreFixture()
        let actions = StatusPanelActions(store: fixture.store, settings: fixture.settings)
        let panel = fixture.makePanel(actions: actions)
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        defer {
            panel.showSummaryPage()
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        panel.showBatteryPage()
        XCTAssertEqual(panel.route, .battery)
        XCTAssertTrue(fixture.store.batteryDetails.isActive)

        panel.stop()
        fixture.store.setPopoverVisible(false)
        fixture.store.closePopoverDetails()
        panel.releaseInactivePresentationState()

        XCTAssertEqual(panel.route, .battery)
        XCTAssertFalse(fixture.store.batteryDetails.isActive)

        fixture.store.setPopoverVisible(true)
        panel.start()
        panel.prepareForPresentation()

        XCTAssertEqual(panel.route, .battery)
        XCTAssertTrue(fixture.store.batteryDetails.isActive)
    }

    func testWiFiDisclosureStateSurvivesReleaseAndReopensTheWiFiPage() {
        let fixture = PanelStoreFixture()
        let actions = StatusPanelActions(store: fixture.store, settings: fixture.settings)
        let panel = fixture.makePanel(actions: actions)
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        defer {
            panel.showSummaryPage()
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        panel.showWiFiPage(showsDetailsInitially: false)
        panel.setWiFiShowsDetails(true)
        panel.setWiFiShowsMore(true)

        panel.stop()
        fixture.store.setPopoverVisible(false)
        fixture.store.closePopoverDetails()
        panel.releaseInactivePresentationState()

        XCTAssertEqual(panel.route, .wifi)
        XCTAssertEqual(
            panel.wifiDisclosure,
            WiFiPanelDisclosureState(showsDetails: true, showsMore: true)
        )
        XCTAssertFalse(fixture.store.wifiNetworks.isActive)

        fixture.store.setPopoverVisible(true)
        panel.start()
        panel.prepareForPresentation()

        XCTAssertEqual(panel.route, .wifi)
        XCTAssertEqual(
            panel.wifiDisclosure,
            WiFiPanelDisclosureState(showsDetails: true, showsMore: true)
        )
        XCTAssertTrue(fixture.store.wifiNetworks.isActive)
    }

    func testPrepareFallsBackToSummaryWhenTheRouteSectionIsHidden() {
        let fixture = PanelStoreFixture()
        let actions = StatusPanelActions(store: fixture.store, settings: fixture.settings)
        let panel = fixture.makePanel(actions: actions)
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)

        panel.showBatteryPage()
        panel.stop()
        fixture.store.setPopoverVisible(false)
        fixture.store.closePopoverDetails()
        panel.releaseInactivePresentationState()

        fixture.settings.setPopupSection(.battery, enabled: false)
        fixture.store.setPopoverVisible(true)
        panel.start()
        panel.prepareForPresentation()

        XCTAssertEqual(panel.route, .summary)
        XCTAssertFalse(fixture.store.batteryDetails.isActive)

        panel.stop()
        fixture.store.setPopoverVisible(false)
        fixture.store.stop()
    }

    func testReturnsToSummaryOnOpenResetsRouteOnReopenWithoutReactivatingCollectors() {
        let fixture = PanelStoreFixture()
        let actions = StatusPanelActions(store: fixture.store, settings: fixture.settings)
        let panel = fixture.makePanel(actions: actions)
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)

        panel.showBatteryPage()
        XCTAssertEqual(panel.route, .battery)
        XCTAssertTrue(fixture.store.batteryDetails.isActive)

        fixture.settings.returnsToSummaryOnOpen = true
        panel.stop()
        fixture.store.setPopoverVisible(false)
        fixture.store.closePopoverDetails()
        panel.releaseInactivePresentationState()

        // Route stays in memory but the detail collector is released.
        XCTAssertEqual(panel.route, .battery)
        XCTAssertFalse(fixture.store.batteryDetails.isActive)

        // Reopening with the setting on returns to summary and does not
        // reactivate the battery collector.
        fixture.store.setPopoverVisible(true)
        panel.start()
        panel.prepareForPresentation()

        XCTAssertEqual(panel.route, .summary)
        XCTAssertFalse(fixture.store.batteryDetails.isActive)

        panel.stop()
        fixture.store.setPopoverVisible(false)
        fixture.store.stop()
    }

    func testRouteObserverSeesOnlyCommittedNonSummaryTransitions() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        defer {
            panel.showSummaryPage()
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        var observed: [StatusPanelRoute] = []
        panel.routeDidChange = { observed.append($0) }

        panel.showBatteryPage()
        XCTAssertEqual(observed, [.battery])

        panel.showWiFiPage(showsDetailsInitially: false)
        XCTAssertEqual(observed, [.battery, .wifi])

        panel.showSummaryPage()
        XCTAssertEqual(observed, [.battery, .wifi, .summary])
    }

    func testAllDetailRoutesUseOneSummaryVisibilityRule() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.inputSource, enabled: true)
        fixture.settings.setPopupSection(.hardwareMonitor, enabled: true)
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        defer {
            panel.showSummaryPage()
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        XCTAssertTrue(panel.isSummaryVisible)

        let detailRoutes: [(String, () -> Void, StatusPanelRoute)] = [
            ("battery", { panel.showBatteryPage() }, .battery),
            ("wifi", { panel.showWiFiPage(showsDetailsInitially: false) }, .wifi),
            ("inputSource", { panel.showInputSourcePage() }, .inputSource)
        ]
        for (name, open, expected) in detailRoutes {
            open()
            XCTAssertEqual(panel.route, expected, name)
            XCTAssertFalse(panel.isSummaryVisible, name)
            panel.setDetailPresentation(.alongside)
            XCTAssertTrue(panel.isSummaryVisible, name)
            panel.setDetailPresentation(.inline)
            XCTAssertFalse(panel.isSummaryVisible, name)
            panel.showSummaryPage()
        }

        for kind in HardwareDetailKind.allCases {
            panel.showHardwareDetail(kind)
            panel.setDetailPresentation(.alongside)
            XCTAssertEqual(panel.route, .hardwareDetail(kind))
            XCTAssertTrue(panel.isSummaryVisible)
            panel.setDetailPresentation(.inline)
            XCTAssertFalse(panel.isSummaryVisible)
            panel.showSummaryPage()
        }

        panel.setDetailPresentation(.alongside)
        XCTAssertTrue(panel.isSummaryVisible)
        XCTAssertEqual(panel.route, .summary)
    }

    func testExplicitCloseClearsReopenRoute() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        defer {
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        panel.setDetailPresentation(.alongside)
        panel.showBatteryPage()
        XCTAssertEqual(panel.route, .battery)

        panel.showSummaryPage()
        XCTAssertEqual(panel.route, .summary)
        XCTAssertTrue(panel.isSummaryVisible)
    }

    func testSwitchingHostKeepsWiFiDisclosure() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        defer {
            panel.showSummaryPage()
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        panel.showWiFiPage(showsDetailsInitially: true)
        panel.setWiFiShowsMore(true)
        let disclosure = WiFiPanelDisclosureState(showsDetails: true, showsMore: true)
        XCTAssertEqual(panel.wifiDisclosure, disclosure)

        panel.setDetailPresentation(.alongside)
        XCTAssertEqual(panel.route, .wifi)
        XCTAssertEqual(panel.wifiDisclosure, disclosure)

        panel.setDetailPresentation(.inline)
        XCTAssertEqual(panel.route, .wifi)
        XCTAssertEqual(panel.wifiDisclosure, disclosure)
    }

    /// Issue #369: repeating the entry for the page that is already open closes
    /// that detail page (back to the summary) instead of re-entering it, while
    /// keeping the stored disclosure state for the next open.
    func testRepeatingCurrentWiFiRouteClosesDetailAndKeepsDisclosure() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        defer {
            panel.showSummaryPage()
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        panel.showWiFiPage(showsDetailsInitially: true)
        panel.setWiFiShowsDetails(false)
        panel.showWiFiPage(showsDetailsInitially: true)

        XCTAssertEqual(panel.route, .summary)
        XCTAssertFalse(panel.wifiDisclosure.showsDetails)
    }
}
