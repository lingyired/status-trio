import Combine
import Foundation
import Testing
@testable import StatusTrioCore

@MainActor
struct BluetoothBatteryControllerTests {
    @Test func batteryReadsOnlyWhileEnabledAndControllerIsActive() async {
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([
            BluetoothDevice(id: "AC:90:85:C2:9C:1F", name: "AirPods", kind: .audio, isConnected: true)
        ]))
        let batteryReader = BluetoothBatteryReaderStub(result: [
            BluetoothBatteryReader.normalizedAddress("AC:90:85:C2:9C:1F"): BluetoothBatteryLevel(
                deviceAddress: "AC:90:85:C2:9C:1F",
                main: nil,
                left: 85,
                right: 80,
                caseLevel: 70
            )
        ])
        let monitor = BluetoothBatteryStateMonitorStub()
        let controller = BluetoothDeviceController(
            worker: deviceReader,
            stateMonitor: monitor,
            batteryReader: batteryReader,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )

        controller.requestBatteryLevels("test")
        controller.activate()
        await waitUntil { batteryReader.readCount == 1 && controller.batteryLevels.isEmpty == false }

        #expect(controller.batteryLevels.count == 1)
        #expect(controller.batteryLevels[BluetoothBatteryReader.normalizedAddress("ac9085c29c1f")]?.summary == "L 85% · R 80% · Case 70%")
        #expect(batteryReader.readCount == 1)

        controller.releaseBatteryLevels("test")
        // The assertion that mattered is that the read stops; the level it
        // already published stays on screen and ages out on its own.
        #expect(controller.batteryLevels.count == 1)
        #expect(batteryReader.readCount == 1)

        controller.deactivate()
        controller.requestBatteryLevels("test")
        await Task.yield()

