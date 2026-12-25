import Combine
import Foundation



/// One panel-session sample row used to prefill detail charts. Primary metrics
/// are sampled on the summary already, so recording them here adds no sampling
/// cost; rows are capped at the largest selectable detail window and dropped when
/// the panel closes.
struct HardwareHistoryRow: Equatable, Sendable {
    let date: Date
    let values: [HardwareMetricID: Double]
}

/// A leaf observer: metric updates never enter the broad panel/icon snapshots.
@MainActor
final class HardwareMonitorObservable: ObservableObject {
    /// Backing store. Deliberately NOT `@Published`: `@Published` fires its
    /// projected publisher in `willSet`, so a synchronous subscriber that reads
    /// `snapshot` gets the *previous* value — which made the icon lag one sample
    /// behind. We publish through `snapshotPublisher` *after* the stored value is
    /// updated, so subscribers always read the value they were just handed.
    private var stored: HardwareMetricsSnapshot
    /// Last measured (valued) sample per metric, retained across close/stale so
    /// the panel can show the previous reading instead of flashing an em dash.
    private var lastKnown: [HardwareMetricID: HardwareMetricSample] = [:]
    /// Last structured payload per detail page, retained after that page closes
    /// so opening it again paints immediately. Refreshed only by reads the open
    /// page demanded; this never schedules sampling on its own.
    private var detailCache: [HardwareDetailKind: HardwareDetailPayload] = [:]
    private let snapshotSubject = PassthroughSubject<HardwareMetricsSnapshot, Never>()
    private let displaySubject = PassthroughSubject<HardwareMetricsSnapshot, Never>()
    /// Minimum spacing between UI redraws. 0 disables the throttle (tests and
    /// any consumer that has not opted in yet).
    private var displayInterval: TimeInterval = 0
    private var lastDisplayAt: Date?
    private var pendingDisplay: HardwareMetricsSnapshot?
    private var displayTask: Task<Void, Never>?
    /// Panel-session history of the primary hardware metrics, kept to the
    /// largest selectable detail window (5 minutes). The detail page trims its
    /// own buffer to the user's 1–5 minute setting when seeding.
    private var historyRows: [HardwareHistoryRow] = []
    private var historyMetricFilter: Set<HardwareMetricID> = Set(HardwareMonitorObservable.historyMetricIDs)
    static let historyWindow: TimeInterval = 300
    /// Only metrics that a detail page actually plots. Disk throughput has no
    /// trend card, so recording it here would keep the disk collector awake for
    /// data no view consumes.
    nonisolated static let historyMetricIDs: [HardwareMetricID] = [
        .cpuUsage, .gpuUsage, .memoryUsage,
        .networkDownload, .networkUpload
    ]

    init(snapshot: HardwareMetricsSnapshot = .empty) {
        self.stored = snapshot
    }

    var snapshot: HardwareMetricsSnapshot { stored }

    /// The panel reads the live snapshot now that display throttling is gone.
    var panelSnapshot: HardwareMetricsSnapshot { stored }

    /// Summary variant of `panelSnapshot`, filling missing summary values from
    /// the retained last reading exactly like `summarySnapshot`.
    var panelSummarySnapshot: HardwareMetricsSnapshot { summarySnapshot(at: Date()) }

    /// Snapshot for the status-panel summary: fills any missing/valued-less
    /// summary metric from the retained last reading (marked stale/dimmed), so a
    /// reopened panel shows the previous values until a fresh sample lands.
    var summarySnapshot: HardwareMetricsSnapshot { summarySnapshot(at: Date()) }

    /// Fills missing summary values from the retained last reading, but only
    /// while that reading is within `cacheLifetime`; older caches are dropped so
    /// a long-closed panel does not show an ancient number as if current.
    func summarySnapshot(at now: Date) -> HardwareMetricsSnapshot {
        summarySnapshot(filling: stored, at: now)
    }

    /// Same fill logic applied to an arbitrary base snapshot, so the panel's
    /// throttled copy gets the identical stale-value fallback.
    func summarySnapshot(filling base: HardwareMetricsSnapshot, at now: Date) -> HardwareMetricsSnapshot {
        var copy = base
        for id in HardwareMetricsService.hardwareSummaryMetricIDs {
            if copy.samples[id]?.value == nil, let known = lastKnown[id] {
                let age = now.timeIntervalSince(known.sampledAt)
                guard age >= -5, age <= HardwareMetricSample.cacheLifetime else { continue }
                var cached = known
                cached.availability = .stale
                copy.samples[id] = cached
            }
        }
        return copy
    }

    /// Emits the new snapshot after it has been stored.
    var snapshotPublisher: AnyPublisher<HardwareMetricsSnapshot, Never> {
        snapshotSubject.eraseToAnyPublisher()
    }

    /// Throttled publisher for views, the menu bar and the Dock. History keeps
    /// using `snapshotPublisher` so a UI throttle cannot delete chart points.
    var displayPublisher: AnyPublisher<HardwareMetricsSnapshot, Never> {
        displaySubject.eraseToAnyPublisher()
    }

    /// Sets the minimum spacing between visual updates. The stored snapshot is
    /// always current; only notifications are delayed.
    func setDisplayInterval(_ seconds: TimeInterval) {
        let clamped = max(0, seconds)
        guard clamped != displayInterval else { return }
        displayInterval = clamped
        guard let pendingDisplay else { return }
        displayTask?.cancel()
        displayTask = nil
        publishDisplay(pendingDisplay, at: Date())
    }

    func update(_ snapshot: HardwareMetricsSnapshot, now: Date = Date()) {
        let next = snapshot.expiring(at: now)
        for (id, sample) in next.samples where sample.availability == .measured {
            if let value = sample.value, value.isFinite { lastKnown[id] = sample }
        }
        if next != stored {
            stored = next
            snapshotSubject.send(next)
            recordHistory(from: next)
            publishDisplay(next, at: now)
        }
    }

