import AppKit
import Combine
import CoreAudio
import XCTest
import Testing
@testable import StatusTrioCore

@MainActor
final class StatusPanelViewModelTests: XCTestCase {
    func testStartPublishesInitialPanelsWithoutStartingDomainMonitoring() throws {
        let fixture = PanelStoreFixture()
        let panel = StatusPanelViewModel(
            store: fixture.store,
            settings: fixture.settings,
            localization: fixture.localization,
            actions: StatusPanelActions(),
            updateScheduler: fixture.updateScheduler
        )

        panel.start()

        XCTAssertEqual(panel.battery.title, "Battery · 72%")
        XCTAssertEqual(panel.volume.scalar, 0.4)
        XCTAssertFalse(fixture.battery.started)
        XCTAssertFalse(fixture.wifi.started)
        XCTAssertFalse(fixture.volume.started)
        XCTAssertFalse(fixture.store.wifiNetworks.isActive)

        panel.stop()
    }

    /// @Published emits in willSet, so the style sink must apply the emitted
    /// value. Re-reading the property there left the SwiftUI card surface on the
    /// previous style until the panel was reopened.
    func testPanelBackgroundStyleAppliesToCardSurfaceWithoutReopen() throws {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        guard !reduce else { throw XCTSkip("Reduce Transparency forces solid") }

        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.start()

        fixture.settings.panelBackgroundStyle = .classicMaterial
        XCTAssertEqual(
            panel.effectivePanelBackgroundStyle,
            PanelBackgroundStyle.renderStyle(for: .classicMaterial, reduceTransparency: false),
            "material applies live")

        fixture.settings.panelBackgroundStyle = .solid
        XCTAssertEqual(
            panel.effectivePanelBackgroundStyle,
            PanelBackgroundStyle.renderStyle(for: .solid, reduceTransparency: false),
            "switching to solid must update the card surface without reopening the panel")
    }

    func testIrrelevantSettingChangeDoesNotRemapThePanel() async throws {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.start()
        fixture.updateScheduler.runScheduled()
        let schedules = fixture.updateScheduler.scheduleCount

        // The icon size is not read by any panel presentation. A write to it
        // used to mark every refresh region dirty and remap the whole panel.
        fixture.settings.iconSize += 1
        _ = await waitForYields { fixture.updateScheduler.pendingCount > 0 }
        fixture.updateScheduler.runScheduled()

        XCTAssertEqual(fixture.updateScheduler.scheduleCount, schedules)
    }

    func testRelevantSettingChangeRemapsThePanel() async throws {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.start()
        fixture.updateScheduler.runScheduled()
        let schedules = fixture.updateScheduler.scheduleCount

        fixture.settings.showsBatteryPowerInfoBar = true
        let didSchedule = await waitForYields { fixture.updateScheduler.pendingCount > 0 }
        XCTAssertTrue(didSchedule)
        fixture.updateScheduler.runScheduled()

        XCTAssertGreaterThan(fixture.updateScheduler.scheduleCount, schedules)
    }

    func testStoppingPanelReleasesPowerInfoBarAndStopsWithoutOtherDemands() {
        let fixture = PanelStoreFixture()
        fixture.settings.showsBatteryPowerInfoBar = true
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.start()
        XCTAssertEqual(fixture.store.powerSampling.demands, [.panel, .powerInfoBar])

        panel.stop()

        XCTAssertTrue(fixture.store.powerSampling.demands.isEmpty)
        XCTAssertFalse(fixture.store.powerSampling.isRunning)
    }