        #expect(batteryReader.readCount == 1)
    }

    @Test func disablingBatteryLevelsDiscardsAnInFlightResult() async {
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([]))
        let batteryReader = BlockingBluetoothBatteryReader()
        let monitor = BluetoothBatteryStateMonitorStub()
        let controller = BluetoothDeviceController(
            worker: deviceReader,
            stateMonitor: monitor,
            batteryReader: batteryReader,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )

        controller.requestBatteryLevels("test")
        controller.activate()
        await waitUntil { batteryReader.readCount == 1 }

        controller.releaseBatteryLevels("test")
        batteryReader.finish(with: [
            BluetoothBatteryReader.normalizedAddress("AC:90:85:C2:9C:1F"): BluetoothBatteryLevel(
                deviceAddress: "AC:90:85:C2:9C:1F",
                main: 90,
                left: nil,
                right: nil,
                caseLevel: nil
            )
        ])
        await Task.yield()

        #expect(controller.batteryLevels.isEmpty)
    }

    /// No claim, no read: a session that never asked for levels stays on the
    /// connected-device read, whatever devices are paired.
    @Test func batteryReadsStayOffWithoutAClaim() async {
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([
            BluetoothDevice(id: "AC:90:85:C2:9C:1F", name: "MX Master 3", kind: .peripheral(.mouse), isConnected: true)
        ]))
        let batteryReader = BluetoothBatteryReaderStub(result: [:])
        let controller = BluetoothDeviceController(
            worker: deviceReader,
            stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: batteryReader,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )

        controller.releaseBatteryLevels("test")
        controller.activate()
        await waitUntil { deviceReader.readCount == 1 }

        #expect(batteryReader.readCount == 0)
        #expect(controller.batteryLevels.isEmpty)
    }

    /// A connected AirPods entry is what enables the level read, and leaving
    /// the summary turns it back off.
    @Test func batteryReadsFollowConnectedAirPods() async {
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([
            BluetoothDevice(id: "AC:90:85:C2:9C:1F", name: "AirPods Pro", kind: .audio, isConnected: true)
        ]))
        let batteryReader = BluetoothBatteryReaderStub(result: [
            BluetoothBatteryReader.normalizedAddress("AC:90:85:C2:9C:1F"): BluetoothBatteryLevel(
                deviceAddress: "AC:90:85:C2:9C:1F",
                main: nil,
                left: 85,
                right: 80,
                caseLevel: 70
            )
        ])
        let controller = BluetoothDeviceController(
            worker: deviceReader,
            stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: batteryReader,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )

        controller.requestBatteryLevels("test")
        controller.activate()
        await waitUntil { !controller.batteryLevels.isEmpty }

        #expect(batteryReader.readCount == 1)
        #expect(controller.batteryLevels[BluetoothBatteryReader.normalizedAddress("ac9085c29c1f")]?.summary == "L 85% · R 80% · Case 70%")

        controller.releaseBatteryLevels("test")

        // The claim release stops the read; the level it published stays for the
        // next surface that shows the row (the display ages it, not the claim).
        #expect(controller.batteryLevels.count == 1)
        #expect(batteryReader.readCount == 1)
    }

    /// A report that could not be read is not the same as "no device has a
    /// level": the page has to say so once, and the controller must not publish
    /// levels it never read.
    @Test func aFailedReportIsReportedAndPublishesNoLevels() async {
        let batteryReader = BluetoothBatteryReaderStub(result: nil)
        let controller = makeController(batteryReader: batteryReader)

        controller.requestBatteryLevels("test")
        controller.activate()
        await waitUntil { controller.batteryLevelsReadFailed }

        #expect(controller.batteryLevels.isEmpty)
        #expect(controller.batteryLevelsReadFailed)
    }

    /// An empty report is a successful read, so it clears the failure rather
    /// than standing in for one.
    @Test func aLaterEmptyReportClearsTheFailure() async {
        let batteryReader = BluetoothBatteryReaderStub(result: nil)
        let controller = makeController(batteryReader: batteryReader)

        controller.requestBatteryLevels("test")
        controller.activate()
        await waitUntil { controller.batteryLevelsReadFailed }

        batteryReader.result = [:]
        controller.requestBatteryLevels("test")
        await waitUntil { batteryReader.readCount == 2 && !controller.batteryLevelsReadFailed }

        #expect(controller.batteryLevels.isEmpty)
        #expect(controller.batteryLevelsReadFailed == false)
    }

    /// A level is published exactly as read: an unchanged percentage and a
    /// one-point drift are both fresh readings, not a signal to suppress or
    /// "correct". Pins that the controller never invents staleness from a value
    /// merely repeating, and never dedupes consecutive reads away.
    @Test func everyReadPublishesEvenWhenTheLevelRepeatsOrBarelyChanges() async {
        let batteryReader = BluetoothBatteryReaderStub(result: batteryLevel(30))
        // The reopen throttle is covered on its own; this test pins that each
        // read that does happen is published.
        let controller = makeController(batteryReader: batteryReader, batteryReadThrottle: 0)

        controller.requestBatteryLevels("test")
        controller.activate()
        await waitUntil { controller.batteryLevels[batteryKey]?.main == 30 }

        // Same value again: still a fresh read, still published.
        batteryReader.result = batteryLevel(30)
        controller.requestBatteryLevels("test")
        await waitUntil { batteryReader.readCount >= 2 }
        await waitUntil { controller.batteryLevels[batteryKey]?.main == 30 }

        // A one-point change is published too (30, 30, 29 in a row).
        batteryReader.result = batteryLevel(29)
        controller.requestBatteryLevels("test")
        await waitUntil { controller.batteryLevels[batteryKey]?.main == 29 }

        controller.deactivate()
    }

    // MARK: - Helpers

    private var batteryKey: String { "AC9085C29C1F" }

    private func batteryLevel(_ main: Int) -> [String: BluetoothBatteryLevel] {
        [batteryKey: BluetoothBatteryLevel(
            deviceAddress: "AC:90:85:C2:9C:1F", main: main, left: nil, right: nil, caseLevel: nil)]
    }

    /// Releasing the last claim drops the failure together with the levels it
    /// belonged to.
    @Test func releasingTheClaimClearsTheFailure() async {
        let batteryReader = BluetoothBatteryReaderStub(result: nil)
        let controller = makeController(batteryReader: batteryReader)

        controller.requestBatteryLevels("test")
        controller.activate()
        await waitUntil { controller.batteryLevelsReadFailed }

        controller.releaseBatteryLevels("test")

        #expect(controller.batteryLevelsReadFailed == false)
    }

    @Test func primaryLevelsOnlyPublishForCurrentlyConnectedAddresses() async throws {
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([
            BluetoothDevice(id: "ac-90-85-c2-9c-1f", name: "AirPods", kind: .audio, isConnected: true),
            BluetoothDevice(id: "00:11:22:33:44:55", name: "Old AirPods", kind: .audio, isConnected: false)
        ]))
        let batteryReader = BluetoothBatteryReaderStub(result: [
            "AC9085C29C1F": BluetoothBatteryLevel(
                deviceAddress: "AC:90:85:C2:9C:1F", main: 90, left: nil, right: nil, caseLevel: nil),
            "001122334455": BluetoothBatteryLevel(
                deviceAddress: "00-11-22-33-44-55", main: 12, left: nil, right: nil, caseLevel: nil),
            "AABBCCDDEEFF": BluetoothBatteryLevel(
                deviceAddress: "AA:BB:CC:DD:EE:FF", main: 20, left: nil, right: nil, caseLevel: nil)
        ])
        let controller = BluetoothDeviceController(
            worker: deviceReader, stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: batteryReader, notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )
        defer { controller.deactivate() }
        controller.requestBatteryLevels("test")
        controller.activate()
        await waitUntil { !controller.batteryLevels.isEmpty }
        #expect(controller.batteryLevels.keys.sorted() == ["AC9085C29C1F"])
        let localization = Localization(
            defaults: UserDefaults(suiteName: "BluetoothBatteryControllerTests.\(UUID().uuidString)")!,
            preferredLanguages: ["en"]
        )
        let panel = BluetoothPanelMapper.map(
            availability: controller.availability, devices: controller.devices,
            batteryLevels: controller.batteryLevels, actionStates: [:], nearbyDevices: [],
            batteryLevelsReadFailed: controller.batteryLevelsReadFailed, isExpanded: false,
            options: .standard, showsBatteryLevels: true, showsNearbyBatteryDevices: false,
            confirmingAddress: nil, localization: localization
        )
        let row = try #require(panel.pairedRows.first { $0.address == "001122334455" })
        #expect(row.batteryText == nil)
        #expect(row.batterySegments == nil)
        #expect(!row.accessibilityValue.contains("%"))
        #expect(row.actionEnabled)
        #expect(row.actionTitle == localization.string(.bluetoothActionConnect))
    }

    @Test(arguments: [false, true])
    func snapshotsExpireLevelsAndLateReadsCannotRestoreThem(usesAccessory: Bool) async {
        let connected = BluetoothDevice(id: "AC:90:85:C2:9C:1F", name: "AirPods", kind: .audio, isConnected: true)
        let disconnected = BluetoothDevice(id: connected.id, name: connected.name, kind: .audio, isConnected: false)
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([connected]))
        let batteryReader = BlockingBluetoothBatteryReader()
        let controller = BluetoothDeviceController(
            worker: deviceReader, stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: batteryReader,
            accessoryBatteryReader: usesAccessory ? BluetoothAccessoryBatteryReaderStub() : nil,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter(),
            // The read/snapshot gate is this test's subject, not the reopen window.
            batteryReadThrottle: 0
        )
        defer { controller.deactivate() }
        let levels = ["AC9085C29C1F": BluetoothBatteryLevel(
            deviceAddress: connected.id, main: 90, left: nil, right: nil, caseLevel: nil)]
        controller.requestBatteryLevels("test")
        controller.activate()
        await waitUntil { batteryReader.readCount == 1 }
        batteryReader.finish(with: usesAccessory ? nil : levels)
        await waitUntil { !controller.batteryLevels.isEmpty }

        controller.requestBatteryLevels("test")
        let lateCompletion = batteryReader.completion
        deviceReader.result = .success([disconnected])
        controller.refresh()
        await waitUntil { batteryReader.readCount == 3 }
        #expect(controller.batteryLevels.isEmpty)
        lateCompletion?(levels)
        batteryReader.finish(with: nil)
        await waitUntil { controller.batteryLevelsReadFailed }
        #expect(controller.batteryLevels.isEmpty)
        // A warm claim supersedes the previous request and still filters the result.
        controller.requestBatteryLevels("test")
        batteryReader.finish(with: levels)
        await waitUntil { !controller.batteryLevelsReadFailed }
        #expect(controller.batteryLevels.isEmpty)
        #expect(!controller.batteryLevelsReadFailed)

        deviceReader.result = .success([connected])
        controller.refresh()
        await waitUntil { batteryReader.readCount == 5 }
        batteryReader.finish(with: usesAccessory ? nil : levels)
        await waitUntil { !controller.batteryLevels.isEmpty }
        #expect(controller.batteryLevels["AC9085C29C1F"]?.main == 90)

        controller.releaseBatteryLevels("test")
        deviceReader.result = .success([])
        controller.refresh()
        await waitUntil { controller.devices.isEmpty }
        #expect(controller.batteryLevels.isEmpty)
        controller.requestBatteryLevels("test")
        batteryReader.finish(with: levels)
        await waitUntil { controller.hasCompletedBatteryRead }
        #expect(controller.batteryLevels.isEmpty)
    }

    /// The charging state is only read for a surface that draws it. A menu-bar
    /// icon that needs levels, with every device already carrying one, must not
    /// start the accessory read; the summary rows do.
    @Test func chargingStateReadOnlyWhenTheSummarySurfaceShows() async {
        let address = "AC:90:85:C2:9C:1F"
        let key = BluetoothBatteryReader.normalizedAddress(address)
        let batteryReader = BluetoothBatteryReaderStub(result: [
            key: BluetoothBatteryLevel(
                deviceAddress: address, main: 80, left: nil, right: nil, caseLevel: nil
            )
        ])
        let accessory = CountingAccessoryBatteryReaderStub()
        let controller = BluetoothDeviceController(
            worker: BluetoothPairedDeviceReaderStub(result: .success([
                BluetoothDevice(id: address, name: "AirPods Pro", kind: .audio, isConnected: true)
            ])),
            stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: batteryReader,
            accessoryBatteryReader: accessory,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )

        controller.activate()
        controller.requestBatteryLevels("icon.only")
        await waitUntil { batteryReader.readCount >= 1 }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(accessory.readCount == 0)

        controller.holdVisibleSurface(BluetoothDeviceController.bluetoothSummarySurfaceToken)
        controller.requestBatteryLevels("summary")
        await waitUntil { accessory.readCount >= 1 }
        #expect(accessory.readCount >= 1)
    }

    /// Only the reader's answer differs between these cases.
    private func makeController(
        batteryReader: BluetoothBatteryReaderStub,
        batteryReadThrottle: TimeInterval = BluetoothDeviceController.defaultBatteryReadThrottle
    ) -> BluetoothDeviceController {
        BluetoothDeviceController(
            worker: BluetoothPairedDeviceReaderStub(result: .success([
                BluetoothDevice(id: "AC:90:85:C2:9C:1F", name: "AirPods Pro", kind: .audio, isConnected: true)
            ])),
            stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: batteryReader,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter(),
            batteryReadThrottle: batteryReadThrottle
        )
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<1_000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("Timed out waiting for Bluetooth battery state")
    }
}