    private func publishDisplay(_ snapshot: HardwareMetricsSnapshot, at now: Date) {
        guard displayInterval > 0 else {
            publishDisplayNow(snapshot, at: now)
            return
        }
        if let lastDisplayAt,
           now.timeIntervalSince(lastDisplayAt) < displayInterval {
            pendingDisplay = snapshot
            scheduleDisplay(after: displayInterval - now.timeIntervalSince(lastDisplayAt))
        } else {
            publishDisplayNow(snapshot, at: now)
        }
    }

    private func scheduleDisplay(after delay: TimeInterval) {
        displayTask?.cancel()
        let nanoseconds = UInt64(max(0, delay) * 1_000_000_000)
        displayTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled, let self, let snapshot = self.pendingDisplay else { return }
            self.publishDisplayNow(snapshot, at: Date())
        }
    }

    private func publishDisplayNow(_ snapshot: HardwareMetricsSnapshot, at now: Date = Date()) {
        displayTask?.cancel()
        displayTask = nil
        pendingDisplay = nil
        lastDisplayAt = now
        objectWillChange.send()
        displaySubject.send(snapshot)
    }

    /// Records measured primary samples once per timestamp. Shared by every
    /// detail page so opening one shows the trend already accumulating on the
    /// summary instead of starting from empty.
    private func recordHistory(from snapshot: HardwareMetricsSnapshot) {
        // Only metrics sampled in *this* tick form a row. A merged snapshot also
        // carries older samples; including those at the newest timestamp would
        // fabricate points for metrics the current page is not sampling.
        var newest: Date?
        for id in historyMetricFilter {
            guard let sample = snapshot.samples[id], sample.availability == .measured,
                  let value = sample.value, value.isFinite else { continue }
            _ = value
            if newest == nil || sample.sampledAt > newest! { newest = sample.sampledAt }
        }
        guard let newest else { return }
        var values: [HardwareMetricID: Double] = [:]
        for id in historyMetricFilter {
            guard let sample = snapshot.samples[id], sample.availability == .measured,
                  let value = sample.value, value.isFinite,
                  abs(sample.sampledAt.timeIntervalSince(newest)) < 0.001 else { continue }
            values[id] = value
        }
        guard !values.isEmpty else { return }
        if let last = historyRows.last, newest <= last.date { return }
        historyRows.append(HardwareHistoryRow(date: newest, values: values))
        let cutoff = newest.addingTimeInterval(-Self.historyWindow)
        historyRows.removeAll { $0.date < cutoff }
    }

    /// Copy of the panel-session history for seeding a detail chart.
    var historyRowsForDetail: [HardwareHistoryRow] { historyRows }

    func clearHistory() {
        historyRows.removeAll()
    }

    /// Keeps only series whose detail page still has an entry. Rows that lose
    /// all values are removed so a disabled page cannot leave an empty shell in
    /// the chart selector.
    func retainHistory(metrics: Set<HardwareMetricID>) {
        guard metrics != historyMetricFilter else { return }
        historyMetricFilter = metrics
        historyRows = historyRows.compactMap { row in
            let values = row.values.filter { metrics.contains($0.key) }
            return values.isEmpty ? nil : HardwareHistoryRow(date: row.date, values: values)
        }
    }

    /// Keep the last frame as cached, non-fresh values instead of blanking it,
    /// so reopening the panel shows the previous readings (dimmed) until the
    /// first fresh sample lands.
    func markStale(now: Date = Date()) {
        let next = stored.expiring(at: now)
        guard next != stored else { return }
        stored = next
        snapshotSubject.send(next)
        // Staleness is a UI state, not fresh data: keep it on the same redraw
        // cadence as every other display update so opening the panel cannot
        // repaint the menu bar ahead of the user's refresh interval.
        publishDisplay(next, at: now)
    }

    func clear() {
        historyRows.removeAll()
        guard stored != .empty else { return }
        stored = .empty
        snapshotSubject.send(stored)
        publishDisplayNow(stored)
    }

    /// Drops stored and cached readings for metrics that are no longer allowed to
    /// be sampled at all (temperature monitoring off), so neither the live view
    /// nor the last-known cache can show a stale value.
    func dropMetrics(_ ids: Set<HardwareMetricID>, now: Date) {
        var changed = false
        for id in ids {
            if stored.samples.removeValue(forKey: id) != nil { changed = true }
            if lastKnown.removeValue(forKey: id) != nil { changed = true }
        }
        guard changed else { return }
        snapshotSubject.send(stored)
        publishDisplayNow(stored)
    }

    /// Drops the live CPU frequency when a ring stops needing it.
    func clearCPUFrequency(now: Date) {
        guard stored.cpuFrequency != nil else { return }
        stored.cpuFrequency = nil
        snapshotSubject.send(stored)
        publishDisplayNow(stored)
    }

    /// Removes the live snapshot for metrics that just lost their last consumer,
    /// so a hidden card cannot keep displaying a value the data source no longer
    /// refreshes. The last good reading is retained in `lastKnown` but marked
    /// stale, so a later reopen dims it instead of presenting it as live.
    func pruneInactive(_ ids: Set<HardwareMetricID>, now: Date) {
        var changed = false
        if ids.contains(.memoryPressure), stored.memoryPressure != nil {
            stored.memoryPressure = nil
            changed = true
        }
        for id in ids {
            if stored.samples.removeValue(forKey: id) != nil { changed = true }
        }
        for id in ids {
            guard var known = lastKnown[id] else { continue }
            known.availability = .stale
            lastKnown[id] = known
        }
        guard changed else { return }
        snapshotSubject.send(stored)
        publishDisplayNow(stored)
    }

    /// The open page already has a payload (fresh, restored or prefetched).
    func hasDetailPayload(_ kind: HardwareDetailKind) -> Bool {
        HardwareDetailPayload(snapshot: stored, kind: kind) != nil
    }

    /// Retains the payloads a completed read produced, so returning to that page
    /// can paint it before the next sample lands.
    func rememberDetailPayloads(from snapshot: HardwareMetricsSnapshot) {
        for kind in HardwareDetailKind.allCases {
            if let payload = HardwareDetailPayload(snapshot: snapshot, kind: kind) {
                detailCache[kind] = payload
            }
        }
    }

    /// Paints the retained payload for `kind` when it is still within its cache
    /// lifetime. Returns whether anything was restored.
    @discardableResult
    func restoreDetailPayload(_ kind: HardwareDetailKind, at now: Date) -> Bool {
        guard let payload = detailCache[kind] else { return false }
        let age = now.timeIntervalSince(payload.sampledAt)
        guard age >= -5, age <= HardwareDetailPayload.cacheLifetime else {
            detailCache[kind] = nil
            return false
        }
        applyDetailPayload(payload)
        return true
    }

    /// Writes one payload straight into the live snapshot, bypassing the
    /// collector cadence: its page is open and must not look empty.
    func applyDetailPayload(_ payload: HardwareDetailPayload) {
        payload.apply(to: &stored)
        objectWillChange.send()
        snapshotSubject.send(stored)
        publishDisplayNow(stored)
    }

    /// Drops every detail payload that does not belong to the page now on screen,
    /// so switching pages cannot show another page's stale per-core/breakdown data.
    /// Only the live snapshot exists now; clearing it drops the previous page's
    /// payload so it cannot be shown as cached data until the next merge.
    func clearDetailPayloads(except kind: HardwareDetailKind?) {
        func clear(in snapshot: inout HardwareMetricsSnapshot) -> Bool {
            var didChange = false
            func drop<Value>(_ keyPath: WritableKeyPath<HardwareMetricsSnapshot, Value?>) {
                guard snapshot[keyPath: keyPath] != nil else { return }
                snapshot[keyPath: keyPath] = nil
                didChange = true
            }
            if kind != .cpu { drop(\.cpuDetail) }
            if kind != .gpu { drop(\.gpuDetail) }
            if kind != .memory { drop(\.memoryDetail) }
            if kind != .network { drop(\.networkDetail) }
            if kind != .disk { drop(\.diskDetail) }
            return didChange
        }
        let liveChanged = clear(in: &stored)
        guard liveChanged else { return }
        snapshotSubject.send(stored)
        publishDisplayNow(stored)
    }
}

