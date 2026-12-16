import Foundation
import IOKit.ps
import OSLog

private let batteryMonitorLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "battery"
)

struct BatteryReading: Equatable, Sendable {
    var currentCapacity: Int
    var maxCapacity: Int
    var isCharging: Bool
    var isCharged: Bool = false
    var timeToFullChargeMinutes: Int? = nil
    var timeToEmptyMinutes: Int? = nil
    var isConnectedToPower: Bool
    var isPresent: Bool
}

protocol BatteryReadingProviding: AnyObject {
    func read() -> BatteryReading?
    /// True when `read()` performs synchronous IPC to a system daemon and must
    /// not run on the main thread. Fakes stay synchronous by default.
    var performsBlockingIPC: Bool { get }
}

extension BatteryReadingProviding {
    var performsBlockingIPC: Bool { false }
}

typealias IOPSNotificationCallback = @convention(c) (UnsafeMutableRawPointer?) -> Void
typealias IOPSRunLoopSourceFactory = (
    UnsafeMutableRawPointer?,
    IOPSNotificationCallback
) -> CFRunLoopSource?

private final class BatteryCallbackContext: @unchecked Sendable {
    weak var monitor: BatteryMonitor?

    init(monitor: BatteryMonitor) {
        self.monitor = monitor
    }
}

private final class BatteryReadResources: @unchecked Sendable {
    let reader: any BatteryReadingProviding

    init(reader: any BatteryReadingProviding) {
        self.reader = reader
    }
}

final class IOPSBatteryReader: BatteryReadingProviding {
    /// `IOPSCopyPowerSourcesInfo` is synchronous IPC to `powerd`; a wedged
    /// powerd after sleep must not freeze the menu-bar process's main thread.
    let performsBlockingIPC = true

    func read() -> BatteryReading? {
        guard
            let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard
                let description = IOPSGetPowerSourceDescription(snapshot, source)?
                    .takeUnretainedValue() as? [String: Any],
                let reading = Self.parse(description)
            else { continue }

            return reading
        }

        return nil
    }

    static func parse(_ description: [String: Any]) -> BatteryReading? {
        guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else {
            return nil
        }
        guard
            let current = integerValue(description[kIOPSCurrentCapacityKey]),
            let maximum = integerValue(description[kIOPSMaxCapacityKey])
        else { return nil }

        let rawTimeToFullCharge = integerValue(description[kIOPSTimeToFullChargeKey])
        let timeToFullCharge = rawTimeToFullCharge.flatMap { $0 > 0 ? $0 : nil }

        let timeToEmpty = integerValue(description[kIOPSTimeToEmptyKey])
            .flatMap { $0 > 0 ? $0 : nil }

        return BatteryReading(
            currentCapacity: current,
            maxCapacity: maximum,
            isCharging: description[kIOPSIsChargingKey] as? Bool ?? false,
            isCharged: description[kIOPSIsChargedKey] as? Bool ?? false,
            timeToFullChargeMinutes: timeToFullCharge,
            timeToEmptyMinutes: timeToEmpty,
            isConnectedToPower: description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
            isPresent: description[kIOPSIsPresentKey] as? Bool ?? true
        )
    }

    private static func integerValue(_ value: Any?) -> Int? {
        if let value = value as? Int {
            return value
        }
        if let value = value as? NSNumber {
            return value.intValue
        }
        return nil
    }
}

@MainActor
final class BatteryMonitor: BatteryMonitoring {
    private enum Lifecycle {
        case idle
        case running
        case stopped
    }