/// Rows rank devices with a battery reading first. On a first open the report
/// lands after the rows are on screen, so that ranking must be decided when the
/// panel opens — recomputing it from the arriving map is what moved a row.
@MainActor
struct BluetoothRowOrderSnapshotTests {
    private let mouse = "AC:90:85:C2:9C:1F"
    private let keyboard = "{{MAC_1v3gojtz}}"

    @Test func aReadingThatLandsWhileThePanelIsOpenDoesNotReRankTheRows() async {
        let keyboardLevel = BluetoothBatteryLevel(
            deviceAddress: keyboard, main: 100, left: nil, right: nil, caseLevel: nil
        )
        let controller = BluetoothDeviceController(
            worker: BluetoothPairedDeviceReaderStub(result: .success([
                BluetoothDevice(id: mouse, name: "Mouse", kind: .peripheral(.mouse), isConnected: true),
                BluetoothDevice(id: keyboard, name: "Keyboard", kind: .peripheral(.keyboard), isConnected: true)
            ])),
            stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: BluetoothBatteryReaderStub(result: [
                BluetoothBatteryReader.normalizedAddress(keyboard): keyboardLevel
            ]),
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices }
        // The panel opens before any reading exists: the order is fixed empty.
        controller.holdVisibleSurface(BluetoothDeviceController.popoverSurfaceToken)
        #expect(controller.orderingBatteryLevels.isEmpty)

        controller.requestBatteryLevels("summary")
        await waitUntil { controller.batteryLevels.count == 1 }

        #expect(
            controller.orderingBatteryLevels.isEmpty,
            "A reading that lands while the panel is open must not re-rank its rows"
        )
        controller.deactivate()
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<1_000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("Timed out waiting for the row order snapshot")
    }
}