/// One schedule shared by all hardware consumers. Every consumer of a metric
/// reads the same sample; the collector cadence comes from Settings.
/// Physical reads run on HardwareSampler's utility serial queue, never here.
@MainActor
final class HardwareMetricsService: ObservableObject {
    enum Demand: Hashable, Sendable {
        case panel, menuBarArc, menuBarCenter, dock
        /// User-opted low-frequency sampling while the panel is closed.
        case background
    }

    /// Configured cadence per collector and scene. Injected by AppEnvironment
    /// from SettingsStore; zero means "use the metric's immutable floor".
    var cadenceProvider: @MainActor (CollectionCollector, CollectionSamplingContext) -> TimeInterval = { _, _ in 0 }

    /// Disk capacity moves slowly and reading it through the volume URL asks
    /// CacheDelete to validate every APFS volume, which is the most expensive
    /// hardware read in the background. A menu-bar SSD percentage does not need
    /// the foreground's 15 s freshness while the panel is closed.
    private static let backgroundDiskCapacityFloor: TimeInterval = 60

    /// Hardware collectors with at least one demanded metric. Published so the
    /// Settings page can show running/paused without registering a demand.
    @Published private(set) var activeCollectors: Set<CollectionCollector> = []

    /// Master switch for CPU/GPU temperature sampling. When false, temperature
    /// IDs are removed from every demand set so no SMC or HID temperature read
    /// happens anywhere (panel, icon, detail, background).
    var temperatureMonitoringEnabled = true {
        didSet {
            guard oldValue != temperatureMonitoringEnabled else { return }
            generation &+= 1
            if !temperatureMonitoringEnabled {
                observable.dropMetrics([.cpuTemperature, .gpuTemperature], now: now())
            }
            let rawIDs = demands.values.reduce(into: Set<HardwareMetricID>()) { $0.formUnion($1) }
            sampler.updateTemperatureDemand(
                hasCPU: temperatureMonitoringEnabled && rawIDs.contains(.cpuTemperature),
                hasGPU: temperatureMonitoringEnabled && rawIDs.contains(.gpuTemperature))
            forcedIDs.formIntersection(requestedIDs)
            if temperatureMonitoringEnabled {
                forcedIDs.formUnion(requestedIDs)
            }
            pruneSnapshot()
            updateActiveCollectors()
            if isRunning, !isAsleep { refreshIfNeeded(forceFamilies: []) }
        }
    }

    /// True while the status-panel CPU ring shows an IOReport frequency estimate.
    /// The CPU detail page always samples frequency on its own.
    var wantsRingCPUFrequency = false {
        didSet {
            guard oldValue != wantsRingCPUFrequency else { return }
            forcedIDs.formUnion(requestedIDs)
            if !wantsRingCPUFrequency, detailKind != .cpu {
                observable.clearCPUFrequency(now: now())
            }
            if isRunning, !isAsleep { refreshIfNeeded(forceFamilies: []) }
        }
    }