    let updates: AsyncStream<BatteryStatus>
    private let continuation: AsyncStream<BatteryStatus>.Continuation
    nonisolated(unsafe) private let reader: any BatteryReadingProviding
    private let lowPowerModeProvider: () -> Bool
    private let iopsRunLoopSourceFactory: IOPSRunLoopSourceFactory
    /// Reads macOS's effective charge limit. The plist read is cached: the
    /// limit changes only when the user edits it, while refreshes arrive every
    /// few seconds during charging.
    private let chargeLimitProvider: () -> Int?
    /// Optional provider for the active legacy (Apple-Silicon firmware) charge
    /// limit. When it returns a percentage the panel's "time to full" copy
    /// targets that limit instead of 100%. Read on the main actor.
    private var legacyChargeLimitPercentProvider: (@MainActor () -> Int?)?
    private let chargeLimitMaxAge: TimeInterval
    private var chargeLimitCache: (value: Int?, readAt: Date)?
    /// Reads that can block run here, never on the main actor. A timed-out
    /// read abandons this queue and retries on a fresh one, because the old
    /// block cannot be cancelled.
    private var readQueue = DispatchQueue(label: "StatusTrio.Battery.read", qos: .utility)
    private let readWatchdog: ReadWatchdog
    private static let maxOutstandingReads = 2
    /// The number of blocking reads whose threads have not returned yet.
    /// Timing a read out does not release its slot: the abandoned call may
    /// still be alive inside the system API.
    private var outstandingReadCount = 0
    /// The token whose result may still be published. A timed-out read clears
    /// this without freeing its slot, so its late result is dropped.
    private var currentReadToken: UInt64?
    private var refreshPending = false
    private var readToken: UInt64 = 0
    nonisolated(unsafe) private var runLoopSource: CFRunLoopSource?
    nonisolated(unsafe) private var lowPowerObserver: NSObjectProtocol?
    nonisolated(unsafe) private var callbackContext: Unmanaged<BatteryCallbackContext>?
    private var lifecycle = Lifecycle.idle

