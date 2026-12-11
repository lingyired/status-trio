import AppKit
import CoreGraphics
import Foundation
import os

private let brightnessMonitorLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "BrightnessMonitor"
)

/// Aggregates per-display brightness backends into one published
/// `BrightnessStatus`.
///
/// Backend choice per display:
/// - External displays default to direct DDC (`VCP 0x10`).
/// - Built-in displays use DisplayServices (only it can drive them).
///
/// Reads are demand-driven: no coordinator exists until the brightness section
/// is visible, and everything is torn down when it is hidden or the display
/// sleeps. Built-in external changes arrive via DisplayServices' push
/// notification. External backends have no comparable system notification, so
/// the monitor re-reads only those rows while the brightness surface is
/// visible; the loop stops on hide, sleep and stop. Nothing polls in the
/// background.
@MainActor
final class BrightnessMonitor: BrightnessMonitoring {
    typealias DDCMaker = @MainActor (
        _ displayID: String,
        _ onUpdate: @escaping @MainActor (DDCBrightnessUpdate) -> Void
    ) -> DDCBrightnessCoordinator

    typealias BetterDisplayMaker = @MainActor (
        _ displayUUID: String,
        _ onUpdate: @escaping @MainActor (BetterDisplayBrightnessCoordinator.Update) -> Void
    ) -> BetterDisplayBrightnessCoordinator

    typealias DisplayServicesMaker = @MainActor (
        _ displayID: UInt32,
        _ onUpdate: @escaping @MainActor (DisplayServicesBrightnessUpdate) -> Void
    ) -> DisplayServicesBrightnessController

    private enum BackendKind: Equatable {
        case directDDC
        case displayServices
        case betterDisplay
    }

    private enum Backend {
        case ddc(DDCBrightnessCoordinator)
        case displayServices(DisplayServicesBrightnessController)
        case betterDisplay(BetterDisplayBrightnessCoordinator)
        /// No backend could be safely constructed for this display (e.g. an
        /// external without a resolvable CG display id). The row still appears
        /// but stays unavailable instead of writing to another screen.
        case unavailable
    }

    private struct Entry {
        var descriptor: DisplayDescriptor
        var backendKind: BackendKind
        /// The UUID handed to BetterDisplay (may differ from the system id).
        var betterDisplayUUID: String?
        var backend: Backend
        var state: DisplayBrightness
    }

    private let catalog: DisplayCatalogProviding
    private let makeDDC: DDCMaker
    private let makeDisplayServices: DisplayServicesMaker
    private let makeBetterDisplay: BetterDisplayMaker
    private let continuation: AsyncStream<BrightnessStatus>.Continuation
    let updates: AsyncStream<BrightnessStatus>

    private var entries: [String: Entry] = [:]
    /// Last known per-display state, kept across hide/show so the panel can draw
    /// the display list immediately instead of waiting for a fresh DDC read.
    private var cachedStates: [String: DisplayBrightness] = [:]
    /// A failed external-display backend, kept for the session. A display that
    /// does not answer DDC is then not probed again on every panel opening.
    private struct CachedUnavailability: Equatable {
        let backendKind: BackendKind
        let betterDisplayUUID: String?
        let reason: BrightnessUnavailableReason
    }
    private var cachedUnavailability: [String: CachedUnavailability] = [:]
    private var configurations: [String: ExternalBrightnessConfiguration] = [:]
    /// See SettingsStore.useBetterDisplayCombinedBrightness.
    private var useBetterDisplayCombinedBrightness = false
    private var detailsVisible = false
    private var displayAsleep = false
    private var started = false
    private var generation: UInt64 = 0
    private var readSequence: UInt64 = 0
    private let notificationCenter: NotificationCenter
    private let defaultExternalBackend: BrightnessBackend
    private let isBetterDisplayRunning: @MainActor () -> Bool
    private let workspaceNotificationCenter: NotificationCenter
    private let externalRefreshInterval: Duration
    private let externalRefreshSleep: @Sendable (Duration) async throws -> Void
    private var externalRefreshTask: Task<Void, Never>?
    private var screenParameterObserver: NSObjectProtocol?
    private var betterDisplayObservers: [NSObjectProtocol] = []