    /// Whether the "Memory Used" figure counts purgeable pages. Off (the
    /// default) subtracts them; on matches Activity Monitor. Forwarded to the
    /// sampler as a per-read snapshot; a change forces only the requested
    /// memory-usage metrics so the panel and menu bar update at once without
    /// re-reading unrelated collectors.
    var includesPurgeableInMemoryUsed = false {
        didSet {
            guard oldValue != includesPurgeableInMemoryUsed else { return }
            memoryConfigurationVersion &+= 1
            let memoryUsageIDs = requestedIDs.intersection(Self.memoryUsageMetricIDs)
            guard !memoryUsageIDs.isEmpty else { return }
            forcedIDs.formUnion(memoryUsageIDs)
            if isRunning, !isAsleep { refreshIfNeeded(forceFamilies: []) }
        }
    }

    private static let memoryUsageMetricIDs: Set<HardwareMetricID> = [
        .memoryUsage, .memoryUsedBytes, .memoryFreeBytes
    ]

    static let defaultMetricIDs: Set<HardwareMetricID> = [
        .cpuUsage, .gpuUsage, .memoryUsage, .cpuTemperature, .batteryTemperature, .fanRPM(index: 0)
    ]
    /// The compact status-panel summary shows the four rings (CPU/GPU/RAM usage
    /// plus CPU/GPU temperature) and the four data groups (download, upload,
    /// average fan, disk read/write). These are fixed, so the panel samples the
    /// same set regardless of the user's card-metric selection.
    static let hardwareSummaryMetricIDs: Set<HardwareMetricID> = [
        .cpuUsage, .gpuUsage, .memoryUsage,
        .cpuTemperature, .gpuTemperature,
        .fanRPM(index: 0),
        .networkDownload, .networkUpload,
        .diskRead, .diskWrite
    ]

    /// The metrics each detail page needs. GPU/memory/network/disk request only
    /// what that page shows; CPU also enables the separately-throttled frequency.
    static func detailMetricIDs(for kind: HardwareDetailKind) -> Set<HardwareMetricID> {
        HardwareMetricDemandResolver.detailMetrics(for: kind)
    }
    typealias Reader = @Sendable (Set<HardwareMetricID>, Date) async -> HardwareMetricsSnapshot

    let observable = HardwareMonitorObservable()
    private(set) var demands: [Demand: Set<HardwareMetricID>] = [:]
    private(set) var isRunning = false
    private(set) var isAsleep = false
    var isAwaitingReadForTesting: Bool { inFlight }
    /// The loop only needs to wake as often as the fastest demanded metric.
    /// With only slow sensors visible this doubles the sleep and halves wakeups.
    var currentTickIntervalForTesting: TimeInterval { tickInterval }
    /// Effective cadence for one metric after mixing every active consumer.
    func intervalForTesting(_ id: HardwareMetricID) -> TimeInterval { interval(for: id) }
    /// The delay the scheduler would use next — used to prove a slow read parks
    /// the loop instead of spinning at the 50 ms floor.
    var currentWakeDelayForTesting: TimeInterval { nextWakeDelay() }

    private let reader: Reader?
    private let now: () -> Date
    private let automaticScheduling: Bool
    private let sampler = HardwareSampler()
    private var loopTask: Task<Void, Never>?

    private var generation: UInt64 = 0
    /// Bumps when the memory purgeable basis changes. Reads carry the version
    /// they started with so an in-flight old-basis memory result is discarded
    /// while the rest of that batch still merges.
    private var memoryConfigurationVersion: UInt64 = 0
    /// Physical ownership survives stop/sleep. An outstanding IOKit read cannot
    /// be canceled; reopening must wait for it before starting another read.
    private var inFlight = false
    private var needReaderReset = true
    private var displayWakeRecoveryAt: ContinuousClock.Instant?
    private var lastRead: [HardwareMetricID: Date] = [:]
    private var forcedIDs: Set<HardwareMetricID> = []
    /// One short follow-up read for a metric whose first read only rebuilt its
    /// baseline. Delta-based readings (CPU/GPU usage, throughput) cannot answer
    /// on their first tick, so without this the panel stays empty until the next
    /// full cadence — 2 s by default.
    private var primingTask: Task<Void, Never>?
    private var primingAttempts: [HardwareMetricID: Int] = [:]
    /// How long after a baseline read the priming read lands. Long enough for the
    /// counters to produce a real delta, short enough to read as immediate.
    static let primingDelay: TimeInterval = 0.4
    /// A metric that never reports (fanless fan, unsupported GPU) must not keep
    /// a priming read alive; each baseline gets at most this many attempts.
    private static let maxPrimingAttempts = 2
    /// Which detail page (if any) is open; drives the structured payloads and
    /// the per-page expensive work (CPU frequency, network session totals).
    private(set) var detailKind: HardwareDetailKind?
    /// When the frame rate on screen was measured, not when it was last carried over.
    private var frameRateMeasuredAt: Date?

    init(automaticScheduling: Bool = true,
         now: @escaping () -> Date = Date.init,
         reader: Reader? = nil) {
        self.automaticScheduling = automaticScheduling
        self.now = now
        self.reader = reader
    }

    deinit {
        loopTask?.cancel()
        primingTask?.cancel()
    }

    private var requestedIDs: Set<HardwareMetricID> {
        var ids = demands.values.reduce(into: Set<HardwareMetricID>()) { $0.formUnion($1) }
        if !temperatureMonitoringEnabled {
            ids.remove(.cpuTemperature)
            ids.remove(.gpuTemperature)
        }
        return ids
    }

    /// Keeps the sampler's temperature fallback state aligned with the metrics
    /// that still have a consumer. When both temperature metrics disappear the
    /// HID client and service cache are released.
    private func syncTemperatureDemand() {
        let ids = requestedIDs
        sampler.updateTemperatureDemand(hasCPU: ids.contains(.cpuTemperature),
                                        hasGPU: ids.contains(.gpuTemperature))
    }