    func testEnablingPowerInfoBarUsesDeliveredPreferenceBeforeSettingsCommit() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }
        XCTAssertEqual(fixture.store.powerSampling.demands, [.panel])

        fixture.settings.showsBatteryPowerInfoBar = true

        XCTAssertEqual(fixture.store.powerSampling.demands, [.panel, .powerInfoBar])
        fixture.updateScheduler.runScheduled()
        XCTAssertEqual(fixture.store.powerSampling.demands, [.panel, .powerInfoBar])
    }

    func testDisablingPowerInfoBarReleasesAuxiliaryDemandImmediately() {
        let fixture = PanelStoreFixture()
        fixture.settings.showsBatteryPowerInfoBar = true
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        fixture.settings.showsBatteryPowerInfoBar = false

        XCTAssertEqual(fixture.store.powerSampling.demands, [.panel])
        fixture.updateScheduler.runScheduled()
        XCTAssertEqual(fixture.store.powerSampling.demands, [.panel])
    }

    func testStoppingPanelPreservesIconDemandAndTwoSecondCadence() {
        let fixture = PanelStoreFixture()
        fixture.settings.showsBatteryPowerInfoBar = true
        let service = fixture.store.powerSampling
        service.begin(.icon)
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        panel.stop()

        XCTAssertEqual(service.demands, [.icon])
        XCTAssertTrue(service.isRunning)
        XCTAssertEqual(PowerSamplingService.interval, .seconds(2))
        service.end(.icon)
        XCTAssertTrue(service.demands.isEmpty)
        XCTAssertFalse(service.isRunning)
    }

    func testRapidPowerInfoBarChangesAndPanelReopenLeaveNoDemandBehind() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        fixture.settings.showsBatteryPowerInfoBar = true
        fixture.settings.showsBatteryPowerInfoBar = false
        fixture.settings.showsBatteryPowerInfoBar = true
        panel.stop()
        fixture.updateScheduler.runScheduled()
        XCTAssertTrue(fixture.store.powerSampling.demands.isEmpty)

        panel.start()
        XCTAssertEqual(fixture.store.powerSampling.demands, [.panel, .powerInfoBar])
        fixture.settings.showsBatteryPowerInfoBar = false
        XCTAssertEqual(fixture.store.powerSampling.demands, [.panel])
        panel.stop()
        XCTAssertTrue(fixture.store.powerSampling.demands.isEmpty)
        XCTAssertFalse(fixture.store.powerSampling.isRunning)
    }

    func testLiveVolumeUpdatesPanelImmediatelyWithoutPublishingOtherRegions() async throws {
        let fixture = PanelStoreFixture()
        let panel = StatusPanelViewModel(
            store: fixture.store,
            settings: fixture.settings,
            localization: fixture.localization,
            actions: StatusPanelActions(),
            updateScheduler: fixture.updateScheduler
        )
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        let volumeChanged = expectation(description: "volume panel receives live volume")
        var cancellables: Set<AnyCancellable> = []
        panel.volumeControl.$volume
            .dropFirst()
            .sink { state in
                guard state.scalar == 0.83 else { return }
                volumeChanged.fulfill()
            }
            .store(in: &cancellables)

        fixture.store.start()
        fixture.volume.send(VolumeStatus(scalar: 0.83, isMuted: false, deviceName: "Desk speakers"))
        await fulfillment(of: [volumeChanged], timeout: 1)

        XCTAssertEqual(panel.volume.scalar, 0.83)
        XCTAssertEqual(panel.battery.title, "Battery · 72%")
    }

    /// #263: while the panel observes the whole view model, a volume tick must
    /// invalidate only the volume row. If `volume` were still `@Published` on
    /// `StatusPanelViewModel`, this tick would publish `objectWillChange` for
    /// every panel section and force a window layout pass.
    func testLiveVolumePublishesTheVolumeModelWithoutInvalidatingThePanel() async throws {
        let fixture = PanelStoreFixture()
        let panel = StatusPanelViewModel(
            store: fixture.store,
            settings: fixture.settings,
            localization: fixture.localization,
            actions: StatusPanelActions(),
            updateScheduler: fixture.updateScheduler
        )
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        var panelPublications = 0
        var cancellables: Set<AnyCancellable> = []
        panel.objectWillChange
            .sink { _ in panelPublications += 1 }
            .store(in: &cancellables)
        let volumeChanged = expectation(description: "the volume row receives live volume")
        panel.volumeControl.$volume
            .dropFirst()
            .sink { state in
                guard state.scalar == 0.83 else { return }
                volumeChanged.fulfill()
            }
            .store(in: &cancellables)

        fixture.store.start()
        fixture.volume.send(VolumeStatus(scalar: 0.83, isMuted: false, deviceName: "Desk speakers"))
        await fulfillment(of: [volumeChanged], timeout: 1)

        XCTAssertEqual(panel.volume.scalar, 0.83)
        XCTAssertEqual(
            panelPublications,
            0,
            "a scalar volume tick must not invalidate the whole panel view model"
        )
    }

    /// #263: a drag emits levels far faster than the row can draw them. A rapid
    /// series of level-only readings must reach the model as the latest value,
    /// not as one publication per reading.
    func testRapidLevelChangesCoalesceToTheLatestVolume() async throws {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }
        fixture.store.start()

        var publications: [Double] = []
        var cancellables: Set<AnyCancellable> = []
        panel.volumeControl.$volume
            .sink { state in
                if let scalar = state.scalar { publications.append(scalar) }
            }
            .store(in: &cancellables)

        let levels = stride(from: 0.50, through: 0.99, by: 0.01).map { $0 }
        for level in levels {
            fixture.volume.send(
                VolumeStatus(scalar: level, isMuted: false, deviceName: "Desk speakers")
            )
        }

        let latest = try XCTUnwrap(levels.last)
        let deadline = ContinuousClock.now + .seconds(3)
        while panel.volume.scalar != latest, ContinuousClock.now < deadline {
            await Task.yield()
        }
        XCTAssertEqual(panel.volume.scalar, latest, "the latest level must still land")
        XCTAssertLessThan(
            publications.count,
            levels.count,
            "level-only readings must coalesce instead of publishing one per tick"
        )
    }

    /// While a pointer gesture owns the volume slider, the store flags it so the
    /// panel skips the 10 Hz level coalescer and publishes each step the slider
    /// reports (30 Hz). Non-gesture readings still coalesce, covered above.
    func testDraggingVolumeBypassesTheLevelCoalescer() async throws {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }
        fixture.store.start()
        fixture.store.setPopoverVisible(true)

        var publications: [Double] = []
        var cancellables: Set<AnyCancellable> = []
        panel.volumeControl.$volume
            .dropFirst()
            .sink { state in
                if let scalar = state.scalar { publications.append(scalar) }
            }
            .store(in: &cancellables)

        fixture.store.beginVolumeAdjustment()
        defer { fixture.store.finishVolumeAdjustment() }
        let levels = stride(from: 0.30, through: 0.79, by: 0.01).map { $0 }
        for level in levels {
            fixture.volume.send(
                VolumeStatus(scalar: level, isMuted: false, deviceName: "Desk speakers")
            )
        }

        let latest = try XCTUnwrap(levels.last)
        let deadline = ContinuousClock.now + .seconds(3)
        while panel.volume.scalar != latest, ContinuousClock.now < deadline {
            await Task.yield()
        }

        XCTAssertEqual(panel.volume.scalar, latest)
        XCTAssertGreaterThanOrEqual(
            publications.count,
            levels.count - 1,
            "a pointer drag must publish each step instead of coalescing to ~10 Hz"
        )
    }

    func testBatteryRuntimeUpdatesTheOpenPanelWithoutPercentageChanges() async throws {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)

        let cases: [(Int?, String)] = [
            (85, "About 1 hour, 25 minutes remaining"),
            (80, "About 1 hour, 20 minutes remaining"),
            (nil, "On battery")
        ]
        for (minutes, expected) in cases {
            let expectedSleeps = fixture.popupSleeper.callCount + 1
            fixture.battery.send(BatteryStatus(
                rawPercentage: 72,
                isPresent: true,
                isCharging: false,
                timeToEmptyMinutes: minutes,
                isLowPowerMode: false,
                isConnectedToPower: false
            ))
            let queued = await fixture.popupSleeper.waitForCallCount(
                expectedSleeps, timeout: .seconds(1)
            )
            XCTAssertTrue(queued)
            fixture.popupSleeper.releaseAll()
            let updated = await waitForYields { panel.battery.subtitle == expected }
            XCTAssertTrue(updated, expected)
            XCTAssertEqual(panel.battery.title, "Battery · 72%")
            XCTAssertEqual(panel.battery.accessibilityValue, expected)
        }
    }

    func testPopupBatteryAndNetworkUpdateThroughTheirDebouncedSource() async throws {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        let scansBeforeUpdates = fixture.scanner.scanCount

        fixture.battery.send(BatteryStatus(
            rawPercentage: 51,
            isPresent: true,
            isCharging: false,
            isLowPowerMode: false,
            isConnectedToPower: false
        ))
        fixture.wifi.send(WiFiStatus(
            state: .connected,
            rssi: -72,
            ssid: "Guest",
            nameAccess: .authorized
        ))

        let popupDebouncesStarted = await fixture.popupSleeper.waitForCallCount(2, timeout: .seconds(1))
        XCTAssertTrue(popupDebouncesStarted)
        fixture.popupSleeper.releaseAll()
        let popupStateUpdated = await waitForYields {
            panel.battery.title == "Battery · 51%" && panel.network.subtitle == "Guest"
        }
        XCTAssertTrue(popupStateUpdated)
        XCTAssertEqual(fixture.scanner.scanCount, scansBeforeUpdates, "panel mapping cannot start Wi-Fi scans")
        panel.stop()
        fixture.store.stop()
    }

    func testWiFiDetailsUseTheWiFiValueDeliveredWithThePopupSnapshot() async {
        let scanner = PanelWiFiScanner(
            result: .success(WiFiScanPayload(
                networks: [
                    WiFiNetwork(
                        identity: WiFiNetworkIdentity(ssid: "Guest", security: .open),
                        candidates: [
                            WiFiNetworkCandidate(
                                ssid: "Guest",
                                bssid: nil,
                                rssi: -65,
                                channel: 6,
                                security: .open
                            )
                        ],
                        connectedBSSID: nil
                    )
                ],
                details: .unavailable
            ))
        )
        let fixture = PanelStoreFixture(wifiScanner: scanner)
        let actions = StatusPanelActions(
            store: fixture.store,
            settings: fixture.settings
        )
        let panel = fixture.makePanel(actions: actions)
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        panel.actions.wifiDetailsOpened()
        defer {
            panel.actions.wifiDetailsClosed()
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        XCTAssertTrue(panel.wifiDetails.powerIsOn)
        XCTAssertEqual(panel.wifiDetails.messageIntent, .none)

        fixture.wifi.send(WiFiStatus(state: .off, rssi: nil, nameAccess: .authorized))
        let offSnapshotQueued = await fixture.popupSleeper.waitForCallCount(1, timeout: .seconds(1))
        XCTAssertTrue(offSnapshotQueued)
        fixture.popupSleeper.releaseAll()
        let offValueDelivered = await waitForYields { fixture.store.popupSnapshot.wifi.state == .off }
        XCTAssertTrue(offValueDelivered)
        XCTAssertTrue(fixture.updateScheduler.hasPendingUpdate)
        fixture.updateScheduler.runScheduled()
        XCTAssertFalse(panel.wifiDetails.powerIsOn, "Wi-Fi details must consume the delivered off status")

        fixture.wifi.send(WiFiStatus(state: .connected, rssi: -48, nameAccess: .notDetermined))
        let connectedSnapshotQueued = await fixture.popupSleeper.waitForCallCount(2, timeout: .seconds(1))
        XCTAssertTrue(connectedSnapshotQueued)
        fixture.popupSleeper.releaseAll()
        let connectedValueDelivered = await waitForYields {
            fixture.store.popupSnapshot.wifi.nameAccess == .notDetermined
        }
        XCTAssertTrue(connectedValueDelivered)
        if fixture.updateScheduler.hasPendingUpdate {
            fixture.updateScheduler.runScheduled()
        }
        XCTAssertTrue(panel.wifiDetails.powerIsOn)
        XCTAssertEqual(
            panel.wifiDetails.messageIntent,
            .requestWiFiNameAccess,
            """
            powerIsOn=\(panel.wifiDetails.powerIsOn) \
            message=\(panel.wifiDetails.message ?? "nil") \
            listState=\(fixture.store.wifiNetworks.state) \
            popupNameAccess=\(fixture.store.popupSnapshot.wifi.nameAccess) \
            wifiState=\(fixture.store.popupSnapshot.wifi.state)
            """
        )
    }

    func testListeningModeAndDevicePublicationsCoalesceToLatestVolumeStateAndRespectStop() async {
        let firstDevice = BluetoothDevice(
            id: "AA:BB:CC:DD:EE:01",
            name: "AirPods Pro",
            kind: .audio,
            isConnected: true
        )
        let latestDevice = BluetoothDevice(
            id: "AA:BB:CC:DD:EE:02",
            name: "AirPods Pro",
            kind: .audio,
            isConnected: true
        )
        let previewID = "PREVIEW:1"
        let previewDevice = BluetoothDevice(id: previewID, name: "AirPods Pro", kind: .audio, isConnected: true)
        let previewEndpoint = try! XCTUnwrap(BluetoothListeningModeController.syntheticEndpoint(for: previewID))
        let outputDevices = [
            AudioOutputDevice(id: 1, name: "Built-in Output", uid: "builtin", isCurrent: true),
            AudioOutputDevice(id: previewEndpoint, name: "AirPods Pro", uid: previewID, isCurrent: false)
        ]
        let fixture = PanelStoreFixture(outputDevices: outputDevices, pairedDevices: [firstDevice])
        fixture.bluetoothListeningModes.previewMode = true
        fixture.bluetoothListeningModes.refresh(devices: [previewDevice])
        fixture.store.bindBluetoothSettings(fixture.settings)
        let panel = fixture.makePanel()
        panel.start()
        defer {
            panel.stop()
            fixture.bluetoothDevices.deactivate()
            fixture.bluetoothListeningModes.stop()
            fixture.store.stop()
        }

        let previewRow = try! XCTUnwrap(panel.volume.rows.first { $0.key.id == previewEndpoint })
        XCTAssertEqual(previewRow.listeningMode?.selectedMode, .noiseCancellation)
        fixture.bluetoothDevices.activate()
        let firstDeviceDelivered = await waitForYields { fixture.bluetoothDevices.devices == [firstDevice] }
        XCTAssertTrue(firstDeviceDelivered)
        XCTAssertEqual(fixture.updateScheduler.pendingCount, 1)
        fixture.updateScheduler.runScheduled()
        XCTAssertEqual(panel.volume.listeningModeTaskID, "AABBCCDDEE01|outputs:1,\(previewEndpoint)|current:1|visible:false|open:0")

        fixture.bluetoothWorker.devices = [latestDevice]
        fixture.bluetoothDevices.refresh()
        let previewAddress = try! XCTUnwrap(
            panel.volume.rows.first { $0.key.id == previewEndpoint }?.listeningModeAddress
        )
        let latestModePublished = expectation(description: "latest settled listening mode is delivered")
        var deliveredMode: BluetoothListeningModePresentation?
        var cancellables: Set<AnyCancellable> = []
        fixture.bluetoothListeningModes.$presentations
            .dropFirst()
            .sink { presentations in
                guard let presentation = presentations[previewAddress],
                      presentation.selectedMode == .transparency,
                      presentation.actionState == .idle else { return }
                deliveredMode = presentation
                latestModePublished.fulfill()
            }
            .store(in: &cancellables)
        fixture.bluetoothListeningModes.setMode(.transparency, forAddress: previewAddress)
        await fulfillment(of: [latestModePublished], timeout: 1)
        let latestControllerValuesDelivered = await waitForYields {
            fixture.bluetoothDevices.devices == [latestDevice]
        }
        XCTAssertTrue(latestControllerValuesDelivered)
        XCTAssertEqual(fixture.updateScheduler.pendingCount, 1, "device and mode publications share one refresh")
        fixture.updateScheduler.runScheduled()

        let changingRow = try! XCTUnwrap(panel.volume.rows.first { $0.key.id == previewEndpoint })
        XCTAssertEqual(panel.volume.listeningModeTaskID, "AABBCCDDEE02|outputs:1,\(previewEndpoint)|current:1|visible:false|open:0")
        XCTAssertEqual(deliveredMode?.selectedMode, .transparency)
        XCTAssertEqual(changingRow.listeningMode?.selectedMode, .transparency)
        XCTAssertEqual(changingRow.listeningMode?.actionState, .idle)

        fixture.bluetoothListeningModes.refresh(devices: [])
        XCTAssertEqual(fixture.updateScheduler.pendingCount, 1)
        panel.stop()
        fixture.updateScheduler.runScheduled()
        let unchangedWhileStopped = try! XCTUnwrap(panel.volume.rows.first { $0.key.id == previewEndpoint })
        XCTAssertEqual(unchangedWhileStopped.listeningMode?.selectedMode, .transparency)

        panel.start()
        XCTAssertEqual(panel.volume.listeningModeTaskID, "AABBCCDDEE02|outputs:1,\(previewEndpoint)|current:1|visible:false|open:0")
        XCTAssertNil(panel.volume.rows.first { $0.key.id == previewEndpoint }?.listeningMode)
    }

    /// The listening-mode task id is the `.task(id:)` identity that restarts
    /// discovery, so a connected HUAWEI device has to reach it — the vendor's
    /// controls are discovered by address, not by the CoreAudio endpoint the
    /// AirPods path uses. An audio device that is neither must stay out.
    func testListeningModeTaskIDIncludesConnectedHuaweiDevicesOnly() async throws {
        let huawei = BluetoothDevice(
            id: "BB:CC:DD:EE:FF:01",
            name: "HUAWEI Buds",
            kind: .audio,
            isConnected: true,
            vendorID: 0x027D
        )
        let speaker = BluetoothDevice(
            id: "CC:DD:EE:FF:00:01",
            name: "Studio Speaker",
            kind: .audio,
            isConnected: true,
            vendorID: 0x046D
        )
        let fixture = PanelStoreFixture(pairedDevices: [huawei, speaker])
        fixture.settings.setPopupSection(.bluetooth, enabled: true)
        fixture.store.bindBluetoothSettings(fixture.settings)
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer {
            fixture.store.setPopoverVisible(false)
            panel.stop()
            fixture.bluetoothDevices.deactivate()
            fixture.bluetoothListeningModes.stop()
            fixture.store.stop()
        }

        fixture.store.setPopoverVisible(true)
        let devicesDelivered = await waitForYields { fixture.bluetoothDevices.devices == [huawei, speaker] }
        XCTAssertTrue(devicesDelivered)
        XCTAssertEqual(fixture.updateScheduler.pendingCount, 1)
        fixture.updateScheduler.runScheduled()

        XCTAssertEqual(panel.volume.listeningModeTaskID, "BBCCDDEEFF01|outputs:|current:|visible:true|open:1")
    }

    /// The reopen skeleton is built from the heights SwiftUI actually laid out,
    /// not from mapper flags alone: a settled AirPods fallback (inline groups or
    /// a wrapped caption) is taller than the single-line default (#434).
    func testMeasuredOutputRowHeightsFeedTheReopenSnapshot() async throws {
        let airPods = AudioOutputDevice(
            id: 42, name: "AirPods Pro", uid: "AA-BB-CC-DD-EE-FF:output",
            isCurrent: true, transport: .bluetooth, modelUID: "2014 4c"
        )
        let fixture = PanelStoreFixture(outputDevices: [airPods])
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        let row = try XCTUnwrap(panel.volume.rows.first)
        XCTAssertGreaterThan(
            VolumeDeviceRowMetrics.estimatedHeight(for: row),
            VolumeDeviceRowMetrics.singleLineHeight,
            "The settled AirPods fallback is not a single-line row"
        )
        XCTAssertEqual(
            panel.layoutSnapshots.snapshot(for: .volume)?.rowHeights,
            [Double(VolumeDeviceRowMetrics.estimatedHeight(for: row))]
        )

        panel.recordOutputRowHeights([row.key: report(for: row, height: 96, panel: panel, fixture: fixture)])
        XCTAssertEqual(
            panel.layoutSnapshots.snapshot(for: .volume)?.rowHeights,
            [96],
            "The measured height replaces the estimate"
        )

        // A late report for an identity that is no longer listed is ignored.
        panel.recordOutputRowHeights([
            PanelAudioDeviceID(id: 999, uid: "gone"):
                report(for: row, height: 40, panel: panel, fixture: fixture)
        ])
        XCTAssertEqual(panel.layoutSnapshots.snapshot(for: .volume)?.rowHeights, [96])

        // A late report measured for another layout is ignored too, and the
        // cached value is retired instead of winning forever.
        fixture.localization.setPreference(.language(.german))
        let stale = report(
            for: row, height: 40, panel: panel, fixture: fixture,
            language: .english
        )
        panel.recordOutputRowHeights([row.key: stale])
        XCTAssertEqual(
            panel.layoutSnapshots.snapshot(for: .volume)?.rowHeights,
            [Double(VolumeDeviceRowMetrics.estimatedHeight(for: row))],
            "The English measurement must not survive a language change"
        )
    }

    /// A volume or selection change redraws text but not the row's layout, so
    /// its cached measurement stays valid.
    func testVolumeChangesKeepTheMeasuredRowHeight() async throws {
        let airPods = AudioOutputDevice(
            id: 42, name: "AirPods Pro", uid: "AA-BB-CC-DD-EE-FF:output",
            isCurrent: true, transport: .bluetooth, modelUID: "2014 4c"
        )
        let fixture = PanelStoreFixture(outputDevices: [airPods])
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer { panel.stop(); fixture.store.stop() }

        let row = try XCTUnwrap(panel.volume.rows.first)
        panel.recordOutputRowHeights([row.key: report(for: row, height: 96, panel: panel, fixture: fixture)])

        fixture.volume.send(VolumeStatus(
            scalar: 0.91, isMuted: false, deviceName: "AirPods Pro",
            currentDevice: airPods, outputDevices: [airPods], canSetVolume: true, canMute: true
        ))
        let scaled = await waitForYields { panel.volume.scalar == 0.91 }
        XCTAssertTrue(scaled)
        fixture.updateScheduler.runScheduled()

        XCTAssertEqual(
            panel.layoutSnapshots.snapshot(for: .volume)?.rowHeights,
            [96],
            "A volume change must not invalidate the row's layout measurement"
        )
    }

    /// Removing every output row drops the in-memory measurements but keeps the
    /// persisted reopen snapshot. A device that comes back is estimated afresh
    /// until SwiftUI measures it again.
    func testEmptyOutputListClearsMeasurementsButKeepsThePersistedSnapshot() async throws {
        let airPods = AudioOutputDevice(
            id: 42, name: "AirPods Pro", uid: "AA-BB-CC-DD-EE-FF:output",
            isCurrent: true, transport: .bluetooth, modelUID: "2014 4c"
        )
        let fixture = PanelStoreFixture(outputDevices: [airPods])
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer { panel.stop(); fixture.store.stop() }

        let row = try XCTUnwrap(panel.volume.rows.first)
        panel.recordOutputRowHeights([row.key: report(for: row, height: 96, panel: panel, fixture: fixture)])
        XCTAssertEqual(panel.layoutSnapshots.snapshot(for: .volume)?.rowHeights, [96])

        fixture.volume.send(VolumeStatus(
            scalar: 0.4, isMuted: false, deviceName: nil, currentDevice: nil, outputDevices: []
        ))
        let emptied = await waitForYields { panel.volume.rows.isEmpty }
        XCTAssertTrue(emptied)
        XCTAssertEqual(
            panel.layoutSnapshots.snapshot(for: .volume)?.rowHeights,
            [96],
            "The persisted reopen snapshot survives an empty live list"
        )

        fixture.volume.send(VolumeStatus(
            scalar: 0.4, isMuted: false, deviceName: "AirPods Pro",
            currentDevice: airPods, outputDevices: [airPods], canSetVolume: true, canMute: true
        ))
        let restored = await waitForYields { panel.volume.rows.count == 1 }
        XCTAssertTrue(restored)
        let restoredRow = try XCTUnwrap(panel.volume.rows.first)
        XCTAssertEqual(
            panel.layoutSnapshots.snapshot(for: .volume)?.rowHeights,
            [Double(VolumeDeviceRowMetrics.estimatedHeight(for: restoredRow))],
            "A reconnected device must not inherit the retired measurement"
        )
    }

    private func report(
        for row: PanelAudioDeviceRow,
        height: CGFloat,
        panel: StatusPanelViewModel,
        fixture: PanelStoreFixture,
        language: AppLanguage? = nil,
        boldText: Bool? = nil
    ) -> OutputDeviceRowHeightReport {
        OutputDeviceRowHeightReport(
            height: height,
            signature: OutputDeviceRowLayoutSignature.resolve(
                for: row,
                width: VolumeDeviceRowMetrics.contentWidth,
                language: (language ?? fixture.localization.resolvedLanguage).rawValue,
                boldText: boldText ?? panel.statusPanelBoldTextEnabled
            )
        )
    }

    /// The listening-mode master switch must be a real gate on the volume rows:
    /// with it off, the preview rows and any real capsules disappear even when
    /// the preview toggle is on, and the discovery identity is marked closed so
    /// the summary task stops the controller.
    func testListeningModeMasterSwitchOffHidesPreviewAndVolumeCapsules() async throws {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.volume, enabled: true)
        fixture.settings.previewsBluetoothListeningMode = true
        fixture.store.bindBluetoothSettings(fixture.settings)
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        XCTAssertFalse(panel.volume.previewRows.isEmpty)
        XCTAssertFalse(panel.volume.listeningModeTaskID.hasPrefix("off::"))

        fixture.settings.showsBluetoothListeningMode = false
        let queuedOff = await waitForYields { fixture.updateScheduler.pendingCount > 0 }
        XCTAssertTrue(queuedOff)
        fixture.updateScheduler.runScheduled()

        XCTAssertTrue(panel.volume.previewRows.isEmpty)
        XCTAssertTrue(panel.volume.rows.allSatisfy { $0.listeningMode == nil })
        XCTAssertTrue(panel.volume.listeningModeTaskID.hasPrefix("off::"))

        // Turning it back on restores the preview rows and a live discovery tag.
        fixture.settings.showsBluetoothListeningMode = true
        let queuedOn = await waitForYields { fixture.updateScheduler.pendingCount > 0 }
        XCTAssertTrue(queuedOn)
        fixture.updateScheduler.runScheduled()
        XCTAssertFalse(panel.volume.previewRows.isEmpty)
        XCTAssertFalse(panel.volume.listeningModeTaskID.hasPrefix("off::"))
    }

    /// A packaged release must never inject the synthetic preview rows, even if a
    /// stale developer toggle is set on the settings. The build flag gates it.
    func testReleaseBuildNeverShowsListeningModePreviewRows() {
        let fixture = PanelStoreFixture(isDevelopmentBuild: false)
        fixture.settings.setPopupSection(.volume, enabled: true)
        fixture.settings.previewsBluetoothListeningMode = true
        fixture.store.bindBluetoothSettings(fixture.settings)
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        XCTAssertFalse(fixture.settings.isListeningModePreviewActive)
        XCTAssertTrue(panel.volume.previewRows.isEmpty)
        XCTAssertFalse(panel.volume.listeningModeTaskID.contains("|preview"))
    }

    /// `volumeListChanged()` drives the real controller. With the master switch
    /// off it must stop discovery/SPP and clear presentations; turning it back
    /// on reruns discovery and republishes controls.
    func testListeningModeMasterSwitchStopsAndRestoresControllerDiscovery() {
        let fixture = PanelStoreFixture()
        fixture.settings.previewsBluetoothListeningMode = true
        fixture.store.bindBluetoothSettings(fixture.settings)
        let actions = StatusPanelActions(store: fixture.store, settings: fixture.settings)
        fixture.store.setPopoverVisible(true)
        defer {
            fixture.store.setPopoverVisible(false)
            fixture.bluetoothListeningModes.stop()
            fixture.store.stop()
        }

        actions.volumeListChanged()
        XCTAssertFalse(fixture.bluetoothListeningModes.presentations.isEmpty)

        fixture.settings.showsBluetoothListeningMode = false
        actions.volumeListChanged()
        XCTAssertTrue(fixture.bluetoothListeningModes.presentations.isEmpty)

        fixture.settings.showsBluetoothListeningMode = true
        actions.volumeListChanged()
        XCTAssertFalse(fixture.bluetoothListeningModes.presentations.isEmpty)
    }

    /// With the master switch off, a listening-mode tap routed from a stale
    /// preview presentation must be ignored.
    func testListeningModeMasterSwitchOffIgnoresSetMode() {
        let fixture = PanelStoreFixture()
        fixture.store.bindBluetoothSettings(fixture.settings)
        let actions = StatusPanelActions(store: fixture.store, settings: fixture.settings)
        fixture.store.setPopoverVisible(true)
        defer {
            fixture.store.setPopoverVisible(false)
            fixture.bluetoothListeningModes.stop()
            fixture.store.stop()
        }

        fixture.settings.previewsBluetoothListeningMode = true
        fixture.settings.showsBluetoothListeningMode = true
        actions.volumeListChanged()
        let address = try! XCTUnwrap(fixture.bluetoothListeningModes.presentations.keys.first)
        let before = try! XCTUnwrap(fixture.bluetoothListeningModes.presentations[address])

        fixture.settings.showsBluetoothListeningMode = false
        actions.setListeningMode(address: address, mode: .transparency)

        XCTAssertEqual(
            fixture.bluetoothListeningModes.presentations[address]?.selectedMode,
            before.selectedMode
        )
    }


    func testReviewPR124OutputListIdentityUsesDeliveredVolume() async {
        let original = AudioOutputDevice(id: 1, name: "Built-in", uid: "builtin", isCurrent: true)
        let added = AudioOutputDevice(id: 42, name: "FreeBuds", uid: "buds", isCurrent: false)
        func deliveredVolume(outputDevices: [AudioOutputDevice]) -> VolumeStatus {
            VolumeStatus(
                scalar: 0.4,
                isMuted: false,
                deviceName: "Desk speakers",
                currentDevice: original,
                outputDevices: outputDevices
            )
        }
        let fixture = PanelStoreFixture(outputDevices: [original])
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer { panel.stop(); fixture.store.stop() }
        XCTAssertEqual(panel.volume.listeningModeTaskID, "|outputs:1|current:1|visible:false|open:0")
        fixture.volume.send(deliveredVolume(outputDevices: [original, added]))
        for _ in 0..<1000 {
            if fixture.store.liveVolume.outputDevices.count == 2 { break }
            await Task.yield()
        }
        XCTAssertEqual(fixture.store.liveVolume.outputDevices.count, 2)
        XCTAssertEqual(panel.volume.rows.map { $0.key.id }, [1, 42])
        XCTAssertEqual(panel.volume.listeningModeTaskID, "|outputs:1,42|current:1|visible:false|open:0", "Output-only changes must restart discovery with the delivered output list")

        fixture.volume.send(deliveredVolume(outputDevices: [original]))
        for _ in 0..<1000 {
            if fixture.store.liveVolume.outputDevices.count == 1 { break }
            await Task.yield()
        }
        XCTAssertEqual(fixture.store.liveVolume.outputDevices.count, 1)
        XCTAssertEqual(panel.volume.rows.map { $0.key.id }, [1])
        XCTAssertEqual(panel.volume.listeningModeTaskID, "|outputs:1|current:1|visible:false|open:0", "Output removal must map rows and task identity from the same delivered volume")
    }

    func testLiveInputUpdatesOnlyTheInputRegion() async throws {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.audioInput, enabled: true)
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer { panel.stop(); fixture.store.stop() }

        let inputChanged = expectation(description: "input state reaches its own panel region")
        var otherRegionUpdates = 0
        var cancellables: Set<AnyCancellable> = []
        panel.$audioInput.dropFirst().sink { state in
            if state.summary.subtitle == "USB Mic" { inputChanged.fulfill() }
        }.store(in: &cancellables)
        panel.$battery.dropFirst().sink { _ in otherRegionUpdates += 1 }.store(in: &cancellables)
        panel.$network.dropFirst().sink { _ in otherRegionUpdates += 1 }.store(in: &cancellables)
        panel.volumeControl.$volume.dropFirst().sink { _ in otherRegionUpdates += 1 }.store(in: &cancellables)

        fixture.input.send(AudioInputStatus(
            devices: [
                AudioInputDevice(id: 11, uid: "builtin", name: "Built-in Mic"),
                AudioInputDevice(id: 22, uid: "usb", name: "USB Mic")
            ],
            defaultDeviceID: 22,
            deviceName: "USB Mic",
            scalar: 0.62,
            canSetVolume: true,
            muteState: .unmuted,
            canSetMute: true,
            isRefreshing: false,
            isBusy: false,
            error: nil
        ))
        await fulfillment(of: [inputChanged], timeout: 1)

        XCTAssertEqual(panel.audioInput.scalar, 0.62)
        XCTAssertEqual(otherRegionUpdates, 0)
    }

    func testSettingsWillChangeReadsCommittedSettingsAndStopCancelsQueuedRefresh() async {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }
        let oldLimit = panel.volume.visibleLimit

        fixture.settings.alwaysShowsAllOutputDevices = true
        let queued = await waitForYields { fixture.updateScheduler.pendingCount == 1 }
        XCTAssertTrue(queued, "a relevant setting change must queue one remap")
        panel.stop()
        fixture.updateScheduler.runScheduled()
        await Task.yield()

        XCTAssertEqual(panel.volume.visibleLimit, oldLimit, "a queued willChange refresh must be cancelled on stop")
        panel.start()
        let committedSettingsRead = await waitForYields { panel.volume.visibleLimit == nil }
        XCTAssertTrue(committedSettingsRead)
    }

    func testRetainedOwnerRemapsWhenLanguageChanges() async {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }
        let englishTitle = panel.battery.title
        let remapped = expectation(description: "retained panel title uses the new language")
        var cancellables: Set<AnyCancellable> = []
        panel.$battery.dropFirst().sink { state in
            if state.title != englishTitle { remapped.fulfill() }
        }.store(in: &cancellables)

        fixture.localization.setPreference(.language(.simplifiedChinese))
        XCTAssertEqual(fixture.updateScheduler.pendingCount, 1)
        fixture.updateScheduler.runScheduled()
        await fulfillment(of: [remapped], timeout: 1)
        XCTAssertEqual(fixture.store.snapshot, fixture.initialSnapshot, "language presentation must not alter icon input")
        XCTAssertEqual(fixture.scanner.scanCount, 0, "language remapping must not start a network scan")
    }

    func testStopUnsubscribesAndRestartReadsTheCurrentVolumeValue() async {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer { panel.stop(); fixture.store.stop() }

        let firstRead = expectation(description: "owner receives live volume while started")
        var cancellables: Set<AnyCancellable> = []
        panel.volumeControl.$volume.dropFirst().sink { state in
            if state.scalar == 0.83 { firstRead.fulfill() }
        }.store(in: &cancellables)
        fixture.volume.send(VolumeStatus(scalar: 0.83, isMuted: false, deviceName: "Desk speakers"))
        await fulfillment(of: [firstRead], timeout: 1)

        panel.stop()
        fixture.volume.send(VolumeStatus(scalar: 0.21, isMuted: false, deviceName: "Desk speakers"))
        let storeReceivedLatestVolume = await waitForYields { fixture.store.liveVolume.scalar == 0.21 }
        XCTAssertTrue(storeReceivedLatestVolume)
        XCTAssertEqual(panel.volume.scalar, 0.83, "stopped owner no longer follows store publications")

        panel.start()
        XCTAssertEqual(panel.volume.scalar, 0.21, "restart begins from the store's latest value")
    }

    func testVPNUpdatesItsPanelWithoutPublishingAnIconSnapshot() async {
        let fixture = PanelStoreFixture()
        // The VPN row is opt-in, so enable it explicitly for this test.
        fixture.settings.setPopupSection(.vpn, enabled: true)
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        fixture.store.setPopoverVisible(true)
        defer { panel.stop(); fixture.store.setPopoverVisible(false); fixture.store.stop() }

        let vpnChanged = expectation(description: "VPN update reaches the VPN panel")
        var iconSnapshotPublishes = 0
        var cancellables: Set<AnyCancellable> = []
        panel.$vpn.dropFirst().sink { state in
            if state.title.contains("Work") { vpnChanged.fulfill() }
        }.store(in: &cancellables)
        fixture.store.$snapshot.dropFirst().sink { _ in iconSnapshotPublishes += 1 }.store(in: &cancellables)

        fixture.vpn.send(VPNStatus(tunnelInterfaces: ["utun4"], serviceName: "Work", proxy: nil))
        await fulfillment(of: [vpnChanged], timeout: 1)

        XCTAssertEqual(iconSnapshotPublishes, 0)
        XCTAssertEqual(fixture.store.snapshot, fixture.initialSnapshot)
    }

    func testRepeatedSettingsRefreshDoesNotRepublishUnchangedRegions() async {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }
        var batteryPublishes = 0
        var networkPublishes = 0
        var inputPublishes = 0
        var settingsChanges = 0
        var cancellables: Set<AnyCancellable> = []
        fixture.settings.objectWillChange.sink { settingsChanges += 1 }.store(in: &cancellables)
        panel.$battery.dropFirst().sink { _ in batteryPublishes += 1 }.store(in: &cancellables)
        panel.$network.dropFirst().sink { _ in networkPublishes += 1 }.store(in: &cancellables)
        panel.$audioInput.dropFirst().sink { _ in inputPublishes += 1 }.store(in: &cancellables)

        let volumeUpdated = expectation(description: "new settings reach the volume region")
        panel.volumeControl.$volume.dropFirst().sink { state in
            if state.visibleLimit == nil { volumeUpdated.fulfill() }
        }.store(in: &cancellables)
        fixture.settings.alwaysShowsAllOutputDevices = true
        XCTAssertNil(fixture.settings.visibleOutputDeviceLimit)
        XCTAssertGreaterThan(settingsChanges, 0)
        let queued = await waitForYields { fixture.updateScheduler.pendingCount == 1 }
        XCTAssertTrue(queued, "a relevant setting change must queue one remap")
        fixture.updateScheduler.runScheduled()
        XCTAssertNil(panel.volume.visibleLimit)
        await fulfillment(of: [volumeUpdated], timeout: 1)

        XCTAssertEqual(batteryPublishes, 0)
        XCTAssertEqual(networkPublishes, 0)
        XCTAssertEqual(inputPublishes, 0)
    }

    func testCoalescedControllerSettingsAndLanguageChangesRefreshEveryDirtyRegion() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.bluetooth, enabled: true)
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }
        let englishTitle = panel.battery.title

        // Controller willChange fires before its value mutation. Queue that region first,
        // then make relevant settings and language changes before the scheduler drains.
        fixture.store.bluetoothDevices.objectWillChange.send()
        fixture.settings.alwaysShowsAllOutputDevices = true
        fixture.localization.setPreference(.language(.simplifiedChinese))

        XCTAssertEqual(fixture.updateScheduler.pendingCount, 1)
        fixture.updateScheduler.runScheduled()

        XCTAssertNil(panel.volume.visibleLimit, "the coalesced settings refresh must reach volume")
        XCTAssertNotEqual(panel.battery.title, englishTitle, "the coalesced language refresh must reach localized panels")
        XCTAssertEqual(panel.bluetooth.summary.title, fixture.localization.string(.bluetoothTitle))
    }

    /// The legacy "立即充满电" row reads a mirrored panel property; reading the
    /// settings store directly left it visible in an already-open details page.
    func testLegacyChargeToFullPanelButtonChangeRemapsAnOpenPanel() async {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        XCTAssertFalse(panel.showsLegacyChargeToFullButton)
        fixture.settings.showsLegacyChargeToFullButton = true

        let queued = await waitForYields { fixture.updateScheduler.pendingCount == 1 }
        XCTAssertTrue(queued, "turning the legacy panel button on must queue a remap")
        fixture.updateScheduler.runScheduled()
        XCTAssertTrue(panel.showsLegacyChargeToFullButton)

        fixture.settings.showsLegacyChargeToFullButton = false
        let queuedOff = await waitForYields { fixture.updateScheduler.pendingCount == 1 }
        XCTAssertTrue(queuedOff, "turning the legacy panel button off must queue a remap")
        fixture.updateScheduler.runScheduled()
        XCTAssertFalse(panel.showsLegacyChargeToFullButton)
    }

    func testBrightnessSectionIsDroppedOnlyWhenEveryDisplayIsHidden() {
        let visible: [PopupSection] = [.battery, .volume, .brightness, .inputSource]

        XCTAssertEqual(
            StatusPanelViewModel.displayedSummarySections(
                visible: visible,
                brightnessIsEmpty: false
            ),
            visible,
            "with a visible display the section stays where it is ordered"
        )
        XCTAssertEqual(
            StatusPanelViewModel.displayedSummarySections(
                visible: visible,
                brightnessIsEmpty: true
            ),
            [.battery, .volume, .inputSource],
            "an all-hidden list must not leave an empty brightness section or divider"
        )
    }

    private func waitForYields(
        _ condition: @MainActor () -> Bool,
        count: Int = 100
    ) async -> Bool {
        for _ in 0..<count {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }

    func testSliderColorOnlyChangeInvalidatesTheOpenPanel() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        var panelChanges = 0
        let observation = panel.objectWillChange.sink { panelChanges += 1 }
        defer { observation.cancel() }
        let custom = PanelLevelSliderColorSelection.custom(.white)

        fixture.settings.panelLevelSliderColor = custom
        XCTAssertEqual(panelChanges, 1, "a new slider color must update the panel immediately")

        fixture.settings.panelLevelSliderColor = custom
        XCTAssertEqual(panelChanges, 1, "an unchanged color must not invalidate the panel again")

        fixture.settings.panelLevelSliderColor = .automatic
        XCTAssertEqual(panelChanges, 2, "resetting the color must also update the panel immediately")
    }

    func testSliderThicknessSettingMirrorsIntoPanelModel() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.start()

        XCTAssertFalse(panel.panelLevelSliderMatchesBrightnessThickness)
        fixture.settings.panelLevelSliderMatchesBrightnessThickness = true
        XCTAssertTrue(panel.panelLevelSliderMatchesBrightnessThickness)
    }

    /// #412 follow-up: the status-panel CPU/GPU ring centres must follow the
    /// same temperature unit choice as the menu bar / Dock, live.
    func testTemperatureUnitStyleMirrorsIntoPanelModel() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.start()

        XCTAssertEqual(panel.hardwareTemperatureUnitStyle, .compact)

        fixture.settings.hardwareRingConfiguration.temperatureUnitStyle = .full
        XCTAssertEqual(panel.hardwareTemperatureUnitStyle, .full)

        fixture.settings.hardwareRingConfiguration.temperatureUnitStyle = .compact
        XCTAssertEqual(panel.hardwareTemperatureUnitStyle, .compact)
    }

    /// The Settings switch drives the two weight tiers; the panel model must
    /// mirror both so the environment values reach every panel view.
    func testPanelTextWeightSettingsMirrorIntoPanelModel() throws {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.start()

        XCTAssertFalse(panel.statusPanelBoldTextEnabled)

        fixture.settings.applyPanelBoldTextToggle(true)
        XCTAssertTrue(panel.statusPanelBoldTextEnabled)
        XCTAssertTrue(panel.statusPanelMediumTextEnabled)

        fixture.settings.applyPanelBoldTextToggle(false)
        XCTAssertFalse(panel.statusPanelBoldTextEnabled)
        XCTAssertFalse(panel.statusPanelMediumTextEnabled)
    }

    func testBoldAllPanelTextAndWeightPropagateIndependently() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.start()

        XCTAssertFalse(panel.statusPanelBoldAllTextEnabled)
        XCTAssertEqual(panel.statusPanelAllTextWeight, .semibold)
        XCTAssertNil(panel.effectivePanelAllTextWeight)

        fixture.settings.statusPanelBoldAllTextEnabled = true
        XCTAssertTrue(panel.statusPanelBoldAllTextEnabled)
        XCTAssertEqual(panel.effectivePanelAllTextWeight, .semibold)
        XCTAssertFalse(panel.statusPanelBoldTextEnabled)

        fixture.settings.statusPanelAllTextWeight = .heavy
        XCTAssertEqual(panel.effectivePanelAllTextWeight, .heavy)

        fixture.settings.applyPanelBoldTextToggle(true)
        XCTAssertTrue(panel.statusPanelBoldTextEnabled)
        XCTAssertEqual(panel.effectivePanelAllTextWeight, .heavy)

        fixture.settings.statusPanelBoldAllTextEnabled = false
        XCTAssertNil(panel.effectivePanelAllTextWeight)
        XCTAssertTrue(panel.statusPanelBoldTextEnabled)
    }
}

