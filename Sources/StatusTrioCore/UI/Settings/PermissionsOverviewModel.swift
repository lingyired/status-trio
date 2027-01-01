import AppKit
import Combine
import Foundation

enum PermissionItemKind: String, CaseIterable, Identifiable, Sendable {
    case location
    case bluetooth
    case accessibility
    case privilegedHelper

    var id: String { rawValue }
}

enum PermissionItemState: Equatable, Sendable {
    case granted
    case notDetermined
    case deniedOrManual
    case requiresApproval
    case unavailable

    var isGranted: Bool { self == .granted }
}

enum HelperDependentFeature: Equatable, Sendable {
    case lowPowerModeControl
    case lidSleepPrevention
    case legacyChargeLimit

    var titleKey: LocalizationKey {
        switch self {
        case .lowPowerModeControl:
            return .lowPowerModeControl
        case .lidSleepPrevention:
            return .quickActionsActionLidSleepOff
        case .legacyChargeLimit:
            return .settingsBatteryLegacyChargeLimitTitle
        }
    }
}

struct PermissionsOverviewSnapshot: Equatable, Sendable {
    var location: PermissionItemState
    var bluetooth: PermissionItemState
    var accessibility: PermissionItemState
    var privilegedHelper: PermissionItemState
    /// Whether macOS still has a helper registration/approval entry that can be
    /// removed from System Settings → Login Items. Pausing the helper keeps it.
    var privilegedHelperRegistered: Bool

    static let allOrder: [PermissionItemKind] = [.location, .bluetooth, .accessibility, .privilegedHelper]

    func state(for kind: PermissionItemKind) -> PermissionItemState {
        switch kind {
        case .location: return location
        case .bluetooth: return bluetooth
        case .accessibility: return accessibility
        case .privilegedHelper: return privilegedHelper
        }
    }

    var grantedCount: Int {
        Self.allOrder.filter { state(for: $0).isGranted }.count
    }

    var totalCount: Int { Self.allOrder.count }

    var allGranted: Bool { grantedCount == totalCount }

    var hasActionableUngranted: Bool {
        nextGuidedPermission() != nil
    }

    /// Next actionable ungranted permission for the serial one-click guided flow.
    /// Prioritizes permissions that can still raise a system prompt first,
    /// then falls back to those requiring System Settings, while skipping items
    /// that are unavailable in the current build/signing environment.
    func nextGuidedPermission(skipping skipped: Set<PermissionItemKind> = []) -> PermissionItemKind? {
        if let promptable = Self.allOrder.first(where: { kind in
            !skipped.contains(kind) && state(for: kind) == .notDetermined
        }) {
            return promptable
        }
        return Self.allOrder.first(where: { kind in
            !skipped.contains(kind) && !state(for: kind).isGranted && state(for: kind) != .unavailable
        })
    }
}

@MainActor
struct PermissionsOverviewBackend {
    var readLocationAccess: @MainActor () -> WiFiNameAccess
    var readBluetoothAccess: @MainActor () -> BluetoothAuthorizationStatus
    var readAccessibilityGranted: @MainActor () -> Bool
    var readPrivilegedHelper: @MainActor () -> (isAvailable: Bool, isEnabled: Bool, isReady: Bool, requiresApproval: Bool, status: PrivilegedHelperStatus)

    var requestLocation: @MainActor () -> WiFiNameAccessRequestResult
    var openLocationSettings: @MainActor () -> Void
    var requestBluetooth: @MainActor () -> Void
    var openBluetoothSettings: @MainActor () -> Void
    var openAccessibilitySettings: @MainActor () -> Void
    var openLoginItemsSettings: @MainActor () -> Void
    var enablePrivilegedHelper: @MainActor () -> Void
    var enabledHelperDependentFeatures: @MainActor () -> [HelperDependentFeature]
    var removePrivilegedHelper: @MainActor () async -> Bool
    var refreshSystemServices: @MainActor (@escaping @MainActor () -> Void) -> Void