    /// Sets which detail payload the sampler should build. Clears the other
    /// payloads immediately and stops the expensive per-page work it owned.
    ///
    /// Normally opening a page does not schedule a read: the summary keeps
    /// sampling the primary metrics on its cadence, and the structured payload
    /// arrives on the next scheduled tick (or immediately from the retained
    /// cache below). A forced read here would re-read a temperature early and,
    /// worse, query IOAccelerator twice within one frame — GPU utilisation is
    /// measured over the interval since the previous query, so the second read
    /// sees an almost empty interval and reports 0%. Disk detail only forces
    /// its slower capacity IDs when another surface already owns them.
    func setDetailDemand(_ kind: HardwareDetailKind?) {
        guard kind != detailKind else {
            // Same page is already open; its live payload is the freshest one.
            // Re-applying the retained cache here would paint a stale payload
            // over newer samples every time the demand resolver runs.
            return
        }
        let previous = detailKind
        detailKind = kind
        // A read already in flight captured the previous page. Invalidate its
        // token so it cannot merge that page's payload back after the clear.
        generation &+= 1
        if previous == .cpu, kind != .cpu { sampler.releaseFrequencyReader() }
        if previous == .gpu, kind != .gpu { sampler.releaseFrameRateReader() }
        if kind == .gpu, isRunning, !isAsleep { sampler.prepareFrameRateReader() }
        if previous == .network, kind != .network { sampler.resetNetworkSession() }
        if previous == .disk, kind != .disk { sampler.resetDiskDetail() }
        // If another surface already owns disk capacity, request the initial
        // detail inventory without restarting the independent throughput clock.
        let detailCapacity = requestedIDs.intersection([.diskUsedBytes, .diskFreeBytes])
        if kind == .disk { forcedIDs.formUnion(detailCapacity) }
        observable.clearDetailPayloads(except: kind)
        if let kind {
            observable.restoreDetailPayload(kind, at: now())
        }
        if kind == .disk, !detailCapacity.isEmpty { refreshIfNeeded(forceFamilies: []) }
    }

    func diskTopologyDidChange() {
        guard isRunning, !isAsleep else { return }
        let diskCapacity = requestedIDs.intersection(CollectionCollector.diskCapacity.hardwareMetrics)
        guard !diskCapacity.isEmpty else { return }
        sampler.diskTopologyDidChange()
        forcedIDs.formUnion(diskCapacity)
        refreshIfNeeded(forceFamilies: [])
    }

    /// Forces the next tick to read every currently demanded ID. Explicit
    /// refresh only (diagnostics and tests); opening a detail page must not
    /// call this — see `setDetailDemand`.
    func forceRefresh() {
        guard isRunning, !isAsleep else { return }
        forcedIDs.formUnion(requestedIDs)
        refreshIfNeeded(forceFamilies: [])
    }

    func begin(_ demand: Demand, metrics: Set<HardwareMetricID> = defaultMetricIDs) {
        guard !metrics.isEmpty else { end(demand); return }
        guard demands[demand] != metrics else { return }
        let previous = requestedIDs
        demands[demand] = metrics
        updateActiveCollectors()
        generation &+= 1
        syncTemperatureDemand()
        let removed = previous.subtracting(requestedIDs)
        if !removed.isEmpty {
            observable.pruneInactive(removed, now: now())
        }
        if !isRunning {
            isRunning = true
            // Keep the CPU tick baseline across a close/reopen so the first
            // frame can still produce a usage delta instead of "collecting".
            lastRead.removeAll()
        }
        // Age the retained frame against the current clock so a long-closed
        // panel's cached reading is presented as stale (dimmed), not as live.
        observable.markStale(now: now())
        // Compare IDs, not just families: adding GPU to a CPU-only consumer
        // needs an immediate GPU read even though both belong to `.usage`.
        forcedIDs.formUnion(requestedIDs.subtracting(previous))
        startLoopIfNeeded()
        refreshIfNeeded(forceFamilies: [])
    }

    func end(_ demand: Demand) {
        guard demands.removeValue(forKey: demand) != nil else { return }
        updateActiveCollectors()
        generation &+= 1
        syncTemperatureDemand()
        if demands.isEmpty {
            stopLoop()
        } else {
            pruneSnapshot()
            forcedIDs.formIntersection(requestedIDs)
            refreshIfNeeded(forceFamilies: [])
        }
    }

    /// Restricts the shared panel-session history to detail pages that are
    /// actually reachable. Also prunes series for pages that just lost their
    /// entry, so old GPU points do not survive disabling the GPU ring.
    func setHistoryMetricAvailability(_ metrics: Set<HardwareMetricID>) {
        let allowed = metrics.intersection(Set(HardwareMonitorObservable.historyMetricIDs))
        observable.retainHistory(metrics: allowed)
    }

    func stopAll() {
        demands.removeAll()
        updateActiveCollectors()
        generation &+= 1
        syncTemperatureDemand()
        stopLoop()
    }

    func sleep() {
        guard !isAsleep else { return }
        isAsleep = true
        displayWakeRecoveryAt = nil
        generation &+= 1
        loopTask?.cancel()
        loopTask = nil
        cancelPriming()
        needReaderReset = true
        lastRead.removeAll()
        forcedIDs = requestedIDs
        observable.pruneInactive([.memoryPressure], now: now())
        observable.markStale(now: now())
        observable.clearDetailPayloads(except: nil)
        sampler.releaseFrequencyReader()
        sampler.releaseFrameRateReader()
        sampler.resetNetworkSession()
        sampler.releaseTemperatureFallback()
    }

    enum WakeSource {
        case system
        case display
    }

