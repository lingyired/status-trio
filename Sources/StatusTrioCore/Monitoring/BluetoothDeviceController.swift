import AppKit
@preconcurrency import CoreBluetooth
import Foundation

enum BluetoothWorkerResult: Sendable {
    case success([BluetoothDevice])
    case poweredOff
    case unavailable
    case failed
}

/// A snapshot of the controller's existing Bluetooth connection observation.
///
/// Consumers that keep a connection-scoped cache across surface lifetimes use
/// this to distinguish "the monitor stayed registered and saw no connection
/// change" from "observation was absent or interrupted while the surface was
/// hidden". It adds no monitoring of its own.
struct BluetoothConnectionObservationSnapshot: Equatable, Sendable {
    let generation: UInt64
    let interruptionEpoch: UInt64
    let isActive: Bool
}

protocol BluetoothPairedDeviceReading: AnyObject {
    func read(completion: @escaping @Sendable (BluetoothWorkerResult) -> Void)
}

@MainActor
protocol BluetoothStateMonitoring: AnyObject {
    var onStateChange: ((BluetoothAuthorizationStatus, BluetoothManagerState) -> Void)? { get set }
    var authorization: BluetoothAuthorizationStatus { get }
    func start()
    func stop()
}


/// Reads the operating system's paired-device database from the system
/// profiler. It deliberately does not perform a Bluetooth inquiry, so nearby
/// BLE advertisements never appear as paired devices.
///
/// The profiler is the only source of device names: `IOBluetoothDevice
/// .nameOrAddress` returns a cached name that keeps reporting the old value
/// after the device is renamed, while the profiler reports what the system
/// currently uses. Battery levels already come from the same report.
final class SystemProfilerBluetoothPairedDeviceWorker: @unchecked Sendable, BluetoothPairedDeviceReading {
    typealias OutputProvider = @Sendable () -> Data?
    private static let queueLabel = "StatusTrio.SystemProfilerBluetoothPairedDeviceWorker"

    /// Guards `queue`, `queueGeneration` and `hasOutstandingRead`. `read` is
    /// called from the controller's main-actor context while a retired queue's
    /// block may still be running, so the retirement state is read and written
    /// under this lock rather than on whatever thread happens to call in.
    private let stateLock = NSLock()
    private var queue = DispatchQueue(label: queueLabel, qos: .utility)
    private var queueGeneration: UInt64 = 0
    private var hasOutstandingRead = false
    private let outputProvider: OutputProvider
    private let reportCache: BluetoothProfilerReportCache

    init(
        outputProvider: @escaping OutputProvider = SystemProfilerBluetoothPairedDeviceWorker.readSystemProfilerOutput,
        reportCache: BluetoothProfilerReportCache = .shared
    ) {
        self.outputProvider = outputProvider
        self.reportCache = reportCache
    }

    func read(completion: @escaping @Sendable (BluetoothWorkerResult) -> Void) {
        // A read that never returned would block this one behind it on the same
        // serial queue for the lifetime of the process, so retire that queue and
        // give this read a fresh one. The abandoned block keeps the old queue
        // alive until it eventually returns, which is what lets the controller's
        // watchdog retry a hung `/usr/sbin/system_profiler` at all.
        let generation: UInt64
        let currentQueue: DispatchQueue
        (generation, currentQueue) = stateLock.withLock {
            if hasOutstandingRead {
                queueGeneration &+= 1
                queue = DispatchQueue(label: Self.queueLabel, qos: .utility)
            }
            hasOutstandingRead = true
            return (queueGeneration, queue)
        }

        let outputProvider = self.outputProvider
        currentQueue.async { [weak self] in
            let result: BluetoothWorkerResult
            let cacheEpoch = self?.reportCache.currentEpoch
            if let data = outputProvider(),
               let devices = BluetoothPairedDeviceReader.parse(json: data) {
                // The battery reader reuses these exact bytes instead of spawning a
                // second profiler moments later.
                if let self, let cacheEpoch {
                    self.reportCache.store(data, ifCurrent: cacheEpoch)
                }
                result = .success(devices)
            } else {
                result = .failed
            }
            if let self {
                self.stateLock.withLock {
                    // Only the read on the current queue may clear the flag; a
                    // late completion from a retired queue must not, or the next
                    // read would queue behind a block that is still hung.
                    if generation == self.queueGeneration {
                        self.hasOutstandingRead = false
                    }
                }
            }
            completion(result)
        }
    }

    /// Comfortably under the controller's five-second read watchdog, so a
    /// stalled profiler ends the read itself instead of being abandoned.
    static let readTimeout: Duration = .seconds(4)

    /// The one bounded `system_profiler` read in the app.
    ///
    /// `readDataToEndOfFile()` plus `waitUntilExit()` has no deadline: a
    /// profiler wedged in IOBluetooth, or a descendant holding the inherited
    /// pipe, would block this worker's serial queue for the rest of the process
    /// and leave the watchdog to abandon another thread per retry.
    static func readSystemProfilerOutput() -> Data? {
        let outcome = BoundedProcessInvocation.runSync(
            executableURL: URL(fileURLWithPath: "/usr/sbin/system_profiler"),
            arguments: ["-json", "SPBluetoothDataType"],
            timeout: readTimeout
        )
        guard case .exited(let data) = outcome else { return nil }
        return data
    }
}

enum BluetoothPairedDeviceReader {
    /// `nil` means the report could not be read at all; an empty array means the
    /// machine has no paired devices. The two stay distinct so a read failure is
    /// never displayed as an empty device list.
    static func parse(json: Data) -> [BluetoothDevice]? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              // The profiler wraps the sections in one more level, which JSON
              // reports as an array. A bare section is accepted too, so a
              // wrapped-versus-unwrapped change can never read as "no devices".
              let value = root["SPBluetoothDataType"] else {
            return nil
        }
        let sections: [[String: Any]]
        if let list = value as? [[String: Any]] {
            sections = list
        } else if let single = value as? [String: Any] {
            sections = [single]
        } else {
            return nil
        }

        var devices: [BluetoothDevice] = []
        // The addresses already listed, so one device draws one row.
        //
        // Every consumer treats the address as the device's identity:
        // `Identifiable.id` in the list, the battery-level lookup, the action
        // state and the pending disconnect confirmation. Two entries for one
        // address therefore draw the device twice, hand `ForEach` a duplicate id
        // — which SwiftUI leaves undefined — and share one set of state between
        // the two rows. The report can carry an address twice when a connect or
        // a disconnect is caught mid-flight, when a Mac has more than one
        // controller and the profiler reports a section per controller, or when
        // the paired-device database itself holds a duplicate. Reading the
        // collections connected-first makes that the precedence, so the entry
        // that survives is the one matching the state the device is in.
        var listedAddresses: Set<String> = []
        for section in sections {
            for (collectionKey, isConnected) in [
                ("device_connected", true),
                ("device_not_connected", false)
            ] {
                for entry in entries(from: section[collectionKey]) {
                    guard let properties = entry.properties,
                          let address = properties["device_address"] as? String,
                          !address.isEmpty,
                          !entry.name.isEmpty else {
                        continue
                    }
                    let key = BluetoothBatteryReader.normalizedAddress(address)
                    // An address the normalizer cannot reduce names no device,
                    // so two of them are not necessarily the same one and both
                    // stay.
                    if !key.isEmpty {
                        guard listedAddresses.insert(key).inserted else { continue }
                    }
                    let productID = BluetoothHexIdentifier.value(
                        from: properties["device_productID"] as? String
                    )
                    let vendorID = BluetoothHexIdentifier.value(
                        from: properties["device_vendorID"] as? String
                    )
                    let isUnpairedGhost = Self.isGhost(properties: properties)
                    let deviceKind = Self.kind(properties: properties)
                    let diagnosticRecord = AppleBluetoothAudioDiagnosticRecord.bluetooth(
                        name: entry.name,
                        address: address,
                        kind: deviceKind,
                        vendorID: vendorID,
                        productID: productID,
                        majorType: BluetoothDeviceKindResolver.majorTypeKeys
                            .compactMap { properties[$0] as? String }
                            .first,
                        minorType: BluetoothDeviceKindResolver.minorTypeKeys
                            .compactMap { properties[$0] as? String }
                            .first
                    )
                    devices.append(BluetoothDevice(
                        id: address,
                        name: entry.name,
                        kind: deviceKind,
                        isConnected: isConnected,
                        airPodsModel: AppleBluetoothAudioResolver.airPodsModel(
                            productID: productID,
                            vendorID: vendorID
                        ),
                        vendorID: vendorID,
                        productID: productID,
                        appleBluetoothAudioDiagnostic: diagnosticRecord,
                        isUnpairedGhost: isUnpairedGhost
                    ))
                }
            }
        }
        return devices
    }

    /// Each collection is a list whose entries map a device name to its
    /// properties. A single bare entry is accepted as well.
    private static func entries(from value: Any?) -> [(name: String, properties: [String: Any]?)] {
        let rawEntries: [Any]
        if let list = value as? [Any] {
            rawEntries = list
        } else if let single = value as? [String: Any], !single.isEmpty {
            rawEntries = [single]
        } else {
            return []
        }

        return rawEntries.flatMap { rawEntry -> [(name: String, properties: [String: Any]?)] in
            guard let entry = rawEntry as? [String: Any] else { return [] }
            return entry.map { (name: $0.key, properties: $0.value as? [String: Any]) }
        }
    }

    /// The class the report declares, resolved by the shared table. The
    /// resolution rules and the wording they cover live in
    /// `BluetoothDeviceKindResolver`, so the mapping is unit-tested against the
    /// strings macOS actually reports rather than against this call site.
    private static func kind(properties: [String: Any]) -> BluetoothDeviceKind {
        BluetoothDeviceKindResolver.kind(properties: properties)
    }

    /// A device the profiler could not classify: it carries neither
    /// `device_minorType` nor `device_minorClassOfDevice_string`. The system
    /// settings "My Devices" list shows only paired devices, and a
    /// never-paired scan entry is exactly the kind it omits, so this drives the
    /// panel's "hide devices not in System Settings" option. A device the stack
    /// has classified always carries one of those two keys.
    private static func isGhost(properties: [String: Any]) -> Bool {
        properties["device_minorType"] == nil
            && properties["device_minorClassOfDevice_string"] == nil
    }
}

/// CoreBluetooth supplies the app authorization and the asynchronous adapter
/// lifecycle; it is never used to enumerate devices. The paired-device database
/// comes from the system profiler above instead.
@MainActor
final class CoreBluetoothStateMonitor: NSObject, @preconcurrency CBCentralManagerDelegate, BluetoothStateMonitoring {
    var onStateChange: ((BluetoothAuthorizationStatus, BluetoothManagerState) -> Void)?
    private var centralManager: CBCentralManager?

    var authorization: BluetoothAuthorizationStatus {
        switch CBManager.authorization {
        case .notDetermined: .notDetermined
        case .allowedAlways: .allowed
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .restricted
        }
    }

    func start() {
        guard centralManager == nil else {
            publishState()
            return
        }
        centralManager = CBCentralManager(
            delegate: self,
            queue: nil,
            options: [CBCentralManagerOptionShowPowerAlertKey: false]
        )
        publishState()
    }

    func stop() {
        centralManager?.delegate = nil
        centralManager = nil
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        publishState()
    }

    private func publishState() {
        onStateChange?(authorization, managerState())
    }

    private func managerState() -> BluetoothManagerState {
        switch centralManager?.state ?? .unknown {
        case .unknown: .unknown
        case .resetting: .resetting
        case .unsupported: .unsupported
        case .unauthorized: .unauthorized
        case .poweredOff: .poweredOff
        case .poweredOn: .poweredOn
        @unknown default: .unknown
        }
    }
}



