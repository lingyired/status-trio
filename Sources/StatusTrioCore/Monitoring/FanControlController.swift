import AppKit
import Combine
import Foundation
import PowerHelperProtocol
import os

private let fanControlLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "FanControl"
)

/// Summary of the unified master control across all hardware fans.
enum FanControlUnifiedSelection: String, Equatable, Sendable {
    case automatic
    case max
    /// Independent per-fan control is active and fans have differing modes.
    case mixed
}

/// Why fan control cannot currently apply a write.
enum FanControlUnavailableReason: Equatable, Sendable {
    case helperUnavailable
    case helperNeedsUpdate

    var localizationKey: LocalizationKey {
        switch self {
        case .helperUnavailable: .quickActionsHelperUnavailable
        case .helperNeedsUpdate: .quickActionsHelperNeedsUpdate
        }
    }
}

extension HelperCapability {
    var supportsFanControl: Bool {
        switch self {
        case .available, .undetected, .detecting: return true
        case .needsUpdate, .unavailable: return false
        }
    }
}

/// Records whether Status Trio forced any fan to `.max`, so a crash, force-quit,
/// or relaunch only resets overrides that *this app* initiated.
protocol FanControlOwnershipStoring: AnyObject {
    var ownsFanOverride: Bool { get set }
}

final class UserDefaultsFanControlOwnershipStore: FanControlOwnershipStoring {
    static let key = "fanControl.ownsOverride"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var ownsFanOverride: Bool {
        get { defaults.bool(forKey: Self.key) }
        set { defaults.set(newValue, forKey: Self.key) }
    }
}

/// Coordinates privileged SMC fan mode reads/writes (`automatic` vs `max`) and
/// enforces automatic restoration on opt-out, sleep, quit, and post-crash launch.
///
/// Never adds a standing timer: reads happen only when the Fan detail page
/// opens (while opted in) or after a user toggle, and every `@Published` update
/// deduplicates on `!=`.
@MainActor
final class FanControlController: ObservableObject {
    private static let recoveryOwner = "fanControl"

    @Published private(set) var modes: [FanControlMode] = []
    @Published private(set) var isApplying = false
    @Published private(set) var helperCapability: HelperCapability = .undetected
    @Published private(set) var isHelperReady = false
    @Published private(set) var failureCode: String?
    @Published private(set) var failureDetail: String?

    /// Callback fired after a successful mode change so the hardware monitor can
    /// refresh fan RPM promptly without waiting out a slow interval.
    var onModesChanged: (() -> Void)?

    private let client: any FanControlClienting
    private let helperReadiness: any HelperReadinessProviding
    private let ownership: any FanControlOwnershipStoring
    private let sleepNotificationCenter: NotificationCenter
    private let readRetryDelays: [TimeInterval]

    private enum QueuedCommand: Equatable {
        case all(FanControlMode)
        case single(index: Int, mode: FanControlMode)
        case refresh
        case recoverResidual
    }

    private var isFeatureEnabled = false
    private var isIndependent = false
    private var hasStarted = false
    private var isStopped = false
    private var commandQueue: [QueuedCommand] = []
    private var workerTask: Task<Void, Never>?
    private var isWorkerRunning = false
    private var isRecoveringResidual = false
    private var intentGeneration = 0
    private var readinessCancellable: AnyCancellable?
    private var recoveryProbeCancellable: AnyCancellable?
    private var willSleepObserver: NSObjectProtocol?

    private var pendingRecovery = false {
        didSet {
            guard pendingRecovery != oldValue, !isStopped else { return }
            helperReadiness.setBackgroundRecoveryNeeded(pendingRecovery, owner: Self.recoveryOwner)
        }
    }

    init(
        client: any FanControlClienting = XPCPrivilegedHighPowerClient(),
        helperReadiness: any HelperReadinessProviding = SharedHelperReadiness(),
        ownership: any FanControlOwnershipStoring = UserDefaultsFanControlOwnershipStore(),
        sleepNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        readRetryDelays: [TimeInterval] = [0.4, 0.8]
    ) {
        self.client = client
        self.helperReadiness = helperReadiness
        self.ownership = ownership
        self.sleepNotificationCenter = sleepNotificationCenter
        self.readRetryDelays = readRetryDelays
        self.isHelperReady = helperReadiness.isReady
        self.helperCapability = helperReadiness.isReady ? .undetected : .unavailable
    }

    var hasActiveOverride: Bool {
        modes.contains(.max)
    }

    var unavailableReason: FanControlUnavailableReason? {
        if hasActiveOverride { return nil }
        if !isHelperReady { return .helperUnavailable }
        switch helperCapability {
        case .needsUpdate: return .helperNeedsUpdate
        case .unavailable: return .helperUnavailable
        case .undetected, .detecting, .available: return nil
        }
    }