/// The safety net re-reads the paired-device list while a surface is visible,
/// and a reopen reads it once more. Publishing a list that did not change
/// re-renders every row for nothing, which reads as the list flashing.
@MainActor
struct BluetoothDeviceListPublishDiffTests {
    private func makeController(
        deviceReader: BluetoothPairedDeviceReaderStub
    ) -> BluetoothDeviceController {
        BluetoothDeviceController(
            worker: deviceReader,
            stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: BluetoothBatteryReaderStub(result: nil),
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )
    }

    @Test func anUnchangedListIsNotPublishedAgain() async {
        let connected = BluetoothDevice(
            id: "AC:90:85:C2:9C:1F", name: "AirPods Pro", kind: .audio, isConnected: true
        )
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([connected]))
        let controller = makeController(deviceReader: deviceReader)
        controller.activate()
        await waitUntil { controller.hasLoadedDevices }

        var publishes = 0
        let token = controller.objectWillChange.sink { _ in publishes += 1 }
        defer { token.cancel() }

        controller.refresh()
        await waitUntil { deviceReader.readCount == 2 }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(publishes == 0, "The same list must not re-render the rows")
        controller.deactivate()
    }

    /// The profiler does not promise a stable order between reads. A report that
    /// only shuffled the same devices must not move the rows.
    @Test func aReorderedButUnchangedListKeepsTheRowsInPlace() async {
        let keyboard = BluetoothDevice(
            id: "AC:90:85:C2:9C:1F", name: "MX Keys", kind: .peripheral(.keyboard), isConnected: true
        )
        let mouse = BluetoothDevice(
            id: "{{MAC_1v3gojtz}}", name: "HECATE G3M Pro", kind: .peripheral(.mouse), isConnected: true
        )
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([keyboard, mouse]))
        let controller = makeController(deviceReader: deviceReader)
        controller.activate()
        await waitUntil { controller.devices.count == 2 }

        var publishes = 0
        let token = controller.objectWillChange.sink { _ in publishes += 1 }
        defer { token.cancel() }

        deviceReader.result = .success([mouse, keyboard])
        controller.refresh()
        await waitUntil { deviceReader.readCount == 2 }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(publishes == 0, "A reordered report is not a change")
        #expect(controller.devices.map(\.id) == [keyboard.id, mouse.id], "Known rows keep their place")
        controller.deactivate()
    }

    @Test func aChangedListIsStillPublished() async {
        let connected = BluetoothDevice(
            id: "AC:90:85:C2:9C:1F", name: "AirPods Pro", kind: .audio, isConnected: true
        )
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([connected]))
        let controller = makeController(deviceReader: deviceReader)
        controller.activate()
        await waitUntil { controller.hasLoadedDevices }

        var publishes = 0
        let token = controller.objectWillChange.sink { _ in publishes += 1 }
        defer { token.cancel() }

        deviceReader.result = .success([])
        controller.refresh()
        await waitUntil { controller.devices.isEmpty }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(publishes > 0, "A list that changed still has to reach the rows")
        controller.deactivate()
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<1_000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("Timed out waiting for the device list")
    }
}

/// Reopening the panel used to read the battery rows empty until the profiler
/// answered, a second or two later. The last completed read now stands in for
/// that window — this is what keeps it from doing so forever.
@MainActor
struct BluetoothBatteryLevelCacheTests {
    private let address = "AC:90:85:C2:9C:1F"
    private var key: String { BluetoothBatteryReader.normalizedAddress(address) }
    private var connectedDevice: BluetoothDevice {
        BluetoothDevice(id: address, name: "AirPods Pro", kind: .audio, isConnected: true)
    }

