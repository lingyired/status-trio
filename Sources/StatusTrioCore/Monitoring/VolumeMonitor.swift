import AppKit
import CoreAudio
import Foundation
import os

private let volumeMonitorLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "VolumeMonitor"
)

struct VolumeReading: Equatable, Sendable {
    let scalar: Double?
    let isMuted: Bool
    let deviceName: String?
    let currentDevice: AudioOutputDevice?
    let canSetVolume: Bool
    let canMute: Bool

    init(
        scalar: Double?,
        isMuted: Bool,
        deviceName: String?,
        currentDevice: AudioOutputDevice? = nil,
        canSetVolume: Bool? = nil,
        canMute: Bool? = nil
    ) {
        self.scalar = scalar
        self.isMuted = isMuted
        self.deviceName = deviceName
        self.currentDevice = currentDevice
        self.canSetVolume = canSetVolume ?? (scalar != nil)
        self.canMute = canMute ?? (scalar != nil)
    }
}

protocol VolumeReadingProviding: AnyObject {
    func read() -> VolumeReading?
}

protocol CoreAudioClient: AnyObject {
    func defaultOutputDevice() -> AudioDeviceID?
    func outputChannelElements(deviceID: AudioDeviceID) -> [AudioObjectPropertyElement]
    func deviceClass(of deviceID: AudioDeviceID) -> AudioClassID?
    func isDeviceAlive(_ deviceID: AudioDeviceID) -> Bool

    func readUInt32(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> UInt32?

    func readFloat32(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> Float32?

    func readString(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> String?

    func readURL(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> URL?

    func hasProperty(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> Bool
    func isPropertySettable(objectID: AudioObjectID, selector: AudioObjectPropertySelector,
                            scope: AudioObjectPropertyScope, element: AudioObjectPropertyElement) -> Bool

    func addListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue?,
        block: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus

    func removeListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue?,
        block: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus
}

extension CoreAudioClient {
    func validDefaultOutputDevice() -> AudioDeviceID? {
        guard
            let deviceID = defaultOutputDevice(),
            deviceID != kAudioObjectUnknown,
            deviceClass(of: deviceID) == kAudioDeviceClassID,
            isDeviceAlive(deviceID)
        else { return nil }

        return deviceID
    }
}

final class CoreAudioSystemClient: CoreAudioClient {
    func defaultOutputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )

        guard
            status == noErr,
            size == MemoryLayout<AudioDeviceID>.size,
            deviceID != kAudioObjectUnknown
        else { return nil }
        return deviceID
    }

    func outputChannelElements(deviceID: AudioDeviceID) -> [AudioObjectPropertyElement] {
        CoreAudioOutputChannelElements.channels(for: deviceID)
    }

    func deviceClass(of deviceID: AudioDeviceID) -> AudioClassID? {
        readUInt32(
            objectID: deviceID,
            selector: kAudioObjectPropertyClass,
            scope: kAudioObjectPropertyScopeGlobal,
            element: kAudioObjectPropertyElementMain
        )
    }

    func isDeviceAlive(_ deviceID: AudioDeviceID) -> Bool {
        readUInt32(
            objectID: deviceID,
            selector: kAudioDevicePropertyDeviceIsAlive,
            scope: kAudioObjectPropertyScopeGlobal,
            element: kAudioObjectPropertyElementMain
        ) == 1
    }

    func readUInt32(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> UInt32? {
        readScalar(
            objectID: objectID,
            selector: selector,
            scope: scope,
            element: element,
            defaultValue: UInt32(0)
        )
    }

    func readFloat32(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> Float32? {
        readScalar(
            objectID: objectID,
            selector: selector,
            scope: scope,
            element: element,
            defaultValue: Float32(0)
        )
    }

    func readString(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: element
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &name
        )

        guard
            status == noErr,
            size == MemoryLayout<Unmanaged<CFString>?>.size,
            let name
        else { return nil }

        let value = name.takeRetainedValue() as String
        return value.isEmpty ? nil : value
    }

    func readURL(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> URL? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: element
        )
        var url: Unmanaged<CFURL>?
        var size = UInt32(MemoryLayout<Unmanaged<CFURL>?>.size)
        let status = AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &url
        )

        guard
            status == noErr,
            size == MemoryLayout<Unmanaged<CFURL>?>.size,
            let url
        else { return nil }

        return url.takeRetainedValue() as URL
    }

    func hasProperty(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement
    ) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: element
        )
        return AudioObjectHasProperty(objectID, &address)
    }

    func isPropertySettable(objectID: AudioObjectID, selector: AudioObjectPropertySelector,
                            scope: AudioObjectPropertyScope, element: AudioObjectPropertyElement) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        var settable = DarwinBoolean(false)
        return AudioObjectHasProperty(objectID, &address)
            && AudioObjectIsPropertySettable(objectID, &address, &settable) == noErr && settable.boolValue
    }

    func addListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue?,
        block: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus {
        var mutableAddress = address
        return AudioObjectAddPropertyListenerBlock(
            objectID,
            &mutableAddress,
            queue,
            block
        )
    }

    func removeListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue?,
        block: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus {
        var mutableAddress = address
        return AudioObjectRemovePropertyListenerBlock(
            objectID,
            &mutableAddress,
            queue,
            block
        )
    }

    private func readScalar<Value>(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement,
        defaultValue: Value
    ) -> Value? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: element
        )
        var value = defaultValue
        var size = UInt32(MemoryLayout<Value>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(
                objectID,
                &address,
                0,
                nil,
                &size,
                UnsafeMutableRawPointer(pointer)
            )
        }

        guard status == noErr, size == MemoryLayout<Value>.size else {
            return nil
        }
        return value
    }
}

final class CoreAudioVolumeReader: VolumeReadingProviding {
    private let client: any CoreAudioClient

    init(client: any CoreAudioClient = CoreAudioSystemClient()) {
        self.client = client
    }

    func read() -> VolumeReading? {
        guard let deviceID = defaultOutputDevice() else { return nil }
        let scalar = volumeScalar(for: deviceID).map(Double.init)
        let canSetVolume = volumeCapability(for: deviceID)
        let canMute = muteCapability(for: deviceID)
        let name = deviceName(for: deviceID)

        return VolumeReading(
            scalar: scalar,
            isMuted: isMuted(for: deviceID),
            deviceName: name,
            currentDevice: AudioOutputDevice(
                id: deviceID,
                name: name,
                uid: deviceUID(for: deviceID),
                isCurrent: true,
                volume: scalar,
                transport: transport(for: deviceID),
                dataSource: dataSource(for: deviceID),
                iconURL: iconURL(for: deviceID),
                modelUID: modelUID(for: deviceID)
            ),
            canSetVolume: canSetVolume,
            canMute: canMute
        )
    }

    func defaultOutputDevice() -> AudioDeviceID? {
        client.validDefaultOutputDevice()
    }

    static func firstValue<Value>(
        from elements: [AudioObjectPropertyElement],
        using read: (AudioObjectPropertyElement) -> Value?
    ) -> Value? {
        for element in elements {
            if let value = read(element) {
                return value
            }
        }
        return nil
    }

    static func isMuted(
        from elements: [AudioObjectPropertyElement],
        using read: (AudioObjectPropertyElement) -> UInt32?
    ) -> Bool {
        firstValue(from: elements, using: read) == 1
    }