/// Issue #369: clicking the *same* detail entry again closes that detail page
/// (the side panel) while the main panel stays open; a different entry still
/// switches pages.
@MainActor
struct DetailEntryToggleDismissTests {
    @Test func clickingOpenHardwareEntryAgainClosesDetailToSummary() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.hardwareMonitor, enabled: true)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showHardwareDetail(.cpu)
        #expect(panel.route == .hardwareDetail(.cpu))

        panel.showHardwareDetail(.cpu)
        #expect(panel.route == .summary)

        // After closing, a different hardware card still switches pages.
        panel.showHardwareDetail(.memory)
        #expect(panel.route == .hardwareDetail(.memory))
    }

    @Test func instanceBatteryDeepLinkDoesNotToggleBackToSummaryOnReopen() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.battery, enabled: true)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showBatteryPage(fromMenuBarInstance: true)
        #expect(panel.route == .battery)
        panel.showBatteryPage(fromMenuBarInstance: true)
        #expect(panel.route == .battery)
    }

    @Test func instanceDetailDeepLinkDoesNotToggleBackToSummaryOnReopen() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.hardwareMonitor, enabled: true)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showHardwareDetail(.memory, fromMenuBarInstance: true)
        #expect(panel.route == .hardwareDetail(.memory))
        // Reopening the same instance while the retained route is still memory
        // must not take the summary card's close-on-second-click path.
        panel.showHardwareDetail(.memory, fromMenuBarInstance: true)
        #expect(panel.route == .hardwareDetail(.memory))
    }

    @Test func instanceDetailOnlyModeHidesSummaryAndForcesInline() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.hardwareMonitor, enabled: true)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showHardwareDetail(.memory)
        panel.setDetailPresentation(.alongside)
        #expect(panel.isSummaryVisible)

        panel.setInstancePanelMode(.detailOnly)
        #expect(panel.detailPresentation == .inline)
        #expect(!panel.isSummaryVisible)
        #expect(panel.route == .hardwareDetail(.memory))
    }

    @Test func instanceWithSummaryModeKeepsSummaryVisible() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.hardwareMonitor, enabled: true)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showHardwareDetail(.memory, fromMenuBarInstance: true)
        panel.setInstancePanelMode(.withSummary)
        panel.setDetailPresentation(.alongside)
        #expect(panel.isSummaryVisible)
        #expect(!panel.isInstanceDetailOnly)
        #expect(panel.requiresAlongsideDetail)
    }

    @Test func instanceDetailOnlyModeStillHidesSummary() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.hardwareMonitor, enabled: true)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showHardwareDetail(.memory, fromMenuBarInstance: true)
        panel.setInstancePanelMode(.withSummary)
        panel.setDetailPresentation(.alongside)
        #expect(panel.isSummaryVisible)

        panel.setInstancePanelMode(.detailOnly)
        #expect(panel.isInstanceDetailOnly)
        #expect(panel.detailPresentation == .inline)
        #expect(!panel.isSummaryVisible)
    }

    @Test func returningToSummaryEndsTheWithSummaryDeepLink() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.hardwareMonitor, enabled: true)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showHardwareDetail(.memory, fromMenuBarInstance: true)
        panel.setInstancePanelMode(.withSummary)
        #expect(panel.requiresAlongsideDetail)

        panel.showSummaryPage()
        #expect(panel.route == .summary)
        #expect(!panel.requiresAlongsideDetail)
        #expect(!panel.isInstanceDetailOnly)
    }

    @Test func withSummaryDeepLinkStillSurvivesWhenHardwareModuleIsHidden() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.hardwareMonitor, enabled: false)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.setInstancePanelMode(.withSummary)
        panel.showHardwareDetail(.cpu, fromMenuBarInstance: true)
        #expect(panel.route == .hardwareDetail(.cpu))
        panel.prepareForPresentation()
        #expect(panel.route == .hardwareDetail(.cpu))
        #expect(panel.requiresAlongsideDetail)
    }

    @Test func menuBarInstanceDeepLinkOpensHardwareDetailWhenSectionIsHidden() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.hardwareMonitor, enabled: false)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showHardwareDetail(.cpu, fromMenuBarInstance: true)
        #expect(panel.route == .hardwareDetail(.cpu))
    }

    @Test func clickingOpenBatteryEntryAgainClosesDetailToSummary() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showBatteryPage()
        #expect(panel.route == .battery)
        panel.showBatteryPage()
        #expect(panel.route == .summary)
    }

    @Test func clickingOpenWiFiEntryAgainClosesDetailButWiredIsASwitch() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showWiFiPage(showsDetailsInitially: true)
        #expect(panel.route == .wifi)
        panel.showWiFiPage(showsDetailsInitially: true)
        #expect(panel.route == .summary)

        panel.showWiredPage()
        #expect(panel.route == .ethernet)
    }

    @Test func clickingOpenInputSourceEntryAgainClosesDetailToSummary() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.inputSource, enabled: true)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }

        panel.showInputSourcePage()
        #expect(panel.route == .inputSource)
        panel.showInputSourcePage()
        #expect(panel.route == .summary)
    }
}

