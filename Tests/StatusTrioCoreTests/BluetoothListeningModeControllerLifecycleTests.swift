import CoreAudio
import Combine
import Foundation
import XCTest

@testable import StatusTrioCore

/// A discovery source that returns canned endpoints and counts how often it was
/// asked, so the tests can pin the plan's "one discovery per refresh, never on a
/// timer" guarantee without touching CoreAudio.
private final class FakeEndpointProvider: CoreAudioBluetoothEndpointProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _callCount = 0
    let endpoints: [BluetoothListeningModeEndpoint]

    init(endpoints: [BluetoothListeningModeEndpoint]) {
        self.endpoints = endpoints
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _callCount
    }

    func discoverEndpoints(using hal: BluetoothListeningModeHAL) -> [BluetoothListeningModeEndpoint] {
        lock.lock()
        _callCount += 1
        lock.unlock()
        return endpoints
    }
}

/// Discovers endpoints dynamically through `hal.capability(for:)`, mirroring
/// `CoreAudioBluetoothListeningModeEndpointProvider` so tests exercise the live
/// `lstm`/`lsms` snapshot behavior across mode changes and refreshes.
private final class LiveHALEndpointProvider: CoreAudioBluetoothEndpointProviding, @unchecked Sendable {
    struct Entry: Sendable {
        let deviceID: AudioDeviceID
        let address: String?
        let isDefault: Bool
    }

    let entries: [Entry]

    init(entries: [Entry]) {
        self.entries = entries
    }

    func discoverEndpoints(using hal: BluetoothListeningModeHAL) -> [BluetoothListeningModeEndpoint] {
        entries.compactMap { entry in
            guard let capability = hal.capability(for: entry.deviceID) else { return nil }
            return BluetoothListeningModeEndpoint(
                audioDeviceID: entry.deviceID,
                capability: capability,
                isDefaultOutput: entry.isDefault,
                bluetoothAddress: entry.address
            )
        }
    }
}

/// Routes per-device HAL reads/writes to separate scripted backends so multi-device
/// isolation tests can verify that one device's state never leaks to another.
private final class MultiDeviceListeningModeBackend: BluetoothListeningModePropertyReading, @unchecked Sendable {
    private let backends: [AudioDeviceID: FakeListeningModeBackend]

    init(_ backends: [AudioDeviceID: FakeListeningModeBackend]) {
        self.backends = backends
    }