    init(
        reader: any BatteryReadingProviding = IOPSBatteryReader(),
        lowPowerModeProvider: @escaping () -> Bool = {
            ProcessInfo.processInfo.isLowPowerModeEnabled
        },
        iopsRunLoopSourceFactory: @escaping IOPSRunLoopSourceFactory = { context, callback in
            IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue()
        },
        chargeLimitProvider: @escaping () -> Int? = { SystemChargeLimitReader.chargeLimit() },
        chargeLimitMaxAge: TimeInterval = 60,
        readTimeout: Duration = .seconds(2),
        readTimeoutSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        }
    ) {
        self.reader = reader
        self.lowPowerModeProvider = lowPowerModeProvider
        self.iopsRunLoopSourceFactory = iopsRunLoopSourceFactory
        self.chargeLimitProvider = chargeLimitProvider
        self.chargeLimitMaxAge = chargeLimitMaxAge
        readWatchdog = ReadWatchdog(
            baseTimeout: readTimeout,
            maxTimeout: .seconds(60),
            sleep: readTimeoutSleep
        )
        (updates, continuation) = MonitorStream.make(of: BatteryStatus.self)
    }

    deinit {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
        if let lowPowerObserver {
            NotificationCenter.default.removeObserver(lowPowerObserver)
        }
        if let callbackContext {
            callbackContext.release()
        }
        continuation.finish()
    }

    func start() {
        guard lifecycle == .idle else { return }
        lifecycle = .running

        installNotifications()
        refresh()
    }

    func recover() {
        guard lifecycle == .running else { return }

        teardownNotifications()
        installNotifications()
    }

    private func installNotifications() {

        let context = Unmanaged.passRetained(BatteryCallbackContext(monitor: self))
        callbackContext = context

        let callback: IOPSNotificationCallback = { contextPointer in
            guard let contextPointer else { return }
            let callbackContext = Unmanaged<BatteryCallbackContext>
                .fromOpaque(contextPointer)
                .takeUnretainedValue()
            guard let monitor = callbackContext.monitor else { return }
            Task { @MainActor in
                monitor.refresh()
            }
        }

        if let source = iopsRunLoopSourceFactory(context.toOpaque(), callback) {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        } else {
            batteryMonitorLogger.error(
                "IOPS notification source unavailable; fallback refresh remains active"
            )
        }

        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    func stop() {
        guard lifecycle != .stopped else { return }
        lifecycle = .stopped
        readWatchdog.cancel()
        currentReadToken = nil
        refreshPending = false
        teardownNotifications()
        continuation.finish()
    }

    func refresh() {
        guard lifecycle != .stopped else { return }
        guard reader.performsBlockingIPC else {
            apply(reader.read())
            return
        }
        // A wedged `powerd` makes `IOPSCopyPowerSourcesInfo` block forever.
        // Coalesce bursts and keep at most one current read plus one
        // replacement whose predecessor timed out. A slot stays occupied until
        // its blocking call actually returns, so repeated timeouts cannot grow
        // an unbounded number of stuck driver threads.
        guard currentReadToken == nil, outstandingReadCount < Self.maxOutstandingReads else {
            refreshPending = true
            return
        }
        startBlockingRead()
    }

    private func startBlockingRead() {
        guard lifecycle != .stopped, currentReadToken == nil,
              outstandingReadCount < Self.maxOutstandingReads else {
            if lifecycle != .stopped { refreshPending = true }
            return
        }
        readToken &+= 1
        let token = readToken
        currentReadToken = token
        outstandingReadCount += 1
        let readQueue = self.readQueue
        let resources = BatteryReadResources(reader: reader)
        readWatchdog.arm { [weak self] in
            self?.abandonTimedOutRead(token: token)
        }
        readQueue.async { [weak self, resources] in
            let reading = resources.reader.read()
            Task { @MainActor [weak self] in
                self?.completeBlockingRead(token: token, reading: reading)
            }
        }
    }

    private func completeBlockingRead(token: UInt64, reading: BatteryReading?) {
        outstandingReadCount = max(0, outstandingReadCount - 1)
        guard token == currentReadToken else {
            drainPendingRefreshIfPossible()
            return
        }
        currentReadToken = nil
        readWatchdog.cancel()
        guard lifecycle != .stopped else { return }
        readWatchdog.recordSuccess()
        apply(reading)
        drainPendingRefreshIfPossible()
    }

    private func drainPendingRefreshIfPossible() {
        guard lifecycle != .stopped, refreshPending else { return }
        guard currentReadToken == nil, outstandingReadCount < Self.maxOutstandingReads else { return }
        refreshPending = false
        startBlockingRead()
    }

    private func apply(_ reading: BatteryReading?) {
        let status: BatteryStatus

        if let reading, reading.isPresent {
            let percentage = reading.maxCapacity > 0
                ? Int((Double(reading.currentCapacity) / Double(reading.maxCapacity) * 100).rounded())
                : reading.currentCapacity
            status = BatteryStatus(
                rawPercentage: percentage,
                isPresent: true,
                isCharging: reading.isCharging,
                isCharged: reading.isCharged,
                timeToFullChargeMinutes: reading.isCharging
                    ? reading.timeToFullChargeMinutes
                    : nil,
                // IOKit runtime estimates are valid only while discharging.
                timeToEmptyMinutes: !reading.isConnectedToPower && !reading.isCharging
                    ? reading.timeToEmptyMinutes.flatMap { $0 > 0 ? $0 : nil }
                    : nil,
                isLowPowerMode: lowPowerModeProvider(),
                isConnectedToPower: reading.isConnectedToPower,
                chargeLimitPercent: currentChargeLimit()
            )
        } else {
            status = BatteryStatus(
                rawPercentage: nil,
                isPresent: false,
                isCharging: false,
                isCharged: false,
                timeToFullChargeMinutes: nil,
                isLowPowerMode: lowPowerModeProvider(),
                isConnectedToPower: false,
                chargeLimitPercent: nil
            )
        }

        continuation.yield(status)
    }

    /// The read hit its watchdog deadline. Retire the stuck queue (its block
    /// may never return) and retry on a fresh one; the abandoned completion is
    /// ignored by the token guard. Its slot remains occupied until the blocking
    /// call actually returns.
    private func abandonTimedOutRead(token: UInt64) {
        guard token == currentReadToken else { return }
        currentReadToken = nil
        readQueue = DispatchQueue(label: "StatusTrio.Battery.read", qos: .utility)
        batteryMonitorLogger.error("battery read timed out; retrying on a fresh queue")
        guard lifecycle != .stopped else { return }
        guard outstandingReadCount < Self.maxOutstandingReads else {
            refreshPending = true
            return
        }
        refreshPending = false
        startBlockingRead()
    }

    /// The effective charge limit, memoized for chargeLimitMaxAge so a
    /// charging battery's frequent refreshes do not re-decode the private plist
    /// on every notification. A failed read stays nil (no limit). The live
    /// legacy limit (if any) wins and bypasses the cache so toggling it is
    /// reflected immediately.
    private func currentChargeLimit(now: Date = Date()) -> Int? {
        if let legacy = legacyChargeLimitPercentProvider?() { return legacy }
        if let cache = chargeLimitCache,
           now.timeIntervalSince(cache.readAt) < chargeLimitMaxAge {
            return cache.value
        }
        let value = chargeLimitProvider()
        chargeLimitCache = (value, now)
        return value
    }

    func setLegacyChargeLimitPercentProvider(_ provider: (@MainActor () -> Int?)?) {
        legacyChargeLimitPercentProvider = provider
    }

    private func teardownNotifications() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
            self.runLoopSource = nil
        }
        if let lowPowerObserver {
            NotificationCenter.default.removeObserver(lowPowerObserver)
            self.lowPowerObserver = nil
        }
        if let callbackContext {
            callbackContext.release()
            self.callbackContext = nil
        }
    }
}