/// A menu-bar instance's click action is a deep link: it may open a detail page
/// even when that module is hidden in the summary. Once open, the popover's
/// data refreshes must not collapse it back to the main page.
@MainActor
struct InstanceDeepLinkRouteAvailabilityTests {
    @Test func instanceHardwareDeepLinkSurvivesSnapshotRefreshWhenModuleHidden() {
        let fixture = PanelStoreFixture()
        #expect(!fixture.settings.visiblePopupSections.contains(.hardwareMonitor))
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer {
            fixture.store.setPopoverVisible(false)
            panel.stop()
            fixture.store.stop()
        }

        panel.setInstancePanelMode(.detailOnly)
        panel.showHardwareDetail(.cpu, fromMenuBarInstance: true)
        #expect(panel.route == .hardwareDetail(.cpu))

        // Presenting the popover publishes a fresh snapshot; that refresh
        // re-checks the open route against the visible summary sections.
        fixture.store.setPopoverVisible(true)
        #expect(panel.route == .hardwareDetail(.cpu))
    }

    @Test func instanceWiFiDeepLinkSurvivesSnapshotRefreshWhenNetworkModuleHidden() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.network, enabled: false)
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer {
            fixture.store.setPopoverVisible(false)
            panel.stop()
            fixture.store.stop()
        }

        panel.setInstancePanelMode(.detailOnly)
        panel.showWiFiPage(showsDetailsInitially: false, fromMenuBarInstance: true)
        #expect(panel.route == .wifi)

        fixture.store.setPopoverVisible(true)
        #expect(panel.route == .wifi)
    }
}