    private func makeController(
        batteryReader: any BluetoothBatteryReading,
        deviceReader: BluetoothPairedDeviceReaderStub,
        stateMonitor: BluetoothBatteryStateMonitorStub = BluetoothBatteryStateMonitorStub(),
        clock: BluetoothBatteryTestClock
    ) -> BluetoothDeviceController {
        BluetoothDeviceController(
            worker: deviceReader,
            stateMonitor: stateMonitor,
            batteryReader: batteryReader,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter(),
            now: { clock.now }
        )
    }

    private func makeLevels() -> [String: BluetoothBatteryLevel] {
        [
            key: BluetoothBatteryLevel(
                deviceAddress: address, main: nil, left: 85, right: 80, caseLevel: 70
            )
        ]
    }

    /// The closing popover releases its claim and the controller's transient
    /// state; the reopened one must still paint the last read at once.
    @Test func reopenedPanelPaintsTheLastReadWhileTheFreshReadRuns() async {
        let batteryReader = BlockingBluetoothBatteryReader()
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { batteryReader.readCount >= 1 }
        batteryReader.finish(with: makeLevels())
        await waitUntil { controller.batteryLevels.count == 1 }

        controller.releaseBatteryLevels("summary")
        controller.releaseTransientState()
        #expect(controller.batteryLevels.count == 1, "The close keeps the level it just drew")
        #expect(controller.cachedBatteryLevels.count == 1)

        clock.advance(by: 5 * 60)
        controller.activate()
        controller.requestBatteryLevels("summary")
        // Painted before the blocking reader has answered the fresh read.
        #expect(controller.batteryLevels[key]?.left == 85)
        #expect(controller.hasCompletedBatteryRead)
        #expect(batteryReader.readCount == 2)
        #expect(controller.batteryLevelsUpdatedAt != clock.now, "The painted date is the cached read's")

        // The level is already on screen; the reopen's read only refreshes it.
        await waitUntil { batteryReader.readCount >= 2 }
        batteryReader.finish(with: makeLevels())
        await waitUntil { controller.batteryLevels[key]?.right == 80 }
        #expect(controller.hasCompletedBatteryRead)
    }

    /// Closing the panel stops monitoring, and the reopened panel's claim arrives
    /// before the controller is activated again (the activation follows the first
    /// device read). The repaint must not sit behind that gate.
    @Test func aClaimThatArrivesBeforeActivationStillPaintsTheCache() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { controller.batteryLevels.count == 1 }

        controller.releaseBatteryLevels("summary")
        controller.releaseTransientState()
        #expect(controller.cachedBatteryLevels.count == 1)
        #expect(controller.batteryLevels.count == 1, "The close keeps the level it drew")