@MainActor
final class BluetoothDeviceController: ObservableObject {
    @Published private(set) var devices: [BluetoothDevice] = []
    /// The last successfully read devices, kept only in memory for this process.
    /// The panel draws these rows instantly while the fresh read is in flight,
    /// so reopening does not wait on the OS. Bounded and never written to disk:
    /// device names and addresses stay out of `UserDefaults`.
    private(set) var cachedDevices: [BluetoothDevice] = []
    private static let cachedDeviceLimit = 24
    /// Whether a device read has completed since the controller last released
    /// its transient state. The status panel reads it to tell "no devices yet"
    /// from "the list has not loaded again since reopening", so it can draw a
    /// cache-sized skeleton instead of an empty list during that window.
    @Published private(set) var hasLoadedDevices = false
    @Published private(set) var availability: BluetoothAvailability = .idle
    @Published private(set) var batteryLevels: [String: BluetoothBatteryLevel] = [:]
    @Published private(set) var batteryLevelsUpdatedAt: Date?
    /// The last successfully read levels, kept only in memory for this process.
    ///
    /// Reopening the panel publishes these at once while the fresh read runs, so
    /// the rows do not read as empty for the second or two `system_profiler`
    /// needs. The cache is bounded by `batteryLevelCacheLifetime` (levels drift
    /// slowly, but a level hours old would be a lie) and never written to disk:
    /// device addresses and levels stay out of `UserDefaults`. Published levels
    /// are still cleared when the claim is released; only this copy survives.
    private(set) var cachedBatteryLevels: [String: BluetoothBatteryLevel] = [:]
    private(set) var cachedBatteryLevelsReadAt: Date?
    /// The level map the row order was decided with when the panel opened.
    ///
    /// Rows rank devices with a battery reading ahead of devices without one. On
    /// a first open the report lands in two steps (the primary levels, then the
    /// accessory levels that fill in the rest), so a device gains its reading a
    /// frame after the rows are on screen. Ranking against the live map then
    /// lifted that row over its neighbour for a few frames. The order is decided
    /// once, from what was known when the panel opened, and does not move while
    /// it stays open.
    @Published private(set) var orderingBatteryLevels: [String: BluetoothBatteryLevel] = [:]

    /// The level map a surface should draw right now.
    ///
    /// The published map when a read has produced one, otherwise the last read,
    /// while it is still young and the radio is not known unreachable. The panel
    /// draws its cached device rows with this, so a row and its level arrive in
    /// the same paint instead of the level trailing the row by a frame or a read.
    var displayableBatteryLevels: [String: BluetoothBatteryLevel] {
        guard !batteryLevelsReadFailed else { return [:] }
        switch availability {
        case .idle, .initializing, .available:
            break
        case .authorizationNotDetermined, .authorizationDenied, .authorizationRestricted,
             .poweredOff, .unavailable, .failed:
            return [:]
        }
        if !batteryLevels.isEmpty {
            // The published map outlives the claim that read it, so it is aged
            // against the same window as the remembered one.
            guard let observedAt = batteryLevelsUpdatedAt,
                  now().timeIntervalSince(observedAt) <= batteryLevelCacheLifetime else { return [:] }
        }
        guard let readAt = cachedBatteryLevelsReadAt,
              now().timeIntervalSince(readAt) <= batteryLevelCacheLifetime else { return [:] }
        let connected = connectedAddressesForRead
        guard !connected.isEmpty else { return [:] }
        return cachedBatteryLevels.filter {
            connected.contains(BluetoothBatteryReader.normalizedAddress($0.key))
        }
    }

    /// A reopened panel draws cached levels only while they are this young. The
    /// fresh read that starts at the same moment replaces them, so the window
    /// bounds how long a stale level can stand in — not how long it is shown.
    /// Levels drift slowly, and half an hour keeps a level from another state of
    /// use (case charging in a bag, say) from being presented as current one.
    static let defaultBatteryLevelCacheLifetime: TimeInterval = 30 * 60
    private let batteryLevelCacheLifetime: TimeInterval
    /// Opening the panel right after a background refresh already has the level
    /// the system would report, so a demand-driven read inside this window is
    /// skipped. It is shorter than the safety-net poll (120 s), which is what
    /// keeps a skipped read from delaying a level that actually changed: the
    /// system's own notifications and the safety net still read on their own.
    static let defaultBatteryReadThrottle: TimeInterval = 30
    private let batteryReadThrottle: TimeInterval
    /// When the last level read completed and which connected devices it
    /// described. A demand inside the throttle window is skipped only while both
    /// still match what is on screen: a device that joined or left is something
    /// that read cannot vouch for.
    /// Identifies the accessory merge in flight so its answer, its deadline, and
    /// a newer read cannot publish each other's maps.
    private var accessoryMergeID: UInt64 = 0
    /// How long a level read waits for the second source before publishing what
    /// the report carries on its own.
    private let accessoryMergeDeadline: Duration
    private var lastBatteryReadCompletedAt: Date?
    private var lastBatteryReadConnectedAddresses: Set<String> = []
    /// Whether that read ran with the summary surface on screen. The summary is
    /// what asks the second source for charging state, so a read taken without
    /// it cannot stand in for one that needs it.
    private var lastBatteryReadCoveredSummarySurface = false
    /// Set by a system change or an explicit refresh so the next read happens
    /// even inside the throttle window.
    private var forcesNextBatteryRead = false
    /// The clock the cache ages against. Injected so a test can age it without
    /// waiting.
    private let now: @Sendable () -> Date
    @Published private(set) var nearbyBatteryDevices: [NearbyBluetoothBatteryDevice] = []
    /// Whether the last level read failed outright.
    ///
    /// `batteryLevels` cannot say it: an empty dictionary is also what a report
    /// without any readable level looks like.
    @Published private(set) var batteryLevelsReadFailed = false
    /// Whether a battery-level read has completed since the claim was taken, so
    /// the panel can keep a placeholder line until the first real reading lands.
    @Published private(set) var hasCompletedBatteryRead = false

    private let worker: any BluetoothPairedDeviceReading
    private let appleBluetoothAudioDiagnosticReporter: AppleBluetoothAudioDiagnosticReporter
    /// The state monitor is teardown-owned storage: `deinit` is nonisolated, so
    /// it is held `nonisolated(unsafe)` for that one read. `BluetoothStateMonitoring`
    /// is `@MainActor`, and `stop()` runs on the main actor through the hop in
    /// `deinit` rather than being called off the queue CoreBluetooth was created on.
    nonisolated(unsafe) private let stateMonitor: any BluetoothStateMonitoring
    private let batteryReader: any BluetoothBatteryReading
    /// `deinit` is nonisolated, and the scanner has to be stopped on the main
    /// actor because its CoreBluetooth manager and delegates were created there.
    /// This is teardown-owned storage, captured by the main-actor hop below.
    nonisolated(unsafe) private let nearbyBatteryScanner: (any BluetoothLEBatteryScanning)?
    /// The second battery source, read only for the devices the paired-device
    /// report carries no level for. Optional so a test can build a controller
    /// that never spawns `/usr/bin/pmset`.
    private let accessoryBatteryReader: (any BluetoothAccessoryBatteryReading)?
    private let notificationCenter: NotificationCenter
    private let workspaceNotificationCenter: NotificationCenter
    /// The AppKit and workspace registrations, kept in teardown-owned storage so
    /// a nonisolated `deinit` can release them.
    private let systemObservers: SystemEventObserverBag

    /// How often the safety net re-reads the paired-device database while a
    /// Bluetooth surface is visible. Connection notifications deliver the
    /// interesting changes, so this is deliberately slow.
    private let safetyNetInterval: Duration
    private let safetyNetSleep: @Sendable (Duration) async throws -> Void
    /// The connect/disconnect source for the safety net. Optional so a test can
    /// build a controller that never touches the system's Bluetooth service.
    /// Teardown-owned storage: `deinit` is nonisolated and reads it directly.
    nonisolated(unsafe)    private let connectionEvents: (any BluetoothConnectionEventMonitoring)?
    /// The accessory battery-change source. Optional so a test can build a
    /// controller that never touches the system's notification centre, and
    /// teardown-owned storage for the same reason the connect source is:
    /// `deinit` is nonisolated and reads it directly.
    nonisolated(unsafe) private let accessoryBatteryEvents: (any BluetoothAccessoryBatteryEventMonitoring)?
    private let connectionEventDebounceInterval: Duration
    private let connectionEventDebounceSleep: @Sendable (Duration) async throws -> Void
    /// The accessory battery debounce. It is longer than the connect/disconnect
    /// one on purpose: the power manager posts an accessory notification fairly
    /// often while that accessory discharges, and the safety-net poll still runs
    /// behind this as the source that catches whatever no notification delivered.
    private let accessoryBatteryEventDebounceInterval: Duration
    private let accessoryBatteryEventDebounceSleep: @Sendable (Duration) async throws -> Void
    /// Invalidates a debounce that a later stop or deactivate superseded, the
    /// same way `AsyncRequestGate` guards the other asynchronous paths here.
    private var connectionEventGate = AsyncRequestGate()
    private var isConnectionEventReadScheduled = false
    /// Set from the registration result, so "monitoring" means the system
    /// accepted the registration rather than that it was merely attempted.
    private var isMonitoringConnectionEventNotifications = false
    private var connectionEventRegistrationAttempted = false
    /// The accessory battery debounce latch and gate, shaped exactly like the
    /// connect-event pair above: one read per burst, and a late completion from a
    /// superseded debounce cannot start a read the next registration did not ask
    /// for.
    private var accessoryBatteryEventGate = AsyncRequestGate()
    private var isAccessoryBatteryEventReadScheduled = false
    /// Set from the registration result, so "monitoring" means the system
    /// accepted the registration rather than that it was merely attempted.
    private var isMonitoringAccessoryBatteryNotifications = false
    private(set) var isActive = false
    private var batteryRequestGate = AsyncRequestGate()
    /// Advanced by every valid connection event, before its debounce latch is
    /// consulted. A device snapshot carries the generation that was current when
    /// its profiler read started; only a snapshot from the current generation may
    /// release battery reads. A connection change therefore invalidates the
    /// battery gate immediately, not one debounce (or one profiler run) later.
    private var connectionGeneration: UInt64 = 0
    /// Advances whenever the connection-event registration is removed, so a
    /// consumer can reject state learned before an interval it could not observe.
    private var connectionObservationInterruptionEpoch: UInt64 = 0
    /// The connection generation the currently published device list was read
    /// under. It trails `connectionGeneration` from the first event until the
    /// next profiler read completes.
    private var deviceSnapshotGeneration: UInt64 = 0
    /// One device read at a time, with at most one coalesced follow-up. Without
    /// this, every trigger started its own `/usr/sbin/system_profiler` process.
    private var isDeviceReadInFlight = false
    private var isRefreshPending = false
    /// Identifies the current device read. A completion that belongs to a
    /// superseded token — invalidated, or abandoned by the watchdog — is
    /// discarded, so it can neither publish devices nor release the latch of the
    /// read that replaced it.
    private var readToken: UInt64 = 0
    /// Declares a read stuck once it has been outstanding for too long, so a
    /// hung `/usr/sbin/system_profiler` — a subprocess, so it can hang — cannot
    /// freeze the device row for the rest of the session. The worker moves the
    /// retry to a fresh queue, so the follow-up does not land behind the hung
    /// block on the queue it stalled.
    private let readWatchdog: ReadWatchdog
    private var batteryLevelsEnabled = false
    private var periodicRefreshTask: Task<Void, Never>?
    /// Counts refresh triggers that came from an event, a user action or a
    /// surface change. The safety net captures it before sleeping and skips its
    /// own read when one of those already ran, so a connection change is not
    /// followed by a redundant profiler pass.
    private var externalRefreshEpoch: UInt64 = 0
    /// Identifies the current safety-net task. A cancelled task's `defer` only
    /// clears the reference while it is still the current generation, so a
    /// stop/start pair in one main-actor turn cannot leave the new task
    /// untracked and uncancellable.
    private var periodicRefreshGeneration: UInt64 = 0
    private let nearbyBatteryCacheLifetime = BluetoothLEBatteryScanPolicy.resultLifetime
    private var nearbyBLEReadPermit: Set<UUID> = []
    private var nearbyBLEInitialReadPermit: Set<UUID> = []
    private var nearbyBLEInitialReadSuppressedUntil: [UUID: Date] = [:]
    private var nearbyBLEReadTokens: [UUID: DeviceOperationToken] = [:]
    private var nearbyBLEInitialReadTokens: [UUID: DeviceOperationToken] = [:]
    private var nearbyBatteryCacheExpirationTask: Task<Void, Never>?
    private var nearbyBatteryCacheGeneration: UInt64 = 0
    private var nearbyRowExpiryTask: Task<Void, Never>?
    private var nearbyRowExpiryGeneration: UInt64 = 0
    private var nearbyBatteryLevelsEnabled = true
    private var nearbyBLEEnabled = false
    private var nearbyBLEHiddenIDs: Set<UUID> = []
    private var nearbyPersistedSelections: [NearbyBLEDeviceSelection] = []
    private var nearbyBLEDiscoveryRequests: Set<String> = []
    private var nearbyBLEListVisible = true