@MainActor
struct AirPodsDiscoveryTriggerTests {
    @Test(.timeLimit(.minutes(1)))
    func defaultOutputSwitchRestartsDiscoveryEvenWhenOutputIDsDoNotChange() async throws {
        let speaker = AudioOutputDevice(id: 1, name: "Built-in", uid: "speaker", isCurrent: true)
        let airPods = AudioOutputDevice(id: 42, name: "AirPods Pro 2", uid: "buds", isCurrent: false)
        let fixture = PanelStoreFixture(outputDevices: [speaker, airPods])
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer { panel.stop(); fixture.store.stop() }
        let originalIdentity = panel.volume.listeningModeTaskID
        let events = observeDiscoveryUpdates(panel.volumeControl.$volume)
        defer { events.observation.cancel() }

        let selectedAirPods = AudioOutputDevice(id: 42, name: "AirPods Pro 2", uid: "buds", isCurrent: true)
        fixture.volume.send(VolumeStatus(
            scalar: 0.4,
            isMuted: false,
            deviceName: "AirPods Pro 2",
            currentDevice: selectedAirPods,
            outputDevices: [
                AudioOutputDevice(id: 1, name: "Built-in", uid: "speaker", isCurrent: false),
                selectedAirPods
            ]
        ))

        let delivered = await events.stream.first { @Sendable in
            $0.rows.first { $0.key.id == 42 }?.selected == true
        }
        try #require(delivered != nil)
        #expect(panel.volume.listeningModeTaskID != originalIdentity)
    }