        // The claim arrives first; activation only follows the next device read.
        controller.requestBatteryLevels("summary")
        #expect(controller.batteryLevels.count == 1, "The claim paints before activation")
        #expect(controller.hasCompletedBatteryRead)
        controller.deactivate()
    }

    /// The popover's content view is retained after close, so its disappear hook
    /// can be skipped and the battery claim survives the reopen with another
    /// activation keeping the controller on. A close must not take the level
    /// off screen in the first place: that leave was the blank on every reopen.
    @Test func aCloseKeepsTheLevelItJustDrew() async {
        let batteryReader = BlockingBluetoothBatteryReader()
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        // The Bluetooth settings page keeps the controller active across the
        // popover close, so the claim below is never released.
        controller.requestActivation("settings")
        controller.holdVisibleSurface(BluetoothDeviceController.bluetoothSummarySurfaceToken)
        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { batteryReader.readCount >= 1 }
        batteryReader.finish(with: makeLevels())
        await waitUntil { controller.batteryLevels.count == 1 }

        controller.releaseVisibleSurface(BluetoothDeviceController.bluetoothSummarySurfaceToken)
        controller.releaseTransientState()
        // The level is not taken off screen by the close: it is the same
        // in-memory reading the reopened panel would draw a moment later.
        #expect(controller.batteryLevels[key]?.left == 85, "The close keeps the level it just drew")
        #expect(controller.cachedBatteryLevels.count == 1)
        #expect(controller.isBatteryLevelsRequested, "The skipped disappear hook left the claim set")

        controller.holdVisibleSurface(BluetoothDeviceController.bluetoothSummarySurfaceToken)
        controller.requestBatteryLevels("summary")
        #expect(controller.batteryLevels[key]?.left == 85, "The reopen has nothing to wait for")
        #expect(controller.hasCompletedBatteryRead)
        controller.deactivate()
        controller.releaseActivation("settings")
    }

    /// CoreBluetooth reports `.unknown` while it starts, which maps to
    /// `.initializing`. That is a transient report, not a radio that went
    /// away: tearing the restored level down there is what blanked the first
    /// second of every reopen.
    @Test func anInitializingRadioReportDoesNotClearTheRestoredLevel() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let clock = BluetoothBatteryTestClock()
        let stateMonitor = BluetoothBatteryStateMonitorStub()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            stateMonitor: stateMonitor,
            clock: clock
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { controller.batteryLevels.count == 1 }

        controller.releaseBatteryLevels("summary")
        controller.releaseTransientState()
        controller.activate()
        controller.requestBatteryLevels("summary")
        #expect(controller.batteryLevels.count == 1)

        stateMonitor.onStateChange?(stateMonitor.authorization, .unknown)
        #expect(controller.availability == .initializing)
        #expect(controller.batteryLevels.count == 1, "An initializing radio keeps the rows and their level")
        #expect(controller.hasCompletedBatteryRead)
        controller.deactivate()
    }

    /// The panel draws its cached device rows and their levels in one paint: the
    /// level a row carries is the last read until a fresh one lands.
    @Test func theLastReadStaysDrawableWhileItsRowsStandIn() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { controller.batteryLevels.count == 1 }
        controller.releaseBatteryLevels("summary")

        // The reading stays in memory and on screen: the rows are about to be
        // redrawn, so blanking them would make every reopen wait on a read.
        #expect(controller.batteryLevels.isEmpty == false)
        #expect(controller.displayableBatteryLevels[key]?.left == 85)

        clock.advance(by: BluetoothDeviceController.defaultBatteryLevelCacheLifetime + 60)
        #expect(controller.displayableBatteryLevels.isEmpty, "A level past the bound is not drawn")
        controller.deactivate()
    }

    /// A radio known to be unreachable corroborates nothing, so the remembered
    /// level is withdrawn from what a surface may draw.
    @Test func anUnreachableRadioWithdrawsTheCachedLevel() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let stateMonitor = BluetoothBatteryStateMonitorStub()
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            stateMonitor: stateMonitor,
            clock: clock
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { controller.batteryLevels.count == 1 }
        controller.releaseBatteryLevels("summary")
        #expect(!controller.displayableBatteryLevels.isEmpty)

        stateMonitor.onStateChange?(stateMonitor.authorization, .poweredOff)
        #expect(controller.displayableBatteryLevels.isEmpty, "A radio that went away corroborates nothing")
        controller.deactivate()
    }

    /// A read that could not be performed is reported, not papered over with the
    /// remembered level.
    @Test func aFailedReadWithdrawsTheCachedLevel() async {
        let batteryReader = BluetoothBatteryReaderStub(result: nil)
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { controller.batteryLevelsReadFailed }
        #expect(controller.displayableBatteryLevels.isEmpty)
        controller.deactivate()
    }

    /// Half an hour is the whole point of the bound: past it the level could be
    /// from another state of use, so the row waits for the fresh read instead.
    @Test func cacheOlderThanTheWindowIsNotPainted() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { controller.batteryLevels.count == 1 }
        controller.releaseBatteryLevels("summary")
        controller.releaseTransientState()

        clock.advance(by: BluetoothDeviceController.defaultBatteryLevelCacheLifetime + 60)
        controller.activate()
        controller.requestBatteryLevels("summary")
        // The stale reading is not drawable; the fresh read replaces it.
        #expect(controller.displayableBatteryLevels.isEmpty)
        #expect(controller.cachedBatteryLevels.count == 1)
        await waitUntil { controller.batteryLevelsUpdatedAt == clock.now }
        #expect(controller.displayableBatteryLevels[key]?.left == 85)
    }

    /// A radio that went off is not a state a cached level can corroborate, so
    /// nothing is painted — but the level itself is kept: activation churn
    /// resolves through these states on every reopen, and dropping the cache
    /// there is what left the rows empty.
    @Test func radioPoweringOffDoesNotPaintTheCache() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let stateMonitor = BluetoothBatteryStateMonitorStub()
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            stateMonitor: stateMonitor,
            clock: clock
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { controller.batteryLevels.count == 1 }
        controller.releaseBatteryLevels("summary")

        stateMonitor.onStateChange?(stateMonitor.authorization, .poweredOff)
        #expect(controller.cachedBatteryLevels.count == 1)

        controller.requestBatteryLevels("summary")
        #expect(controller.batteryLevels.isEmpty, "A cached level is not painted for an unreachable radio")
        controller.deactivate()
    }

    /// A failed read proves the cache is not what the system reports now.
    @Test func failedReadDropsTheCache() async {
        let batteryReader = BlockingBluetoothBatteryReader()
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        controller.activate()
        await waitUntil { controller.hasLoadedDevices && controller.devices.count == 1 }
        controller.requestBatteryLevels("summary")
        await waitUntil { batteryReader.readCount >= 1 }
        batteryReader.finish(with: makeLevels())
        await waitUntil { controller.batteryLevels.count == 1 }
        controller.releaseBatteryLevels("summary")

        // Past the reopen window, so the repaint comes with a fresh read that fails.
        clock.advance(by: BluetoothDeviceController.defaultBatteryReadThrottle + 1)
        controller.requestBatteryLevels("summary")
        #expect(controller.batteryLevels.count == 1, "The cached level paints at once")
        batteryReader.finish(with: nil)
        await waitUntil { controller.batteryLevelsReadFailed }
        controller.releaseBatteryLevels("summary")

        controller.requestBatteryLevels("summary")
        #expect(controller.batteryLevels.isEmpty)
        controller.deactivate()
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<1_000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("Timed out waiting for Bluetooth battery cache state")
    }
}