    init(
        catalog: DisplayCatalogProviding = LiveDisplayCatalog(),
        makeDDC: DDCMaker? = nil,
        makeDisplayServices: DisplayServicesMaker? = nil,
        makeBetterDisplay: BetterDisplayMaker? = nil,
        notificationCenter: NotificationCenter = .default,
        defaultExternalBackend: BrightnessBackend = .directDDC,
        isBetterDisplayRunning: @escaping @MainActor () -> Bool = {
            !NSRunningApplication.runningApplications(
                withBundleIdentifier: "pro.betterdisplay.BetterDisplay"
            ).isEmpty
        },
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        externalRefreshInterval: Duration = .seconds(2),
        externalRefreshSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0, tolerance: $0 / 5)
        }
    ) {
        self.catalog = catalog
        self.notificationCenter = notificationCenter
        self.defaultExternalBackend = defaultExternalBackend
        self.isBetterDisplayRunning = isBetterDisplayRunning
        self.workspaceNotificationCenter = workspaceNotificationCenter
        self.externalRefreshInterval = externalRefreshInterval
        self.externalRefreshSleep = externalRefreshSleep
        self.makeDDC = makeDDC ?? { displayID, onUpdate in
            // DDC owns its timer, including failure backoff and the busy gate.
            // The monitor's fallback loop must never enqueue reads over writes.
            DDCBrightnessCoordinator(pollInterval: .seconds(2), onUpdate: onUpdate)
        }
        self.makeDisplayServices = makeDisplayServices ?? { displayID, onUpdate in
            DisplayServicesBrightnessController(
                displayID: CGDirectDisplayID(displayID),
                onUpdate: onUpdate
            )
        }
        self.makeBetterDisplay = makeBetterDisplay ?? { displayUUID, onUpdate in
            BetterDisplayBrightnessCoordinator(
                client: BetterDisplayIntegrationClient(),
                displayUUID: displayUUID,
                onUpdate: onUpdate
            )
        }

        var captured: AsyncStream<BrightnessStatus>.Continuation!
        updates = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { captured = $0 }
        continuation = captured
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        // Display hot-plug is an AppKit notification; without it the list only
        // rebuilt on wake, so a panel already open when a screen is added or
        // removed kept the old rows and the old DDC service.
        screenParameterObserver = notificationCenter.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.topologyChanged() }
        }
        observeBetterDisplayLifecycle()
        if detailsVisible, !displayAsleep { rebuild() }
    }

    private func observeBetterDisplayLifecycle() {
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        for name in names {
            betterDisplayObservers.append(
                workspaceNotificationCenter.addObserver(
                    forName: name, object: nil, queue: .main
                ) { [weak self] notification in
                    guard
                        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                            as? NSRunningApplication,
                        app.bundleIdentifier == "pro.betterdisplay.BetterDisplay"
                    else { return }
                    Task { @MainActor [weak self] in
                        self?.betterDisplayAvailabilityChanged()
                    }
                }
            )
        }
    }

    func betterDisplayAvailabilityChanged() {
        // A launch/quit can change which backend is reachable; re-probe the
        // BetterDisplay-related rows even if the panel is currently hidden,
        // but keep independent DDC failures cached.
        cachedUnavailability = cachedUnavailability.filter {
            $0.value.backendKind != .betterDisplay
        }
        guard started, detailsVisible, !displayAsleep else { return }
        rebuild(force: true)
    }

    deinit {
        externalRefreshTask?.cancel()
    }

    func stop() {
        started = false
        if let observer = screenParameterObserver {
            notificationCenter.removeObserver(observer)
            screenParameterObserver = nil
        }
        for observer in betterDisplayObservers {
            workspaceNotificationCenter.removeObserver(observer)
        }
        betterDisplayObservers.removeAll()
        cachedUnavailability.removeAll()
        stopExternalRefreshLoop()
        stopCoordinators()
        continuation.finish()
    }

    func refresh() {
        guard started, detailsVisible, !displayAsleep else { return }
        if entries.isEmpty {
            rebuild()
        } else {
            for entry in entries.values {
                switch entry.backend {
                case .ddc(let coordinator): coordinator.refresh()
                case .displayServices(let coordinator): coordinator.refresh()
                case .betterDisplay(let coordinator): coordinator.refresh()
                case .unavailable: break
                }
            }
        }
    }

    /// Manual retry for one display. It clears the cached failure and rebuilds
    /// only that display's entry, so the other displays keep their state. When
    /// the surface is hidden the cache is cleared and the next opening probes.
    func retry(displayID: String) {
        guard !displayID.isEmpty else { return }
        cachedUnavailability.removeValue(forKey: displayID)
        guard started, detailsVisible, !displayAsleep else { return }
        if let entry = entries.removeValue(forKey: displayID) {
            teardown(entry)
        }
        rebuild()
    }

    func recover() {
        guard started, detailsVisible else { return }
        rebuild()
        refresh()
    }

    private var needsExternalRefreshLoop: Bool {
        entries.values.contains { entry in
            guard !entry.descriptor.isBuiltin else { return false }
            switch entry.backend {
            case .betterDisplay, .displayServices: return true
            case .ddc, .unavailable: return false
            }
        }
    }

    /// BetterDisplay OSD dispatch is optional, so visible external rows need a
    /// read fallback. DDC retains its own timer/backoff; the built-in panel uses
    /// native notifications. No fallback timer exists without a supported row.
    private func startExternalRefreshLoop() {
        guard started, detailsVisible, !displayAsleep, needsExternalRefreshLoop else {
            stopExternalRefreshLoop()
            return
        }
        guard externalRefreshTask == nil else { return }
        let interval = externalRefreshInterval
        let sleep = externalRefreshSleep
        externalRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await sleep(interval) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.refreshExternalDisplays()
            }
        }
    }

    private func stopExternalRefreshLoop() {
        externalRefreshTask?.cancel()
        externalRefreshTask = nil
    }

    private func refreshExternalDisplays() {
        guard started, detailsVisible, !displayAsleep else { return }
        guard needsExternalRefreshLoop else {
            stopExternalRefreshLoop()
            return
        }
        for entry in entries.values where !entry.descriptor.isBuiltin {
            switch entry.backend {
            case .ddc: break
            case .displayServices(let coordinator): coordinator.refresh()
            case .betterDisplay(let coordinator): coordinator.refresh()
            case .unavailable: break
            }
        }
    }

    func setDetailsVisible(_ visible: Bool) {
        guard detailsVisible != visible else { return }
        detailsVisible = visible
        if visible {
            guard started, !displayAsleep else { return }
            rebuild()
        } else {
            // Stop the workers but keep the last published state in `cachedStates`
            // (and therefore in the store snapshot) so reopening the section draws
            // the list instantly instead of blanking first.
            stopExternalRefreshLoop()
            stopCoordinators()
        }
    }

    func setDisplayAsleep(_ asleep: Bool) {
        guard displayAsleep != asleep else { return }
        displayAsleep = asleep
        for entry in entries.values {
            switch entry.backend {
            case .ddc(let coordinator): coordinator.setDisplayAsleep(asleep)
            case .displayServices(let coordinator):
                if asleep { coordinator.stop() } else { coordinator.start() }
            case .betterDisplay(let coordinator):
                if asleep { coordinator.stop() } else { coordinator.start() }
            case .unavailable: break
            }
        }
        if asleep {
            stopExternalRefreshLoop()
        } else {
            // A wake is a retry point: the display may answer now even if the
            // last read failed.
            cachedUnavailability.removeAll()
            if detailsVisible { rebuild() }
        }
    }

    func topologyChanged() {
        // A reconnected display is a natural retry point for cached failures,
        // whether or not the brightness surface is currently visible.
        cachedUnavailability.removeAll()
        guard started, detailsVisible, !displayAsleep else { return }
        // A screen add/remove/rearrange can keep the same display identity while
        // the framebuffer behind it changes, so a retained DDC service may point
        // at hardware that is gone. Rebuild from scratch: tear every backend down
        // and let each display re-resolve, instead of reusing a stale service.
        rebuild(force: true)
        refresh()
    }

    // MARK: - Configuration

    func setBackend(_ backend: BrightnessBackend, forDisplayID displayID: String) {
        guard !displayID.isEmpty else { return }
        var configuration = ExternalBrightnessConfiguration.default
        configuration.backend = backend
        configurations[displayID] = configuration
        // An explicit backend change is a user-requested retry.
        cachedUnavailability.removeValue(forKey: displayID)
        if detailsVisible { rebuild() }
    }

    func setExternalBrightnessConfigurations(
        _ configurations: [String: ExternalBrightnessConfiguration]
    ) {
        guard self.configurations != configurations else { return }
        self.configurations = configurations
        // Settings are an explicit user action; allow one fresh attempt.
        cachedUnavailability.removeAll()
        if detailsVisible { rebuild() }
    }

    func setUseBetterDisplayCombinedBrightness(_ enabled: Bool) {
        guard useBetterDisplayCombinedBrightness != enabled else { return }
        useBetterDisplayCombinedBrightness = enabled
        cachedUnavailability.removeAll()
        if detailsVisible { rebuild() }
    }

    // MARK: - Writes

    func setBrightness(_ scalar: Double, forDisplayID displayID: String) {
        guard let entry = entries[displayID], entry.state.canAdjust else { return }
        switch entry.backend {
        case .ddc(let coordinator):
            coordinator.setBrightness(scalar)
        case .displayServices(let coordinator):
            coordinator.setBrightness(scalar)
        case .betterDisplay(let coordinator):
            coordinator.setBrightness(scalar)
        case .unavailable:
            break
        }
    }

    func finishBrightnessAdjustment(displayID: String) {
        guard let entry = entries[displayID] else { return }
        if case .ddc(let coordinator) = entry.backend {
            coordinator.flushPendingBrightness()
        }
    }

    // MARK: - Rebuild

    private func rebuild(force: Bool = false) {
        guard started, detailsVisible, !displayAsleep else { return }
        generation &+= 1
        let descriptors = catalog.currentDisplays()
        var updated = entries

        // A forced rebuild (screen topology change) drops every backend so a
        // display that survived the change still re-resolves its service and
        // discards any write queued against the old connection.
        if force {
            for entry in entries.values { teardown(entry) }
            updated.removeAll(keepingCapacity: true)
        }

        // Drop entries whose display is gone.
        for (id, entry) in Array(updated) where !descriptors.contains(where: { $0.id == id }) {
            teardown(entry)
            updated.removeValue(forKey: id)
        }

        for descriptor in descriptors {
            let configuration = configuration(for: descriptor)
            var effectiveBackend = configuration.backend
            if effectiveBackend == .automatic {
                effectiveBackend = isBetterDisplayRunning() ? .betterDisplay : .directDDC
            }

            if !descriptor.isBuiltin, effectiveBackend == .disabled {
                // The user chose "Do Not Control" for this display. Keep a row
                // so the panel can say so, but never construct a backend.
                if let existing = updated[descriptor.id] {
                    teardown(existing)
                }
                updated[descriptor.id] = unavailableEntry(
                    for: descriptor,
                    backend: .disabled,
                    backendKind: .directDDC,
                    betterDisplayUUID: nil,
                    reason: .disabledByUser
                )
                continue
            }

            var desiredKind: BackendKind
            var desiredBDBUUID: String?
            switch effectiveBackend {
            case .automatic:
                desiredKind = .directDDC
            case .directDDC:
                desiredKind = .directDDC
            case .displayServices:
                desiredKind = .displayServices
            case .betterDisplay:
                let uuid = Self.resolvedBetterDisplayUUID(
                    for: descriptor,
                    explicit: configuration.betterDisplayUUID
                )
                if uuid == nil, configuration.backend == .automatic {
                    // Automatic must still work when BetterDisplay is running
                    // but cannot address this display: fall back to DDC.
                    desiredKind = .directDDC
                } else {
                    desiredKind = .betterDisplay
                    desiredBDBUUID = uuid
                }
            case .disabled:
                // Built-in displays never store `.disabled`; a stale value is
                // treated as the system backend rather than as an external row.
                desiredKind = .displayServices
            }

            // A display that already reported unavailable keeps that result
            // until a retry point (topology change, wake, backend change or
            // BetterDisplay lifecycle change). This is what stops every panel
            // opening from probing a monitor that does not answer DDC.
            if !descriptor.isBuiltin,
               let cached = cachedUnavailability[descriptor.id],
               cached.backendKind == desiredKind,
               cached.betterDisplayUUID == desiredBDBUUID {
                if let existing = updated[descriptor.id] {
                    teardown(existing)
                }
                updated[descriptor.id] = unavailableEntry(
                    for: descriptor,
                    backend: effectiveBackend,
                    backendKind: desiredKind,
                    betterDisplayUUID: desiredBDBUUID,
                    reason: cached.reason
                )
                continue
            }

            // Reuse only when the backend identity is unchanged. Comparing
            // `displayID` matters for DisplayServices/unavailable rows whose
            // descriptor id (EDID/UUID) can stay the same while the resolved CG
            // display id changes; reusing would keep a controller pointed at the
            // old display.
            if var existing = updated[descriptor.id],
               existing.backendKind == desiredKind,
               existing.betterDisplayUUID == desiredBDBUUID,
               existing.descriptor.displayID == descriptor.displayID,
               isReusableBackend(existing.backend) {
                existing.descriptor = descriptor
                updated[descriptor.id] = existing
                continue
            }

            if let existing = updated[descriptor.id] {
                teardown(existing)
            }
            updated[descriptor.id] = makeEntry(
                for: descriptor,
                kind: desiredKind,
                betterDisplayUUID: desiredBDBUUID,
                allowsCachedAdjustability: !force
            )
        }

        entries = updated
        startExternalRefreshLoop()
        publish()
    }

    private func configuration(for descriptor: DisplayDescriptor) -> ExternalBrightnessConfiguration {
        if descriptor.isBuiltin {
            // Opt-in: read BetterDisplay's combined scale for the built-in panel
            // when the user asked for it and BetterDisplay is running. Otherwise
            // the built-in panel stays on DisplayServices (the system value).
            if useBetterDisplayCombinedBrightness, isBetterDisplayRunning() {
                return ExternalBrightnessConfiguration(
                    backend: .betterDisplay,
                    betterDisplayUUID: nil
                )
            }
            return ExternalBrightnessConfiguration(backend: .displayServices, betterDisplayUUID: nil)
        }
        return configurations[descriptor.id]
            ?? ExternalBrightnessConfiguration(backend: defaultExternalBackend, betterDisplayUUID: nil)
    }

    /// The BetterDisplay device UUID for a display.
    ///
    /// - An explicit UUID from the stored configuration always wins; it is the
    ///   only identity we can trust without a CG lookup.
    /// - Built-in displays already key `descriptor.id` on the CG UUID
    ///   BetterDisplay addresses them by.
    /// - External displays must resolve their real `CGDirectDisplayID` to the
    ///   CG UUID BetterDisplay accepts. `displayID == 0` is never queried:
    ///   `CGDisplayCreateUUIDFromDisplayID(0)` resolves to the built-in display.
    ///   The catalog's `display-<id>` failure sentinel is also rejected. Both
    ///   cases return `nil` so the caller reports the display unavailable
    ///   instead of driving the wrong screen.
    static func resolvedBetterDisplayUUID(
        for descriptor: DisplayDescriptor,
        explicit: String? = nil,
        cgUUID: (UInt32) -> String = LiveDisplayCatalog.displayUUIDString
    ) -> String? {
        let explicitUUID = explicit?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let explicitUUID, !explicitUUID.isEmpty {
            return explicitUUID
        }
        if descriptor.isBuiltin {
            return descriptor.id.isEmpty ? nil : descriptor.id
        }
        guard descriptor.displayID != 0 else { return nil }
        let uuid = cgUUID(descriptor.displayID)
        guard !uuid.isEmpty, !uuid.hasPrefix("display-") else { return nil }
        return uuid
    }

    private func makeEntry(
        for descriptor: DisplayDescriptor,
        kind: BackendKind,
        betterDisplayUUID: String?,
        allowsCachedAdjustability: Bool = true
    ) -> Entry {
        let cached = cachedStates[descriptor.id]
        let backend: BrightnessBackend
        switch kind {
        case .directDDC: backend = .directDDC
        case .displayServices: backend = .displayServices
        case .betterDisplay: backend = .betterDisplay
        }
        // After a topology change the cached value is only a hint for drawing the
        // row immediately; a possibly different display must re-read before the
        // panel offers a slider that writes to the wrong hardware.
        let initialState = DisplayBrightness(
            id: descriptor.id,
            name: descriptor.name,
            isBuiltin: descriptor.isBuiltin,
            scalar: cached?.scalar,
            canAdjust: allowsCachedAdjustability ? (cached?.canAdjust ?? false) : false,
            backend: backend,
            source: allowsCachedAdjustability
                ? (cached?.source ?? .unavailable(.readFailed))
                : .unavailable(.readFailed),
            readSequence: cached?.readSequence
        )
        let displayID = descriptor.id

        switch kind {
        case .directDDC:
            let coordinator = makeDDC(displayID) { [weak self] update in
                self?.apply(update, systemDisplayID: displayID)
            }
            coordinator.select(displayID: displayID)
            return Entry(
                descriptor: descriptor,
                backendKind: .directDDC,
                betterDisplayUUID: nil,
                backend: .ddc(coordinator),
                state: initialState
            )
        case .displayServices:
            // DisplayServices needs a real CG display id. 0 resolves to the
            // built-in panel, so never construct a controller for it.
            guard descriptor.displayID != 0 else {
                return unavailableEntry(for: descriptor, backend: .displayServices)
            }
            let coordinator = makeDisplayServices(descriptor.displayID) { [weak self] update in
                self?.apply(update, systemDisplayID: displayID)
            }
            coordinator.start()
            return Entry(
                descriptor: descriptor,
                backendKind: .displayServices,
                betterDisplayUUID: nil,
                backend: .displayServices(coordinator),
                state: initialState
            )
        case .betterDisplay:
            // No explicit UUID and no reliable CG UUID: fail closed rather than
            // fall back to the EDID id (which BetterDisplay cannot address) or
            // to displayID 0 (the built-in screen).
            guard let uuid = betterDisplayUUID, !uuid.isEmpty else {
                return unavailableEntry(for: descriptor, backend: .betterDisplay)
            }
            let coordinator = makeBetterDisplay(uuid) { [weak self] update in
                self?.apply(update, systemDisplayID: displayID)
            }
            coordinator.setPreferredFeature(
                useBetterDisplayCombinedBrightness ? .combined : .hardware
            )
            coordinator.start()
            return Entry(
                descriptor: descriptor,
                backendKind: .betterDisplay,
                betterDisplayUUID: uuid,
                backend: .betterDisplay(coordinator),
                state: initialState
            )
        }
    }

    /// A row with no safe backend. It still publishes so the panel can show the
    /// display as unavailable, but it never constructs a coordinator that could
    /// write to the wrong screen.
    private func unavailableEntry(
        for descriptor: DisplayDescriptor,
        backend: BrightnessBackend,
        backendKind: BackendKind? = nil,
        betterDisplayUUID: String? = nil,
        reason: BrightnessUnavailableReason = .noBackend
    ) -> Entry {
        let resolvedKind: BackendKind
        if let backendKind {
            resolvedKind = backendKind
        } else {
            switch backend {
            case .betterDisplay:
                resolvedKind = .betterDisplay
            case .displayServices:
                resolvedKind = .displayServices
            case .automatic, .directDDC, .disabled:
                resolvedKind = .directDDC
            }
        }
        return Entry(
            descriptor: descriptor,
            backendKind: resolvedKind,
            betterDisplayUUID: betterDisplayUUID,
            backend: .unavailable,
            state: DisplayBrightness(
                id: descriptor.id,
                name: descriptor.name,
                isBuiltin: descriptor.isBuiltin,
                scalar: nil,
                canAdjust: false,
                backend: backend,
                source: .unavailable(reason),
                readSequence: cachedStates[descriptor.id]?.readSequence
            )
        )
    }

    /// An unavailable row must not be reused as if it were a live backend: a
    /// retry (wake, topology change, configuration change) has to construct a
    /// new coordinator instead of silently keeping the stale unavailable state.
    private func isReusableBackend(_ backend: Backend) -> Bool {
        if case .unavailable = backend { return false }
        return true
    }

    private func teardown(_ entry: Entry) {
        switch entry.backend {
        case .ddc(let coordinator): coordinator.stop()
        case .displayServices(let coordinator): coordinator.stop()
        case .betterDisplay(let coordinator): coordinator.stop()
        case .unavailable: break
        }
    }

    private func stopCoordinators() {
        for entry in entries.values { teardown(entry) }
        entries.removeAll()
    }

    // MARK: - Update application

    func latestUpdateSequence(forDisplayID displayID: String) -> UInt64 {
        entries[displayID]?.state.readSequence ?? 0
    }

    private func nextReadSequence() -> UInt64 {
        readSequence &+= 1
        return readSequence
    }

    /// A failed external backend is remembered for the session so reopening the
    /// panel does not probe the same display again. The cache is reset by the
    /// retry points in `setBackend`, `setExternalBrightnessConfigurations`,
    /// `setDisplayAsleep(false)`, `topologyChanged`, `stop` and BetterDisplay's
    /// lifecycle.
    private func recordUnavailability(
        for entry: Entry,
        source: BrightnessControlSource,
        canAdjust: Bool,
        scalar: Double?,
        betterDisplayUUID: String?
    ) {
        guard !entry.descriptor.isBuiltin else { return }
        if canAdjust || scalar != nil {
            cachedUnavailability.removeValue(forKey: entry.descriptor.id)
            return
        }
        guard case .unavailable(let reason) = source,
              Self.isCacheableUnavailability(reason) else { return }
        cachedUnavailability[entry.descriptor.id] = CachedUnavailability(
            backendKind: entry.backendKind,
            betterDisplayUUID: betterDisplayUUID,
            reason: reason
        )
    }

    private static func isCacheableUnavailability(_ reason: BrightnessUnavailableReason) -> Bool {
        switch reason {
        case .appAbsent, .unresponsive, .resolveFailed, .readFailed, .timeout, .unsupportedVCP:
            return true
        case .noBackend, .writeNotConfirmed, .disabledByUser:
            return false
        }
    }

    private func apply(_ update: DDCBrightnessUpdate, systemDisplayID: String) {
        guard var entry = entries[systemDisplayID], entry.backendKind == .directDDC,
              case .ddc = entry.backend else { return }
        entry.state = DisplayBrightness(
            id: entry.descriptor.id,
            name: entry.descriptor.name,
            isBuiltin: entry.descriptor.isBuiltin,
            scalar: update.scalar,
            canAdjust: update.canAdjust,
            backend: .directDDC,
            source: update.source,
            readSequence: nextReadSequence()
        )
        entries[systemDisplayID] = entry
        recordUnavailability(
            for: entry,
            source: update.source,
            canAdjust: update.canAdjust,
            scalar: update.scalar,
            betterDisplayUUID: nil
        )
        publish()
    }

    private func apply(
        _ update: DisplayServicesBrightnessUpdate,
        systemDisplayID: String
    ) {
        guard var entry = entries[systemDisplayID], entry.backendKind == .displayServices,
              case .displayServices = entry.backend else {
            return
        }
        entry.state = DisplayBrightness(
            id: entry.descriptor.id,
            name: entry.descriptor.name,
            isBuiltin: entry.descriptor.isBuiltin,
            scalar: update.scalar,
            canAdjust: update.canAdjust,
            backend: .displayServices,
            source: update.source,
            readSequence: nextReadSequence()
        )
        entries[systemDisplayID] = entry
        publish()
    }

    private func apply(
        _ update: BetterDisplayBrightnessCoordinator.Update,
        systemDisplayID: String
    ) {
        guard var entry = entries[systemDisplayID], entry.backendKind == .betterDisplay,
              case .betterDisplay = entry.backend else {
            return
        }
        entry.state = DisplayBrightness(
            id: entry.descriptor.id,
            name: entry.descriptor.name,
            isBuiltin: entry.descriptor.isBuiltin,
            scalar: update.scalar,
            canAdjust: update.canSet,
            backend: .betterDisplay,
            source: update.source,
            readSequence: nextReadSequence()
        )
        entries[systemDisplayID] = entry
        recordUnavailability(
            for: entry,
            source: update.source,
            canAdjust: update.canSet,
            scalar: update.scalar,
            betterDisplayUUID: entry.betterDisplayUUID
        )
        publish()
    }

    private func publish() {
        let displays = entries.values
            .sorted { lhs, rhs in
                if lhs.descriptor.isBuiltin != rhs.descriptor.isBuiltin {
                    return lhs.descriptor.isBuiltin
                }
                if lhs.descriptor.name != rhs.descriptor.name {
                    return lhs.descriptor.name < rhs.descriptor.name
                }
                return lhs.descriptor.id < rhs.descriptor.id
            }
            .map(\.state)
        for display in displays {
            cachedStates[display.id] = display
        }
        continuation.yield(
            BrightnessStatus(displays: displays, transitionGeneration: generation)
        )
    }
}