    static func live(
        statusStore: SystemStatusStore?,
        helper: PrivilegedHelperManager,
        settings: SettingsStore?,
        legacyChargeLimit: LegacyChargeLimitController?
    ) -> Self {
        PermissionsOverviewBackend(
            readLocationAccess: {
                statusStore?.wifiNameAccess ?? .notDetermined
            },
            readBluetoothAccess: {
                statusStore?.bluetoothDevices.authorization ?? .notDetermined
            },
            readAccessibilityGranted: {
                AccessibilityPermission.isGranted
            },
            readPrivilegedHelper: {
                (helper.isAvailable, helper.isEnabled, helper.isReady, helper.requiresApproval, helper.status)
            },
            requestLocation: {
                statusStore?.requestWiFiNameAccess() ?? .openLocationSettings
            },
            openLocationSettings: {
                if let statusStore {
                    statusStore.openLocationSettings()
                } else {
                    for url in SystemStatusStore.locationSettingsURLs where NSWorkspace.shared.open(url) {
                        return
                    }
                }
            },
            requestBluetooth: {
                statusStore?.requestBluetoothAuthorization()
            },
            openBluetoothSettings: {
                if let statusStore {
                    statusStore.openBluetoothPermissionSettings()
                } else {
                    for url in SystemStatusStore.bluetoothPermissionSettingsURLs where NSWorkspace.shared.open(url) {
                        return
                    }
                }
            },
            openAccessibilitySettings: {
                AccessibilityPermission.openSettings()
            },
            openLoginItemsSettings: {
                LaunchAtLoginManager.shared.openLoginItemsSettings()
            },
            enablePrivilegedHelper: {
                helper.setEnabled(true)
            },
            enabledHelperDependentFeatures: {
                var features: [HelperDependentFeature] = []
                if settings?.controlsLowPowerMode == true {
                    features.append(.lowPowerModeControl)
                }
                if settings?.isQuickActionEnabled(.lidSleepOff) == true {
                    features.append(.lidSleepPrevention)
                }
                if legacyChargeLimit?.selectedLimit != nil {
                    features.append(.legacyChargeLimit)
                }
                return features
            },
            removePrivilegedHelper: {
                // Restore the stock charge limit before the helper that owns it goes away.
                if let legacyChargeLimit, legacyChargeLimit.selectedLimit != nil {
                    guard await legacyChargeLimit.disable() else { return false }
                }
                if settings?.controlsLowPowerMode == true {
                    settings?.controlsLowPowerMode = false
                }
                if settings?.isQuickActionEnabled(.lidSleepOff) == true {
                    settings?.setQuickAction(.lidSleepOff, enabled: false)
                }
                helper.setEnabled(false)
                return await helper.removeRegistration()
            },
            refreshSystemServices: { completion in
                helper.refresh()
                if let statusStore {
                    statusStore.refreshPermissionStatuses(completion: completion)
                } else {
                    completion()
                }
            }
        )
    }
}

@MainActor
final class PermissionsOverviewController: ObservableObject {
    enum GuidedStep: Equatable {
        case idle
        case awaiting(PermissionItemKind)
    }

    @Published private(set) var snapshot: PermissionsOverviewSnapshot
    @Published private(set) var guidedStep: GuidedStep = .idle
    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var helperDependentFeatures: [HelperDependentFeature] = []

    private let backend: PermissionsOverviewBackend
    private var attemptedInCurrentFlow: Set<PermissionItemKind> = []
    /// True while the current step is a system prompt (CoreLocation or CoreBluetooth)
    /// whose answer may be "denied" instead of "granted". For manual steps only an
    /// actual grant resolves the step.
    private var awaitingPromptAnswer = false
    private var cancellables: Set<AnyCancellable> = []
    private var refreshGeneration: UInt64 = 0

    init(
        backend: PermissionsOverviewBackend,
        statusStore: SystemStatusStore? = nil,
        helper: PrivilegedHelperManager? = nil,
        settings: SettingsStore? = nil,
        legacyChargeLimit: LegacyChargeLimitController? = nil
    ) {
        self.backend = backend
        self.snapshot = Self.buildSnapshot(from: backend)
        reloadHelperFeatures()
        observe(
            statusStore: statusStore,
            helper: helper,
            settings: settings,
            legacyChargeLimit: legacyChargeLimit
        )
    }

    convenience init(
        statusStore: SystemStatusStore?,
        settings: SettingsStore? = nil,
        legacyChargeLimit: LegacyChargeLimitController? = nil,
        helper: PrivilegedHelperManager = .shared
    ) {
        self.init(
            backend: .live(
                statusStore: statusStore,
                helper: helper,
                settings: settings,
                legacyChargeLimit: legacyChargeLimit
            ),
            statusStore: statusStore,
            helper: helper,
            settings: settings,
            legacyChargeLimit: legacyChargeLimit
        )
    }

    var isGuiding: Bool {
        guidedStep != .idle
    }