    @Test func reopeningCachedPopoverRestartsListeningModeDiscovery() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }
        let closedIdentity = panel.volume.listeningModeTaskID

        fixture.store.setPopoverVisible(true)
        fixture.updateScheduler.runScheduled()
        let openIdentity = panel.volume.listeningModeTaskID
        #expect(openIdentity != closedIdentity)

        fixture.store.setPopoverVisible(false)
        fixture.updateScheduler.runScheduled()
        #expect(panel.volume.listeningModeTaskID != openIdentity)

        fixture.store.setPopoverVisible(true)
        fixture.updateScheduler.runScheduled()
        #expect(panel.volume.listeningModeTaskID != openIdentity)
    }

    @Test func reopeningBeforeTheVisibilityUpdateIsDeliveredRestartsDiscovery() {
        let fixture = PanelStoreFixture()
        let panel = fixture.makePanel()
        panel.start()
        defer { panel.stop(); fixture.store.stop() }

        fixture.store.setPopoverVisible(true)
        fixture.updateScheduler.runScheduled()
        let openIdentity = panel.volume.listeningModeTaskID

        fixture.store.setPopoverVisible(false)
        fixture.store.setPopoverVisible(true)
        fixture.updateScheduler.runScheduled()

        #expect(panel.volume.listeningModeTaskID != openIdentity)
    }

    @Test func bluetoothOnlyVisibilityChangeRestartsListeningModeDiscovery() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.bluetooth, enabled: true)
        fixture.settings.setPopupSection(.volume, enabled: false)
        #expect(
            fixture.settings.visiblePopupSections
                == [.battery, .quickActions, .network, .bluetooth]
        )
        let panel = fixture.makePanel()
        panel.start()
        defer {
            panel.stop()
            fixture.store.setPopoverVisible(false)
            fixture.store.stop()
        }

        fixture.store.setPopoverVisible(true)
        fixture.updateScheduler.runScheduled()
        let openIdentity = panel.listeningModeTaskID
        #expect(!openIdentity.isEmpty)

        fixture.store.setPopoverVisible(false)
        fixture.store.setPopoverVisible(true)
        fixture.updateScheduler.runScheduled()

        #expect(panel.listeningModeTaskID != openIdentity)
    }

    @Test func closingCachedPopoverStopsListeningModeControlsWithoutViewDisappearance() {
        let fixture = PanelStoreFixture()
        fixture.store.setPopoverVisible(true)
        fixture.bluetoothListeningModes.previewMode = true
        fixture.bluetoothListeningModes.refresh(devices: [
            BluetoothDevice(id: "PREVIEW:1", name: "AirPods Pro 2", kind: .audio, isConnected: true)
        ])
        #expect(fixture.bluetoothListeningModes.presentations.isEmpty == false)

        fixture.store.setPopoverVisible(false)
        #expect(fixture.bluetoothListeningModes.presentations.isEmpty)
        fixture.store.stop()
    }

    @Test func staleViewTaskCannotRestartListeningModeDiscoveryAfterPopoverCloses() {
        let fixture = PanelStoreFixture()
        fixture.settings.previewsBluetoothListeningMode = true
        let actions = StatusPanelActions(store: fixture.store, settings: fixture.settings)
        fixture.store.setPopoverVisible(true)
        actions.volumeListChanged()
        #expect(fixture.bluetoothListeningModes.presentations.isEmpty == false)

        fixture.store.setPopoverVisible(false)
        actions.volumeListChanged()
        #expect(fixture.bluetoothListeningModes.presentations.isEmpty)
        fixture.store.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func volumeOnlyChangesDoNotRestartListeningModeDiscovery() async throws {
        let speaker = AudioOutputDevice(id: 1, name: "Built-in", uid: "speaker", isCurrent: true)
        let fixture = PanelStoreFixture(outputDevices: [speaker])
        let panel = fixture.makePanel()
        panel.start()
        fixture.store.start()
        defer { panel.stop(); fixture.store.stop() }
        let originalIdentity = panel.volume.listeningModeTaskID
        let events = observeDiscoveryUpdates(panel.volumeControl.$volume)
        defer { events.observation.cancel() }

        fixture.volume.send(VolumeStatus(
            scalar: 0.7, isMuted: false, deviceName: "Built-in",
            currentDevice: speaker, outputDevices: [speaker]
        ))
        let delivered = await events.stream.first { @Sendable in $0.scalar == 0.7 }
        try #require(delivered != nil)
        #expect(panel.volume.listeningModeTaskID == originalIdentity)
    }
}