    static func fourCharacterCode(_ code: String) -> UInt32 {
        code.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func volumeScalar(for deviceID: AudioDeviceID) -> Float32? {
        let mainVolume = client.readFloat32(
            objectID: deviceID,
            selector: kAudioDevicePropertyVolumeScalar,
            scope: kAudioObjectPropertyScopeOutput,
            element: kAudioObjectPropertyElementMain
        )
        if let mainVolume, isValidVolumeScalar(mainVolume), client.isPropertySettable(objectID: deviceID, selector: kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: kAudioObjectPropertyElementMain) {
            return mainVolume
        }

        let channelVolumes = client.outputChannelElements(deviceID: deviceID).compactMap { element in
            guard client.isPropertySettable(objectID: deviceID, selector: kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: element) else { return nil }
            return client.readFloat32(
                objectID: deviceID,
                selector: kAudioDevicePropertyVolumeScalar,
                scope: kAudioObjectPropertyScopeOutput,
                element: element
            )
        }.filter(isValidVolumeScalar)

        guard !channelVolumes.isEmpty else { return nil }
        return channelVolumes.reduce(Float32(0), +) / Float32(channelVolumes.count)
    }

    private func volumeCapability(for deviceID: AudioDeviceID) -> Bool {
        let elements = [kAudioObjectPropertyElementMain] + client.outputChannelElements(deviceID: deviceID)
        return elements.contains { client.isPropertySettable(objectID: deviceID, selector: kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: $0) }
    }

    private func muteCapability(for deviceID: AudioDeviceID) -> Bool {
        let elements = [kAudioObjectPropertyElementMain] + client.outputChannelElements(deviceID: deviceID)
        return elements.contains { client.isPropertySettable(objectID: deviceID, selector: kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput, element: $0) }
    }

    private func isMuted(for deviceID: AudioDeviceID) -> Bool {
        let elements = [kAudioObjectPropertyElementMain]
            + client.outputChannelElements(deviceID: deviceID)
        return Self.isMuted(from: elements) { element in
            client.readUInt32(
                objectID: deviceID,
                selector: kAudioDevicePropertyMute,
                scope: kAudioObjectPropertyScopeOutput,
                element: element
            )
        }
    }

    private func isValidVolumeScalar(_ value: Float32) -> Bool {
        value.isFinite && (0...1).contains(value)
    }

    private func deviceName(for deviceID: AudioDeviceID) -> String? {
        client.readString(
            objectID: deviceID,
            selector: kAudioObjectPropertyName,
            scope: kAudioObjectPropertyScopeGlobal,
            element: kAudioObjectPropertyElementMain
        )
    }

    private func deviceUID(for deviceID: AudioDeviceID) -> String? {
        client.readString(
            objectID: deviceID,
            selector: kAudioDevicePropertyDeviceUID,
            scope: kAudioObjectPropertyScopeGlobal,
            element: kAudioObjectPropertyElementMain
        )
    }

    /// A Bluetooth device reports its product and vendor IDs here ("200f 4c"),
    /// which is what identifies an AirPods model after a rename.
    private func modelUID(for deviceID: AudioDeviceID) -> String? {
        client.readString(
            objectID: deviceID,
            selector: kAudioDevicePropertyModelUID,
            scope: kAudioObjectPropertyScopeGlobal,
            element: kAudioObjectPropertyElementMain
        )
    }

    private func transport(for deviceID: AudioDeviceID) -> AudioOutputTransport? {
        client.readUInt32(
            objectID: deviceID,
            selector: kAudioDevicePropertyTransportType,
            scope: kAudioObjectPropertyScopeGlobal,
            element: kAudioObjectPropertyElementMain
        ).map(AudioOutputTransport.init(coreAudioValue:))
    }

    private func dataSource(for deviceID: AudioDeviceID) -> AudioOutputDataSource? {
        client.readUInt32(
            objectID: deviceID,
            selector: kAudioDevicePropertyDataSource,
            scope: kAudioObjectPropertyScopeOutput,
            element: kAudioObjectPropertyElementMain
        ).map(AudioOutputDataSource.init(coreAudioValue:))
    }

    private func iconURL(for deviceID: AudioDeviceID) -> URL? {
        client.readURL(
            objectID: deviceID,
            selector: kAudioDevicePropertyIcon,
            scope: kAudioObjectPropertyScopeGlobal,
            element: kAudioObjectPropertyElementMain
        )
    }
}

@MainActor
protocol VolumeEventMonitoring: AnyObject {
    func start(
        onDefaultDeviceChange: @escaping @MainActor @Sendable () -> Void,
        onVolumeChange: @escaping @MainActor @Sendable () -> Void,
        onDeviceListChange: @escaping @MainActor @Sendable () -> Void
    )
    func reconcile()
    func recover()
    func stop()
}

@MainActor
final class CoreAudioVolumeEventMonitor: VolumeEventMonitoring {
    private struct DeviceListenerKey: Hashable {
        let selector: AudioObjectPropertySelector
        let element: AudioObjectPropertyElement
    }

    private struct ListenerRegistration {
        let key: DeviceListenerKey
        let objectID: AudioObjectID
        let address: AudioObjectPropertyAddress
        let queue: DispatchQueue?
        let block: AudioObjectPropertyListenerBlock
    }

    nonisolated(unsafe) private let client: any CoreAudioClient
    private let callbackQueue: DispatchQueue?
    nonisolated(unsafe) private var defaultDeviceRegistration: ListenerRegistration?
    nonisolated(unsafe) private var deviceListRegistration: ListenerRegistration?
    nonisolated(unsafe) private var deviceRegistrations: [ListenerRegistration] = []
    private var deviceListRegistrationFailed = false
    private var registeredDeviceID: AudioDeviceID?
    private var deviceNeedsReconciliation = true
    private var onDefaultDeviceChange: (@MainActor @Sendable () -> Void)?
    private var onVolumeChange: (@MainActor @Sendable () -> Void)?
    private var onDeviceListChange: (@MainActor @Sendable () -> Void)?
    private var isStarted = false
    private var isStopped = false
    /// Notifications can arrive in bursts (a default-device switch emits several).
    /// One scheduled pass keeps a burst to a single maintenance round.
    private var reconciliationScheduled = false
    /// Set when any CoreAudio listener registration fails during `reconcile()`.
    /// Listener maintenance no longer runs on every volume refresh, so a failed
    /// registration needs its own bounded retry.
    private var listenerRegistrationFailed = false
    nonisolated(unsafe) private var registrationRetryTask: Task<Void, Never>?
    private var registrationRetryAttempt = 0
    private static let maxRegistrationRetryAttempts = 3
    private let registrationRetryDelay: Duration
    private let registrationRetrySleep: @Sendable (Duration) async throws -> Void

    init(
        client: any CoreAudioClient = CoreAudioSystemClient(),
        callbackQueue: DispatchQueue? = .main,
        registrationRetryDelay: Duration = .seconds(1),
        registrationRetrySleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        }
    ) {
        self.client = client
        self.callbackQueue = callbackQueue
        self.registrationRetryDelay = registrationRetryDelay
        self.registrationRetrySleep = registrationRetrySleep
    }

    deinit {
        registrationRetryTask?.cancel()
        if let defaultDeviceRegistration {
            Self.unregister(defaultDeviceRegistration, client: client)
        }
        if let deviceListRegistration {
            Self.unregister(deviceListRegistration, client: client)
        }
        for registration in deviceRegistrations {
            Self.unregister(registration, client: client)
        }
    }