/// A panel reopened moments after a read already shows what the system would
/// report; these pin when that read is skipped and when it is not.
@MainActor
struct BluetoothBatteryReadThrottleTests {
    private let address = "AC:90:85:C2:9C:1F"
    private var key: String { BluetoothBatteryReader.normalizedAddress(address) }
    private var connectedDevice: BluetoothDevice {
        BluetoothDevice(id: address, name: "AirPods Pro", kind: .audio, isConnected: true)
    }

    private func makeController(
        batteryReader: any BluetoothBatteryReading,
        deviceReader: BluetoothPairedDeviceReaderStub,
        clock: BluetoothBatteryTestClock
    ) -> BluetoothDeviceController {
        BluetoothDeviceController(
            worker: deviceReader,
            stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: batteryReader,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter(),
            now: { clock.now }
        )
    }

    private func makeLevels() -> [String: BluetoothBatteryLevel] {
        [
            key: BluetoothBatteryLevel(
                deviceAddress: address, main: nil, left: 85, right: 80, caseLevel: 70
            )
        ]
    }

    /// A claim is only meaningful for a device list that has loaded: the read it
    /// starts is filtered against the rows the panel draws.
    private func activateAndLoadDevices(
        _ controller: BluetoothDeviceController,
        connected: Int = 1
    ) async {
        controller.activate()
        await waitUntil {
            controller.hasLoadedDevices && controller.devices.filter(\.isConnected).count == connected
        }
    }

    private func open(
        _ controller: BluetoothDeviceController,
        claim: String = "summary"
    ) {
        controller.holdVisibleSurface(BluetoothDeviceController.bluetoothSummarySurfaceToken)
        controller.requestBatteryLevels(claim)
    }

    private func close(_ controller: BluetoothDeviceController, claim: String = "summary") {
        controller.releaseBatteryLevels(claim)
        controller.releaseVisibleSurface(BluetoothDeviceController.bluetoothSummarySurfaceToken)
        controller.releaseTransientState()
    }

    /// Open, close, reopen five seconds later: the second open paints the level
    /// the first read just produced instead of asking for it again.
    @Test func aReopenRightAfterAReadDoesNotReadAgain() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        await activateAndLoadDevices(controller)
        open(controller)
        await waitUntil { controller.batteryLevels.count == 1 }
        #expect(batteryReader.readCount == 1)

        close(controller)
        clock.advance(by: 5)
        controller.activate()
        open(controller)
        #expect(controller.batteryLevels.count == 1, "The reopen draws the level just read")
        #expect(batteryReader.readCount == 1, "…and does not read it again")

        // Past the window, the next reopen reads on its own.
        close(controller)
        clock.advance(by: BluetoothDeviceController.defaultBatteryReadThrottle)
        controller.activate()
        open(controller)
        await waitUntil { batteryReader.readCount == 2 }
        controller.deactivate()
    }

    /// A device that joined since the last read is something that read cannot
    /// vouch for, however recent it is.
    @Test func aDeviceThatJoinedIsReadEvenInsideTheWindow() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let clock = BluetoothBatteryTestClock()
        let deviceReader = BluetoothPairedDeviceReaderStub(result: .success([connectedDevice]))
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: deviceReader,
            clock: clock
        )

        await activateAndLoadDevices(controller)
        open(controller)
        await waitUntil { controller.batteryLevels.count == 1 }
        #expect(batteryReader.readCount == 1)

        let second = BluetoothDevice(
            id: "{{MAC_1v3gojtz}}", name: "AirPods Max", kind: .audio, isConnected: true
        )
        deviceReader.result = .success([connectedDevice, second])
        controller.refresh()
        await waitUntil { batteryReader.readCount == 2 }
        controller.deactivate()
    }

    /// The refresh button is never answered with the window.
    @Test func aUserRefreshIsNeverThrottled() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        await activateAndLoadDevices(controller)
        open(controller)
        await waitUntil { controller.batteryLevels.count == 1 }
        #expect(batteryReader.readCount == 1)

        controller.refreshFromUser()
        await waitUntil { batteryReader.readCount == 2 }
        controller.deactivate()
    }

    /// A background read runs with no summary surface, so it never asks the
    /// second source for charging state; the panel that needs it still reads.
    @Test func aBackgroundReadWithoutThePanelStillLetsThePanelRead() async {
        let batteryReader = BluetoothBatteryReaderStub(result: makeLevels())
        let clock = BluetoothBatteryTestClock()
        let controller = makeController(
            batteryReader: batteryReader,
            deviceReader: BluetoothPairedDeviceReaderStub(result: .success([connectedDevice])),
            clock: clock
        )

        await activateAndLoadDevices(controller)
        controller.requestBackgroundBatteryLevels("background")
        await waitUntil { controller.batteryLevels.count == 1 }
        #expect(batteryReader.readCount == 1)

        controller.holdVisibleSurface(BluetoothDeviceController.bluetoothSummarySurfaceToken)
        controller.requestBatteryLevels("summary")
        await waitUntil { batteryReader.readCount == 2 }
        #expect(controller.batteryLevels[key]?.left == 85)
        controller.deactivate()
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<1_000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("Timed out waiting for the Bluetooth battery read throttle")
    }
}

private final class BluetoothBatteryTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date()

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    func advance(by interval: TimeInterval) {
        lock.lock()
        date += interval
        lock.unlock()
    }
}