    func wake(from source: WakeSource = .system, at instant: ContinuousClock.Instant = ContinuousClock().now) {
        switch source {
        case .display:
            // Display-only activity must not reset a running network baseline.
            // Recover here only if a system sleep parked the sampler.
            guard isAsleep else { return }
            displayWakeRecoveryAt = instant
        case .system:
            // The display can notify first. Consume that paired notification
            // without resetting its new sample; a later wake still takes the
            // primary path even when the OS missed its willSleep notification.
            if let fallback = displayWakeRecoveryAt {
                displayWakeRecoveryAt = nil
                if !isAsleep, instant >= fallback, fallback.duration(to: instant) < .seconds(3) {
                    return
                }
            }
        }

        isAsleep = false
        generation &+= 1
        needReaderReset = true
        lastRead.removeAll()
        forcedIDs = requestedIDs
        guard isRunning else { return }
        startLoopIfNeeded()
        refreshIfNeeded(forceFamilies: [])
    }

    private func stopLoop() {
        isRunning = false
        loopTask?.cancel()
        loopTask = nil
        cancelPriming()
        lastRead.removeAll()
        forcedIDs.removeAll()
        observable.pruneInactive([.memoryPressure], now: now())
        observable.markStale(now: now())
        observable.clearDetailPayloads(except: nil)
        // History is deliberately NOT cleared here: a background sample collected
        // while the panel was closed must survive the hand-off to the panel/detail
        // page. It stays bounded to the last 60 s and is pruned on the next sample.
        // `inFlight` deliberately stays true until the outstanding read exits.
    }