    func refresh(onComplete: (@MainActor () -> Void)? = nil) {
        refreshGeneration &+= 1
        let generation = refreshGeneration
        isRefreshing = true
        backend.refreshSystemServices { [weak self] in
            guard let self else {
                onComplete?()
                return
            }
            self.reloadSnapshotAndAdvanceIfNeeded()
            if self.refreshGeneration == generation {
                self.isRefreshing = false
            }
            onComplete?()
        }
    }

    func handleApplicationDidBecomeActive() {
        backend.refreshSystemServices { [weak self] in
            self?.reloadSnapshotAndAdvanceIfNeeded()
        }
    }

    func startGuidedAuthorization() {
        attemptedInCurrentFlow.removeAll()
        awaitingPromptAnswer = false
        guidedStep = .idle
        reloadSnapshot()
        advanceGuidedFlow()
    }

    func cancelGuidedAuthorization() {
        attemptedInCurrentFlow.removeAll()
        awaitingPromptAnswer = false
        guidedStep = .idle
        reloadSnapshot()
    }

    func performAction(for kind: PermissionItemKind) {
        guidedStep = .idle
        attemptedInCurrentFlow.removeAll()
        awaitingPromptAnswer = false
        let current = snapshot.state(for: kind)
        switch kind {
        case .location:
            switch current {
            case .notDetermined:
                let result = backend.requestLocation()
                if result == .openLocationSettings {
                    backend.openLocationSettings()
                } else if result == .notNeeded {
                    reloadSnapshot()
                    if !snapshot.state(for: .location).isGranted {
                        backend.openLocationSettings()
                    }
                }
            case .deniedOrManual, .requiresApproval:
                backend.openLocationSettings()
            case .granted:
                backend.openLocationSettings()
            case .unavailable:
                break
            }
        case .bluetooth:
            switch current {
            case .notDetermined:
                backend.requestBluetooth()
            case .deniedOrManual, .requiresApproval:
                backend.openBluetoothSettings()
            case .granted:
                backend.openBluetoothSettings()
            case .unavailable:
                break
            }
        case .accessibility:
            backend.openAccessibilitySettings()
        case .privilegedHelper:
            switch current {
            case .notDetermined:
                backend.enablePrivilegedHelper()
                reloadSnapshot()
            case .requiresApproval, .deniedOrManual:
                backend.openLoginItemsSettings()
            case .granted:
                break
            case .unavailable:
                break
            }
        }
    }

    /// The helper-dependent features the user currently has enabled. Only these
    /// are listed in the removal confirmation.
    func enabledHelperDependentFeatures() -> [HelperDependentFeature] {
        backend.enabledHelperDependentFeatures()
    }

    /// Turns off the enabled helper-dependent features, then unregisters the
    /// LaunchDaemon so it disappears from Login Items.
    @discardableResult
    func removePrivilegedHelper() async -> Bool {
        guidedStep = .idle
        attemptedInCurrentFlow.removeAll()
        awaitingPromptAnswer = false
        let removed = await backend.removePrivilegedHelper()
        reloadSnapshot()
        return removed
    }

    private func advanceGuidedFlow() {
        awaitingPromptAnswer = false
        guard let next = snapshot.nextGuidedPermission(skipping: attemptedInCurrentFlow) else {
            guidedStep = .idle
            attemptedInCurrentFlow.removeAll()
            return
        }
        attemptedInCurrentFlow.insert(next)
        let state = snapshot.state(for: next)
        switch next {
        case .location:
            if state == .notDetermined {
                let result = backend.requestLocation()
                if result == .requested {
                    guidedStep = .awaiting(.location)
                    awaitingPromptAnswer = true
                } else if result == .openLocationSettings {
                    guidedStep = .awaiting(.location)
                    backend.openLocationSettings()
                } else {
                    reloadSnapshot()
                    if snapshot.state(for: .location).isGranted {
                        advanceGuidedFlow()
                    } else {
                        guidedStep = .awaiting(.location)
                        backend.openLocationSettings()
                    }
                }
            } else {
                guidedStep = .awaiting(.location)
                backend.openLocationSettings()
            }
        case .bluetooth:
            if state == .notDetermined {
                guidedStep = .awaiting(.bluetooth)
                awaitingPromptAnswer = true
                backend.requestBluetooth()
            } else {
                guidedStep = .awaiting(.bluetooth)
                backend.openBluetoothSettings()
            }
        case .accessibility:
            guidedStep = .awaiting(.accessibility)
            backend.openAccessibilitySettings()
        case .privilegedHelper:
            switch state {
            case .notDetermined:
                backend.enablePrivilegedHelper()
                reloadSnapshot()
                let updatedState = snapshot.state(for: .privilegedHelper)
                if updatedState.isGranted {
                    advanceGuidedFlow()
                } else if updatedState == .requiresApproval || updatedState == .deniedOrManual {
                    guidedStep = .awaiting(.privilegedHelper)
                    backend.openLoginItemsSettings()
                } else {
                    advanceGuidedFlow()
                }
            case .requiresApproval, .deniedOrManual:
                guidedStep = .awaiting(.privilegedHelper)
                backend.openLoginItemsSettings()
            case .granted, .unavailable:
                advanceGuidedFlow()
            }
        }
    }