private final class BluetoothPairedDeviceReaderStub: BluetoothPairedDeviceReading {
    var result: BluetoothWorkerResult
    private(set) var readCount = 0

    init(result: BluetoothWorkerResult) {
        self.result = result
    }

    func read(completion: @escaping @Sendable (BluetoothWorkerResult) -> Void) {
        readCount += 1
        completion(result)
    }
}

private final class BluetoothBatteryReaderStub: BluetoothBatteryReading {
    var result: [String: BluetoothBatteryLevel]?
    private(set) var readCount = 0

    init(result: [String: BluetoothBatteryLevel]?) {
        self.result = result
    }

    func read(completion: @escaping @Sendable ([String: BluetoothBatteryLevel]?) -> Void) {
        readCount += 1
        completion(result)
    }
}

private final class BlockingBluetoothBatteryReader: BluetoothBatteryReading {
    private(set) var readCount = 0
    private(set) var completion: (@Sendable ([String: BluetoothBatteryLevel]?) -> Void)?

    func read(completion: @escaping @Sendable ([String: BluetoothBatteryLevel]?) -> Void) {
        readCount += 1
        self.completion = completion
    }

    func finish(with levels: [String: BluetoothBatteryLevel]?) {
        completion?(levels)
    }
}

private final class BluetoothAccessoryBatteryReaderStub: BluetoothAccessoryBatteryReading {
    func read(completion: @escaping @Sendable ([BluetoothAccessoryBatteryLevel]?) -> Void) {
        completion([BluetoothAccessoryBatteryLevel(
            identifier: "airpods", name: "AirPods", vendorID: nil, productID: nil,
            part: nil, percentage: 90
        )])
    }
}

private final class CountingAccessoryBatteryReaderStub: BluetoothAccessoryBatteryReading {
    private(set) var readCount = 0

    func read(completion: @escaping @Sendable ([BluetoothAccessoryBatteryLevel]?) -> Void) {
        readCount += 1
        completion([])
    }
}

@MainActor
private final class BluetoothBatteryStateMonitorStub: BluetoothStateMonitoring {
    var onStateChange: ((BluetoothAuthorizationStatus, BluetoothManagerState) -> Void)?
    let authorization: BluetoothAuthorizationStatus = .allowed

    func start() {
        onStateChange?(authorization, .poweredOn)
    }

    func stop() {}
}

/// The summary row and the detail page both need battery levels, and SwiftUI
/// may run their hooks in either order. A claim count makes the outcome the
/// same either way; the boolean it replaced let the last writer win, which
/// left the detail page showing "Unavailable" for every device.
@MainActor
struct BluetoothBatteryLevelClaimTests {
    private func makeController() -> (BluetoothDeviceController, BluetoothBatteryReaderStub) {
        let batteryReader = BluetoothBatteryReaderStub(result: [
            BluetoothBatteryReader.normalizedAddress("AC:90:85:C2:9C:1F"): BluetoothBatteryLevel(
                deviceAddress: "AC:90:85:C2:9C:1F", main: nil, left: 85, right: 80, caseLevel: 70)
        ])
        let controller = BluetoothDeviceController(
            worker: BluetoothPairedDeviceReaderStub(result: .success([
                BluetoothDevice(id: "AC:90:85:C2:9C:1F", name: "AirPods Pro", kind: .audio, isConnected: true)
            ])),
            stateMonitor: BluetoothBatteryStateMonitorStub(),
            batteryReader: batteryReader,
            notificationCenter: NotificationCenter(),
            workspaceNotificationCenter: NotificationCenter()
        )
        return (controller, batteryReader)
    }

    /// Incoming appears first, then the outgoing releases: the claim must hold.
    @Test func detailClaimSurvivesTheSummaryReleasingAfterwards() {
        let (controller, _) = makeController()
        controller.activate()

        controller.requestBatteryLevels("summary")
        controller.requestBatteryLevels("detail")
        controller.releaseBatteryLevels("summary")

        #expect(controller.isBatteryLevelsRequested)
        controller.deactivate()
    }

    /// The outgoing releases first, then the incoming claims: same outcome.
    @Test func detailClaimSurvivesTheSummaryReleasingFirst() {
        let (controller, _) = makeController()
        controller.activate()

        controller.requestBatteryLevels("summary")
        controller.releaseBatteryLevels("summary")
        controller.requestBatteryLevels("detail")

        #expect(controller.isBatteryLevelsRequested)
        controller.deactivate()
    }

    /// Two summary appearances (returning from the detail page) must not leak
    /// a claim that outlives the view.
    @Test func repeatedClaimsReleaseOnTheSingleOwner() {
        let (controller, _) = makeController()
        controller.activate()

        controller.requestBatteryLevels("summary")
        controller.requestBatteryLevels("summary")
        controller.releaseBatteryLevels("summary")

        #expect(controller.isBatteryLevelsRequested == false)
        controller.deactivate()
    }

    /// Closing the popover drops every outstanding claim.
    @Test func deactivatingReleasesEveryClaim() {
        let (controller, _) = makeController()
        controller.activate()
        controller.requestBatteryLevels("summary")
        controller.requestBatteryLevels("detail")

        controller.deactivate()

        #expect(controller.isBatteryLevelsRequested == false)
    }
}