    func start(
        onDefaultDeviceChange: @escaping @MainActor @Sendable () -> Void,
        onVolumeChange: @escaping @MainActor @Sendable () -> Void,
        onDeviceListChange: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        guard !isStarted, !isStopped else { return }
        isStarted = true
        self.onDefaultDeviceChange = onDefaultDeviceChange
        self.onVolumeChange = onVolumeChange
        self.onDeviceListChange = onDeviceListChange
        deviceNeedsReconciliation = true
        registrationRetryAttempt = 0
        reconcile()
    }

    func reconcile() {
        guard isStarted, !isStopped else { return }

        listenerRegistrationFailed = false
        reconcileDefaultDeviceListener()
        reconcileDeviceListListener()

        let currentDeviceID = client.validDefaultOutputDevice()
        if deviceNeedsReconciliation || currentDeviceID != registeredDeviceID {
            removeDeviceListeners()
            registeredDeviceID = currentDeviceID
            deviceNeedsReconciliation = false
        }

        if let currentDeviceID {
            reconcileDeviceListeners(for: currentDeviceID)
        }

        if listenerRegistrationFailed {
            scheduleRegistrationRetryIfNeeded()
        } else {
            registrationRetryAttempt = 0
            // A notification may have repaired the registration while a retry
            // was sleeping; stop the redundant pass.
            registrationRetryTask?.cancel()
            registrationRetryTask = nil
        }
    }

    func recover() {
        guard isStarted, !isStopped else { return }

        removeAllListeners()
        registeredDeviceID = nil
        deviceNeedsReconciliation = true
        registrationRetryAttempt = 0
        reconcile()
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        registrationRetryTask?.cancel()
        registrationRetryTask = nil
        reconciliationScheduled = false
        removeAllListeners()
        registeredDeviceID = nil
        deviceNeedsReconciliation = true
        onDefaultDeviceChange = nil
        onVolumeChange = nil
        onDeviceListChange = nil
    }

    private func reconcileDefaultDeviceListener() {
        guard defaultDeviceRegistration == nil else { return }

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.defaultDeviceDidChange()
            }
        }
        let address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        defaultDeviceRegistration = addSystemListener(
            address: address,
            block: block
        )
        if defaultDeviceRegistration == nil {
            listenerRegistrationFailed = true
        }
    }

    private func reconcileDeviceListListener() {
        guard deviceListRegistration == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.deviceListDidChange() }
        }
        let address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        deviceListRegistration = addSystemListener(address: address, block: block)
        guard deviceListRegistration != nil else {
            deviceListRegistrationFailed = true
            listenerRegistrationFailed = true
            return
        }
        if deviceListRegistrationFailed {
            // Changes during the registration gap had no notification. Catch up
            // after reconcile returns, using the normal coalesced refresh path.
            deviceListRegistrationFailed = false
            Task { @MainActor [weak self] in self?.deviceListDidChange() }
        }
    }

    private func reconcileDeviceListeners(for deviceID: AudioDeviceID) {
        let volumeBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.volumeDidChange()
            }
        }
        let muteBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.volumeDidChange()
            }
        }

        let elements = [kAudioObjectPropertyElementMain]
            + client.outputChannelElements(deviceID: deviceID)
        let selectors = [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute]
        let desiredKeys = Set(elements.flatMap { element in
            selectors.compactMap { selector -> DeviceListenerKey? in
                guard client.hasProperty(
                    objectID: deviceID,
                    selector: selector,
                    scope: kAudioObjectPropertyScopeOutput,
                    element: element
                ) else { return nil }
                return DeviceListenerKey(selector: selector, element: element)
            }
        })
        let staleRegistrations = deviceRegistrations.filter {
            $0.objectID == deviceID && !desiredKeys.contains($0.key)
        }
        for registration in staleRegistrations {
            removeListener(registration)
        }
        deviceRegistrations.removeAll { registration in
            staleRegistrations.contains { $0.key == registration.key && $0.objectID == registration.objectID }
        }

        for element in elements {
            reconcileDeviceListener(
                objectID: deviceID,
                selector: kAudioDevicePropertyVolumeScalar,
                element: element,
                block: volumeBlock
            )
            reconcileDeviceListener(
                objectID: deviceID,
                selector: kAudioDevicePropertyMute,
                element: element,
                block: muteBlock
            )
        }
    }

    private func reconcileDeviceListener(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement,
        block: @escaping AudioObjectPropertyListenerBlock
    ) {
        let key = DeviceListenerKey(selector: selector, element: element)
        guard !deviceRegistrations.contains(where: { $0.key == key }) else {
            return
        }

        let address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
        guard client.hasProperty(
            objectID: objectID,
            selector: selector,
            scope: kAudioObjectPropertyScopeOutput,
            element: element
        ) else { return }

        guard let registration = addDeviceListener(
            key: key,
            objectID: objectID,
            address: address,
            block: block
        ) else {
            listenerRegistrationFailed = true
            return
        }
        deviceRegistrations.append(registration)
    }

    private func defaultDeviceDidChange() {
        guard isStarted, !isStopped else { return }
        deviceNeedsReconciliation = true
        // Reconcile before the refresh callback so the listener set is current,
        // but only once for the burst of notifications a device switch emits.
        scheduleReconcileAfterNotification()
        onDefaultDeviceChange?()
    }

    private func volumeDidChange() {
        guard isStarted, !isStopped else { return }
        onVolumeChange?()
    }

    private func deviceListDidChange() {
        guard isStarted, !isStopped else { return }
        deviceNeedsReconciliation = true
        scheduleReconcileAfterNotification()
        onDeviceListChange?()
    }

    /// Reconciles once for a notification burst. The first notification of a
    /// burst does the HAL work synchronously so the listener set is current
    /// before the refresh callback reads state; the rest of the burst is
    /// ignored until the next main-actor turn.
    private func scheduleReconcileAfterNotification() {
        guard isStarted, !isStopped, !reconciliationScheduled else { return }
        reconciliationScheduled = true
        reconcile()
        Task { @MainActor [weak self] in
            self?.reconciliationScheduled = false
        }
    }

    /// A failed listener registration is retried a bounded number of times
    /// instead of on every volume refresh, so a transient HAL failure still
    /// heals without putting HAL work back on the refresh path.
    private func scheduleRegistrationRetryIfNeeded() {
        guard
            listenerRegistrationFailed,
            registrationRetryTask == nil,
            registrationRetryAttempt < Self.maxRegistrationRetryAttempts,
            isStarted,
            !isStopped
        else {
            return
        }
        registrationRetryAttempt += 1
        let delay = registrationRetryDelay
        let sleep = registrationRetrySleep
        registrationRetryTask = Task { @MainActor [weak self] in
            do {
                try await sleep(delay)
            } catch {
                self?.registrationRetryTask = nil
                return
            }
            guard let self else { return }
            self.registrationRetryTask = nil
            guard !Task.isCancelled, self.isStarted, !self.isStopped else { return }
            self.reconcile()
        }
    }

    private func addSystemListener(
        address: AudioObjectPropertyAddress,
        block: @escaping AudioObjectPropertyListenerBlock
    ) -> ListenerRegistration? {
        let objectID = AudioObjectID(kAudioObjectSystemObject)
        let status = client.addListener(
            objectID: objectID,
            address: address,
            queue: callbackQueue,
            block: block
        )
        if status != noErr {
            volumeMonitorLogger.error(
                "Failed to add CoreAudio system listener for selector \(address.mSelector, privacy: .public), element \(address.mElement, privacy: .public): OSStatus \(status, privacy: .public)"
            )
            return nil
        }

        return ListenerRegistration(
            key: DeviceListenerKey(selector: address.mSelector, element: address.mElement),
            objectID: objectID,
            address: address,
            queue: callbackQueue,
            block: block
        )
    }

    private func addDeviceListener(
        key: DeviceListenerKey,
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        block: @escaping AudioObjectPropertyListenerBlock
    ) -> ListenerRegistration? {
        let status = client.addListener(
            objectID: objectID,
            address: address,
            queue: callbackQueue,
            block: block
        )
        if status != noErr {
            volumeMonitorLogger.error(
                "Failed to add CoreAudio listener for selector \(address.mSelector, privacy: .public), element \(address.mElement, privacy: .public): OSStatus \(status, privacy: .public)"
            )
            return nil
        }

        return ListenerRegistration(
            key: key,
            objectID: objectID,
            address: address,
            queue: callbackQueue,
            block: block
        )
    }

    private func removeAllListeners() {
        if let defaultDeviceRegistration {
            removeListener(defaultDeviceRegistration)
            self.defaultDeviceRegistration = nil
        }
        if let deviceListRegistration {
            removeListener(deviceListRegistration)
            self.deviceListRegistration = nil
        }
        removeDeviceListeners()
    }

    private func removeDeviceListeners() {
        for registration in deviceRegistrations {
            removeListener(registration)
        }
        deviceRegistrations.removeAll()
    }

    private func removeListener(_ registration: ListenerRegistration) {
        Self.unregister(registration, client: client)
    }

    nonisolated private static func unregister(
        _ registration: ListenerRegistration,
        client: any CoreAudioClient
    ) {
        let status = client.removeListener(
            objectID: registration.objectID,
            address: registration.address,
            queue: registration.queue,
            block: registration.block
        )
        if status != noErr {
            volumeMonitorLogger.error(
                "Failed to remove CoreAudio listener for selector \(registration.address.mSelector, privacy: .public), element \(registration.address.mElement, privacy: .public): OSStatus \(status, privacy: .public)"
            )
        }
    }
}