    func hasProperty(_ deviceID: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> Bool {
        backends[deviceID]?.hasProperty(deviceID, selector) ?? false
    }

    func dataSize(_ deviceID: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        backends[deviceID]?.dataSize(deviceID, selector)
    }

    func readUInt32(_ deviceID: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        backends[deviceID]?.readUInt32(deviceID, selector)
    }

    func isSettable(_ deviceID: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> Bool {
        backends[deviceID]?.isSettable(deviceID, selector) ?? false
    }

    func writeUInt32(
        _ deviceID: AudioDeviceID,
        _ selector: AudioObjectPropertySelector,
        _ value: UInt32
    ) -> OSStatus {
        backends[deviceID]?.writeUInt32(deviceID, selector, value) ?? kAudioHardwareBadObjectError
    }
}

/// The lifecycle the row depends on: resolution only for connected AirPods, a
/// write that publishes an in-flight state and reconciles it against the
/// read-back, a failure that rolls back to what the device actually reports,
/// cancellation when the device goes away, and no residual work once the panel
/// closes. The write side reuses the same scripted backend the HAL suite proves,
/// so the controller is tested against the real confirm/unconfirm/fail outcomes
/// rather than a mock of them.
@MainActor
final class BluetoothListeningModeControllerLifecycleTests: XCTestCase {
    private let deviceAddress = "AA:BB:CC:DD:EE:FF"
    private var key: String { BluetoothBatteryReader.normalizedAddress(deviceAddress) }
    private let endpointID: AudioDeviceID = 42

    // MARK: - Fixtures

    private func device(connected: Bool = true, airPods: Bool = true) -> BluetoothDevice {
        BluetoothDevice(
            id: deviceAddress,
            name: airPods ? "AirPods Pro" : "Plain Buds",
            kind: .audio,
            isConnected: connected
        )
    }

    private func capability(
        modes: [BluetoothListeningMode] = [.noiseCancellation, .transparency, .adaptive],
        current: BluetoothListeningMode? = .noiseCancellation,
        canSet: Bool = true
    ) -> BluetoothListeningModeCapability {
        BluetoothListeningModeCapability(
            audioDeviceID: endpointID,
            availableModes: modes,
            currentMode: current,
            canSet: canSet
        )
    }

    private func endpoint(
        address: String? = "aa:bb:cc:dd:ee:ff",
        isDefault: Bool = true,
        capability: BluetoothListeningModeCapability? = nil
    ) -> BluetoothListeningModeEndpoint {
        BluetoothListeningModeEndpoint(
            audioDeviceID: endpointID,
            capability: capability ?? self.capability(),
            isDefaultOutput: isDefault,
            bluetoothAddress: address
        )
    }

    /// A controller whose HAL writes through a scripted backend and settles the
    /// read-back instantly. Failure tests subscribe to both transient states, so
    /// the test-only linger can clear immediately after `.failed` is delivered.
    private func makeController(
        endpoints: [BluetoothListeningModeEndpoint],
        backend: FakeListeningModeBackend = FakeListeningModeBackend(),
        listenerBackend: FakeListeningModeListenerBackend = FakeListeningModeListenerBackend(),
        attempts: Int = 16
    ) -> (BluetoothListeningModeController, FakeEndpointProvider, FakeListeningModeListenerBackend) {
        let hal = BluetoothListeningModeHAL(
            backend: backend,
            sleeper: ImmediateListeningModeSleeper(),
            retryAttempts: attempts,
            retryDelay: .milliseconds(1)
        )
        let provider = FakeEndpointProvider(endpoints: endpoints)
        let controller = BluetoothListeningModeController(
            hal: hal,
            endpointProvider: provider,
            listenerBackend: listenerBackend,
            failureClearDelay: .milliseconds(1)
        )
        return (controller, provider, listenerBackend)
    }

    /// Polls the main actor until `condition` holds, so a spawned write task gets a
    /// chance to run and publish before the assertion. Fails if it never settles.
    ///
    /// The deadline is generous because the write it waits for runs on a spawned
    /// task: locally all of these settle in about a quarter of a second together,
    /// and a `macos-26` runner has taken several seconds for the same work. It is
    /// only a bound on a genuinely stuck write; what a state can be *seen* in is
    /// the linger above, not this.
    private func waitUntil(
        timeout: Duration = .seconds(5),
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("condition was not met within \(timeout)")
    }

    // MARK: - Resolution

    func testRefreshPublishesPresentationForResolvedEndpoint() {
        let (controller, _, _) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device()])

        let presentation = controller.presentations[key]
        XCTAssertEqual(presentation?.availableModes, [.noiseCancellation, .transparency, .adaptive])
        XCTAssertEqual(presentation?.selectedMode, .noiseCancellation, "the current mode highlights")
        XCTAssertEqual(presentation?.actionState, .idle)
    }

