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

struct PermissionsOverviewSnapshot: Equatable, Sendable {
    var location: PermissionItemState
    var bluetooth: PermissionItemState
    var accessibility: PermissionItemState
    var privilegedHelper: PermissionItemState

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
    var readPrivilegedHelper: @MainActor () -> (isAvailable: Bool, isReady: Bool, requiresApproval: Bool, status: PrivilegedHelperStatus)

    var requestLocation: @MainActor () -> WiFiNameAccessRequestResult
    var openLocationSettings: @MainActor () -> Void
    var requestBluetooth: @MainActor () -> Void
    var openBluetoothSettings: @MainActor () -> Void
    var requestAccessibility: @MainActor () -> Bool
    var openAccessibilitySettings: @MainActor () -> Void
    var openLoginItemsSettings: @MainActor () -> Void
    var enablePrivilegedHelper: @MainActor () -> Void
    var refreshSystemServices: @MainActor (@escaping @MainActor () -> Void) -> Void

    static func live(
        statusStore: SystemStatusStore?,
        helper: PrivilegedHelperManager
    ) -> Self {
        PermissionsOverviewBackend(
            readLocationAccess: {
                statusStore?.snapshot.wifi.nameAccess ?? .notDetermined
            },
            readBluetoothAccess: {
                statusStore?.bluetoothDevices.authorization ?? .notDetermined
            },
            readAccessibilityGranted: {
                AccessibilityPermission.isGranted
            },
            readPrivilegedHelper: {
                (helper.isAvailable, helper.isReady, helper.requiresApproval, helper.status)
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
            requestAccessibility: {
                AccessibilityPermission.requestAccessibilityGrant()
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

    private let backend: PermissionsOverviewBackend
    private var attemptedInCurrentFlow: Set<PermissionItemKind> = []
    private var cancellables: Set<AnyCancellable> = []
    private var refreshGeneration: UInt64 = 0

    init(
        backend: PermissionsOverviewBackend,
        statusStore: SystemStatusStore? = nil,
        helper: PrivilegedHelperManager? = nil
    ) {
        self.backend = backend
        self.snapshot = Self.buildSnapshot(from: backend)
        observe(statusStore: statusStore, helper: helper)
    }

    convenience init(
        statusStore: SystemStatusStore?,
        helper: PrivilegedHelperManager = .shared
    ) {
        self.init(
            backend: .live(statusStore: statusStore, helper: helper),
            statusStore: statusStore,
            helper: helper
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
            self.reloadSnapshotAndAdvanceIfNeeded(fromActivation: false)
            if self.refreshGeneration == generation {
                self.isRefreshing = false
            }
            onComplete?()
        }
    }

    func handleApplicationDidBecomeActive() {
        backend.refreshSystemServices { [weak self] in
            self?.reloadSnapshotAndAdvanceIfNeeded(fromActivation: true)
        }
    }

    func startGuidedAuthorization() {
        attemptedInCurrentFlow.removeAll()
        guidedStep = .idle
        reloadSnapshot()
        advanceGuidedFlow()
    }

    func performAction(for kind: PermissionItemKind) {
        guidedStep = .idle
        attemptedInCurrentFlow.removeAll()
        let current = snapshot.state(for: kind)
        switch kind {
        case .location:
            switch current {
            case .notDetermined:
                if backend.requestLocation() == .openLocationSettings {
                    backend.openLocationSettings()
                }
            case .deniedOrManual, .requiresApproval:
                backend.openLocationSettings()
            case .granted, .unavailable:
                break
            }
        case .bluetooth:
            switch current {
            case .notDetermined:
                backend.requestBluetooth()
            case .deniedOrManual, .requiresApproval:
                backend.openBluetoothSettings()
            case .granted, .unavailable:
                break
            }
        case .accessibility:
            guard !current.isGranted else { return }
            let granted = backend.requestAccessibility()
            if !granted {
                backend.openAccessibilitySettings()
            }
            reloadSnapshot()
        case .privilegedHelper:
            switch current {
            case .notDetermined:
                backend.enablePrivilegedHelper()
                reloadSnapshot()
            case .requiresApproval, .deniedOrManual:
                backend.openLoginItemsSettings()
            case .granted, .unavailable:
                break
            }
        }
    }

    private func advanceGuidedFlow() {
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
                } else if result == .openLocationSettings {
                    guidedStep = .awaiting(.location)
                    backend.openLocationSettings()
                } else {
                    reloadSnapshot()
                    advanceGuidedFlow()
                }
            } else {
                guidedStep = .awaiting(.location)
                backend.openLocationSettings()
            }
        case .bluetooth:
            if state == .notDetermined {
                guidedStep = .awaiting(.bluetooth)
                backend.requestBluetooth()
            } else {
                guidedStep = .awaiting(.bluetooth)
                backend.openBluetoothSettings()
            }
        case .accessibility:
            let granted = backend.requestAccessibility()
            reloadSnapshot()
            if granted {
                advanceGuidedFlow()
            } else {
                guidedStep = .awaiting(.accessibility)
                backend.openAccessibilitySettings()
            }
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
    }

    func reloadSnapshotAndAdvanceIfNeeded(fromActivation: Bool) {
        let previous = snapshot
        reloadSnapshot()
        guard case .awaiting(let step) = guidedStep else { return }
        let previousState = previous.state(for: step)
        let currentState = snapshot.state(for: step)
        let didResolve = currentState != previousState && currentState != .notDetermined
        if didResolve || fromActivation {
            advanceGuidedFlow()
        }
    }

    private func observe(
        statusStore: SystemStatusStore?,
        helper: PrivilegedHelperManager?
    ) {
        if let statusStore {
            statusStore.$snapshot
                .map { $0.wifi.nameAccess }
                .removeDuplicates()
                .dropFirst()
                .sink { [weak self] _ in
                    self?.reloadSnapshotAndAdvanceIfNeeded(fromActivation: false)
                }
                .store(in: &cancellables)

            statusStore.bluetoothDevices.$authorizationStatus
                .removeDuplicates()
                .dropFirst()
                .sink { [weak self] _ in
                    self?.reloadSnapshotAndAdvanceIfNeeded(fromActivation: false)
                }
                .store(in: &cancellables)
        }

        if let helper {
            Publishers.CombineLatest3(helper.$status, helper.$isEnabled, helper.$isHelperResponsive)
                .dropFirst()
                .sink { [weak self] _, _, _ in self?.reloadSnapshot() }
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
            privilegedHelper: helperState
        )
    }
}