/// Carries a main-actor value into the queue hop used by `deinit`, where no
/// isolation is available to prove the hand-off.
private final class MainActorBox<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

@MainActor
final class VolumeMonitor: VolumeMonitoring, VolumeControlling {
    static let defaultDDCReadWatchdog: Duration = .seconds(2)

    private enum Lifecycle {
        case idle
        case running
        case stopped
    }

    private enum ExternalBackend: Equatable {
        case unresolved
        case none
        case native
        case directDDC
        case betterDisplay
    }

    private struct ExternalVolumeTransitionKey: Equatable {
        let backend: ExternalBackend
        let outputID: AudioDeviceID?
        let outputUID: String?
        let betterDisplayUUID: String?
        let canSetVolume: Bool
        let hasScalar: Bool
    }

    let updates: AsyncStream<VolumeStatus>
    var betterDisplayCatalogUpdates: AsyncStream<BetterDisplayCatalogUpdate> {
        betterDisplayCoordinator.catalogUpdates
    }
    private let continuation: AsyncStream<VolumeStatus>.Continuation
    private let statusReader: any AudioStatusReadingProviding
    private let appleBluetoothAudioDiagnosticReporter: AppleBluetoothAudioDiagnosticReporter
    /// `nonisolated(unsafe)` so the nonisolated `deinit` can hand its teardown
    /// to the main queue; every other access is on the main actor.
    nonisolated(unsafe) private let eventMonitor: any VolumeEventMonitoring
    private let outputController: (any AudioOutputControlling)?
    private let ddcTransport: any DDCVolumeTransport
    private let suppliedDDCCoordinator: DDCVolumeCoordinator?
    private let ddcReadWatchdog: Duration
    private let ddcWatchdogSleep: DDCVolumeCoordinator.WatchdogSleep
    private let onDDCWatchdogTimeout: DDCVolumeCoordinator.WatchdogTimeoutHandler
    private let suppliedBetterDisplayClient: (any BetterDisplayRequesting)?
    private let betterDisplaySleep: @Sendable (Duration) async throws -> Void
    private let betterDisplayReadFramebuffers: @Sendable () async -> [BetterDisplayFramebufferIdentity]
    private lazy var ddcCoordinator = suppliedDDCCoordinator
        ?? DDCVolumeCoordinator(
            transport: ddcTransport,
            readWatchdog: ddcReadWatchdog,
            watchdogSleep: ddcWatchdogSleep,
            onWatchdogTimeout: onDDCWatchdogTimeout
        ) { [weak self] update in
            self?.receiveDDCUpdate(update)
        }
    private lazy var betterDisplayCoordinator = BetterDisplayVolumeCoordinator(
        client: suppliedBetterDisplayClient ?? BetterDisplayIntegrationClient(),
        sleep: betterDisplaySleep,
        readFramebuffers: betterDisplayReadFramebuffers
    ) { [weak self] update in
        self?.receiveBetterDisplayUpdate(update)
    }
    private let refreshDebounceInterval: Duration
    private let refreshDebounceSleep: @Sendable (Duration) async throws -> Void
    private var scheduledRefreshTask: Task<Void, Never>?
    private var scheduledRefreshIncludesOutputDevices = false
    private var cachedOutputDevices: [AudioOutputDevice] = []
    private var outputDevicesCacheValid = false
    private var detailsVisible = true
    private var readInFlight = false
    private var refreshPending = false
    private var pendingRefreshIncludesOutputDevices = false
    private var readGeneration: UInt64 = 0
    private var readToken: UInt64 = 0
    private let readWatchdog: ReadWatchdog
    private var lifecycle = Lifecycle.idle
    /// `nonisolated(unsafe)` so the nonisolated `deinit` can drop it: the token
    /// is only written on the main actor, and removal from NotificationCenter is
    /// thread-safe.
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    private var selectedDDCOutputID: AudioDeviceID?
    private var selectedDDCUID: String?
    private var ddcStatusGeneration: UInt64?
    /// What the DDC path currently knows. `.unknown` after any invalidation, so
    /// a failed read can never leave the previous device's percentage on screen.
    private var ddcCapability: DDCVolumeCapability = .unknown
    private var pendingDDCVolume: (commandID: UInt64, scalar: Double)?
    private var externalVolumeConfigurations: [String: ExternalVolumeConfiguration] = [:]
    private var selectedBetterDisplayOutputID: AudioDeviceID?
    private var selectedBetterDisplayUID: String?
    private var selectedBetterDisplayUUID: String?
    private var retainedBetterDisplayUpdate: BetterDisplayVolumeUpdate?
    private var betterDisplayDraftCommandID: UInt64?
    private var betterDisplayDraftScalar: Double?
    private var betterDisplayDraftMuteState: VolumeMuteState?
    private var externalBackend = ExternalBackend.unresolved
    private var externalVolumeTransitionGeneration: UInt64 = 0
    private var latestExternalVolumeTransitionKey: ExternalVolumeTransitionKey?
    private var displayAsleep = false