    /// The names the system lists for this Mac, as the paired-device report
    /// reports them. A phone is only read over BLE when its name matches one of
    /// these; a stranger's phone broadcasts the same payload but is not listed.
    private var knownNearbyAppleDeviceNames: Set<String> {
        Set(devices.map(\.name).filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })
    }

    private func updateKnownNearbyAppleNames() {
        nearbyBatteryScanner?.setKnownAppleMobileDeviceNames(knownNearbyAppleDeviceNames)
    }

    private var nearbyBLEBackgroundRefreshEnabled = false
    private var nearbyBLEBackgroundSelectedIDs: Set<UUID> = []
    private var nearbyBLEBackgroundRefreshInterval: Duration?
    private var nearbyBLESystemSleeping = false
    private var nearbyBLEDisplaySleeping = false
    private var visibleNearbyBLERequests: [String: Set<UUID>] = [:]
    private var nearbyScannerGeneration: UInt64 = 0
    private var nearbyScannerCallbackIsInstalled = false

    /// The action in flight, or the failure still on screen, keyed by normalized
    /// address. No entry means the row reports the device's own state.
    @Published private(set) var deviceActionStates: [String: BluetoothDeviceActionState] = [:]

    /// The device whose disconnect is waiting for the user to confirm it, by
    /// normalized address.
    ///
    /// This belongs to the controller rather than to a view because the popover
    /// keeps its content view controller — and so its SwiftUI state — alive for a
    /// minute after a close, which is why a view's `onDisappear` never runs when
    /// the panel is closed from the summary. The panel's close is what has to
    /// cancel an unanswered confirmation, and `SystemStatusStore` already handles
    /// exactly that event for the battery page and the surface claim.
    @Published private(set) var pendingDisconnectConfirmation: String?

    @Published private(set) var nearbyBLECandidates: [NearbyBLEDeviceCandidate] = []
    @Published private(set) var nearbyBLEReadFailures: Set<UUID> = []
    @Published private(set) var isDiscoveringNearbyBLEDevices = false

    private let actionPerformer: any BluetoothDeviceActionPerforming
    private let actionTimeout: Duration
    private let actionTimeoutSleep: @Sendable (Duration) async throws -> Void
    private let failureVisibleDuration: Duration
    private let failureVisibleSleep: @Sendable (Duration) async throws -> Void
    private var actionTimeouts: [String: Task<Void, Never>] = [:]
    private var failureClearTasks: [String: Task<Void, Never>] = [:]
    /// Identifies the current request per device. A late completion from a
    /// superseded request must not decide the outcome of the one that replaced
    /// it — an action's result comes from its own request and report pair only.
    private var deviceActionTokens: [String: UInt64] = [:]
    /// Monotonic across the controller, so clearing the map can never hand an old
    /// token to a new request (a per-address gate would restart at zero).
    private var deviceActionTokenCounter: UInt64 = 0

    init(
        worker: any BluetoothPairedDeviceReading = SystemProfilerBluetoothPairedDeviceWorker(),
        appleBluetoothAudioDiagnosticReporter: AppleBluetoothAudioDiagnosticReporter = AppleBluetoothAudioDiagnosticReporter(),
        stateMonitor: any BluetoothStateMonitoring = CoreBluetoothStateMonitor(),
        batteryReader: any BluetoothBatteryReading = SystemProfilerBluetoothBatteryWorker(),
        accessoryBatteryReader: (any BluetoothAccessoryBatteryReading)? = nil,
        notificationCenter: NotificationCenter = .default,
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        safetyNetInterval: Duration = .seconds(120),
        safetyNetSleep: @escaping @Sendable (Duration) async throws -> Void = {
            // Tolerance lets the system coalesce the safety-net wake with
            // whatever else the process is doing; precision is irrelevant.
            try await Task.sleep(for: $0, tolerance: $0 / 5)
        },
        systemObservers: SystemEventObserverBag? = nil,
        connectionEvents: (any BluetoothConnectionEventMonitoring)? = nil,
        accessoryBatteryEvents: (any BluetoothAccessoryBatteryEventMonitoring)? = nil,
        connectionEventDebounceInterval: Duration = .milliseconds(750),
        connectionEventDebounceSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        accessoryBatteryEventDebounceInterval: Duration = .seconds(3),
        accessoryBatteryEventDebounceSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        readTimeout: Duration = .seconds(5),
        readTimeoutSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        actionPerformer: any BluetoothDeviceActionPerforming = IOBluetoothDeviceActionPerformer(),
        actionTimeout: Duration = .seconds(10),
        actionTimeoutSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        failureVisibleDuration: Duration = .seconds(4),
        failureVisibleSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        nearbyBatteryScanner: (any BluetoothLEBatteryScanning)? = nil,
        batteryLevelCacheLifetime: TimeInterval = BluetoothDeviceController.defaultBatteryLevelCacheLifetime,
        batteryReadThrottle: TimeInterval = BluetoothDeviceController.defaultBatteryReadThrottle,
        accessoryMergeDeadline: Duration = .milliseconds(250),
        now: @escaping @Sendable () -> Date = Date.init,
    ) {
        self.worker = worker
        self.appleBluetoothAudioDiagnosticReporter = appleBluetoothAudioDiagnosticReporter
        self.stateMonitor = stateMonitor
        self.batteryReader = batteryReader
        self.nearbyBatteryScanner = nearbyBatteryScanner
        self.accessoryBatteryReader = accessoryBatteryReader
        self.notificationCenter = notificationCenter
        self.workspaceNotificationCenter = workspaceNotificationCenter
        self.safetyNetInterval = safetyNetInterval
        self.safetyNetSleep = safetyNetSleep
        self.batteryLevelCacheLifetime = batteryLevelCacheLifetime
        self.batteryReadThrottle = batteryReadThrottle
        self.accessoryMergeDeadline = accessoryMergeDeadline
        self.now = now
        // The default bag reaches the same centers the controller was given, so
        // an injected `NotificationCenter` keeps driving the controller.
        self.systemObservers = systemObservers ?? SystemEventObserverBag(
            notificationCenter: notificationCenter,
            workspaceNotificationCenter: workspaceNotificationCenter
        )
        self.connectionEvents = connectionEvents
        self.accessoryBatteryEvents = accessoryBatteryEvents
        self.connectionEventDebounceInterval = connectionEventDebounceInterval
        self.connectionEventDebounceSleep = connectionEventDebounceSleep
        self.accessoryBatteryEventDebounceInterval = accessoryBatteryEventDebounceInterval
        self.accessoryBatteryEventDebounceSleep = accessoryBatteryEventDebounceSleep
        readWatchdog = ReadWatchdog(
            baseTimeout: readTimeout,
            maxTimeout: .seconds(60),
            sleep: readTimeoutSleep
        )
        self.actionPerformer = actionPerformer
        self.actionTimeout = actionTimeout
        self.actionTimeoutSleep = actionTimeoutSleep
        self.failureVisibleDuration = failureVisibleDuration
        self.failureVisibleSleep = failureVisibleSleep
        stateMonitor.onStateChange = { [weak self] authorization, managerState in
            self?.receiveSystemState(authorization: authorization, managerState: managerState)
        }
    }

    deinit {
        periodicRefreshTask?.cancel()
        nearbyBatteryCacheExpirationTask?.cancel()
        // Releasing the registrations here is the whole point: an observer token
        // that is never removed keeps the center's block alive for the life of
        // the process.
        systemObservers.removeAll()
        connectionEvents?.stop()
        accessoryBatteryEvents?.stop()
        // `CBCentralManager` retains its delegate, so the state monitor is never
        // deallocated while it is running. `stop()` has to run on the main actor,
        // which is the queue the manager was created with, so the reference is
        // captured and handed over instead of `self` being used after death.
        let stateMonitor = stateMonitor
        Task { @MainActor in stateMonitor.stop() }
        let nearbyBatteryScanner = nearbyBatteryScanner
        Task { @MainActor in
            nearbyBatteryScanner?.onDevicesChanged = nil
            nearbyBatteryScanner?.onCandidatesChanged = nil
            nearbyBatteryScanner?.onReadFailures = nil
            nearbyBatteryScanner?.onIsScanningChanged = nil
            _ = nearbyBatteryScanner?.setAllowedReadDeviceIDs([])
            nearbyBatteryScanner?.stop()
        }
    }


    var connectedDevices: [BluetoothDevice] {
        BluetoothDevicePresentation.grouped(devices).connected
    }

    /// Whether the controller has an event source at all.
    var hasConnectionEventSource: Bool {
        connectionEvents != nil
    }

    /// Whether connection notifications are being delivered right now.
    var isMonitoringConnectionEvents: Bool {
        isMonitoringConnectionEventNotifications
    }

    /// Whether the controller has an accessory battery-change source at all.
    var hasAccessoryBatteryEventSource: Bool {
        accessoryBatteryEvents != nil
    }

    /// Whether accessory battery notifications are being delivered right now.
    var isMonitoringAccessoryBatteryEvents: Bool {
        isMonitoringAccessoryBatteryNotifications
    }

    /// The app's current CoreBluetooth grant. Reading it never prompts; only
    /// starting the state monitor does.
    var authorization: BluetoothAuthorizationStatus {
        stateMonitor.authorization
    }

    /// A published mirror of `authorization` that changes only while the state
    /// monitor is active, so UI that needs to react to a permission decision
    /// (such as re-surfacing the Settings window after a system prompt) can
    /// subscribe without polling `CBManager.authorization` directly.
    @Published private(set) var authorizationStatus: BluetoothAuthorizationStatus = .notDetermined

    func prepareForPresentation() {
        guard !isActive else { return }
        let authorization = stateMonitor.authorization
        switch authorization {
        case .notDetermined:
            availability = .authorizationNotDetermined
        case .denied:
            availability = .authorizationDenied
        case .restricted:
            availability = .authorizationRestricted
        case .allowed:
            availability = .idle
        }
        if authorizationStatus != authorization {
            authorizationStatus = authorization
        }
    }

    func refreshAuthorizationStatus() {
        let authorization = stateMonitor.authorization
        if !isActive {
            switch authorization {
            case .notDetermined:
                availability = .authorizationNotDetermined
            case .denied:
                availability = .authorizationDenied
            case .restricted:
                availability = .authorizationRestricted
            case .allowed:
                availability = .idle
            }
        }
        if authorizationStatus != authorization {
            authorizationStatus = authorization
        }
    }

    static let legacyActivationToken = "bluetooth.legacy.activation"
    static let settingsActivationToken = "bluetooth.settings.activation"
    static let popoverActivationToken = "bluetooth.popover.activation"
    static let settingsPaneActivationToken = "bluetooth.settingsPane.activation"

    private var activationRequests: Set<String> = []

    var hasActivationOwnerOtherThanLegacy: Bool {
        activationRequests.contains { $0 != Self.legacyActivationToken }
    }

    /// Claims controller activation for one owner. Permission is never requested
    /// here; callers must already have an allowed grant.
    @discardableResult
    func requestActivation(_ token: String) -> Bool {
        guard BluetoothPanelActivation.shouldActivate(authorization: authorization) else { return false }
        activationRequests.insert(token)
        startMonitoringIfNeeded()
        if availability == .available { updateConnectionEventMonitoring() }
        return true
    }

    /// Explicit user-requested activation is the only path that may start the
    /// authorization flow from `.notDetermined`. Source-demand claims must use
    /// `requestActivation`, which never raises a permission prompt.
    @discardableResult
    func requestExplicitActivation(_ token: String) -> Bool {
        guard authorization == .notDetermined
                || BluetoothPanelActivation.shouldActivate(authorization: authorization) else { return false }
        activationRequests.insert(token)
        startMonitoringIfNeeded()
        if availability == .available { updateConnectionEventMonitoring() }
        return true
    }

    func releaseActivation(_ token: String) {
        guard activationRequests.remove(token) != nil else { return }
        if activationRequests.isEmpty { stopMonitoring() }
        else { updateConnectionEventMonitoring() }
    }

    /// Compatibility owner for existing standalone callers and tests.
    func activate() {
        activationRequests.insert(Self.legacyActivationToken)
        startMonitoringIfNeeded()
    }

    func deactivate() {
        releaseActivation(Self.legacyActivationToken)
    }

    /// Process teardown releases every claim; ordinary surfaces must release
    /// only their own token so another owner remains active.
    func shutdown() {
        activationRequests.removeAll()
        stopMonitoring()
    }

    private func startMonitoringIfNeeded() {
        guard !isActive else { return }
        isActive = true
        systemObservers.install(
            applicationActivated: { [weak self] in
                Task { @MainActor in self?.refreshAfterSystemEvent() }
            },
            didWake: { [weak self] in
                Task { @MainActor in self?.refreshAfterSystemEvent() }
            }
        )
        stateMonitor.start()
        schedulePeriodicRefresh()
    }

    private func stopMonitoring() {
        guard isActive else { return }
        isActive = false
        invalidateDeviceRead()
        stopNearbyBatteryScanner(clearResults: true)
        batteryLevelRequests.removeAll()
        backgroundBatteryLevelRequests.removeAll()
        forcesNextBatteryRead = false
        updateBatteryLevelRequests()
        stopAccessoryBatteryEvents()
        stopPeriodicRefresh()
        systemObservers.removeAll()
        stateMonitor.stop()
        clearDeviceActions()
        availability = .idle
    }

    /// Drops data that can be read again when the final consumer goes away.
    ///
    /// This is separate from `deactivate()` because the controller does not own
    /// the shared profiler cache. A demand coordinator can stop this controller
    /// without invalidating a report another controller or reader is using.
    func releaseTransientState() {
        if isActive {
            deactivate()
        }
        invalidateDeviceRead()
        stopNearbyBatteryScanner(clearResults: true)
        // The level stays: it is the same in-memory reading the reopened panel
        // would draw a moment later, and blanking here is what made every
        // reopen wait for a fresh read. `displayableBatteryLevels` ages it.
        invalidateBatteryReadKeepingLevels()
        clearDeviceActions()
        // The rows stay too. They are the same in-memory list the reopened panel
        // would draw, and dropping them only to redraw an identical list from the
        // cache is what made the section flash on every reopen. The next read
        // replaces them only if it differs, and a radio that went away still
        // clears them below (`receiveSystemState`).
        nearbyBLEDiscoveryRequests.removeAll()
        visibleNearbyBLERequests.removeAll()
        nearbyBatteryCacheExpirationTask?.cancel()
        nearbyBatteryCacheExpirationTask = nil
        nearbyBatteryCacheGeneration &+= 1
        nearbyRowExpiryTask?.cancel()
        nearbyRowExpiryTask = nil
        nearbyRowExpiryGeneration &+= 1
        availability = .idle
    }

    /// Clears the cached device rows the panel would otherwise draw while a
    /// fresh read is in flight.
    ///
    /// The cache exists so reopening the panel shows last-known names instantly
    /// instead of waiting on the OS read. That tradeoff only makes sense while
    /// Bluetooth is reachable: once the radio is switched off the monitoring is
    /// suspended with no read coming to overwrite the cache, so the cached
    /// rows — with their stale connected markers — would keep rendering until
    /// the radio turns back on. This drops them on the power-off path while
    /// leaving the ordinary panel-close/reopen cache alone (that path still
    /// goes through `releaseTransientState`, which keeps `cachedDevices`).
    func clearCachedDevicesForPowerOff() {
        cachedDevices = []
        devices = []
        hasLoadedDevices = false
        clearDeviceActions()
    }

    func refresh(isSafetyNet: Bool = false) {
        guard isActive, availability == .available else { return }
        performDeviceRefresh(isSafetyNet: isSafetyNet)
    }

    /// Retries a device read after a `.failed` read without an app restart.
    ///
    /// Only `.failed` is retryable: a powered-off, unauthorized or unavailable
    /// radio is refused, so a manual refresh never starts a read that cannot
    /// succeed. The retry still goes through the single-read latch and the
    /// merged-follow-up rule, so repeated taps cannot storm `system_profiler`
    /// or start a permanent poll. The `.failed` state is kept until the retry
    /// actually succeeds, so last-known devices are never painted as live.
    func retryDeviceReadAfterFailure() {
        guard isActive, availability == .failed else { return }
        forcesNextBatteryRead = true
        performDeviceRefresh(isSafetyNet: false)
    }

    private func performDeviceRefresh(isSafetyNet: Bool) {
        if !isSafetyNet {
            externalRefreshEpoch &+= 1
        }
        // Coalesce bursts: at most one read and one follow-up are retained,
        // whatever order the triggers arrive in.
        guard !isDeviceReadInFlight else {
            isRefreshPending = true
            return
        }
        isDeviceReadInFlight = true
        readToken &+= 1
        let token = readToken
        // The list this read is about to fetch describes the connections at this
        // generation. A connection event that lands while the profiler runs moves
        // the generation on, so this completion publishes devices but cannot
        // release battery reads.
        let snapshotGeneration = connectionGeneration
        readWatchdog.arm { [weak self] in
            self?.abandonTimedOutRead(token: token)
        }
        worker.read { [weak self] result in
            Task { @MainActor [weak self] in
                // A completion that arrives after the read was declared stuck,
                // or after a later trigger superseded it, belongs to a retired
                // token: it must not release the latch of the read that
                // replaced it, let alone publish over it.
                guard let self, token == self.readToken else { return }
                self.readWatchdog.cancel()
                self.readWatchdog.recordSuccess()
                self.isDeviceReadInFlight = false
                guard self.isActive else { return }
                switch result {
                case let .success(devices):
                    devices.compactMap(\.appleBluetoothAudioDiagnostic).forEach {
                        self.appleBluetoothAudioDiagnosticReporter.report($0)
                    }
                    // Publish only what changed. The safety net re-reads the
                    // same list every couple of minutes, and a reopen reads it
                    // once more: republishing an unchanged list re-renders every
                    // row for no reason, which reads as the list flashing. The
                    // profiler does not promise a stable order between reads, so
                    // known devices keep the row they already have and only new
                    // ones are appended.
                    let ordered = Self.orderKeepingPreviousRows(devices, previous: self.devices)
                    if self.devices != ordered {
                        self.devices = ordered
                    }
                    // Expire primary and accessory values even without battery
                    // demand; the next read may be delayed or never requested.
                    let connected = self.connectedBatteryLevels(self.batteryLevels)
                    if self.batteryLevels != connected {
                        self.batteryLevels = connected
                    }
                    self.deviceSnapshotGeneration = snapshotGeneration
                    let cached = Array(ordered.prefix(Self.cachedDeviceLimit))
                    if self.cachedDevices != cached {
                        self.cachedDevices = cached
                    }
                    if !self.hasLoadedDevices {
                        self.hasLoadedDevices = true
                    }
                    // The BLE route matches a phone's advertised name against
                    // this list, so it has to follow the report as it lands.
                    self.updateKnownNearbyAppleNames()
                    self.reconcileDeviceActions()
                    if self.availability != .available {
                        self.availability = .available
                    }
                    // A failed read retires the safety net, so a successful
                    // recovery (a manual refresh after `.failed`) has to rebuild
                    // it; otherwise the recovered session would stop polling at
                    // the next tick and never notice another change.
                    if self.periodicRefreshTask == nil {
                        self.schedulePeriodicRefresh()
                    }
                    self.refreshBatteryLevels()
                case .poweredOff:
                    self.availability = .poweredOff
                    self.clearBatteryLevels()
                    self.stopPeriodicRefresh()
                case .unavailable:
                    self.availability = .unavailable
                    self.clearBatteryLevels()
                    self.stopPeriodicRefresh()
                case .failed:
                    self.availability = .failed
                    self.clearBatteryLevels()
                    // No poll can succeed while the read is failing, so the
                    // connection-event registration goes with it: otherwise the
                    // controller would hold a live event registration with no
                    // poll behind it, which is a state no other branch leaves.
                    self.stopPeriodicRefresh()
                }
                if self.isRefreshPending {
                    self.isRefreshPending = false
                    self.refresh(isSafetyNet: isSafetyNet)
                }
            }
        }
    }

    /// Performs the paired-device refresh requested by the user and explicitly
    /// asks the Nearby scanner for a new bounded scan when its surface is active.
    /// The ordinary safety-net `refresh()` path never reaches CoreBluetooth.
    func refreshFromUser() {
        // The user asked: never answer with the throttle window.
        forcesNextBatteryRead = true
        if availability == .failed {
            // A failed read blocks the ordinary `.available`-only `refresh()`;
            // the user explicitly asking is the one signal allowed to retry it.
            retryDeviceReadAfterFailure()
        } else {
            refresh()
        }
        guard isNearbyBLEScannerDemanded else { return }
        // A user asking for a refresh is the one signal that may retry a device
        // automatic scans have given up on — for example one whose pairing
        // prompt was declined. The suspension exists to keep the prompt from
        // returning on its own; it must not survive the user asking again.
        nearbyBatteryScanner?.resumeSuspendedReads()
        nearbyBatteryScanner?.refresh()
    }

    /// A system read never returned. Ignore its late completion, release the
    /// single-read latch so the controller is not stuck forever, and start the
    /// coalesced follow-up. The worker moves that retry to a fresh queue, which
    /// is what makes this recovery actually run instead of landing behind the
    /// block that is still hung.
    private func abandonTimedOutRead(token: UInt64) {
        guard token == readToken else { return }
        readToken &+= 1
        isDeviceReadInFlight = false
        // The follow-up started below consumes the coalesced trigger, so the
        // flag has to be cleared here. Leaving it set made the replacement read
        // consume an already-consumed trigger and run one extra profiler pass
        // after every timeout.
        isRefreshPending = false
        refresh()
    }

    /// Invalidates any in-flight device read. The completion that belongs to the
    /// invalidated read is discarded, so the latch has to be released here or no
    /// later refresh could ever start. The watchdog is disarmed for the same
    /// reason: nothing is outstanding any more, and its timeout would otherwise
    /// abandon a read that is already gone. Recording a success with the
    /// cancellation resets the backoff, so a session that deactivated after a
    /// timeout starts again from the 5 s base instead of the previous penalty.
    private func invalidateDeviceRead() {
        readToken &+= 1
        readWatchdog.cancel()
        readWatchdog.recordSuccess()
        isDeviceReadInFlight = false
        isRefreshPending = false
    }

    /// Surfaces that need battery levels, by token. Two of them share this need
    /// — the summary row (for the AirPods it reports) and the detail page (for
    /// every device) — and SwiftUI may run the outgoing surface's disappear hook
    /// either before or after the incoming surface's appear hook. A count makes
    /// the outcome independent of that order, where a single boolean let the
    /// last writer win and left the detail page reading nothing.
    private var batteryLevelRequests: Set<String> = []
    private var backgroundBatteryLevelRequests: Set<String> = []

    /// Applies the Apple-device feature and persisted UUID metadata. UUIDs are
    /// identities, not a read allowlist; a read still requires a visible row.
    func configureNearbyBLEDevices(
        enabled: Bool,
        knownIDs _: Set<UUID>,
        hiddenIDs: Set<UUID>,
        batteryLevelsEnabled: Bool = true,
        listVisible: Bool = true,
        persistedSelections: [NearbyBLEDeviceSelection] = []
    ) {
        let oldHiddenIDs = nearbyBLEHiddenIDs
        guard nearbyBLEEnabled != enabled
            || nearbyBLEHiddenIDs != hiddenIDs || nearbyBatteryLevelsEnabled != batteryLevelsEnabled
            || nearbyBLEListVisible != listVisible || nearbyPersistedSelections != persistedSelections else { return }
        nearbyBatteryLevelsEnabled = batteryLevelsEnabled
        nearbyBLEEnabled = enabled
        nearbyBLEHiddenIDs = hiddenIDs
        nearbyBLEListVisible = listVisible
        nearbyPersistedSelections = persistedSelections
        nearbyBatteryScanner?.setAppleMobileBatteryReadsEnabled(enabled)
        updateKnownNearbyAppleNames()
        let newlyHidden = hiddenIDs.subtracting(oldHiddenIDs)
        if !newlyHidden.isEmpty { nearbyBatteryScanner?.revokeReadDeviceIDs(newlyHidden) }
        nearbyBatteryDevices.removeAll { hiddenIDs.contains($0.id) }
        nearbyBLEReadFailures.subtract(hiddenIDs)
        if !enabled {
            if !nearbyBatteryDevices.isEmpty { nearbyBatteryDevices = [] }
            if !nearbyBLEReadFailures.isEmpty { nearbyBLEReadFailures = [] }
            nearbyBLECandidates = []
        }
        scheduleNearbyRowExpiry()
        updateNearbyBatteryScanner()
    }

    /// Compatibility with the 1.5 presentation-state path: a surface that
    /// explicitly opted into Nearby readings claims the scanner. The actual
    /// read permit still comes from visible rows, so this cannot widen reads.
    func requestNearbyBatteryDevices(_ token: String) {
        requestNearbyBLEDiscovery(token)
    }

    /// Compatibility with the 1.5 presentation-state path. Releasing a scan
    /// claim keeps cached readings only when the caller says the surface may
    /// come back; an opt-out still clears them.
    func releaseNearbyBatteryDevices(_ token: String, keepingResults: Bool = false) {
        let wasClaimed = nearbyBLEDiscoveryRequests.remove(token) != nil
        releaseVisibleNearbyBLEDevices(token)
        if wasClaimed || !keepingResults {
            updateNearbyBatteryScanner()
        }
        if !keepingResults, nearbyBLEDiscoveryRequests.isEmpty {
            if !nearbyBatteryDevices.isEmpty { nearbyBatteryDevices = [] }
            if !nearbyBLEReadFailures.isEmpty { nearbyBLEReadFailures = [] }
            nearbyBLECandidates = []
        }
    }

    /// Requests a bounded discovery scan. Discovery does not add UUIDs to the
    /// GATT read permit.
    func requestNearbyBLEDiscovery(_ token: String) {
        guard nearbyBLEEnabled else { return }
        let inserted = nearbyBLEDiscoveryRequests.insert(token).inserted
        let wasRunning = nearbyBatteryScanner?.isRunning == true
        updateNearbyBatteryScanner()
        if inserted, wasRunning, isNearbyBLEScannerDemanded {
            nearbyBatteryScanner?.refresh()
        }
    }

    func refreshNearbyBLEDiscovery(_ token: String) {
        guard nearbyBLEEnabled,
              nearbyBLEDiscoveryRequests.contains(token),
              isNearbyBLEScannerDemanded else { return }
        nearbyBatteryScanner?.refresh()
    }

    func releaseNearbyBLEDiscovery(_ token: String) {
        guard nearbyBLEDiscoveryRequests.remove(token) != nil else { return }
        updateNearbyBatteryScanner()
    }

    /// Read eligibility is limited to UUID rows actually visible in an active
    /// Bluetooth summary panel; known metadata never grants a read.
    func setVisibleNearbyBLEDevices(_ ids: Set<UUID>, for token: String) {
        visibleNearbyBLERequests[token] = ids
        updateNearbyBatteryScanner()
    }

    func setNearbyBLEBackgroundRefresh(enabled: Bool, selectedIDs: Set<UUID>, interval: Duration? = nil) {
        guard nearbyBLEBackgroundRefreshEnabled != enabled
            || nearbyBLEBackgroundSelectedIDs != selectedIDs
            || nearbyBLEBackgroundRefreshInterval != interval else { return }
        nearbyBLEBackgroundRefreshEnabled = enabled
        nearbyBLEBackgroundSelectedIDs = selectedIDs
        nearbyBLEBackgroundRefreshInterval = enabled ? interval : nil
        nearbyBatteryScanner?.setBackgroundRefreshInterval(nearbyBLEBackgroundRefreshInterval)
        updateNearbyBatteryScanner()
    }

    func setSystemSleeping(_ sleeping: Bool) {
        guard nearbyBLESystemSleeping != sleeping else { return }
        nearbyBLESystemSleeping = sleeping
        if sleeping {
            nearbyBatteryScanner?.stop()
            if isDiscoveringNearbyBLEDevices { isDiscoveringNearbyBLEDevices = false }
        } else {
            updateNearbyBatteryScanner()
        }
    }

    /// Display sleep pauses nearby BLE work for the same reason system sleep
    /// does: the screen is off, so no surface can show a battery level, and
    /// the radio would keep waking for scans nothing reads. A display wake
    /// restores whatever demand remains; the store's popover-visible path
    /// repairs a missed screensDidWake.
    func setDisplaySleeping(_ sleeping: Bool) {
        guard nearbyBLEDisplaySleeping != sleeping else { return }
        nearbyBLEDisplaySleeping = sleeping
        if sleeping {
            nearbyBatteryScanner?.stop()
            if isDiscoveringNearbyBLEDevices { isDiscoveringNearbyBLEDevices = false }
        } else {
            updateNearbyBatteryScanner()
        }
    }

    var backgroundReadNearbyBLEDeviceIDs: Set<UUID> {
        nearbyBLEBackgroundRefreshEnabled
            ? nearbyBLEBackgroundSelectedIDs.subtracting(nearbyBLEHiddenIDs)
            : []
    }

    func releaseVisibleNearbyBLEDevices(_ token: String) {
        guard visibleNearbyBLERequests.removeValue(forKey: token) != nil else { return }
        updateNearbyBatteryScanner()
    }

    /// Claims battery levels for a surface. The read starts when the first
    /// claim arrives and stops when the last one is released.
    func requestBatteryLevels(_ token: String) {
        guard batteryLevelRequests.insert(token).inserted else {
            // The claim is already held: keep the reading warm.
            refreshBatteryLevels()
            return
        }
        updateBatteryLevelRequests()
    }

    /// Claims event-driven accessory battery updates while the app is in the
    /// background. Callers must have an explicit user opt-in; this does not
    /// start a periodic timer or BLE discovery.
    func requestBackgroundBatteryLevels(_ token: String) {
        backgroundBatteryLevelRequests.insert(token)
        requestBatteryLevels(token)
        updateAccessoryBatteryEvents()
    }

    func releaseBackgroundBatteryLevels(_ token: String) {
        backgroundBatteryLevelRequests.remove(token)
        releaseBatteryLevels(token)
        updateAccessoryBatteryEvents()
    }

    /// Releases a surface's claim, whatever the order it arrives in.
    func releaseBatteryLevels(_ token: String) {
        guard batteryLevelRequests.remove(token) != nil else { return }
        updateBatteryLevelRequests()
    }

    private func updateBatteryLevelRequests() {
        let enabled = !batteryLevelRequests.isEmpty
        guard batteryLevelsEnabled != enabled else {
            if enabled {
                refreshBatteryLevels()
                updateAccessoryBatteryEvents()
            }
            return
        }
        batteryLevelsEnabled = enabled
        // The last level stays on screen through a released claim. It is the same
        // in-memory reading the panel is about to redraw, and blanking it here is
        // what made every reopen wait for a fresh read. `displayableBatteryLevels`
        // ages it; a device that left is pruned by the next device list.
        invalidateBatteryReadKeepingLevels()
        // The registration follows the claim: it is only worth holding while a
        // surface is actually showing levels.
        updateAccessoryBatteryEvents()
        if enabled {
            refreshBatteryLevels()
        }
    }

    /// Whether a visible surface has asked for battery levels.
    var isBatteryLevelsRequested: Bool {
        batteryLevelsEnabled
    }

    /// Surfaces that show Bluetooth device state, by token. Every claim is
    /// recorded so insertion and removal stay order-independent, but only the
    /// popover-level claim sustains the safety-net poll.
    private var visibleSurfaces: Set<String> = []

    /// The popover-level claim. `SystemStatusStore` holds it while the popover is
    /// open and releases it on close, so it is the only claim that can start the
    /// poll. The view-level claim (`"bluetooth.summary.surface"` in
    /// `BluetoothStatusView`) is released
    /// only from SwiftUI `onDisappear`, and the popover's content view
    /// controller is retained after close: a skipped `onDisappear` would
    /// otherwise leave the claim set non-empty and restart a 120 s poll for the
    /// life of the process. A view claim may only narrow this one, never
    /// sustain the poll on its own.
    static let popoverSurfaceToken = "bluetooth.popover"
    static let bluetoothSummarySurfaceToken = "bluetooth.summary.surface"

    /// Whether the popover is showing Bluetooth device state. A leaked view
    /// claim cannot make this true.
    var hasVisibleSurface: Bool {
        visibleSurfaces.contains(Self.popoverSurfaceToken)
    }

    private var hasBluetoothSummarySurface: Bool {
        visibleSurfaces.contains(Self.bluetoothSummarySurfaceToken)
    }

    /// Whether the safety-net poll is running.
    var isSafetyNetPolling: Bool {
        periodicRefreshTask != nil
    }

    /// Claims the safety net for a visible Bluetooth surface.
    func holdVisibleSurface(_ token: String) {
        guard visibleSurfaces.insert(token).inserted else { return }
        if token == Self.popoverSurfaceToken || visibleSurfaces.count == 1 {
            // The rows are about to be drawn: fix the battery-first order now,
            // from the reading that is already known, instead of re-ranking it
            // when the report lands a frame later.
            let ordering = displayableBatteryLevels
            if orderingBatteryLevels != ordering { orderingBatteryLevels = ordering }
        }
        schedulePeriodicRefresh()
        updateNearbyBatteryScanner()
    }

    /// Releases a surface's claim, whatever order it arrives in. Releasing the
    /// popover claim stops the poll even while a view claim is still held.
    func releaseVisibleSurface(_ token: String) {
        guard visibleSurfaces.remove(token) != nil else { return }
        if !hasVisibleSurface { stopPeriodicRefresh() }
        // Settings may still own discovery without a panel. Recompute the
        // permit independently so closing the panel revokes GATT immediately.
        updateNearbyBatteryScanner()
    }

    private func receiveSystemState(
        authorization: BluetoothAuthorizationStatus,
        managerState: BluetoothManagerState
    ) {
        guard isActive else { return }
        let mappedAvailability = BluetoothAvailabilityMapper.preliminary(
            authorization: authorization,
            managerState: managerState
        )
        availability = mappedAvailability
        if authorizationStatus != authorization {
            authorizationStatus = authorization
        }
        if mappedAvailability != .available {
            nearbyBLESystemSleeping = true
        } else {
            nearbyBLESystemSleeping = false
        }

        switch mappedAvailability {
        case .available:
            schedulePeriodicRefresh()
            updateConnectionEventMonitoring()
            updateAccessoryBatteryEvents()
            refresh()
            updateNearbyBatteryScanner()
        case .initializing:
            // The radio is still resolving after an activation. A read is
            // expected to overwrite the rows, so the cached rows and the level
            // restored for them must stand: tearing them down here is what
            // blanked the panel for the first second of every reopen.
            break
        case .idle, .poweredOff, .unavailable, .failed,
             .authorizationNotDetermined, .authorizationDenied, .authorizationRestricted:
            invalidateDeviceRead()
            devices = []
            hasLoadedDevices = false
            clearDeviceActions()
            clearBatteryLevels()
            stopPeriodicRefresh()
            stopNearbyBatteryScanner(clearResults: true)
        }
    }

    private func refreshBatteryLevels() {
        guard batteryLevelsEnabled else { return }
        // Paint the last read before waiting on this one. This is the single point
        // every demand passes through, which is what makes the repaint independent
        // of three things that are not true at this moment: the claim count (a claim
        // can survive a close, because the popover's view is retained and may skip
        // its disappear hook, so the enable flag never flips), the monitoring
        // activation (closing the panel stops it, and the reopened panel's claim
        // arrives before it starts again), and the radio state (a reopen resolves to
        // `.idle` before the device read reports, while the rows are already drawn
        // from the cached list). The restore refuses on its own when the radio is
        // known unreachable.
        restoreCachedBatteryLevelsIfFresh()
        guard isActive, availability == .available else { return }
        // A battery read is only meaningful for the device list it will be merged
        // against. After a connection change the published list predates the
        // change, so a warm claim must wait for a profiler read from the current
        // generation instead of refreshing a level for a device that may have
        // just left.
        guard deviceSnapshotGeneration == connectionGeneration else { return }
        guard !isBatteryReadThrottled else { return }
        forcesNextBatteryRead = false
        let request = batteryRequestGate.advance()
        batteryReader.read { [weak self] levels in
            Task { @MainActor [weak self] in
                guard let self,
                      self.isActive,
                      self.batteryLevelsEnabled,
                      self.availability == .available,
                      self.batteryRequestGate.accepts(request) else {
                    return
                }
                // `nil` is a report that could not be read, which is a different
                // state from a report that carries no level for any device: the
                // panel reports it once instead of staying silent.
                let connectedLevels = levels.map { self.connectedBatteryLevels($0) }
                // Publish once. The report lands in two parts for the devices
                // it cannot describe — the primary levels, then the accessory
                // power source's — and publishing the first part alone took a
                // level off a row for a few frames before the second part put it
                // back. The second source is asked first instead, with a short
                // deadline so a source that never answers cannot hold the list
                // back.
                let needsAccessory = self.accessoryBatteryReader != nil
                    && BluetoothBatteryLevelFallback.isNeeded(
                        levels: connectedLevels,
                        devices: self.devices,
                        needsChargingState: self.hasBluetoothSummarySurface
                    )
                if needsAccessory {
                    self.startAccessoryMerge(
                        request: request,
                        primary: connectedLevels,
                        readFailed: levels == nil
                    )
                } else {
                    self.publishBatteryRead(
                        connectedLevels,
                        readFailed: levels == nil,
                        observedAt: self.now()
                    )
                }
            }
        }
    }

    /// Returns the fresh read in the row order already on screen. The profiler
    /// reports the same paired devices in an arbitrary order from read to read;
    /// taking that order as new would shuffle the rows for no change at all.
    private static func orderKeepingPreviousRows(
        _ next: [BluetoothDevice],
        previous: [BluetoothDevice]
    ) -> [BluetoothDevice] {
        guard !previous.isEmpty else { return next }
        let rank = Dictionary(
            previous.enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        return next.enumerated().sorted { lhs, rhs in
            let left = rank[lhs.element.id] ?? Int.max
            let right = rank[rhs.element.id] ?? Int.max
            if left != right { return left < right }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func connectedBatteryLevels(
        _ levels: [String: BluetoothBatteryLevel]
    ) -> [String: BluetoothBatteryLevel] {
        let connectedAddresses = Set(devices.filter(\.isConnected).map {
            BluetoothBatteryReader.normalizedAddress($0.id)
        })
        return levels.filter { connectedAddresses.contains(BluetoothBatteryReader.normalizedAddress($0.key)) }
    }

    /// Reads the accessory power sources for the devices the paired-device
    /// report carried no level for, and adds what they supply.
    ///
    /// The primary levels stay published while this read is in flight, and the
    /// merge copies them through untouched: this can add a level for a device the
    /// report cannot describe, and cannot change or remove one it can. The gate
    /// is the same request token, so a merge that lands after a newer read
    /// superseded this one is dropped rather than published over it.
    /// Publishes one level map: the failure line, the map, its observation time,
    /// and the copy the next open starts from.
    private func publishBatteryRead(
        _ levels: [String: BluetoothBatteryLevel]?,
        readFailed: Bool,
        observedAt: Date
    ) {
        if batteryLevelsReadFailed != readFailed {
            batteryLevelsReadFailed = readFailed
        }
        let next = levels ?? [:]
        if batteryLevels != next { batteryLevels = next }
        batteryLevelsUpdatedAt = readFailed ? nil : observedAt
        hasCompletedBatteryRead = true
        if readFailed {
            // A failed read proves the cache is not what the system currently
            // reports, so it must not be drawn on the next open.
            invalidateBatteryLevelCache()
        } else {
            recordBatteryLevelCache(next)
            recordBatteryReadCompletion()
        }
    }

    /// Asks the accessory power source to fill in the levels the report omits,
    /// and publishes the report and that answer together.
    ///
    /// The second source normally answers in tens of milliseconds; a source that
    /// never answers must not hold the list back, so a short deadline publishes
    /// the report on its own.
    private func startAccessoryMerge(
        request: UInt64,
        primary: [String: BluetoothBatteryLevel]?,
        readFailed: Bool
    ) {
        guard let accessoryBatteryReader else {
            publishBatteryRead(primary, readFailed: readFailed, observedAt: now())
            return
        }
        accessoryMergeID &+= 1
        let mergeID = accessoryMergeID
        let observedAt = now()
        accessoryBatteryReader.read { [weak self] accessories in
            Task { @MainActor [weak self] in
                guard let self,
                      self.accessoryMergeID == mergeID,
                      self.isActive,
                      self.batteryLevelsEnabled,
                      self.availability == .available,
                      self.batteryRequestGate.accepts(request) else {
                    return
                }
                self.accessoryMergeID &+= 1
                // A source that could not be read adds no failure of its own: the
                // primary read's verdict stands.
                guard let accessories else {
                    self.publishBatteryRead(primary, readFailed: readFailed, observedAt: observedAt)
                    return
                }
                // Resolve against the *current* device list, not the one captured
                // when the read started. A device can disconnect while `pmset`
                // runs; merging against that snapshot would hand a level to a
                // device that already left.
                let merged = BluetoothBatteryLevelFallback.merged(
                    levels: primary ?? [:],
                    accessories: accessories,
                    devices: self.devices
                )
                let failed = readFailed && merged.isEmpty
                self.publishBatteryRead(merged, readFailed: failed, observedAt: self.now())
            }
        }
        let deadline = accessoryMergeDeadline
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: deadline)
            guard let self,
                  self.accessoryMergeID == mergeID,
                  self.batteryRequestGate.accepts(request) else { return }
            self.accessoryMergeID &+= 1
            self.publishBatteryRead(primary, readFailed: readFailed, observedAt: observedAt)
        }
    }

    /// Advances the read gate so a completion from the previous snapshot cannot
    /// publish, without taking the level off screen. A connection change is the
    /// system's cue to re-read, not a reason to blank the rows while it does:
    /// the fresh device list decides which levels still apply, and a device that
    /// really left is pruned by the connected filter on the way through.
    private func invalidateBatteryReadKeepingLevels() {
        _ = batteryRequestGate.advance()
        accessoryMergeID &+= 1
        if batteryLevelsReadFailed { batteryLevelsReadFailed = false }
    }

    private func clearBatteryLevels() {
        _ = batteryRequestGate.advance()
        accessoryMergeID &+= 1
        if batteryLevelsReadFailed { batteryLevelsReadFailed = false }
        batteryLevels = [:]
        batteryLevelsUpdatedAt = nil
        hasCompletedBatteryRead = false
    }

    /// Remembers a completed read so the next claim can paint it before the
    /// fresh one lands. A report that carried no level for a connected device
    /// (an empty dictionary) is not a reading worth remembering: it would only
    /// make the next open read as "no battery" rather than "still loading".
    private func recordBatteryLevelCache(_ levels: [String: BluetoothBatteryLevel]?) {
        guard let levels, !levels.isEmpty else { return }
        cachedBatteryLevels = levels
        cachedBatteryLevelsReadAt = now()
    }

    /// Publishes the last read while its fresh replacement is in flight.
    ///
    /// The filter runs against the rows the panel is about to draw: right after
    /// reopening `devices` is empty and the cached rows stand in, so levels for
    /// devices that are no longer connected are dropped by the same rule the
    /// fresh read will apply. `hasCompletedBatteryRead` is set so the row keeps
    /// its two-line height instead of showing a loading placeholder under a
    /// level that is already on screen.
    private func restoreCachedBatteryLevelsIfFresh() {
        // A surface that still shows a published level outranks the cache: the
        // cache only stands in for the window in which the rows read empty.
        guard batteryLevels.isEmpty,
              let readAt = cachedBatteryLevelsReadAt,
              now().timeIntervalSince(readAt) <= batteryLevelCacheLifetime,
              !cachedBatteryLevels.isEmpty else { return }
        // A radio that is known to be unreachable corroborates nothing; only the
        // states the panel is still waiting on can take a cached level.
        switch availability {
        case .idle, .initializing, .available:
            break
        case .authorizationNotDetermined, .authorizationDenied, .authorizationRestricted,
             .poweredOff, .unavailable, .failed:
            return
        }
        let reference = devices.isEmpty ? cachedDevices : devices
        let connected = Set(reference.filter(\.isConnected).map {
            BluetoothBatteryReader.normalizedAddress($0.id)
        })
        let levels = cachedBatteryLevels.filter {
            connected.contains(BluetoothBatteryReader.normalizedAddress($0.key))
        }
        guard !levels.isEmpty else { return }
        // The published readers were cleared with the released claim, so the
        // cache only becomes current again together with the claim.
        batteryLevels = levels
        batteryLevelsUpdatedAt = readAt
        hasCompletedBatteryRead = true
        batteryLevelsReadFailed = false
    }

    /// Whether a read now would only repeat a report that a read moments ago
    /// already described. Only demand-driven reads are subject to it: every call
    /// site that responds to a system change or an explicit refresh sets
    /// `forcesNextBatteryRead` first.
    private var isBatteryReadThrottled: Bool {
        guard !forcesNextBatteryRead,
              !batteryLevels.isEmpty,
              let readAt = lastBatteryReadCompletedAt,
              now().timeIntervalSince(readAt) < batteryReadThrottle else { return false }
        // A summary surface that just appeared needs the second source's charging
        // state, which a read taken with no summary on screen never asked for.
        guard lastBatteryReadCoveredSummarySurface || !hasBluetoothSummarySurface else { return false }
        return connectedAddressesForRead == lastBatteryReadConnectedAddresses
    }

    /// The connected set a read started now would describe. Right after a
    /// reopen `devices` is still empty and the cached rows stand in, so the
    /// comparison follows the same rule the published levels do.
    private var connectedAddressesForRead: Set<String> {
        let reference = devices.isEmpty ? cachedDevices : devices
        return Set(reference.filter(\.isConnected).map {
            BluetoothBatteryReader.normalizedAddress($0.id)
        })
    }

    private func recordBatteryReadCompletion() {
        lastBatteryReadCompletedAt = now()
        lastBatteryReadConnectedAddresses = connectedAddressesForRead
        lastBatteryReadCoveredSummarySurface = hasBluetoothSummarySurface
    }

    /// Drops the cached levels when something known to contradict them happened:
    /// a connect/disconnect event, or a level read that failed. A radio state
    /// report is not one: activation churn resolves through `.idle` and
    /// `.initializing` on every reopen, and throwing a good level away there is
    /// exactly what left the rows empty. The restore refuses to paint while the
    /// radio is known unreachable, so keeping the level is safe.
    private func invalidateBatteryLevelCache() {
        cachedBatteryLevels = [:]
        cachedBatteryLevelsReadAt = nil
    }

    private var currentNearbyBLEReadPermit: Set<UUID> {
        guard nearbyBLEEnabled, nearbyBatteryLevelsEnabled,
              isActive,
              availability == .available,
              !nearbyBLESystemSleeping,
              !nearbyBLEDisplaySleeping,
              (hasVisibleSurface && hasBluetoothSummarySurface || nearbyBLEBackgroundRefreshEnabled) else { return [] }
        let visible = visibleNearbyBLERequests.values.reduce(into: Set<UUID>()) { $0.formUnion($1) }
        let permitted = nearbyBLEBackgroundRefreshEnabled
            ? visible.union(nearbyBLEBackgroundSelectedIDs)
            : visible
        return permitted.subtracting(nearbyBLEHiddenIDs)
    }

    private var isNearbyBLEScannerDemanded: Bool {
        isActive && availability == .available && nearbyBLEEnabled
            && !nearbyBLESystemSleeping
            && !nearbyBLEDisplaySleeping
            && (hasVisibleSurface && hasBluetoothSummarySurface || nearbyBLEBackgroundRefreshEnabled)
    }

    private var hasActiveNearbyBLEDiscoverySurface: Bool {
        hasVisibleSurface && hasBluetoothSummarySurface || nearbyBLEBackgroundRefreshEnabled
    }

    private var currentNearbyBLEInitialReadPermit: Set<UUID> {
        guard nearbyBLEEnabled, nearbyBatteryLevelsEnabled, nearbyBLEListVisible,
              isActive, availability == .available,
              !nearbyBLESystemSleeping,
              !nearbyBLEDisplaySleeping,
              (hasActiveNearbyBLEDiscoverySurface || nearbyBLEBackgroundRefreshEnabled),
              let nearbyBatteryScanner else { return [] }
        let now = Date()
        nearbyBLEInitialReadSuppressedUntil = nearbyBLEInitialReadSuppressedUntil.filter {
            BluetoothLEInitialReadPolicy.shouldSuppressInitialRead(until: $0.value, now: now)
        }
        // Discovery may widen the read to devices the user has never picked, so
        // it is a foreground-only affordance: the list has to be on screen for
        // a newly seen Apple device to earn a first read. A background refresh
        // owns its devices explicitly instead, and never reaches for "whatever
        // an iPhone in the room happened to advertise" while no panel is open.
        let discoveredAppleIDs: Set<UUID> = hasVisibleSurface && hasBluetoothSummarySurface
            ? Set(nearbyBatteryScanner.discoveredCandidates.filter { $0.vendor == .apple }.map(\.id))
            : []
        let backgroundIDs: Set<UUID> = nearbyBLEBackgroundRefreshEnabled
            ? nearbyBLEBackgroundSelectedIDs
            : []
        return BluetoothLEInitialReadPolicy.permittedCandidateIDs(
            enabled: nearbyBLEEnabled,
            batteryLevelsEnabled: nearbyBatteryLevelsEnabled,
            hasActiveDiscoverySurface: hasActiveNearbyBLEDiscoverySurface,
            showsDeviceList: nearbyBLEListVisible,
            candidateIDs: backgroundIDs.union(discoveredAppleIDs),
            hiddenIDs: nearbyBLEHiddenIDs
        ).subtracting(nearbyBLEReadPermit)
            .subtracting(nearbyBLEBackgroundRefreshEnabled
                ? []
                : BluetoothLEInitialReadPolicy.freshVerifiedIDs(nearbyPersistedSelections, now: now))
            .subtracting(Set(nearbyBLEInitialReadSuppressedUntil.compactMap { id, deadline in
                BluetoothLEInitialReadPolicy.shouldSuppressInitialRead(until: deadline, now: now) ? id : nil
            }))
    }

    private func updateNearbyBatteryScanner() {
        guard let nearbyBatteryScanner else {
            nearbyBLEReadPermit = currentNearbyBLEReadPermit
            nearbyBLEReadTokens = [:]
            nearbyBLEInitialReadTokens = [:]
            return
        }
        let newPermit = currentNearbyBLEReadPermit
        let newInitialPermit = currentNearbyBLEInitialReadPermit
        nearbyBLEReadPermit = newPermit
        nearbyBLEReadTokens = nearbyBatteryScanner.setAllowedReadDeviceIDs(newPermit)
        nearbyBLEInitialReadPermit = newInitialPermit
        nearbyBLEInitialReadTokens = nearbyBatteryScanner.setInitialReadCandidateIDs(newInitialPermit)
        if newInitialPermit.isEmpty { nearbyBLECandidates = [] }

        guard isNearbyBLEScannerDemanded else {
            if nearbyBatteryScanner.isRunning || nearbyScannerCallbackIsInstalled {
                stopNearbyBatteryScanner(clearResults: !nearbyBLEEnabled)
            } else if !nearbyBLEEnabled {
                if !nearbyBatteryDevices.isEmpty { nearbyBatteryDevices = [] }
                if !nearbyBLEReadFailures.isEmpty { nearbyBLEReadFailures = [] }
                nearbyBLECandidates = []
            }
            return
        }

        pruneNearbyBatteryCache(at: Date())
        guard !nearbyBatteryScanner.isRunning else { return }
        nearbyScannerGeneration &+= 1
        let generation = nearbyScannerGeneration
        nearbyScannerCallbackIsInstalled = true
        nearbyBatteryScanner.onDevicesChanged = { [weak self] devices in
            guard let self else { return }
            // Capture the read permit at callback time, before hopping to the main
            // actor. A revocation followed by re-selection cannot bless a stale
            // aggregate callback from the prior scanner session.
            let permitAtCallback = self.nearbyBLEReadPermit.union(self.nearbyBLEInitialReadPermit)
            let tokensAtCallback = self.nearbyBLEReadTokens.merging(
                self.nearbyBLEInitialReadTokens,
                uniquingKeysWith: { explicit, _ in explicit }
            )
            Task { @MainActor [weak self] in
                self?.receiveNearbyBatteryDevices(
                    devices,
                    permittedIDs: permitAtCallback,
                    tokens: tokensAtCallback,
                    generation: generation
                )
            }
        }
        nearbyBatteryScanner.onCandidatesChanged = { [weak self] candidates in
            Task { @MainActor [weak self] in
                guard let self, generation == self.nearbyScannerGeneration,
                      self.isNearbyBLEScannerDemanded else { return }
                _ = candidates
                self.updateNearbyBatteryScanner()
            }
        }
        nearbyBatteryScanner.onInitialReadCandidateCompleted = { [weak self] id, succeeded, token in
            Task { @MainActor [weak self] in
                guard let self, generation == self.nearbyScannerGeneration,
                      let token,
                      self.nearbyBLEReadTokens[id] == token
                        || self.nearbyBLEInitialReadTokens[id] == token else { return }
                let verifiedAt = self.nearbyPersistedSelections.first(where: { $0.id == id })?.batteryLastUpdated
                self.nearbyBLEInitialReadSuppressedUntil[id] = BluetoothLEInitialReadPolicy.attemptSuppressionExpiry(
                    attemptedAt: Date(),
                    succeeded: succeeded,
                    verifiedAt: verifiedAt
                )
                if !succeeded { self.nearbyBLEReadFailures.insert(id) }
                self.updateNearbyBatteryScanner()
            }
        }
        nearbyBatteryScanner.onReadFailures = { [weak self] failures in
            guard let self else { return }
            let tokensAtCallback = self.nearbyBLEReadTokens.merging(
                self.nearbyBLEInitialReadTokens,
                uniquingKeysWith: { explicit, _ in explicit }
            )
            Task { @MainActor [weak self] in
                guard let self, generation == self.nearbyScannerGeneration else { return }
                self.nearbyBLEReadFailures.formUnion(failures.filter {
                    guard let captured = tokensAtCallback[$0],
                          let current = self.nearbyBLEReadTokens[$0]
                            ?? self.nearbyBLEInitialReadTokens[$0] else { return false }
                    return captured == current
                })
            }
        }
        nearbyBatteryScanner.onIsScanningChanged = { [weak self] scanning in
            Task { @MainActor [weak self] in
                guard let self, generation == self.nearbyScannerGeneration else { return }
                if self.isDiscoveringNearbyBLEDevices != scanning { self.isDiscoveringNearbyBLEDevices = scanning }
            }
        }
        nearbyBatteryScanner.start()
        let scanning = nearbyBatteryScanner.isScanning
        if isDiscoveringNearbyBLEDevices != scanning { isDiscoveringNearbyBLEDevices = scanning }
        if !nearbyBatteryScanner.isRunning {
            nearbyBatteryScanner.onDevicesChanged = nil
            nearbyBatteryScanner.onCandidatesChanged = nil
            nearbyBatteryScanner.onInitialReadCandidateCompleted = nil
            nearbyBatteryScanner.onReadFailures = nil
            nearbyBatteryScanner.onIsScanningChanged = nil
            nearbyScannerCallbackIsInstalled = false
        }
    }

    private func stopNearbyBatteryScanner(clearResults: Bool) {
        nearbyScannerGeneration &+= 1
        nearbyBatteryCacheGeneration &+= 1
        nearbyBatteryCacheExpirationTask?.cancel()
        nearbyBatteryCacheExpirationTask = nil
        if let nearbyBatteryScanner {
            _ = nearbyBatteryScanner.setAllowedReadDeviceIDs([])
            nearbyBatteryScanner.onDevicesChanged = nil
            nearbyBatteryScanner.onCandidatesChanged = nil
            nearbyBatteryScanner.onInitialReadCandidateCompleted = nil
            nearbyBatteryScanner.onReadFailures = nil
            nearbyBatteryScanner.onIsScanningChanged = nil
            if nearbyBatteryScanner.isRunning || nearbyScannerCallbackIsInstalled {
                nearbyBatteryScanner.stop()
            }
        }
        nearbyBLEReadPermit = []
        nearbyBLEInitialReadPermit = []
        nearbyBLEReadTokens = [:]
        nearbyBLEInitialReadTokens = [:]
        nearbyScannerCallbackIsInstalled = false
        if isDiscoveringNearbyBLEDevices { isDiscoveringNearbyBLEDevices = false }
        if clearResults {
            if !nearbyBatteryDevices.isEmpty { nearbyBatteryDevices = [] }
            if !nearbyBLEReadFailures.isEmpty { nearbyBLEReadFailures = [] }
            nearbyBLECandidates = []
        } else {
            scheduleNearbyBatteryCacheExpiration()
        }
    }

    private func receiveNearbyBatteryDevices(
        _ devices: [NearbyBluetoothBatteryDevice],
        permittedIDs: Set<UUID>,
        tokens: [UUID: DeviceOperationToken],
        generation: UInt64
    ) {
        guard generation == nearbyScannerGeneration,
              isNearbyBLEScannerDemanded else { return }
        let accepted = devices.filter { device in
            guard let captured = tokens[device.id],
                  let current = nearbyBLEReadTokens[device.id]
                    ?? nearbyBLEInitialReadTokens[device.id] else { return false }
            return (0...100).contains(device.batteryLevel) &&
            permittedIDs.contains(device.id)
                && captured == current
        }
        let now = Date()
        var devicesByID: [UUID: NearbyBluetoothBatteryDevice] = [:]
        for device in nearbyBatteryDevices + accepted where
            !nearbyBLEHiddenIDs.contains(device.id)
                && now.timeIntervalSince(device.lastUpdated) <= nearbyBatteryCacheLifetime {
            devicesByID[device.id] = device
        }
        let ordered = devicesByID.values.sorted { $0.id.uuidString < $1.id.uuidString }
        if nearbyBatteryDevices != ordered { nearbyBatteryDevices = ordered }
        let remainingFailures = nearbyBLEReadFailures.subtracting(accepted.map(\.id))
        if nearbyBLEReadFailures != remainingFailures { nearbyBLEReadFailures = remainingFailures }
        scheduleNearbyBatteryCacheExpiration()
    }

    var nearbyAuthorizationTokenCount: Int {
        nearbyBLEReadTokens.count + nearbyBLEInitialReadTokens.count
    }

    private func pruneNearbyBatteryCache(at date: Date) {
        let freshDevices = nearbyBatteryDevices.filter {
            date.timeIntervalSince($0.lastUpdated) <= nearbyBatteryCacheLifetime
        }
        guard freshDevices != nearbyBatteryDevices else { return }
        nearbyBatteryDevices = freshDevices
        scheduleNearbyBatteryCacheExpiration()
    }

    private func scheduleNearbyBatteryCacheExpiration() {
        nearbyBatteryCacheExpirationTask?.cancel()
        nearbyBatteryCacheExpirationTask = nil
        guard let oldestUpdate = nearbyBatteryDevices.map(\.lastUpdated).min() else { return }
        nearbyBatteryCacheGeneration &+= 1
        let generation = nearbyBatteryCacheGeneration
        let expiry = oldestUpdate.addingTimeInterval(nearbyBatteryCacheLifetime)
        let delay = max(0, expiry.timeIntervalSinceNow)
        let sleepDuration = Duration.milliseconds(Int64((delay * 1_000).rounded(.up)))
        nearbyBatteryCacheExpirationTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: sleepDuration)
            } catch {
                return
            }
            guard let self, self.nearbyBatteryCacheGeneration == generation else { return }
            self.pruneNearbyBatteryCache(at: Date())
            self.scheduleNearbyBatteryCacheExpiration()
        }
    }

    private func scheduleNearbyRowExpiry() {
        nearbyRowExpiryTask?.cancel()
        nearbyRowExpiryTask = nil
        nearbyRowExpiryGeneration &+= 1
        let generation = nearbyRowExpiryGeneration
        let now = Date()
        guard nearbyBLEEnabled,
              let expiry = NearbyBLEDeviceCatalog.nextVerifiedRowExpiration(
                selections: nearbyPersistedSelections,
                now: now
              ) else { return }
        let delay = expiry.timeIntervalSince(now)
        nearbyRowExpiryTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(Int64((delay * 1_000).rounded(.up)))) }
            catch { return }
            guard let self, self.nearbyRowExpiryGeneration == generation else { return }
            self.objectWillChange.send()
            self.updateNearbyBatteryScanner()
            self.scheduleNearbyRowExpiry()
        }
    }

    private func refreshAfterSystemEvent() {
        guard isActive else { return }
        stateMonitor.start()
    }

    private func schedulePeriodicRefresh() {
        guard isActive, hasVisibleSurface, availability == .available else { return }
        updateConnectionEventMonitoring()
        updateAccessoryBatteryEvents()
        guard periodicRefreshTask == nil else { return }
        let interval = safetyNetInterval
        let sleep = safetyNetSleep
        periodicRefreshGeneration &+= 1
        let generation = periodicRefreshGeneration
        periodicRefreshTask = Task { @MainActor [weak self] in
            defer {
                // Only the task that is still current may clear the reference.
                // A stop can cancel this task and start a replacement in the
                // same main-actor turn, before this `defer` runs; clearing
                // unconditionally would leave the replacement untracked and
                // uncancellable.
                if let self, self.periodicRefreshGeneration == generation {
                    self.periodicRefreshTask = nil
                }
            }
            while !Task.isCancelled {
                let epoch = self?.externalRefreshEpoch
                do {
                    try await sleep(interval)
                } catch {
                    return
                }
                guard let self, self.isActive, self.hasVisibleSurface, self.availability == .available else {
                    return
                }
                // A connection or accessory notification may have refreshed the
                // list while this task was parked. Repeating the profiler run
                // would duplicate work the event already did.
                if let epoch, self.externalRefreshEpoch == epoch {
                    self.refresh(isSafetyNet: true)
                }
            }
        }
    }

    private func stopPeriodicRefresh() {
        // Invalidate the running task before cancelling it, so its `defer` can
        // tell that it has been superseded.
        periodicRefreshGeneration &+= 1
        periodicRefreshTask?.cancel()
        periodicRefreshTask = nil
        updateConnectionEventMonitoring()
        updateAccessoryBatteryEvents()
    }

    /// Connection events are needed by a visible Bluetooth surface, or by the
    /// icon source's lightweight background monitor claim. They replace a
    /// background polling timer for the always-present menu bar icon.
    private func updateConnectionEventMonitoring() {
        let shouldListen = isActive
            && availability == .available
            && (hasVisibleSurface || activationRequests.contains(IconSourceDemandBridge.batteryLevelsToken))
        if shouldListen { startConnectionEvents() }
        else { stopConnectionEvents() }
    }

    private func startConnectionEvents() {
        guard !connectionEventRegistrationAttempted, let connectionEvents else { return }
        connectionEventRegistrationAttempted = true
        // The handler arrives on IOBluetooth's own thread, so it hops to the
        // main actor before touching controller state.
        isMonitoringConnectionEventNotifications = connectionEvents.start { [weak self] in
            Task { @MainActor in self?.receiveConnectionEvent() }
        }
    }

    private func stopConnectionEvents() {
        guard connectionEventRegistrationAttempted else { return }
        connectionEventRegistrationAttempted = false
        connectionObservationInterruptionEpoch &+= 1
        _ = connectionEventGate.advance()
        isConnectionEventReadScheduled = false
        // Unconditional: a refused registration (`start` returned `false`) can
        // still have stored the handler, so the monitor is told to stop either
        // way and the teardown path has one shape. `stop()` is lock-guarded and
        // idempotent.
        isMonitoringConnectionEventNotifications = false
        connectionEvents?.stop()
    }

    var connectionObservationSnapshot: BluetoothConnectionObservationSnapshot {
        BluetoothConnectionObservationSnapshot(
            generation: connectionGeneration,
            interruptionEpoch: connectionObservationInterruptionEpoch,
            isActive: isMonitoringConnectionEventNotifications
        )
    }

    /// Accessory battery notifications only matter while a surface is showing
    /// levels: nothing else displays them, and the registration is a system
    /// resource the app should not hold for its lifetime. So the registration
    /// follows the battery claim and the visible surface together, where the
    /// connect registration follows the surface alone.
    private func updateAccessoryBatteryEvents() {
        guard isActive, batteryLevelsEnabled,
              (hasVisibleSurface || !backgroundBatteryLevelRequests.isEmpty),
              availability == .available else {
            stopAccessoryBatteryEvents()
            return
        }
        startAccessoryBatteryEvents()
    }

    private func startAccessoryBatteryEvents() {
        guard !isMonitoringAccessoryBatteryNotifications, let accessoryBatteryEvents else { return }
        // The handler arrives on the monitor's own queue, so it hops to the main
        // actor before touching controller state.
        isMonitoringAccessoryBatteryNotifications = accessoryBatteryEvents.start { [weak self] in
            Task { @MainActor in self?.receiveAccessoryBatteryEvent() }
        }
    }

    private func stopAccessoryBatteryEvents() {
        _ = accessoryBatteryEventGate.advance()
        isAccessoryBatteryEventReadScheduled = false
        // Unconditional, for the same reason the connect registration is: a
        // refused registration can still have stored the handler, so the monitor
        // is told to stop either way and teardown has one shape.
        isMonitoringAccessoryBatteryNotifications = false
        accessoryBatteryEvents?.stop()
    }

    /// One read per burst of accessory notifications. An accessory discharging
    /// posts these fairly often, so the burst is held for the longer interval and
    /// the read that follows re-fetches the report: the notification says the
    /// system's reading changed, which is exactly what a cached report cannot
    /// show.
    private func receiveAccessoryBatteryEvent() {
        guard isActive, isMonitoringAccessoryBatteryNotifications else { return }
        // The system reported a change in its own reading: the read this event
        // schedules is the whole point, so it must not fall inside the window.
        forcesNextBatteryRead = true
        guard !isAccessoryBatteryEventReadScheduled else { return }
        isAccessoryBatteryEventReadScheduled = true
        let request = accessoryBatteryEventGate.advance()
        let interval = accessoryBatteryEventDebounceInterval
        let sleep = accessoryBatteryEventDebounceSleep
        Task { @MainActor [weak self] in
            do {
                try await sleep(interval)
            } catch {
                guard let self, self.accessoryBatteryEventGate.accepts(request) else { return }
                self.isAccessoryBatteryEventReadScheduled = false
                return
            }
            guard let self, self.accessoryBatteryEventGate.accepts(request) else { return }
            self.isAccessoryBatteryEventReadScheduled = false
            guard self.isActive else { return }
            self.refresh()
        }
    }

    // MARK: - Device actions

    /// Asks for a confirmation before disconnecting a device. Only a connected
    /// input device needs one; anything else is ignored, so a stale view cannot
    /// put a question on screen that the policy would not ask.
    func requestDisconnectConfirmation(for device: BluetoothDevice) {
        guard BluetoothDeviceActionPolicy.requiresConfirmation(for: device) else { return }
        pendingDisconnectConfirmation = BluetoothBatteryReader.normalizedAddress(device.id)
    }

    /// Drops an unanswered confirmation. The row's cancel action calls this, and
    /// so does the panel closing.
    func cancelDisconnectConfirmation() {
        pendingDisconnectConfirmation = nil
    }

    /// Asks the system to toggle a device. The row's state changes when the
    /// report does, never because this call returned: the request only starts a
    /// wait that ends in the report changing or in a visible failure.
    func performDeviceAction(for device: BluetoothDevice) {
        guard isActive, availability == .available else { return }
        let address = BluetoothBatteryReader.normalizedAddress(device.id)
        switch deviceActionStates[address] {
        case .none, .failed:
            // Free, or a retry of a failure that is still on screen. The
            // superseded failure's clear no longer has anything to clear, so it
            // goes with the state it was armed for.
            failureClearTasks[address]?.cancel()
            failureClearTasks[address] = nil
        case .connecting, .disconnecting:
            // One action per device at a time.
            return
        }

        // Answering the question is what the tap does, so it is no longer pending.
        pendingDisconnectConfirmation = nil
        let action = BluetoothDeviceActionPolicy.action(for: device)
        deviceActionTokenCounter &+= 1
        let token = deviceActionTokenCounter
        deviceActionTokens[address] = token
        deviceActionStates[address] = action.inFlightState
        armActionTimeout(for: action, address: address, token: token)
        actionPerformer.setConnected(action == .connect, forAddress: address) { [weak self] accepted in
            guard !accepted else { return }
            Task { @MainActor [weak self] in
                // The token alone is not enough: the report can settle the
                // action — a sleeping device reconnecting on its own — before
                // this answer arrives, and the answer would then still match
                // the token it was issued for. Requiring the action to still be
                // in flight is what keeps a settled row from being failed by
                // its own late refusal, exactly as the timeout already does.
                guard let self,
                      self.deviceActionTokens[address] == token,
                      self.deviceActionStates[address] == action.inFlightState else { return }
                self.failDeviceAction(action, address: address)
            }
        }
    }

    /// Clears the actions whose target state the report now shows. This is the
    /// only way an action succeeds.
    private func reconcileDeviceActions() {
        guard !deviceActionStates.isEmpty else { return }
        for device in devices {
            let address = BluetoothBatteryReader.normalizedAddress(device.id)
            guard let state = deviceActionStates[address] else { continue }
            let reachedTarget = switch state {
            case .connecting: device.isConnected
            case .disconnecting: !device.isConnected
            case .failed: false
            }
            if reachedTarget {
                finishDeviceAction(address: address)
            }
        }
    }

    private func armActionTimeout(for action: BluetoothDeviceAction, address: String, token: UInt64) {
        actionTimeouts[address]?.cancel()
        let timeout = actionTimeout
        let sleep = actionTimeoutSleep
        actionTimeouts[address] = Task { @MainActor [weak self] in
            do {
                try await sleep(timeout)
            } catch {
                return
            }
            guard let self,
                  self.deviceActionTokens[address] == token,
                  self.deviceActionStates[address] == action.inFlightState else { return }
            self.failDeviceAction(action, address: address)
        }
    }

    private func failDeviceAction(_ action: BluetoothDeviceAction, address: String) {
        actionTimeouts[address]?.cancel()
        actionTimeouts[address] = nil
        deviceActionStates[address] = .failed(action)

        failureClearTasks[address]?.cancel()
        let visible = failureVisibleDuration
        let sleep = failureVisibleSleep
        failureClearTasks[address] = Task { @MainActor [weak self] in
            do {
                try await sleep(visible)
            } catch {
                return
            }
            guard let self, case .failed = self.deviceActionStates[address] else { return }
            self.deviceActionStates[address] = nil
            self.failureClearTasks[address] = nil
        }
    }

    private func finishDeviceAction(address: String) {
        actionTimeouts[address]?.cancel()
        actionTimeouts[address] = nil
        failureClearTasks[address]?.cancel()
        failureClearTasks[address] = nil
        // Dropped with the state: a settled action has no request left to
        // answer, so its token must not survive to admit a late completion.
        deviceActionTokens[address] = nil
        deviceActionStates[address] = nil
    }

    private func clearDeviceActions() {
        for task in actionTimeouts.values { task.cancel() }
        for task in failureClearTasks.values { task.cancel() }
        actionTimeouts.removeAll()
        failureClearTasks.removeAll()
        deviceActionTokens.removeAll()
        deviceActionStates.removeAll()
        pendingDisconnectConfirmation = nil
    }

    /// One read per burst of connect/disconnect notifications. macOS connects
    /// several devices at once (AirPods plus a Watch, say), and each
    /// notification would otherwise start its own profiler run.
    private func receiveConnectionEvent() {
        guard isActive, isMonitoringConnectionEventNotifications else { return }
        // The notification carries no address, so every event invalidates the
        // whole battery read. This happens before the debounce latch is consulted:
        // a second event in one burst must still clear, and a warm claim must not
        // restart a read against the pre-change device list.
        connectionGeneration &+= 1
        invalidateBatteryReadKeepingLevels()
        // The system just said the device set changed; the read that follows the
        // debounce is not a redundant reopen, so the throttle window is not its to obey.
        forcesNextBatteryRead = true
        guard !isConnectionEventReadScheduled else { return }
        isConnectionEventReadScheduled = true
        let request = connectionEventGate.advance()
        let interval = connectionEventDebounceInterval
        let sleep = connectionEventDebounceSleep
        Task { @MainActor [weak self] in
            do {
                try await sleep(interval)
            } catch {
                guard let self, self.connectionEventGate.accepts(request) else { return }
                self.isConnectionEventReadScheduled = false
                return
            }
            guard let self, self.connectionEventGate.accepts(request) else { return }
            self.isConnectionEventReadScheduled = false
            guard self.isActive else { return }
            self.refresh()
        }
    }
}