    private func startLoopIfNeeded() {
        guard automaticScheduling, isRunning, !isAsleep, loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                let delay = self?.nextWakeDelay() ?? 2
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.refreshIfNeeded(forceFamilies: [])
            }
        }
    }

    /// Wakes when the earliest-demanded metric next comes due instead of on a
    /// fixed heartbeat, so a 4 s sensor is not repeatedly pushed to 6 s by a 2 s
    /// tick. A pending read (inFlight) parks the loop until it finishes, which
    /// then re-enters through the completion path.
    private func nextWakeDelay() -> TimeInterval {
        // A pending read is bounded by its own timeout; waking every 50 ms while
        // its metric is overdue only spins the main actor. Completion restarts
        // the loop at the freshly computed cadence.
        if inFlight {
            if let pressure = observable.snapshot.memoryPressure, pressure.level != .unknown {
                // Clear a previously coloured footer even if the sampler queue stalls.
                let window = max(HardwareMetricSample.freshnessInterval, pressure.freshnessWindow)
                let expiration = pressure.sampledAt.addingTimeInterval(window)
                return min(max(expiration.timeIntervalSince(now()), 0.05), 30)
            }
            return 30
        }
        let ids = requestedIDs
        guard !ids.isEmpty else { return 2 }
        let current = now()
        let soonest = ids.map { id -> TimeInterval in
            let last = lastRead[id] ?? current
            return last.addingTimeInterval(interval(for: id)).timeIntervalSince(current)
        }.min() ?? 2
        return min(max(soonest, 0.05), 3600)
    }

    /// Recomputes due times after a cadence change. Batch preset writes are
    /// coalesced by the caller; metrics whose new due time has passed are read
    /// naturally by the restarted loop, so an inactive scene's value change does
    /// not force a read.
    func cadenceDidChange() {
        guard isRunning, !isAsleep else { return }
        restartLoopAfterRead()
    }

    func consumerLabels(for collector: CollectionCollector) -> [CollectionConsumer] {
        func owns(_ demand: Demand) -> Bool {
            guard let metrics = demands[demand] else { return false }
            return metrics.contains(where: { collector.owns($0) })
        }
        var labels: [CollectionConsumer] = []
        if owns(.menuBarArc) { labels.append(.icon) }
        if owns(.dock) { labels.append(.dock) }
        if owns(.menuBarCenter) { labels.append(.menuBar) }
        if owns(.panel) { labels.append(.panel) }
        if owns(.background) { labels.append(.background) }
        return labels
    }

    func lastSampleDate(for collector: CollectionCollector) -> Date? {
        collector.hardwareMetrics
            .compactMap { observable.snapshot.samples[$0]?.sampledAt }
            .max()
    }

    private func updateActiveCollectors() {
        let ids = requestedIDs
        var next = Set<CollectionCollector>()
        for collector in CollectionCollector.hardwareCollectors
        where ids.contains(where: { collector.owns($0) }) {
            next.insert(collector)
        }
        if next != activeCollectors {
            activeCollectors = next
        }
    }

    private func applyFreshnessWindows(to snapshot: inout HardwareMetricsSnapshot) {
        for (id, var sample) in snapshot.samples {
            guard CollectionCollector.collector(for: id) != nil else { continue }
            let cadence = interval(for: id)
            sample.freshnessWindow = max(8, cadence * 1.25 + 2)
            snapshot.samples[id] = sample
        }
        // The pressure percentage is a discrete reading outside `samples`, but
        // it follows the same memory collector cadence: widen its window too so
        // a slow interval keeps showing the last value instead of blanking the
        // ring/top marker between scheduled reads.
        if var pressure = snapshot.memoryPressure {
            let cadence = interval(for: .memoryPressure)
            pressure.freshnessWindow = max(8, cadence * 1.25 + 2)
            snapshot.memoryPressure = pressure
        }
    }

    func refreshIfNeeded(forceFamilies: Set<HardwareMetricFamily>) {
        guard isRunning, !isAsleep else { return }
        let ids = requestedIDs
        guard !ids.isEmpty else { return }
        let date = now()
        // Expire displayed values even while a slow IOKit request is outstanding.
        observable.update(observable.snapshot, now: date)
        for id in ids where !HardwareMetricFamily.requested(from: [id]).isDisjoint(with: forceFamilies) {
            forcedIDs.insert(id)
        }
        guard !inFlight else { return }
        let due = Set(ids.filter { id in
            forcedIDs.contains(id) || date.timeIntervalSince(lastRead[id] ?? .distantPast) >= interval(for: id)
        })
        guard !due.isEmpty else { return }
        forcedIDs.subtract(due)
        for id in due { lastRead[id] = date }
        inFlight = true
        let token = generation
        let reset = needReaderReset
        needReaderReset = false
        let sampler = self.sampler
        let includeDetail = detailKind
        let readCPUFrequency = due.contains(.cpuFrequency)
        let memoryVersion = memoryConfigurationVersion
        let includePurgeableInMemory = includesPurgeableInMemoryUsed
        let injected = reader
        Task { [weak self] in
            // A surface can close before this task reaches its first suspension.
            guard self?.canRead(token: token) == true else {
                self?.discardFinishedRead()
                return
            }
            if reset, injected == nil { await sampler.reset() }
            guard self?.canRead(token: token) == true else {
                self?.discardFinishedRead()
                return
            }
            var snapshot: HardwareMetricsSnapshot
            if let injected { snapshot = await injected(due, date) }
            else {
                snapshot = await sampler.read(ids: due, at: date,
                                              includeCPUFrequency: due.contains(.cpuFrequency),
                                              details: includeDetail.map { [$0] } ?? [],
                                              includePurgeableInMemory: includePurgeableInMemory)
            }
            guard let self else { return }
            self.inFlight = false
            guard self.canRead(token: token) else {
                // A new epoch is waiting: discard the old result, then issue one
                // fresh read. Never overlap physical reads across epochs.
                if self.isRunning, !self.isAsleep {
                    self.forcedIDs.formUnion(self.requestedIDs)
                    self.refreshIfNeeded(forceFamilies: [])
                    self.restartLoopAfterRead()
                }
                return
            }
            var merged = self.observable.snapshot
            let memoryIsCurrent = memoryVersion == self.memoryConfigurationVersion
            let includesFans = due.contains { if case .fanRPM = $0 { return true }; return false }
            var previousFanSamples: [HardwareMetricID: HardwareMetricSample] = [:]
            if includesFans {
                previousFanSamples = merged.samples.filter { if case .fanRPM = $0.key { return true }; return false }
                merged.samples = merged.samples.filter { if case .fanRPM = $0.key { return false }; return true }
                if let fanCount = snapshot.fanCount {
                    merged.fanCount = fanCount
                }
            }
            if snapshot.gpuDetail?.framesPerSecond != nil {
                self.frameRateMeasuredAt = date
            } else if let measuredAt = self.frameRateMeasuredAt,
                      date.timeIntervalSince(measuredAt) <= HardwareMetricSample.cacheLifetime {
                // A reopened page or a wake only takes a new baseline; keep the
                // rate on screen until the next one lands, but not forever.
                snapshot.gpuDetail?.framesPerSecond = merged.gpuDetail?.framesPerSecond
            }
            for (id, sample) in snapshot.samples where self.isRequested(id) {
                if !memoryIsCurrent, Self.memoryUsageMetricIDs.contains(id) { continue }
                if id == .cpuFrequency, sample.value == nil,
                   let existing = merged.samples[id], existing.value != nil,
                   date.timeIntervalSince(existing.sampledAt) <= HardwareMetricSample.cacheLifetime {
                    // A frequency read that produced no value (baseline after a
                    // reset, or a transient IOReport miss) must not blank the
                    // last estimate; keep it until the cache lifetime ends.
                    continue
                }
                if sample.availability == .collecting, sample.value == nil,
                   let existing = merged.samples[id],
                   existing.availability == .measured
                    || (existing.availability == .stale && existing.value != nil) {
                    // The CPU baseline rebuilds after a long gap; keep the cached
                    // reading rather than flashing "—" for this first tick.
                    continue
                }
                merged.samples[id] = sample
            }
            if includesFans {
                // A transient SMC miss must not blank a fan that was reporting a
                // moment ago; keep the cached reading until a real value arrives.
                for (id, old) in previousFanSamples where merged.samples[id] == nil {
                    merged.samples[id] = old
                }
            }
            if includesFans, let count = snapshot.fanCount ?? merged.fanCount {
                merged.samples = merged.samples.filter { id, _ in
                    if case let .fanRPM(index) = id { return index < count }
                    return true
                }
            }
            if readCPUFrequency {
                if let frequency = snapshot.cpuFrequency {
                    merged.cpuFrequency = frequency
                    if var detail = merged.cpuDetail {
                        detail.frequency = frequency
                        merged.cpuDetail = detail
                    }
                } else if let existing = merged.cpuFrequency,
                          date.timeIntervalSince(existing.sampledAt) <= HardwareMetricSample.cacheLifetime {
                    // Keep the last estimate instead of flashing "--".
                } else {
                    merged.cpuFrequency = nil
                    if var detail = merged.cpuDetail {
                        detail.frequency = nil
                        merged.cpuDetail = detail
                    }
                }
            }
            if var detail = snapshot.cpuDetail {
                if detail.frequency == nil, !readCPUFrequency {
                    detail.frequency = merged.cpuDetail?.frequency
                }
                merged.cpuDetail = detail
            }
            if let detail = snapshot.gpuDetail { merged.gpuDetail = detail }
            if memoryIsCurrent, let detail = snapshot.memoryDetail { merged.memoryDetail = detail }
            if due.contains(.memoryPressure), self.isRequested(.memoryPressure) {
                merged.memoryPressure = snapshot.memoryPressure
            }
            if let detail = snapshot.networkDetail { merged.networkDetail = detail }
            if let detail = snapshot.diskDetail { merged.diskDetail = detail }
            if let volumes = snapshot.diskVolumes { merged.diskVolumes = volumes }
            if memoryIsCurrent {
                self.observable.rememberDetailPayloads(from: snapshot)
            } else {
                var cacheable = snapshot
                cacheable.memoryDetail = nil
                self.observable.rememberDetailPayloads(from: cacheable)
            }
            self.applyFreshnessWindows(to: &merged)
            self.observable.update(merged, now: self.now())
            // A delta-based metric that answered nothing on this read has only
            // rebuilt its baseline. One short follow-up read turns that into the
            // panel's first real number instead of an empty ring for a cadence.
            let answered = due.filter { merged.samples[$0]?.value != nil }
            for id in answered { self.primingAttempts[id] = nil }
            self.schedulePrimingRead(for: due.subtracting(answered))
            self.refreshIfNeeded(forceFamilies: [])
            self.restartLoopAfterRead()
        }
    }

    private func canRead(token: UInt64) -> Bool {
        generation == token && isRunning && !isAsleep
    }

    private func discardFinishedRead() {
        inFlight = false
        if isRunning, !isAsleep {
            forcedIDs.formUnion(requestedIDs)
            refreshIfNeeded(forceFamilies: [])
            restartLoopAfterRead()
        }
    }

    /// Cancel the sleeping scheduler and let it recompute from the completion
    /// path. Without this a read that finished early would wait out the parked
    /// 30 s delay before the next sample.
    private func restartLoopAfterRead() {
        loopTask?.cancel()
        loopTask = nil
        startLoopIfNeeded()
    }

    /// Schedules the one follow-up read that turns a freshly rebuilt baseline
    /// into a real first sample.
    ///
    /// Only metrics that answered nothing are primed, and each baseline gets at
    /// most `maxPrimingAttempts`, so a metric this Mac cannot read (fanless fan,
    /// unsupported GPU) cannot turn this into a fast polling loop.
    private func schedulePrimingRead(for ids: Set<HardwareMetricID>) {
        primingTask?.cancel()
        primingTask = nil
        guard !ids.isEmpty else { return }
        var primed: Set<HardwareMetricID> = []
        for id in ids {
            let attempts = primingAttempts[id] ?? 0
            guard attempts < Self.maxPrimingAttempts else { continue }
            primingAttempts[id] = attempts + 1
            primed.insert(id)
        }
        guard !primed.isEmpty else { return }
        primingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.primingDelay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.isRunning, !self.isAsleep else { return }
            self.forcedIDs.formUnion(primed.intersection(self.requestedIDs))
            self.refreshIfNeeded(forceFamilies: [])
            self.restartLoopAfterRead()
        }
    }

    /// Drops any pending priming read: a stopped or sleeping sampler must not
    /// wake up for one.
    private func cancelPriming() {
        primingTask?.cancel()
        primingTask = nil
        primingAttempts.removeAll()
    }

    private var tickInterval: TimeInterval {
        let ids = requestedIDs
        guard !ids.isEmpty else { return 2 }
        return ids.map(interval(for:)).min() ?? 2
    }

    /// A metric is read at its collector's effective cadence, never faster than
    /// the metric's own floor. Foreground demand comes from the visible
    /// panel/detail; background demand from menu bar, Dock and background
    /// history. When both exist one physical read must satisfy both, so the
    /// faster target wins.
    private func interval(for id: HardwareMetricID) -> TimeInterval {
        let base = defaultMetricInterval(for: id)
        guard let collector = CollectionCollector.collector(for: id) else { return base }
        let owns: (Demand) -> Bool = { [unowned self] demand in
            demands[demand]?.contains(where: { collector.owns($0) }) == true
        }
        let foreground = owns(.panel)
        let background = owns(.menuBarArc) || owns(.menuBarCenter)
            || owns(.dock) || owns(.background)
        let foregroundSeconds = cadenceProvider(collector, .foreground)
        let backgroundSeconds = cadenceProvider(collector, .background)
        var target: TimeInterval
        if foreground && background {
            target = min(foregroundSeconds, backgroundSeconds)
        } else if foreground {
            target = foregroundSeconds
        } else if background {
            target = backgroundSeconds
        } else {
            // Inactive metrics still appear in freshness calculations; keep the
            // longer preference so a retained sample is not expired early.
            target = max(foregroundSeconds, backgroundSeconds)
        }
        if collector == .diskCapacity, background, !foreground {
            target = max(target, Self.backgroundDiskCapacityFloor)
        }
        return max(base, target)
    }

    private static func isFanMetric(_ id: HardwareMetricID) -> Bool {
        if case .fanRPM = id { return true }
        return false
    }

    private func defaultMetricInterval(for id: HardwareMetricID) -> TimeInterval {
        switch id {
        case .cpuUsage: 1
        case .cpuFrequency, .gpuUsage, .memoryUsage,
             .memoryUsedBytes, .memoryFreeBytes, .memoryPressure: 2
        case .cpuTemperature, .gpuTemperature, .batteryTemperature, .fanRPM: 4
        case .networkDownload, .networkUpload: 1
        case .diskRead, .diskWrite, .diskTotal, .diskUsedBytes, .diskFreeBytes,
             .diskExternalTotalBytes, .diskExternalFreeBytes: 1
        case .volume, .wifiSignal, .batteryLevel: 2
        }
    }

    private func isRequested(_ id: HardwareMetricID) -> Bool {
        if case .fanRPM = id {
            return requestedIDs.contains { if case .fanRPM = $0 { return true }; return false }
        }
        return requestedIDs.contains(id)
    }

    private func pruneSnapshot() {
        var next = observable.snapshot
        next.samples = next.samples.filter { isRequested($0.key) }
        if !isRequested(.memoryPressure) {
            next.memoryPressure = nil
        }
        if !requestedIDs.contains(where: { if case .fanRPM = $0 { return true }; return false }) {
            next.fanCount = nil
        }
        observable.update(next, now: now())
    }
}