    func testRefreshIgnoresDisconnectedAndNonAirPods() {
        let (controller, provider, _) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device(connected: false), device(airPods: false)])

        XCTAssertTrue(controller.presentations.isEmpty, "nothing to control")
        XCTAssertEqual(provider.callCount, 0, "discovery runs only when there is an eligible device")
    }

    func testRefreshUsesConservativeFallbackWhenEndpointCarriesNoAddress() {
        // §6's accepted fallback path end-to-end: a single connected AirPods, a single
        // controllable endpoint that is the default output, no address evidence.
        let (controller, _, _) = makeController(endpoints: [endpoint(address: nil, isDefault: true)])
        controller.refresh(devices: [device()])
        XCTAssertNotNil(controller.presentations[key])
    }

    func testRefreshSkipsAmbiguousIdentityAndPublishesNothing() {
        // Two connected AirPods sharing no address evidence is ambiguous, so neither
        // resolves and no button appears — the safe outcome.
        let (controller, _, _) = makeController(endpoints: [endpoint(address: nil, isDefault: true)])
        let other = BluetoothDevice(
            id: "11:22:33:44:55:66",
            name: "Other AirPods",
            kind: .audio,
            isConnected: true
        )
        controller.refresh(devices: [device(), other])
        XCTAssertTrue(controller.presentations.isEmpty, "ambiguous identity fails closed")
    }

    func testRefreshDropsPresentationWhenDeviceGoesAway() async {
        let (controller, _, _) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device()])
        XCTAssertNotNil(controller.presentations[key])

        controller.refresh(devices: [])
        XCTAssertTrue(controller.presentations.isEmpty)

        // The dropped address has no lingering presentation the next refresh could
        // accidentally resurrect from an old write's late completion.
        await waitUntil { controller.presentations.isEmpty }
    }

    // MARK: - Write: confirmed

    func testSetModePublishesChangingThenConfirms() async {
        // A scriptless backend stores the write, so the read-back settles on the target
        // and the controller reports it confirmed.
        let backend = FakeListeningModeBackend()
        backend.lstm.value = 2 // NC
        let (controller, _, _) = makeController(endpoints: [endpoint()], backend: backend)
        controller.refresh(devices: [device()])

        controller.setMode(.transparency, for: device())
        XCTAssertEqual(controller.presentations[key]?.actionState, .changing(to: .transparency))
        XCTAssertEqual(
            controller.presentations[key]?.selectedMode,
            .noiseCancellation,
            "the last confirmed selection stays visible while switching"
        )

        await waitUntil { controller.presentations[key]?.actionState == .idle }
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .transparency)
        XCTAssertEqual(backend.writeCount, 1)
    }

    func testExplicitOffRowWritesAndRemainsSelected() async {
        let backend = FakeListeningModeBackend()
        let cap = capability(modes: [.off, .noiseCancellation, .transparency, .adaptive])
        let (controller, _, _) = makeController(endpoints: [endpoint(capability: cap)], backend: backend)
        controller.refresh(devices: [device()])
        XCTAssertTrue(controller.presentations[key]!.availableModes.contains(.off))
        controller.setMode(.off, for: device())
        await waitUntil { controller.presentations[key]?.actionState == .idle }
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .off)
        XCTAssertEqual(backend.lstm.value, BluetoothListeningMode.off.rawValue)
        XCTAssertEqual(backend.writeCount, 1)
        controller.setMode(.off, for: device())
        XCTAssertEqual(backend.writeCount, 1, "Selecting Off again is a no-op")
    }

    func testReTapCannotBypassUnavailableOffMode() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = 3
        let cap = capability(current: .transparency)
        let (controller, _, _) = makeController(endpoints: [endpoint(capability: cap)], backend: backend)
        controller.refresh(devices: [device()])
        controller.setMode(.transparency, for: device())
        controller.setMode(.off, for: device())
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .transparency)
        XCTAssertEqual(controller.presentations[key]?.actionState, .idle)
        XCTAssertEqual(backend.writeCount, 0)
    }

    // MARK: - Observed Off capability persistence (#475)

    private func makeLiveHALController(
        backend: any BluetoothListeningModePropertyReading,
        entries: [LiveHALEndpointProvider.Entry]? = nil,
        listenerBackend: FakeListeningModeListenerBackend = FakeListeningModeListenerBackend(),
        connectionObservationProvider: (() -> BluetoothConnectionObservationSnapshot?)? = nil,
        attempts: Int = 16
    ) -> (BluetoothListeningModeController, FakeListeningModeListenerBackend) {
        let hal = BluetoothListeningModeHAL(
            backend: backend,
            sleeper: ImmediateListeningModeSleeper(),
            retryAttempts: attempts,
            retryDelay: .milliseconds(1)
        )
        let resolvedEntries = entries ?? [
            LiveHALEndpointProvider.Entry(
                deviceID: endpointID,
                address: deviceAddress.lowercased(),
                isDefault: true
            )
        ]
        let controller = BluetoothListeningModeController(
            hal: hal,
            endpointProvider: LiveHALEndpointProvider(entries: resolvedEntries),
            listenerBackend: listenerBackend,
            failureClearDelay: .milliseconds(1)
        )
        if let connectionObservationProvider {
            controller.setConnectionObservationProvider(connectionObservationProvider)
        }
        return (controller, listenerBackend)
    }

    func testObservedOffRemainsAvailableAfterSwitchingAndRefreshing() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = BluetoothListeningMode.off.rawValue
        backend.lsms.value = 0b111
        let observation = BluetoothConnectionObservationSnapshot(
            generation: 1,
            interruptionEpoch: 0,
            isActive: true
        )
        let (controller, _) = makeLiveHALController(
            backend: backend,
            connectionObservationProvider: { observation }
        )

        controller.refresh(devices: [device()])
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.off, .noiseCancellation, .transparency, .adaptive]
        )
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .off)

        // Switch Off -> NC -> Transparency -> Adaptive -> Off, refreshing and even
        // closing/reopening the panel in between so HAL re-reads live `lstm`/`lsms`.
        for mode in [BluetoothListeningMode.noiseCancellation, .transparency, .adaptive] {
            controller.setMode(mode, for: device())
            await waitUntil { controller.presentations[self.key]?.actionState == .idle }
            XCTAssertEqual(controller.presentations[key]?.selectedMode, mode)

            controller.refresh(devices: [device()])
            XCTAssertEqual(
                controller.presentations[key]?.availableModes,
                [.off, .noiseCancellation, .transparency, .adaptive],
                "Off must remain selectable after switching to \(mode) and refreshing"
            )
            XCTAssertEqual(controller.presentations[key]?.selectedMode, mode)
        }

        // Closing and reopening the panel while still connected keeps Off available.
        controller.stop()
        controller.refresh(devices: [device()])
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.off, .noiseCancellation, .transparency, .adaptive]
        )
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .adaptive)

        controller.setMode(.off, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .off)
        XCTAssertEqual(backend.lstm.value, BluetoothListeningMode.off.rawValue)
    }

    func testExternalChangeToOffAddsOffAndKeepsItAvailableAcrossRefreshes() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = BluetoothListeningMode.noiseCancellation.rawValue
        backend.lsms.value = 0b111
        let (controller, listener) = makeLiveHALController(backend: backend)

        controller.refresh(devices: [device()])
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive],
            "Off is not fabricated before the device reports it"
        )

        // User switches to Off via stem or Control Center.
        backend.lstm.value = BluetoothListeningMode.off.rawValue
        listener.trigger(deviceID: endpointID)
        await waitUntil { self.controllerHasMode(controller, mode: .off) }
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.off, .noiseCancellation, .transparency, .adaptive]
        )

        // Switching to Transparency and refreshing preserves the observed Off option.
        controller.setMode(.transparency, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }
        controller.refresh(devices: [device()])
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.off, .noiseCancellation, .transparency, .adaptive]
        )
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .transparency)
    }

    func testUnconfirmedOffWriteDropsStaleOffCapability() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = BluetoothListeningMode.off.rawValue
        backend.lsms.value = 0b111
        let (controller, _) = makeLiveHALController(backend: backend, attempts: 3)

        controller.refresh(devices: [device()])
        controller.setMode(.noiseCancellation, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }
        controller.refresh(devices: [device()])
        XCTAssertTrue(controller.presentations[key]!.availableModes.contains(.off))

        // Simulate macOS Off Listening Mode being turned off in System Settings:
        // setter returns noErr, but CoreAudio keeps lstm on Noise Cancellation.
        backend.lstmReadScript = [
            BluetoothListeningMode.noiseCancellation.rawValue,
            BluetoothListeningMode.noiseCancellation.rawValue,
            BluetoothListeningMode.noiseCancellation.rawValue
        ]
        controller.setMode(.off, for: device())
        await waitUntil {
            controller.presentations[self.key]?.actionState == .idle
                && !(controller.presentations[self.key]?.availableModes.contains(.off) ?? true)
        }
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive]
        )
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .noiseCancellation)

        // A subsequent refresh does not re-add the rejected Off button.
        backend.lstmReadScript = nil
        backend.lstm.value = BluetoothListeningMode.noiseCancellation.rawValue
        controller.refresh(devices: [device()])
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive]
        )
    }

    func testFailedOffWriteDropsStaleOffCapability() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = BluetoothListeningMode.off.rawValue
        backend.lsms.value = 0b111
        let (controller, _) = makeLiveHALController(backend: backend)

        controller.refresh(devices: [device()])
        controller.setMode(.noiseCancellation, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }

        backend.writeStatus = kAudioHardwareBadObjectError
        controller.setMode(.off, for: device())
        await waitUntil {
            controller.presentations[self.key]?.actionState == .idle
                && !(controller.presentations[self.key]?.availableModes.contains(.off) ?? true)
        }
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive]
        )
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .noiseCancellation)

        backend.writeStatus = noErr
        controller.refresh(devices: [device()])
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive]
        )
    }

    func testDisconnectClearsObservedOffCapability() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = BluetoothListeningMode.off.rawValue
        backend.lsms.value = 0b111
        let (controller, _) = makeLiveHALController(backend: backend)

        controller.refresh(devices: [device()])
        controller.setMode(.noiseCancellation, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }

        // Disconnect clears cached Off observation.
        controller.refresh(devices: [])
        XCTAssertTrue(controller.presentations.isEmpty)

        // Reconnecting while in Noise Cancellation does not carry over stale Off state.
        controller.refresh(devices: [device()])
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive]
        )
    }

    func testStopReopenDropsOffCacheWithoutContinuousConnectionObservation() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = BluetoothListeningMode.off.rawValue
        backend.lsms.value = 0b111
        let (controller, _) = makeLiveHALController(backend: backend)

        controller.refresh(devices: [device()])
        controller.setMode(.noiseCancellation, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }
        controller.stop()
        controller.refresh(devices: [device()])

        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive]
        )
    }

    func testStopReopenDropsOffCacheWhenConnectionGenerationChanges() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = BluetoothListeningMode.off.rawValue
        backend.lsms.value = 0b111
        var observation = BluetoothConnectionObservationSnapshot(
            generation: 1,
            interruptionEpoch: 0,
            isActive: true
        )
        let (controller, _) = makeLiveHALController(
            backend: backend,
            connectionObservationProvider: { observation }
        )

        controller.refresh(devices: [device()])
        controller.setMode(.noiseCancellation, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }
        controller.stop()
        observation = BluetoothConnectionObservationSnapshot(
            generation: 2,
            interruptionEpoch: 0,
            isActive: true
        )
        controller.refresh(devices: [device()])

        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive]
        )
    }

    func testPreviewRefreshDropsOffCacheWhenAirPodsDisconnect() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = BluetoothListeningMode.off.rawValue
        backend.lsms.value = 0b111
        let (controller, _) = makeLiveHALController(backend: backend)

        controller.refresh(devices: [device()])
        controller.setMode(.noiseCancellation, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }

        controller.previewMode = true
        controller.refresh(devices: [])
        controller.previewMode = false
        controller.refresh(devices: [device()])

        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive]
        )
    }

    func testObservedOffCapabilityDoesNotLeakAcrossDifferentDevices() async {
        let secondAddress = "11:22:33:44:55:66"
        let secondKey = BluetoothBatteryReader.normalizedAddress(secondAddress)
        let secondEndpointID: AudioDeviceID = 43
        let secondDevice = BluetoothDevice(
            id: secondAddress,
            name: "AirPods Pro Other",
            kind: .audio,
            isConnected: true
        )

        let backendA = FakeListeningModeBackend()
        backendA.lstm.value = BluetoothListeningMode.off.rawValue
        backendA.lsms.value = 0b111

        let backendB = FakeListeningModeBackend()
        backendB.lstm.value = BluetoothListeningMode.noiseCancellation.rawValue
        backendB.lsms.value = 0b111

        let multiBackend = MultiDeviceListeningModeBackend([
            endpointID: backendA,
            secondEndpointID: backendB
        ])
        let (controller, _) = makeLiveHALController(
            backend: multiBackend,
            entries: [
                .init(deviceID: endpointID, address: deviceAddress.lowercased(), isDefault: true),
                .init(deviceID: secondEndpointID, address: secondAddress.lowercased(), isDefault: false)
            ]
        )

        controller.refresh(devices: [device(), secondDevice])
        controller.setMode(.noiseCancellation, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }

        controller.refresh(devices: [device(), secondDevice])
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.off, .noiseCancellation, .transparency, .adaptive]
        )
        XCTAssertEqual(
            controller.presentations[secondKey]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive],
            "device B must not inherit device A's observed Off capability"
        )
    }

    func testShutdownClearsObservedOffCapability() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = BluetoothListeningMode.off.rawValue
        backend.lsms.value = 0b111
        let (controller, _) = makeLiveHALController(backend: backend)

        controller.refresh(devices: [device()])
        controller.setMode(.noiseCancellation, for: device())
        await waitUntil { controller.presentations[self.key]?.actionState == .idle }

        controller.shutdown()
        controller.refresh(devices: [device()])
        XCTAssertEqual(
            controller.presentations[key]?.availableModes,
            [.noiseCancellation, .transparency, .adaptive]
        )
    }

    func testRepeatTapWhileChangingDoesNotStackAWrite() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = 2
        backend.lstmReadScript = [2, 2, 2] // never confirms, so the first write lingers
        let (controller, _, _) = makeController(
            endpoints: [endpoint()],
            backend: backend,
            attempts: 4
        )
        controller.refresh(devices: [device()])

        controller.setMode(.transparency, for: device())
        XCTAssertEqual(controller.presentations[key]?.actionState, .changing(to: .transparency))
        // A second tap on a different mode while one is in flight is ignored.
        controller.setMode(.adaptive, for: device())
        XCTAssertEqual(
            controller.presentations[key]?.actionState,
            .changing(to: .transparency),
            "the in-flight request is not replaced mid-write"
        )
    }

    // MARK: - Write: unconfirmed / failed rollback

    func testUnconfirmedWriteRollsBackToObservedMode() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = 2
        backend.lstmReadScript = [2, 2, 2] // the setter accepted it but the device stays on NC
        let (controller, _, _) = makeController(
            endpoints: [endpoint()],
            backend: backend,
            attempts: 3
        )
        controller.refresh(devices: [device()])

        let failurePublished = expectation(description: "the unconfirmed rollback presentation is delivered")
        let failureCleared = expectation(description: "the unconfirmed failure returns to idle")
        var deliveredFailure: BluetoothListeningModePresentation?
        var deliveredIdle: BluetoothListeningModePresentation?
        var hasSeenFailure = false
        var cancellables: Set<AnyCancellable> = []
        controller.$presentations
            .dropFirst()
            .sink { presentations in
                guard let presentation = presentations[self.key] else { return }
                if case .failed = presentation.actionState {
                    deliveredFailure = presentation
                    hasSeenFailure = true
                    failurePublished.fulfill()
                } else if hasSeenFailure, presentation.actionState == .idle {
                    deliveredIdle = presentation
                    failureCleared.fulfill()
                }
            }
            .store(in: &cancellables)

        controller.setMode(.transparency, for: device())
        await fulfillment(of: [failurePublished], timeout: 1)

        XCTAssertEqual(deliveredFailure?.selectedMode, .noiseCancellation, "rolls back to the observed mode")
        XCTAssertNotEqual(deliveredFailure?.selectedMode, .transparency, "never shows the mode that failed to land")
        XCTAssertTrue(isFailed(deliveredFailure?.actionState))

        // The failure then clears itself back to idle without changing the selection.
        await fulfillment(of: [failureCleared], timeout: 3)
        XCTAssertEqual(deliveredIdle?.selectedMode, .noiseCancellation)
        XCTAssertEqual(deliveredIdle?.actionState, .idle)
    }

    func testFailedWriteRollsBackThroughAReRead() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = 2
        backend.writeStatus = kAudioHardwareBadObjectError
        let (controller, _, _) = makeController(endpoints: [endpoint()], backend: backend)
        controller.refresh(devices: [device()])

        let failurePublished = expectation(description: "the failed rollback presentation is delivered")
        let failureCleared = expectation(description: "the failed presentation returns to idle")
        var deliveredFailure: BluetoothListeningModePresentation?
        var deliveredIdle: BluetoothListeningModePresentation?
        var hasSeenFailure = false
        var cancellables: Set<AnyCancellable> = []
        controller.$presentations
            .dropFirst()
            .sink { presentations in
                guard let presentation = presentations[self.key] else { return }
                if case .failed = presentation.actionState {
                    deliveredFailure = presentation
                    hasSeenFailure = true
                    failurePublished.fulfill()
                } else if hasSeenFailure, presentation.actionState == .idle {
                    deliveredIdle = presentation
                    failureCleared.fulfill()
                }
            }
            .store(in: &cancellables)

        controller.setMode(.transparency, for: device())
        await fulfillment(of: [failurePublished], timeout: 1)

        // Observe the emitted value rather than polling a 30 ms transient state.
        // The failed branch re-reads the live mode, which still reads NC.
        XCTAssertEqual(deliveredFailure?.selectedMode, .noiseCancellation)
        XCTAssertTrue(isFailed(deliveredFailure?.actionState))

        await fulfillment(of: [failureCleared], timeout: 3)
        XCTAssertEqual(deliveredIdle?.selectedMode, .noiseCancellation)
        XCTAssertEqual(deliveredIdle?.actionState, .idle)
    }

    // MARK: - Cancellation & teardown

    func testStopClearsSurfaceAndStopsPublishing() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = 2
        backend.lstmReadScript = [2, 2, 2]
        let (controller, _, _) = makeController(endpoints: [endpoint()], backend: backend, attempts: 8)
        controller.refresh(devices: [device()])
        controller.setMode(.transparency, for: device())

        controller.stop()
        XCTAssertTrue(controller.presentations.isEmpty)

        // A completion from the cancelled write cannot repopulate a cleared surface.
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(controller.presentations.isEmpty)
    }

    func testDroppedAddressRejectsLateCompletion() async {
        // Start a write that will finish unconfirmed, then drop the device so the
        // write's generation is invalidated; its late apply must not republish.
        let backend = FakeListeningModeBackend()
        backend.lstm.value = 2
        backend.lstmReadScript = [2, 2, 2]
        let (controller, _, _) = makeController(endpoints: [endpoint()], backend: backend, attempts: 8)
        controller.refresh(devices: [device()])
        controller.setMode(.transparency, for: device())

        controller.refresh(devices: []) // supersede the write's generation

        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertNil(controller.presentations[key], "a stale completion is discarded")
    }

    func testDropAndReconnectReplacesChangeToken() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = 2
        backend.lstmReadScript = [2, 2, 2]
        let (controller, _, _) = makeController(
            endpoints: [endpoint()],
            backend: backend,
            attempts: 8
        )
        controller.refresh(devices: [device()])
        controller.setMode(.transparency, for: device())
        let oldToken = controller.activeChangeTokenSnapshot(forAddress: deviceAddress)

        controller.refresh(devices: [])
        controller.refresh(devices: [device()])
        controller.setMode(.adaptive, for: device())
        let newToken = controller.activeChangeTokenSnapshot(forAddress: deviceAddress)

        XCTAssertNotNil(oldToken)
        XCTAssertNotNil(newToken)
        XCTAssertNotEqual(oldToken, newToken)
        controller.stop()
        XCTAssertEqual(controller.activeChangeTokenCount, 0)
    }

    func testCancelledFailureRetirementIsBoundedToCurrentOperations() async {
        let (controller, _, _) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device()])

        for _ in 0..<100 {
            controller.setMode(.transparency, for: device())
            controller.stop()
            controller.refresh(devices: [device()])
        }
        controller.stop()

        XCTAssertEqual(controller.activeChangeTokenCount, 0)
    }

    func testCurrentOperationRetainsOnlyOneTokenPerAddress() async {
        let (controller, _, _) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device()])

        controller.setMode(.transparency, for: device())

        XCTAssertEqual(controller.activeChangeTokenCount, 1)
        controller.stop()
        XCTAssertEqual(controller.activeChangeTokenCount, 0)
    }

    func testDiscoveryRunsOncePerRefreshNotOnATimer() async {
        let (controller, provider, _) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device()])
        XCTAssertEqual(provider.callCount, 1)

        // No background task re-reads it: left alone, the count never climbs.
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(provider.callCount, 1, "there is no polling")
    }

    // MARK: - External `lstm` change

    func testRefreshSubscribesListeningModeListenerPerEndpoint() {
        let (controller, _, listener) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device()])

        XCTAssertTrue(listener.hasRegistration(for: endpointID))
        XCTAssertEqual(listener.addCount, 1)
    }

    func testPreviewModeSubscribesNothing() {
        let (controller, _, listener) = makeController(endpoints: [endpoint()])
        controller.previewMode = true
        controller.refresh(devices: [device()])

        XCTAssertEqual(listener.addCount, 0, "preview has no real device to listen to")
        XCTAssertFalse(listener.hasRegistration(for: endpointID))
    }

    func testExternalChangeRepublishesSelectedMode() async {
        let backend = FakeListeningModeBackend()
        backend.lstm.value = 2 // NC at refresh time
        let (controller, _, listener) = makeController(endpoints: [endpoint()], backend: backend)
        controller.refresh(devices: [device()])
        XCTAssertEqual(controller.presentations[key]?.selectedMode, .noiseCancellation)

        // The stem (or Control Center) moves the device to Transparency. Our scripted
        // backend stores the value; `handleExternalChange` re-reads `lstm` on the
        // MainActor hop and settles the presentation on what the device reports.
        backend.lstm.value = 3
        listener.trigger(deviceID: endpointID)

        await waitUntil { self.controllerHasMode(controller, mode: .transparency) }
        XCTAssertEqual(controller.presentations[key]?.actionState, .idle)
    }

    func testExternalChangeIsIgnoredWhileOurWriteIsInFlight() async {
        // A "stalled" sleeper keeps the write's read-back parked in `await sleep`,
        // so the presentation stays `.changing(to:)` while we fire the external
        // signal. This proves `handleExternalChange` never overwrites an in-flight
        // write — if it did, the tap's spinner would disappear under the finger.
        //
        // Sequencing matters: `hal.setMode` shortcuts to `.confirmed` when the
        // device already reads the target, which would skip the parked await and
        // settle the presentation. We let the write task start first, then flip
        // the stored value; `writeUInt32` in the fake already moves `lstm.value`
        // to the target before `confirmWrite` parks, so the flip is a no-op for
        // the read-back — it only represents that "the device is now on the
        // target for reasons beyond our write", the case the guard must ignore.
        struct StalledSleeper: BluetoothListeningModeSleeping {
            func sleep(for duration: Duration) async {
                try? await Task.sleep(for: .seconds(60))
            }
        }

        let backend = FakeListeningModeBackend()
        backend.lstm.value = 2 // NC at refresh
        let listener = FakeListeningModeListenerBackend()
        let hal = BluetoothListeningModeHAL(
            backend: backend,
            sleeper: StalledSleeper(),
            retryAttempts: 4,
            retryDelay: .seconds(1)
        )
        let controller = BluetoothListeningModeController(
            hal: hal,
            endpointProvider: FakeEndpointProvider(endpoints: [endpoint()]),
            listenerBackend: listener,
            failureClearDelay: .milliseconds(30)
        )
        controller.refresh(devices: [device()])
        controller.setMode(.transparency, for: device())
        XCTAssertEqual(controller.presentations[key]?.actionState, .changing(to: .transparency))

        // Let the write task's `hal.setMode` complete its synchronous prefix (initial
        // read reports NC, write succeeds) and park inside `confirmWrite`'s first
        // `await sleeper.sleep`. From this point the presentation is genuinely in
        // flight until the 60-second sleep expires.
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(
            controller.presentations[key]?.actionState,
            .changing(to: .transparency),
            "write task parked in the sleeper, presentation still in flight"
        )

        // Fire the "external" signal. A naive handler would publish `.settled(on:
        // .transparency)` — matching the value the device now reports — and clear
        // the spinner. The correct behavior is to drop the signal and let the write
        // path settle when CoreAudio confirms.
        listener.trigger(deviceID: endpointID)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(
            controller.presentations[key]?.actionState,
            .changing(to: .transparency),
            "an external signal never overwrites a write still reconciling"
        )

        controller.stop() // release the stalled write task
    }

    func testEndpointDropUnsubscribes() {
        let (controller, _, listener) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device()])
        XCTAssertTrue(listener.hasRegistration(for: endpointID))

        controller.refresh(devices: []) // AirPods disconnected
        XCTAssertFalse(listener.hasRegistration(for: endpointID))
        XCTAssertEqual(listener.removeCount, 1)
    }

    func testStopRemovesEverySubscription() {
        let (controller, _, listener) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device()])
        XCTAssertEqual(listener.addCount, 1)

        controller.stop()
        XCTAssertFalse(listener.hasRegistration(for: endpointID), "panel close leaves no residual listener")
        XCTAssertEqual(listener.removeCount, 1)
    }

    func testRealToPreviewTransitionUnsubscribes() {
        let (controller, _, listener) = makeController(endpoints: [endpoint()])
        controller.refresh(devices: [device()])
        XCTAssertTrue(listener.hasRegistration(for: endpointID))

        controller.previewMode = true
        controller.refresh(devices: [device()])
        XCTAssertFalse(
            listener.hasRegistration(for: endpointID),
            "preview takes over — the real endpoint's subscription must go away"
        )
    }

    private func controllerHasMode(
        _ controller: BluetoothListeningModeController,
        mode: BluetoothListeningMode
    ) -> Bool {
        controller.presentations[key]?.selectedMode == mode
    }

    private func isFailed(_ state: BluetoothListeningModeActionState?) -> Bool {
        if case .failed = state { return true }
        return false
    }
}