    init(
        statusReader: any AudioStatusReadingProviding = CoreAudioStatusReader(),
        appleBluetoothAudioDiagnosticReporter: AppleBluetoothAudioDiagnosticReporter = AppleBluetoothAudioDiagnosticReporter(),
        eventMonitor: any VolumeEventMonitoring = CoreAudioVolumeEventMonitor(),
        outputController: (any AudioOutputControlling)? = nil,
        ddcTransport: any DDCVolumeTransport = DDCDisplayTransport(),
        ddcCoordinator: DDCVolumeCoordinator? = nil,
        ddcReadWatchdog: Duration = VolumeMonitor.defaultDDCReadWatchdog,
        ddcWatchdogSleep: @escaping DDCVolumeCoordinator.WatchdogSleep = {
            try await Task.sleep(for: $0)
        },
        onDDCWatchdogTimeout: @escaping DDCVolumeCoordinator.WatchdogTimeoutHandler = { _, _ in },
        betterDisplayClient: (any BetterDisplayRequesting)? = nil,
        betterDisplaySleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        betterDisplayReadFramebuffers: @escaping @Sendable () async -> [BetterDisplayFramebufferIdentity] = {
            await BetterDisplayFramebufferReader.readInBackground()
        },
        refreshDebounceInterval: Duration = .milliseconds(150),
        refreshDebounceSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        readTimeout: Duration = .seconds(5),
        readTimeoutSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        }
    ) {
        self.statusReader = statusReader
        self.appleBluetoothAudioDiagnosticReporter = appleBluetoothAudioDiagnosticReporter
        self.eventMonitor = eventMonitor
        self.outputController = outputController
        self.ddcTransport = ddcTransport
        suppliedDDCCoordinator = ddcCoordinator
        self.ddcReadWatchdog = ddcReadWatchdog
        self.ddcWatchdogSleep = ddcWatchdogSleep
        self.onDDCWatchdogTimeout = onDDCWatchdogTimeout
        suppliedBetterDisplayClient = betterDisplayClient
        self.betterDisplaySleep = betterDisplaySleep
        self.betterDisplayReadFramebuffers = betterDisplayReadFramebuffers
        self.refreshDebounceInterval = refreshDebounceInterval
        self.refreshDebounceSleep = refreshDebounceSleep
        readWatchdog = ReadWatchdog(
            baseTimeout: readTimeout,
            maxTimeout: .seconds(60),
            sleep: readTimeoutSleep
        )
        (updates, continuation) = MonitorStream.make(of: VolumeStatus.self)
    }

    deinit {
        // `deinit` is nonisolated, and the last reference can be released from
        // any thread, so asserting the main actor here trapped instead of
        // cleaning up. Cancel the scheduled work and drop the observer, which
        // are safe from any thread; the main-actor teardown belongs to `stop()`,
        // and the event monitor unregisters its own CoreAudio listeners from its
        // `deinit` when `stop()` never ran.
        scheduledRefreshTask?.cancel()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if lifecycle != .stopped {
            // The monitor's `stop()` is main-actor code. Run it inline here when
            // the last reference is released on the main thread, which is the
            // normal case, and otherwise hand it to the main queue: asserting
            // the actor instead trapped in any background release.
            Self.stopEventMonitor(eventMonitor)
        }
        continuation.finish()
    }

    /// Runs the event monitor's main-actor teardown from a nonisolated context.
    private nonisolated static func stopEventMonitor(_ monitor: any VolumeEventMonitoring) {
        let monitor = MainActorBox(monitor)
        if Thread.isMainThread {
            MainActor.assumeIsolated { monitor.value.stop() }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { monitor.value.stop() }
            }
        }
    }

    func start() {
        guard lifecycle == .idle else { return }
        lifecycle = .running
        ddcCoordinator.setDetailsVisible(detailsVisible)
        betterDisplayCoordinator.setDetailsVisible(detailsVisible)
        betterDisplayCoordinator.start()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.topologyChanged() }
        }

        eventMonitor.start(
            onDefaultDeviceChange: { [weak self] in
                self?.clearVolumeForDeviceTransition()
                self?.scheduleRefresh(includeOutputDevices: true)
            },
            onVolumeChange: { [weak self] in
                self?.scheduleRefresh()
            },
            onDeviceListChange: { [weak self] in
                self?.scheduleRefresh(includeOutputDevices: true)
            }
        )
        refresh()
    }

    func stop() {
        guard lifecycle != .stopped else { return }
        lifecycle = .stopped
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver); self.screenObserver = nil }
        ddcCoordinator.stop()
        betterDisplayCoordinator.stop()
        scheduledRefreshTask?.cancel()
        scheduledRefreshTask = nil
        scheduledRefreshIncludesOutputDevices = false
        readWatchdog.cancel()
        teardown()
    }

    func recover() {
        guard lifecycle == .running else { return }
        readGeneration &+= 1
        outputDevicesCacheValid = false
        eventMonitor.recover()
        ddcCoordinator.setDisplayAsleep(false)
        betterDisplayCoordinator.setDisplayAsleep(false)
        if externalBackend == .betterDisplay {
            betterDisplayCoordinator.refresh()
        }
    }

    func setDetailsVisible(_ visible: Bool) {
        guard lifecycle != .stopped else { return }
        let changed = detailsVisible != visible
        detailsVisible = visible
        ddcCoordinator.setDetailsVisible(visible)
        betterDisplayCoordinator.setDetailsVisible(visible)
        if changed { readGeneration &+= 1 }
        outputDevicesCacheValid = false

        if !visible {
            cachedOutputDevices = []
            outputDevicesCacheValid = true
        }

        if changed, !visible, lifecycle == .running {
            performRefresh(includeOutputDevices: false)
        }
    }

    func setDisplayAsleep(_ asleep: Bool) {
        guard lifecycle != .stopped, displayAsleep != asleep else { return }
        displayAsleep = asleep
        if asleep {
            advanceExternalVolumeTransition()
            clearDDCStatus()
            clearBetterDisplayStatus()
        }
        ddcCoordinator.setDisplayAsleep(asleep)
        betterDisplayCoordinator.setDisplayAsleep(asleep)
    }
    func topologyChanged() {
        advanceExternalVolumeTransition()
        outputController?.invalidateAutoMuteState()
        clearDDCStatus()
        clearBetterDisplayStatus()
        ddcCoordinator.topologyChanged()
        betterDisplayCoordinator.topologyChanged()
    }

    func refresh() {
        // The periodic refresh only needs the scalar. Device-list invalidation
        // comes from `setDetailsVisible` and the default-device/device-list
        // listeners, which pass `includeOutputDevices: true`; forcing it here
        // made the cache unreachable while the details row was visible.
        performRefresh(includeOutputDevices: false)
    }

    func setVolume(_ scalar: Double) {
        guard lifecycle != .stopped else { return }
        switch externalBackend {
        case .betterDisplay:
            betterDisplayCoordinator.setVolume(scalar)
        case .directDDC:
            guard selectedDDCUID != nil else { return }
            guard let commandID = ddcCoordinator.setVolume(scalar) else { return }
            let target = min(1, max(0, scalar))
            pendingDDCVolume = (commandID, target)
            var devices = latestStatus.outputDevices
            if let selectedDDCOutputID,
               let index = devices.firstIndex(where: { $0.isCurrent && $0.id == selectedDDCOutputID }) {
                devices[index] = devices[index].replacingVolume(target)
            }
            latestStatus = VolumeStatus(
                scalar: target,
                isMuted: false,
                deviceName: latestStatus.deviceName,
                currentDevice: latestStatus.currentDevice?.replacingVolume(target),
                outputDevices: devices,
                canSetVolume: true,
                canMute: false,
                muteState: .unknown
            )
            publish(latestStatus)
        case .native:
            guard latestStatus.canSetVolume else { return }
            _ = outputController?.setVolume(scalar)
            scheduleRefresh()
        case .unresolved:
            _ = outputController?.setVolume(scalar)
            scheduleRefresh()
        case .none:
            return
        }
    }

    func flushPendingVolume() {
        switch externalBackend {
        case .betterDisplay:
            betterDisplayCoordinator.flushPendingVolume()
        case .directDDC:
            ddcCoordinator.flushPendingVolume()
        case .unresolved, .native, .none:
            break
        }
    }

    func toggleMute() {
        guard lifecycle != .stopped, latestStatus.canMute else { return }
        switch externalBackend {
        case .betterDisplay:
            betterDisplayCoordinator.toggleMute()
        case .native:
            _ = outputController?.toggleMute()
            scheduleRefresh()
        case .unresolved, .directDDC, .none:
            break
        }
    }

    func selectOutputDevice(_ deviceID: AudioDeviceID) {
        guard lifecycle != .stopped else { return }
        _ = outputController?.selectOutputDevice(deviceID)
        clearVolumeForDeviceTransition()
        scheduleRefresh(includeOutputDevices: true)
    }

    func setExternalVolumeConfigurations(
        _ configurations: [String: ExternalVolumeConfiguration]
    ) {
        guard externalVolumeConfigurations != configurations else { return }
        let currentUID = latestStatus.currentDevice?.uid
        let previousConfiguration = effectiveExternalVolumeConfiguration(for: currentUID)
        externalVolumeConfigurations = configurations
        let nextConfiguration = effectiveExternalVolumeConfiguration(for: currentUID)
        if previousConfiguration != nextConfiguration {
            advanceExternalVolumeTransition()
            invalidateDDCSelection()
            invalidateBetterDisplaySelection()
            externalBackend = .none
            clearDisplayedVolumeValue()
        }
        guard lifecycle == .running else { return }
        scheduleRefresh(includeOutputDevices: false)
    }

    func refreshBetterDisplayDevices() {
        betterDisplayCoordinator.refreshDevices()
    }

    private func scheduleRefresh(includeOutputDevices: Bool = false) {
        guard lifecycle == .running else { return }
        // A queued result may predate an event or a completed audio command.
        readGeneration &+= 1
        if includeOutputDevices { outputDevicesCacheValid = false }
        scheduledRefreshIncludesOutputDevices = scheduledRefreshIncludesOutputDevices || includeOutputDevices
        guard scheduledRefreshTask == nil else { return }

        let interval = refreshDebounceInterval
        let sleep = refreshDebounceSleep
        scheduledRefreshTask = Task { @MainActor [weak self] in
            do {
                try await sleep(interval)
            } catch {
                self?.scheduledRefreshTask = nil
                self?.scheduledRefreshIncludesOutputDevices = false
                return
            }

            guard !Task.isCancelled, let self, self.lifecycle == .running else {
                self?.scheduledRefreshTask = nil
                self?.scheduledRefreshIncludesOutputDevices = false
                return
            }

            let includeOutputDevices = self.scheduledRefreshIncludesOutputDevices
            self.scheduledRefreshTask = nil
            self.scheduledRefreshIncludesOutputDevices = false
            self.performRefresh(includeOutputDevices: includeOutputDevices)
        }
    }

    private func performRefresh(includeOutputDevices: Bool) {
        guard lifecycle != .stopped else { return }

        guard !readInFlight else {
            refreshPending = true
            pendingRefreshIncludesOutputDevices = pendingRefreshIncludesOutputDevices || includeOutputDevices
            return
        }

        readInFlight = true
        readToken &+= 1
        let token = readToken
        let generation = readGeneration
        let enumerateDevices = detailsVisible && (includeOutputDevices || !outputDevicesCacheValid)
        readWatchdog.arm { [weak self] in
            self?.abandonTimedOutRead(token: token)
        }
        statusReader.read(includeOutputDevices: enumerateDevices) { [weak self] result in
            // A completion that arrives after the read was declared stuck must not
            // release the latch of the read that replaced it.
            guard let self, token == self.readToken else { return }
            self.readWatchdog.cancel()
            guard self.lifecycle != .stopped else { return }
            self.readWatchdog.recordSuccess()
            self.readInFlight = false
            let needsRefresh = self.refreshPending || generation != self.readGeneration
            let includeDevices = self.pendingRefreshIncludesOutputDevices
            self.refreshPending = false
            self.pendingRefreshIncludesOutputDevices = false

            if generation == self.readGeneration {
                self.receive(result)
            }
            if needsRefresh {
                if self.scheduledRefreshTask != nil {
                    // Preserve an enumeration upgrade when the debounce timer
                    // already owns the single follow-up read.
                    self.scheduledRefreshIncludesOutputDevices =
                        self.scheduledRefreshIncludesOutputDevices || includeDevices
                } else {
                    self.performRefresh(includeOutputDevices: includeDevices)
                }
            }
        }
    }

    /// A system read never returned. Ignore its late completion, release the
    /// single-read latch so the monitor is not stuck forever, and try again so a
    /// transient stall can recover. The reader moves the retry to a fresh queue.
    private func abandonTimedOutRead(token: UInt64) {
        guard token == readToken else { return }
        readToken &+= 1
        readInFlight = false
        readGeneration &+= 1
        refresh()
    }

    private func receive(_ result: AudioStatusReading) {
        guard let reading = result.volume else {
            // A failed volume read (typically a transiently invalid default
            // output while the system switches to a Bluetooth/AirPlay/aggregate
            // device) must not wipe the whole status. Always keep the last known
            // device list so the panel does not collapse into an empty skeleton
            // (#296).
            let previousBackend = externalBackend
            invalidateDDCSelection()
            invalidateBetterDisplaySelection()
            externalBackend = .none
            let devices: [AudioOutputDevice]
            if !detailsVisible {
                cachedOutputDevices = []
                outputDevicesCacheValid = true
                devices = []
            } else if let outputDevices = result.outputDevices {
                cachedOutputDevices = outputDevices
                outputDevicesCacheValid = true
                devices = cachedOutputDevices
            } else {
                devices = cachedOutputDevices
            }
            // Carry over the last known level only for a native CoreAudio output,
            // where a nil read means the default device is transiently invalid
            // (a switch), not that it vanished. DDC/BetterDisplay levels are
            // optimistic drafts owned by their coordinators; a CoreAudio read
            // failure must still clear them so a real device disappearance drops
            // the slider instead of showing a stale value.
            let carriesLevel = previousBackend == .native
            latestStatus = VolumeStatus(
                scalar: carriesLevel ? latestStatus.scalar : nil,
                isMuted: carriesLevel ? latestStatus.isMuted : false,
                deviceName: carriesLevel ? latestStatus.deviceName : nil,
                currentDevice: carriesLevel ? latestStatus.currentDevice : nil,
                outputDevices: devices,
                canSetVolume: false,
                canMute: false,
                isAutoMuted: carriesLevel ? latestStatus.isAutoMuted : false,
                muteState: .unknown,
                externalVolumeTransitionGeneration:
                    latestStatus.externalVolumeTransitionGeneration
            )
            publish(latestStatus)
            return
        }

        if let device = reading.currentDevice,
           let record = AppleBluetoothAudioDiagnosticRecord.coreAudio(
               name: device.name,
               transport: device.transport,
               modelUID: device.modelUID,
               deviceUID: device.uid
           ) {
            appleBluetoothAudioDiagnosticReporter.report(record)
        }

        let devices: [AudioOutputDevice]
        if !detailsVisible {
            cachedOutputDevices = []
            outputDevicesCacheValid = true
            devices = []
        } else if let outputDevices = result.outputDevices {
            cachedOutputDevices = outputDevices
            outputDevicesCacheValid = true
            devices = cachedOutputDevices
        } else {
            devices = cachedOutputDevices
        }

        if reading.scalar != nil, reading.canSetVolume {
            invalidateDDCSelection()
            invalidateBetterDisplaySelection()
            externalBackend = .native
            latestStatus = VolumeStatus(
                scalar: reading.scalar,
                isMuted: reading.isMuted,
                deviceName: reading.deviceName,
                currentDevice: reading.currentDevice,
                outputDevices: devices,
                canSetVolume: reading.canSetVolume,
                canMute: reading.canMute,
                isAutoMuted: reading.currentDevice.map {
                    outputController?.isAutoMuted(for: $0.id) ?? false
                } ?? false,
                muteState: reading.isMuted ? .muted : .unmuted
            )
            publish(latestStatus)
            return
        }

        guard let current = reading.currentDevice else {
            invalidateDDCSelection()
            invalidateBetterDisplaySelection()
            externalBackend = .none
            latestStatus = VolumeStatus(
                scalar: nil,
                isMuted: reading.isMuted,
                deviceName: reading.deviceName,
                outputDevices: devices,
                canSetVolume: false,
                canMute: false
            )
            publish(latestStatus)
            return
        }

        let configuration = (
            externalVolumeConfigurations[current.uid ?? ""] ?? .default
        ).sanitized() ?? .default
        if configuration.backend == .disabled {
            // The user turned external volume control off for this output. Do
            // not resolve DDC or BetterDisplay and do not schedule a poll.
            invalidateDDCSelection()
            invalidateBetterDisplaySelection()
            externalBackend = .none
            latestStatus = VolumeStatus(
                scalar: nil,
                isMuted: false,
                deviceName: reading.deviceName,
                currentDevice: current.replacingVolume(nil),
                outputDevices: devices,
                canSetVolume: false,
                canMute: false,
                muteState: .unknown
            )
            publish(latestStatus)
            return
        }
        if configuration.backend == .betterDisplay {
            invalidateDDCSelection()
            externalBackend = .betterDisplay
            selectBetterDisplayIfNeeded(current, configuration: configuration)
            let retained = validatedBetterDisplayUpdate(
                outputID: current.id,
                uid: current.uid,
                displayUUID: configuration.betterDisplayUUID
            )
            let scalar = retained?.scalar
            let muteState = retained?.muteState ?? .unknown
            var mergedDevices = devices
            if let row = mergedDevices.firstIndex(where: {
                $0.isCurrent && $0.id == current.id
            }) {
                mergedDevices[row] = mergedDevices[row].replacingVolume(scalar)
            }
            latestStatus = VolumeStatus(
                scalar: scalar,
                isMuted: muteState == .muted,
                deviceName: reading.deviceName,
                currentDevice: current.replacingVolume(scalar),
                outputDevices: mergedDevices,
                canSetVolume: retained?.canSetVolume == true,
                canMute: retained?.canMute == true && muteState != .unknown,
                muteState: muteState
            )
            publish(latestStatus)
            return
        }

        invalidateBetterDisplaySelection()
        externalBackend = .directDDC
        var retainedDDCScalar: Double?
        if selectedDDCOutputID != current.id || selectedDDCUID != current.uid {
            selectedDDCOutputID = current.id
            selectedDDCUID = current.uid
            ddcStatusGeneration = nil
            ddcCapability = .unknown
            pendingDDCVolume = nil
            ddcCoordinator.select(outputID: current.id, uid: current.uid)
        } else if ddcStatusGeneration == ddcCoordinator.generation {
            retainedDDCScalar = ddcCapability.scalar
        }

        var mergedDevices = devices
        if let retainedDDCScalar,
           let row = mergedDevices.firstIndex(where: {
               $0.isCurrent && $0.id == current.id
           }) {
            mergedDevices[row] = mergedDevices[row].replacingVolume(retainedDDCScalar)
        }
        latestStatus = VolumeStatus(
            scalar: retainedDDCScalar,
            isMuted: false,
            deviceName: reading.deviceName,
            currentDevice: current.replacingVolume(retainedDDCScalar),
            outputDevices: mergedDevices,
            canSetVolume: retainedDDCScalar != nil,
            canMute: false,
            muteState: .unknown
        )
        publish(latestStatus)
    }

    private var latestStatus = VolumeStatus.placeholder

    private func receiveDDCUpdate(_ update: DDCVolumeUpdate) {
        guard !displayAsleep,
              update.outputID == selectedDDCOutputID,
              update.uid == selectedDDCUID,
              update.generation == ddcCoordinator.generation else { return }
        if let pendingDDCVolume {
            guard update.commandID == pendingDDCVolume.commandID else { return }
            self.pendingDDCVolume = nil
        }
        // The capability is the single source of truth for the DDC value: an
        // unavailable read publishes no percentage at all, so the slider goes
        // back to disabled instead of keeping the optimistic drag value.
        ddcCapability = update.capability
        ddcStatusGeneration = update.capability.scalar == nil ? nil : update.generation
        var devices = latestStatus.outputDevices
        if let index = devices.firstIndex(where: { $0.isCurrent && $0.id == update.outputID }) {
            devices[index] = devices[index].replacingVolume(update.scalar)
        }
        latestStatus = VolumeStatus(
            scalar: update.scalar,
            isMuted: false,
            deviceName: latestStatus.deviceName,
            currentDevice: latestStatus.currentDevice?.replacingVolume(update.scalar),
            outputDevices: devices,
            canSetVolume: update.capability.isWritable,
            canMute: false,
            muteState: .unknown
        )
        publish(latestStatus)
    }

    private func receiveBetterDisplayUpdate(_ update: BetterDisplayVolumeUpdate) {
        guard !displayAsleep,
              externalBackend == .betterDisplay,
              update.outputID == selectedBetterDisplayOutputID,
              update.uid == selectedBetterDisplayUID,
              update.displayUUID == selectedBetterDisplayUUID,
              update.generation == betterDisplayCoordinator.generation
        else {
            return
        }

        let isTerminalFailure: Bool
        switch update.availability {
        case .appAbsent,
             .unresponsive,
             .deviceUnassociated,
             .invalidResponse,
             .requestFailed,
             .writeNotConfirmed,
             .idle,
             .discovering:
            isTerminalFailure = true
        case .available, .syncing:
            isTerminalFailure = false
        }

        if let commandID = update.commandID,
           let pendingCommandID = betterDisplayDraftCommandID,
           commandID < pendingCommandID {
            return
        }
        if !isTerminalFailure,
           update.availability == .syncing {
            betterDisplayDraftCommandID = update.commandID
            if let scalar = update.scalar {
                betterDisplayDraftScalar = scalar
            }
            if update.muteState != .unknown {
                betterDisplayDraftMuteState = update.muteState
            }
        } else if betterDisplayDraftCommandID != nil,
                  !isTerminalFailure,
                  update.commandID != betterDisplayDraftCommandID {
            return
        }

        let protectsDraft = update.availability == .syncing
        let scalar = protectsDraft
            ? betterDisplayDraftScalar ?? update.scalar
            : update.scalar
        let muteState = protectsDraft
            ? betterDisplayDraftMuteState ?? update.muteState
            : update.muteState
        let visible = BetterDisplayVolumeUpdate(
            outputID: update.outputID,
            uid: update.uid,
            displayUUID: update.displayUUID,
            generation: update.generation,
            scalar: scalar,
            muteState: muteState,
            canSetVolume: update.canSetVolume,
            canMute: update.canMute,
            availability: update.availability,
            commandID: update.commandID
        )
        retainedBetterDisplayUpdate = visible
        if isTerminalFailure
            || (update.commandID != nil
                && update.commandID == betterDisplayDraftCommandID) {
            betterDisplayDraftCommandID = nil
            betterDisplayDraftScalar = nil
            betterDisplayDraftMuteState = nil
        }

        var devices = latestStatus.outputDevices
        if let index = devices.firstIndex(where: {
            $0.isCurrent && $0.id == update.outputID
        }) {
            devices[index] = devices[index].replacingVolume(scalar)
        }
        latestStatus = VolumeStatus(
            scalar: scalar,
            isMuted: muteState == .muted,
            deviceName: latestStatus.deviceName,
            currentDevice: latestStatus.currentDevice?.replacingVolume(scalar),
            outputDevices: devices,
            canSetVolume: update.canSetVolume,
            canMute: update.canMute && muteState != .unknown,
            muteState: muteState
        )
        publish(latestStatus)
    }

    private func selectBetterDisplayIfNeeded(
        _ device: AudioOutputDevice,
        configuration: ExternalVolumeConfiguration
    ) {
        guard let uid = device.uid else {
            invalidateBetterDisplaySelection()
            return
        }
        let displayUUID = configuration.sanitized()?.betterDisplayUUID
        guard selectedBetterDisplayOutputID != device.id
                || selectedBetterDisplayUID != uid
                || selectedBetterDisplayUUID != displayUUID
        else {
            return
        }

        selectedBetterDisplayOutputID = device.id
        selectedBetterDisplayUID = uid
        selectedBetterDisplayUUID = displayUUID
        retainedBetterDisplayUpdate = nil
        clearBetterDisplayDrafts()
        betterDisplayCoordinator.select(
            outputID: device.id,
            uid: uid,
            displayUUID: displayUUID
        )
    }

    private func validatedBetterDisplayUpdate(
        outputID: AudioDeviceID,
        uid: String?,
        displayUUID: String?
    ) -> BetterDisplayVolumeUpdate? {
        guard let update = retainedBetterDisplayUpdate,
              update.outputID == outputID,
              update.uid == uid,
              update.displayUUID == displayUUID,
              update.generation == betterDisplayCoordinator.generation
        else {
            return nil
        }
        return update
    }

    private func clearBetterDisplayStatus() {
        guard externalBackend == .betterDisplay
                || selectedBetterDisplayOutputID != nil
        else {
            return
        }
        invalidateBetterDisplaySelection()
        externalBackend = .none
        clearDisplayedVolumeValue()
    }

    private func invalidateBetterDisplaySelection() {
        if selectedBetterDisplayOutputID != nil {
            betterDisplayCoordinator.clearSelection()
        }
        selectedBetterDisplayOutputID = nil
        selectedBetterDisplayUID = nil
        selectedBetterDisplayUUID = nil
        retainedBetterDisplayUpdate = nil
        clearBetterDisplayDrafts()
    }

    private func clearBetterDisplayDrafts() {
        betterDisplayDraftCommandID = nil
        betterDisplayDraftScalar = nil
        betterDisplayDraftMuteState = nil
    }

    private func effectiveExternalVolumeConfiguration(
        for uid: String?
    ) -> ExternalVolumeConfiguration {
        guard let uid,
              let configuration = externalVolumeConfigurations[uid]?.sanitized()
        else {
            return .default
        }
        return configuration == .default ? .default : configuration
    }

    private func clearDisplayedVolumeValue() {
        guard latestStatus.scalar != nil
                || latestStatus.canSetVolume
                || latestStatus.canMute
        else {
            return
        }
        var devices = latestStatus.outputDevices
        if let id = latestStatus.currentDevice?.id,
           let index = devices.firstIndex(where: { $0.isCurrent && $0.id == id }) {
            devices[index] = devices[index].replacingVolume(nil)
        }
        latestStatus = VolumeStatus(
            scalar: nil,
            isMuted: false,
            deviceName: latestStatus.deviceName,
            currentDevice: latestStatus.currentDevice?.replacingVolume(nil),
            outputDevices: devices,
            canSetVolume: false,
            canMute: false,
            muteState: .unknown
        )
        publish(latestStatus)
    }

    private func clearVolumeForDeviceTransition() {
        guard latestStatus.scalar != nil || latestStatus.currentDevice != nil else { return }
        advanceExternalVolumeTransition()
        outputController?.invalidateAutoMuteState()
        invalidateDDCSelection()
        invalidateBetterDisplaySelection()
        externalBackend = .none
        latestStatus = VolumeStatus(
            scalar: nil, isMuted: false, deviceName: nil,
            outputDevices: latestStatus.outputDevices, canSetVolume: false, canMute: false,
            muteState: .unknown
        )
        publish(latestStatus)
    }

    private func invalidateDDCSelection() {
        if let selectedDDCOutputID {
            ddcCoordinator.select(outputID: selectedDDCOutputID, uid: nil)
        }
        selectedDDCOutputID = nil
        selectedDDCUID = nil
        ddcStatusGeneration = nil
        ddcCapability = .unknown
        pendingDDCVolume = nil
    }

    private func clearDDCStatus() {
        guard selectedDDCUID != nil else { return }
        ddcStatusGeneration = nil
        ddcCapability = .unknown
        pendingDDCVolume = nil
        var devices = latestStatus.outputDevices
        if let id = selectedDDCOutputID,
           let index = devices.firstIndex(where: { $0.isCurrent && $0.id == id }) {
            devices[index] = devices[index].replacingVolume(nil)
        }
        latestStatus = VolumeStatus(
            scalar: nil, isMuted: false, deviceName: latestStatus.deviceName,
            currentDevice: latestStatus.currentDevice?.replacingVolume(nil),
            outputDevices: devices, canSetVolume: false, canMute: false,
            muteState: .unknown
        )
        publish(latestStatus)
    }

    private func publish(_ status: VolumeStatus) {
        let transitionKey = ExternalVolumeTransitionKey(
            backend: externalBackend,
            outputID: status.currentDevice?.id,
            outputUID: status.currentDevice?.uid,
            betterDisplayUUID: externalBackend == .betterDisplay
                ? selectedBetterDisplayUUID
                : nil,
            canSetVolume: status.canSetVolume,
            hasScalar: status.scalar != nil
        )
        if let latestExternalVolumeTransitionKey,
           latestExternalVolumeTransitionKey != transitionKey {
            externalVolumeTransitionGeneration &+= 1
        }
        latestExternalVolumeTransitionKey = transitionKey
        let source: VolumeControlSource
        switch externalBackend {
        case .native: source = .native
        case .directDDC: source = .directDDC
        case .betterDisplay: source = .betterDisplay
        case .none, .unresolved: source = .unavailable
        }
        latestStatus = status.replacingExternalVolumeTransitionGeneration(
            externalVolumeTransitionGeneration,
            controlSource: source
        )
        continuation.yield(latestStatus)
    }

    private func advanceExternalVolumeTransition() {
        externalVolumeTransitionGeneration &+= 1
        latestExternalVolumeTransitionKey = nil
        latestStatus = latestStatus.replacingExternalVolumeTransitionGeneration(
            externalVolumeTransitionGeneration
        )
    }

    private func teardown() {
        eventMonitor.stop()
        continuation.finish()
    }
}