    var canControlFans: Bool {
        isFeatureEnabled && unavailableReason == nil
    }

    /// Whether quitting must restore automatic fan control before exiting.
    var needsTerminationCleanup: Bool {
        hasActiveOverride || ownership.ownsFanOverride || isWorkerRunning || pendingRecovery
    }

    func mode(forFan index: Int) -> FanControlMode {
        guard modes.indices.contains(index) else { return .automatic }
        return modes[index]
    }

    func unifiedSelection(fanCount: Int) -> FanControlUnifiedSelection {
        guard fanCount > 0 else { return .automatic }
        let effective = (0..<fanCount).map { mode(forFan: $0) }
        let hasMax = effective.contains(.max)
        let hasAuto = effective.contains(.automatic)
        if hasMax && hasAuto { return .mixed }
        return hasMax ? .max : .automatic
    }

    // MARK: - Lifecycle

    func start() {
        guard !hasStarted, !isStopped else { return }
        hasStarted = true

        readinessCancellable = helperReadiness.readinessPublisher
            .sink { [weak self] ready in
                Task { @MainActor [weak self] in
                    guard let self, !self.isStopped else { return }
                    self.publishHelperReady(ready)
                    if ready {
                        if self.isFeatureEnabled || self.ownership.ownsFanOverride {
                            self.probeHelperAndRecover()
                        }
                    } else {
                        self.publishCapability(.unavailable)
                    }
                }
            }

        recoveryProbeCancellable = helperReadiness.recoveryProbePublisher
            .sink { [weak self] in
                guard let self, self.pendingRecovery, !self.isWorkerRunning else { return }
                self.probeHelperAndRecover()
            }

        willSleepObserver = sleepNotificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.restoreAutomaticForSystemSleep()
            }
        }

        if ownership.ownsFanOverride, !isHelperReady {
            pendingRecovery = true
        }
        if isFeatureEnabled || ownership.ownsFanOverride {
            probeHelperAndRecover()
        }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        if pendingRecovery {
            helperReadiness.setBackgroundRecoveryNeeded(false, owner: Self.recoveryOwner)
        }
        readinessCancellable?.cancel()
        readinessCancellable = nil
        recoveryProbeCancellable?.cancel()
        recoveryProbeCancellable = nil
        if let willSleepObserver {
            sleepNotificationCenter.removeObserver(willSleepObserver)
            self.willSleepObserver = nil
        }
        workerTask?.cancel()
        workerTask = nil
        commandQueue.removeAll()
        publishIsApplying(false)
    }

    /// Restores automatic fan control before the app terminates. Keeps the
    /// ownership marker if the helper is unreachable so the next launch retries.
    func shutdown() async {
        intentGeneration &+= 1
        commandQueue.removeAll()
        let hadWork = isWorkerRunning
        if !isStopped { stop() }
        if hadWork, let task = workerTask, !isRecoveringResidual {
            _ = await task.value
        }
        guard ownership.ownsFanOverride || hasActiveOverride else {
            publishModes([])
            return
        }
        guard helperReadiness.isReady,
              helperCapability.supportsFanControl,
              helperCapability != .needsUpdate else {
            return
        }
        if let observed = try? await client.setFanControlMode(
            .automatic, fanIndex: FanControlCommand.allFansIndex
        ), !observed.contains(.max) {
            ownership.ownsFanOverride = false
            pendingRecovery = false
            publishModes(observed)
        }
    }

    // MARK: - Settings bindings

    func setEnabled(_ enabled: Bool) {
        guard isFeatureEnabled != enabled else { return }
        isFeatureEnabled = enabled
        clearFailure()
        if enabled {
            helperReadiness.refreshStatus()
            if isHelperReady {
                probeHelperAndRecover()
            }
        } else {
            // Turning the feature off in Settings immediately hands any active
            // override back to macOS instead of leaving fans pinned at max.
            if hasActiveOverride || ownership.ownsFanOverride {
                setAllFans(.automatic, allowWhenDisabled: true)
            } else {
                publishModes([])
            }
        }
    }

    func setIndependent(_ independent: Bool) {
        guard isIndependent != independent else { return }
        isIndependent = independent
        // Collapsing back to unified control while fans disagree normalizes to
        // automatic so the single unified switch reflects hardware state safely.
        if !independent, modes.contains(.max), modes.contains(.automatic) {
            setAllFans(.automatic)
        }
    }

    // MARK: - User & Panel Actions

    /// Refreshes observed fan modes once when the Fan detail page appears.
    func refreshModesIfNeeded() {
        guard !isStopped, isFeatureEnabled else { return }
        helperReadiness.refreshStatus()
        guard isHelperReady else { return }
        if helperCapability == .undetected {
            probeHelperAndRecover()
        }
        enqueue(.refresh)
    }

    func setAllFans(_ mode: FanControlMode) {
        setAllFans(mode, allowWhenDisabled: false)
    }

    private func setAllFans(_ mode: FanControlMode, allowWhenDisabled: Bool) {
        guard !isStopped, isFeatureEnabled || allowWhenDisabled else { return }
        intentGeneration &+= 1
        clearFailure()
        helperReadiness.refreshStatus()
        commandQueue.removeAll { item in
            switch item {
            case .all, .single, .recoverResidual: return true
            case .refresh: return false
            }
        }
        enqueue(.all(mode))
    }

    func setFan(_ index: Int, mode: FanControlMode) {
        guard !isStopped, isFeatureEnabled, index >= 0 else { return }
        intentGeneration &+= 1
        clearFailure()
        helperReadiness.refreshStatus()
        commandQueue.removeAll { item in
            if case let .single(queuedIndex, _) = item {
                return queuedIndex == index
            }
            if case .recoverResidual = item {
                return true
            }
            return false
        }
        enqueue(.single(index: index, mode: mode))
    }

    private func restoreAutomaticForSystemSleep() {
        guard !isStopped, hasActiveOverride || ownership.ownsFanOverride else { return }
        setAllFans(.automatic, allowWhenDisabled: true)
    }

    // MARK: - Worker & Helper Probing

    private func probeHelperAndRecover() {
        guard !isStopped else { return }
        guard isHelperReady else {
            publishCapability(.unavailable)
            return
        }
        publishCapability(.detecting)
        Task { [weak self] in
            guard let self, !self.isStopped else { return }
            let verified = await self.verifyProtocolVersion()
            guard !self.isStopped else { return }
            guard verified else { return }
            if self.ownership.ownsFanOverride && !self.hasActiveOverride {
                self.enqueue(.recoverResidual)
            } else if self.isFeatureEnabled {
                self.enqueue(.refresh)
            }
        }
    }

    private func verifyProtocolVersion() async -> Bool {
        do {
            let version = try await client.protocolVersion()
            let capability: HelperCapability =
                version < PowerHelperProtocolVersion.fanControl ? .needsUpdate : .available
            publishCapability(capability)
            return capability == .available
        } catch {
            publishCapability(isHelperReady ? .needsUpdate : .unavailable)
            return false
        }
    }

    private func enqueue(_ command: QueuedCommand) {
        if command == .refresh, commandQueue.contains(.refresh) { return }
        if command == .recoverResidual, commandQueue.contains(.recoverResidual) { return }
        commandQueue.append(command)
        startWorkerIfNeeded()
    }

    private func startWorkerIfNeeded() {
        guard !isWorkerRunning, !isStopped, !commandQueue.isEmpty else { return }
        isWorkerRunning = true
        workerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isWorkerRunning = false
                self.publishIsApplying(false)
            }
            while !self.isStopped, !Task.isCancelled, !self.commandQueue.isEmpty {
                let next = self.commandQueue.removeFirst()
                await self.execute(next)
            }
        }
    }

    private func execute(_ command: QueuedCommand) async {
        switch command {
        case .refresh:
            await performRefresh()
        case .recoverResidual:
            await performResidualRecovery()
        case .all(let mode):
            await performWrite(mode: mode, fanIndex: FanControlCommand.allFansIndex)
        case let .single(index, mode):
            await performWrite(mode: mode, fanIndex: index)
        }
    }

    private func ensureHelperAvailableForWrite() async -> Bool {
        if !helperReadiness.isReady {
            let ready = await helperReadiness.verifyForUse()
            publishHelperReady(ready)
            if !ready {
                publishCapability(.unavailable)
                publishFailure(code: FanControlDiagnostic.writeSMCUnavailable.rawValue,
                               detail: "Privileged helper is not ready")
                return false
            }
        }
        if helperCapability == .undetected || helperCapability == .detecting || helperCapability == .unavailable {
            guard await verifyProtocolVersion() else {
                if helperCapability == .needsUpdate {
                    publishFailure(code: nil, detail: "Privileged helper needs updating")
                }
                return false
            }
        }
        guard helperCapability == .available else { return false }
        return true
    }

    private func performWrite(mode: FanControlMode, fanIndex: Int) async {
        publishIsApplying(true)
        guard await ensureHelperAvailableForWrite() else { return }

        if mode == .max {
            // Persist ownership before the XPC write so a mid-flight crash is
            // still cleaned up on the next launch.
            ownership.ownsFanOverride = true
        }

        do {
            let observed = try await client.setFanControlMode(mode, fanIndex: fanIndex)
            guard !isStopped else { return }
            clearFailure()
            publishModes(observed)
            if observed.contains(.max) {
                ownership.ownsFanOverride = true
                pendingRecovery = false
            } else {
                ownership.ownsFanOverride = false
                pendingRecovery = false
            }
            onModesChanged?()
        } catch {
            guard !isStopped else { return }
            recordError(error, fallbackCode: FanControlDiagnostic.writeRejected)
            // Re-sync observed modes so a rejected write leaves UI truthful.
            if let current = try? await client.readFanControlModes() {
                publishModes(current)
                ownership.ownsFanOverride = current.contains(.max)
            } else if mode == .automatic && ownership.ownsFanOverride {
                pendingRecovery = true
            }
        }
    }

    private func performRefresh() async {
        guard helperReadiness.isReady else { return }
        if helperCapability == .undetected {
            guard await verifyProtocolVersion() else { return }
        }
        guard helperCapability == .available else { return }

        for attempt in 0...readRetryDelays.count {
            if attempt > 0 {
                let delay = readRetryDelays[attempt - 1]
                try? await Task.sleep(for: .seconds(delay))
                guard !isStopped, !Task.isCancelled else { return }
            }
            do {
                let observed = try await client.readFanControlModes()
                guard !isStopped else { return }
                publishModes(observed)
                return
            } catch {
                if attempt == readRetryDelays.count {
                    recordError(error, fallbackCode: FanControlDiagnostic.readUnavailable)
                }
            }
        }
    }

    private func performResidualRecovery() async {
        isRecoveringResidual = true
        defer { isRecoveringResidual = false }
        let capturedGeneration = intentGeneration
        guard canContinueResidualRecovery(capturedGeneration),
              ownership.ownsFanOverride,
              helperReadiness.isReady else {
            return
        }
        if helperCapability == .undetected {
            guard await verifyProtocolVersion() else {
                if canContinueResidualRecovery(capturedGeneration) { pendingRecovery = true }
                return
            }
        }
        guard helperCapability == .available,
              canContinueResidualRecovery(capturedGeneration) else {
            return
        }

        guard let current = try? await client.readFanControlModes() else {
            if canContinueResidualRecovery(capturedGeneration) { pendingRecovery = true }
            return
        }
        guard canContinueResidualRecovery(capturedGeneration) else { return }

        if !current.contains(.max) {
            ownership.ownsFanOverride = false
            pendingRecovery = false
            publishModes(isFeatureEnabled ? current : [])
            return
        }

        guard let restored = try? await client.setFanControlMode(
            .automatic, fanIndex: FanControlCommand.allFansIndex
        ) else {
            if canContinueResidualRecovery(capturedGeneration) { pendingRecovery = true }
            return
        }
        guard canContinueResidualRecovery(capturedGeneration) else { return }

        if !restored.contains(.max) {
            ownership.ownsFanOverride = false
            pendingRecovery = false
            publishModes(isFeatureEnabled ? restored : [])
            onModesChanged?()
        } else {
            pendingRecovery = true
        }
    }

    private func canContinueResidualRecovery(_ generation: Int) -> Bool {
        generation == intentGeneration && !isStopped && !hasActiveOverride
    }

    // MARK: - Deduplicated Publishing (.agents/rules/performance.md)

    private func publishModes(_ next: [FanControlMode]) {
        if modes != next { modes = next }
    }

    private func publishIsApplying(_ next: Bool) {
        if isApplying != next { isApplying = next }
    }

    private func publishHelperReady(_ next: Bool) {
        if isHelperReady != next { isHelperReady = next }
    }

    private func publishCapability(_ next: HelperCapability) {
        if helperCapability != next { helperCapability = next }
    }

    private func clearFailure() {
        if failureCode != nil { failureCode = nil }
        if failureDetail != nil { failureDetail = nil }
    }

    private func publishFailure(code: String?, detail: String?) {
        if failureCode != code { failureCode = code }
        if failureDetail != detail { failureDetail = detail }
    }

    private func recordError(_ error: any Error, fallbackCode: FanControlDiagnostic) {
        let raw = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        let decoded = FanControlDiagnostic.decode(raw)
        let code = decoded.code?.rawValue ?? fallbackCode.rawValue
        let detail = decoded.detail.isEmpty ? raw : decoded.detail
        fanControlLogger.error(
            "Fan control operation failed code=\(code, privacy: .public) detail=\(detail, privacy: .public)"
        )
        publishFailure(code: code, detail: detail)
    }
}