@MainActor
final class PanelStoreFixture {
    let battery = PanelBatteryMonitor()
    let wifi = PanelWiFiMonitor()
    let volume = PanelVolumeMonitor()
    let input = PanelInputMonitor()
    let popupSleeper: ManualEventSleeper
    let wakeCenter = NotificationCenter()
    let scanner = PanelWiFiScanner()
    let vpn = PanelVPNMonitor()
    let updateScheduler = ManualPanelUpdateScheduler()
    let bluetoothWorker: PanelBluetoothWorker
    let bluetoothDevices: BluetoothDeviceController
    let bluetoothListeningModes: BluetoothListeningModeController
    let settings: SettingsStore
    let localization: Localization
    let store: SystemStatusStore
    let initialSnapshot: StatusSnapshot

    init(
        outputDevices: [AudioOutputDevice] = [],
        pairedDevices: [BluetoothDevice] = [],
        wifiScanner: PanelWiFiScanner = PanelWiFiScanner(),
        hardwareMetrics: HardwareMetricsService = HardwareMetricsService(),
        topApps: TopAppsService = TopAppsService(automaticScheduling: false),
        isDevelopmentBuild: Bool = true
    ) {
        let suiteName = "StatusPanelViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let sleeper = ManualEventSleeper()
        settings = SettingsStore(defaults: defaults, isDevelopmentBuild: isDevelopmentBuild)
        localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        popupSleeper = sleeper
        bluetoothWorker = PanelBluetoothWorker(devices: pairedDevices)
        bluetoothDevices = BluetoothDeviceController(
            worker: bluetoothWorker,
            stateMonitor: PanelBluetoothStateMonitor(),
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )
        bluetoothListeningModes = BluetoothListeningModeController(
            hal: BluetoothListeningModeHAL(
                backend: FakeListeningModeBackend(),
                sleeper: ImmediateListeningModeSleeper(),
                retryAttempts: 1,
                retryDelay: .milliseconds(1)
            ),
            endpointProvider: EmptyListeningModeEndpointProvider(),
            failureClearDelay: .milliseconds(30),
            previewSettleDelay: .milliseconds(0)
        )
        initialSnapshot = StatusSnapshot(
            battery: BatteryStatus(rawPercentage: 72, isPresent: true, isCharging: false, isLowPowerMode: false, isConnectedToPower: false),
            wifi: WiFiStatus(state: .connected, rssi: -54, ssid: "Studio", nameAccess: .authorized),
            volume: VolumeStatus(
                scalar: 0.4,
                isMuted: false,
                deviceName: "Desk speakers",
                currentDevice: outputDevices.first(where: \.isCurrent),
                outputDevices: outputDevices
            )
        )
        store = SystemStatusStore(
            batteryMonitor: battery,
            wifiMonitor: wifi,
            vpnMonitor: vpn,
            volumeMonitor: volume,
            inputMonitor: input,
            popupDebounceSleep: { duration in await sleeper.sleep(duration) },
            wakeNotificationCenter: wakeCenter,
            powerSampling: PowerSamplingService(reader: { _ in .empty }),
            hardwareMetrics: hardwareMetrics,
            topApps: topApps,
            wifiNetworks: WiFiNetworkController(scanWorker: wifiScanner),
            bluetoothDevices: bluetoothDevices,
            bluetoothListeningModes: bluetoothListeningModes,
            initialSnapshot: initialSnapshot
        )
        store.bindInputSettings(settings)
    }