    private func reloadSnapshot() {
        let updated = Self.buildSnapshot(from: backend)
        if updated != snapshot {
            snapshot = updated
        }
        reloadHelperFeatures()
    }

    private func reloadHelperFeatures() {
        let updated = backend.enabledHelperDependentFeatures()
        if updated != helperDependentFeatures {
            helperDependentFeatures = updated
        }
    }

    /// Advances only when the item currently awaited by the guided flow has actually
    /// been resolved. An app activation or a refresh that leaves the awaited item
    /// unchanged must never skip it and start the next permission.
    func reloadSnapshotAndAdvanceIfNeeded() {
        reloadSnapshot()
        guard case .awaiting(let step) = guidedStep else { return }
        let currentState = snapshot.state(for: step)
        let resolved = awaitingPromptAnswer
            ? currentState != .notDetermined
            : currentState.isGranted
        if resolved {
            advanceGuidedFlow()
        }
    }

    private func observe(
        statusStore: SystemStatusStore?,
        helper: PrivilegedHelperManager?,
        settings: SettingsStore?,
        legacyChargeLimit: LegacyChargeLimitController?
    ) {
        if let statusStore {
            statusStore.$snapshot
                .map { $0.wifi.nameAccess }
                .removeDuplicates()
                .dropFirst()
                .sink { [weak self] _ in
                    self?.reloadSnapshotAndAdvanceIfNeeded()
                }
                .store(in: &cancellables)

            statusStore.bluetoothDevices.$authorizationStatus
                .removeDuplicates()
                .dropFirst()
                .sink { [weak self] _ in
                    self?.reloadSnapshotAndAdvanceIfNeeded()
                }
                .store(in: &cancellables)
        }

        if let helper {
            Publishers.CombineLatest3(helper.$status, helper.$isEnabled, helper.$isHelperResponsive)
                .dropFirst()
                .sink { [weak self] _, _, _ in self?.reloadSnapshotAndAdvanceIfNeeded() }
                .store(in: &cancellables)
        }

        if let settings {
            Publishers.CombineLatest(settings.$controlsLowPowerMode, settings.$quickActionIDs)
                .dropFirst()
                .sink { [weak self] _, _ in self?.reloadHelperFeatures() }
                .store(in: &cancellables)
        }

        if let legacyChargeLimit {
            legacyChargeLimit.$selectedLimit
                .dropFirst()
                .sink { [weak self] _ in self?.reloadHelperFeatures() }
                .store(in: &cancellables)
        }
    }

    static func buildSnapshot(from backend: PermissionsOverviewBackend) -> PermissionsOverviewSnapshot {
        let locationState: PermissionItemState = switch backend.readLocationAccess() {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        case .denied, .restricted: .deniedOrManual
        }

        let bluetoothState: PermissionItemState = switch backend.readBluetoothAccess() {
        case .allowed: .granted
        case .notDetermined: .notDetermined
        case .denied, .restricted: .deniedOrManual
        }

        let accessibilityState: PermissionItemState = backend.readAccessibilityGranted()
            ? .granted
            : .deniedOrManual

        let helperInfo = backend.readPrivilegedHelper()
        let helperState: PermissionItemState
        if !helperInfo.isAvailable {
            helperState = .unavailable
        } else if !helperInfo.isEnabled {
            helperState = .notDetermined
        } else if helperInfo.isReady || helperInfo.status == .enabled {
            helperState = .granted
        } else if helperInfo.requiresApproval || helperInfo.status == .requiresApproval {
            helperState = .requiresApproval
        } else {
            helperState = .notDetermined
        }

        return PermissionsOverviewSnapshot(
            location: locationState,
            bluetooth: bluetoothState,
            accessibility: accessibilityState,
            privilegedHelper: helperState,
            privilegedHelperRegistered: helperInfo.isAvailable
                && (helperInfo.status != .notRegistered || helperInfo.requiresApproval)
        )
    }
}