    func makePanel(
        actions: StatusPanelActions? = nil,
        inputSourceController: InputSourceController? = nil,
        chargeToFullNow: ChargeToFullNowController? = nil
    ) -> StatusPanelViewModel {
        StatusPanelViewModel(
            store: store,
            settings: settings,
            localization: localization,
            actions: actions ?? StatusPanelActions(),
            updateScheduler: updateScheduler,
            inputSourceController: inputSourceController,
            chargeToFullNow: chargeToFullNow
        )
    }
}

@MainActor
final class PanelBatteryMonitor: BatteryMonitoring {
    private let pair = AsyncStream<BatteryStatus>.makeStream()
    var updates: AsyncStream<BatteryStatus> { pair.stream }
    private(set) var started = false
    func start() { started = true }
    func stop() { started = false }
    func refresh() {}
    func recover() {}
    func send(_ status: BatteryStatus) { pair.continuation.yield(status) }
}

@MainActor
final class PanelWiFiMonitor: WiFiMonitoring {
    private let pair = AsyncStream<WiFiStatus>.makeStream()
    var updates: AsyncStream<WiFiStatus> { pair.stream }
    private(set) var started = false
    func start() { started = true }
    func stop() { started = false }
    func refresh() {}
    func recover() {}
    func requestNameAccess() -> WiFiNameAccessRequestResult { .notNeeded }
    func send(_ status: WiFiStatus) { pair.continuation.yield(status) }
}

@MainActor
final class PanelVolumeMonitor: VolumeMonitoring {
    private let pair = AsyncStream<VolumeStatus>.makeStream()
    var updates: AsyncStream<VolumeStatus> { pair.stream }
    private(set) var started = false
    func start() { started = true }
    func stop() { started = false }
    func refresh() {}
    func recover() {}
    func send(_ status: VolumeStatus) { pair.continuation.yield(status) }
}

@MainActor
final class PanelInputMonitor: AudioInputMonitoring {
    private let pair = AsyncStream<AudioInputStatus>.makeStream()
    var updates: AsyncStream<AudioInputStatus> { pair.stream }
    private(set) var enabledValues: [Bool] = []
    func setEnabled(_ enabled: Bool) { enabledValues.append(enabled) }
    func setVisible(_ visible: Bool) {}
    func setDeviceListVisible(_ visible: Bool) {}
    func recover() {}
    func select(_ id: AudioDeviceID) {}
    func setScalar(_ value: Double, requestID: UUID) {}
    func toggleMute() {}
    func stop() {}
    func send(_ status: AudioInputStatus) { pair.continuation.yield(status) }
}

@MainActor
final class PanelVPNMonitor: VPNMonitoring {
    private let pair = AsyncStream<VPNStatus>.makeStream()
    var updates: AsyncStream<VPNStatus> { pair.stream }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func send(_ status: VPNStatus) { pair.continuation.yield(status) }
}

final class PanelWiFiScanner: WiFiNetworkScanning, @unchecked Sendable {
    private let lock = NSLock()
    private var _scanCount = 0
    private let result: WiFiScanWorkerResult
    var scanCount: Int { lock.lock(); defer { lock.unlock() }; return _scanCount }

    init(result: WiFiScanWorkerResult = .failed) {
        self.result = result
    }

    func scan(completion: @escaping @Sendable (WiFiScanWorkerResult) -> Void) {
        lock.lock()
        _scanCount += 1
        lock.unlock()
        completion(result)
    }

    func setPower(_ isOn: Bool, completion: @escaping @Sendable (Bool) -> Void) {
        completion(false)
    }
}

final class PanelBluetoothWorker: BluetoothPairedDeviceReading, @unchecked Sendable {
    private let lock = NSLock()
    private var storedDevices: [BluetoothDevice]

    init(devices: [BluetoothDevice]) {
        storedDevices = devices
    }

    var devices: [BluetoothDevice] {
        get { lock.withLock { storedDevices } }
        set { lock.withLock { storedDevices = newValue } }
    }

    func read(completion: @escaping @Sendable (BluetoothWorkerResult) -> Void) {
        completion(.success(devices))
    }
}

@MainActor
final class PanelBluetoothStateMonitor: BluetoothStateMonitoring {
    var onStateChange: ((BluetoothAuthorizationStatus, BluetoothManagerState) -> Void)?
    let authorization: BluetoothAuthorizationStatus = .allowed

    func start() {
        onStateChange?(.allowed, .poweredOn)
    }

    func stop() {}
}

@MainActor
final class ManualPanelUpdateScheduler: PanelPresentationUpdateScheduling {
    private var pendingUpdates: [@MainActor () -> Void] = []
    var pendingCount: Int { pendingUpdates.count }
    var hasPendingUpdate: Bool { !pendingUpdates.isEmpty }
    private(set) var scheduleCount = 0

    func schedule(_ update: @escaping @MainActor () -> Void) {
        scheduleCount += 1
        pendingUpdates.append(update)
    }

    func runScheduled() {
        let scheduled = pendingUpdates
        pendingUpdates.removeAll()
        scheduled.forEach { $0() }
    }
}
