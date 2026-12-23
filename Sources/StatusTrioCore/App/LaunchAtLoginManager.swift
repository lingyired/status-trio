import Combine
import OSLog
import ServiceManagement
import SwiftUI

private let launchAtLoginLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "launchAtLogin"
)

/// The app's login item registration as reported by the system.
enum LaunchAtLoginStatus: Equatable, Sendable {
    /// The app doesn't launch at login.
    ///
    /// macOS reports an app that has never registered as `notRegistered` on some
    /// versions and `notFound` on others, so both collapse into this case.
    case notRegistered
    /// The app is registered and launches at login.
    case enabled
    /// Registered, but macOS needs the user to approve it in Login Items.
    case requiresApproval
}

/// Abstracts `SMAppService` so the manager can be exercised with a fake.
@MainActor
protocol LaunchAtLoginServicing: AnyObject {
    /// False when the process doesn't run from an app bundle, where macOS cannot
    /// manage a login item at all — for example under `swift run`.
    var isSupported: Bool { get }
    var status: LaunchAtLoginStatus { get }
    func register() throws
    func unregister() throws
    func openLoginItemsSettings()
}

@MainActor
final class SystemLaunchAtLoginService: LaunchAtLoginServicing {
    var isSupported: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    var status: LaunchAtLoginStatus {
        Self.status(for: SMAppService.mainApp.status)
    }

    /// `SMAppService` answers `notFound` for an app that has never registered a
    /// login item, which is the same situation as `notRegistered` for our UI.
    /// Registering still works from that state, so it must not disable the toggle.
    static func status(for status: SMAppService.Status) -> LaunchAtLoginStatus {
        switch status {
        case .enabled:
            .enabled
        case .requiresApproval:
            .requiresApproval
        case .notRegistered, .notFound:
            .notRegistered
        @unknown default:
            .notRegistered
        }
    }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Keeps the login item registration in sync with the user's preference and
/// republishes the system state so the settings UI can react to it.
@MainActor
final class LaunchAtLoginManager: ObservableObject {
    static let shared = LaunchAtLoginManager()

    @Published private(set) var status: LaunchAtLoginStatus
    @Published private(set) var didFailLastOperation = false

    private let service: LaunchAtLoginServicing
    private let followUpDelays: [Duration]
    private let sleep: @Sendable (Duration) async throws -> Void
    private var followUpTask: Task<Void, Never>?

    /// The opt-in value whose last attempt failed.
    ///
    /// Approval happens in System Settings, so the state the failed call wanted
    /// can arrive later without any further action in the app. Remembering what
    /// was attempted lets `refresh()` drop the error once the system catches up
    /// instead of leaving the failure banner on screen until the user happens to
    /// touch the toggle again.
    private var failedOperationTarget: Bool?

    init(
        service: LaunchAtLoginServicing = SystemLaunchAtLoginService(),
        followUpDelays: [Duration] = [.milliseconds(200), .milliseconds(800), .seconds(2)],
        sleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        }
    ) {
        self.service = service
        self.followUpDelays = followUpDelays
        self.sleep = sleep
        self.status = service.status
    }

    /// A registration that still awaits approval counts as on, so the toggle
    /// keeps showing what the user asked for instead of silently flipping back.
    var isEnabled: Bool {
        status == .enabled || status == .requiresApproval
    }

    /// False when macOS cannot manage a login item for this process.
    var isAvailable: Bool {
        service.isSupported
    }

    var isEnabledBinding: Binding<Bool> {
        Binding(
            get: { self.isEnabled },
            set: { self.setEnabled($0) }
        )
    }

    func setEnabled(_ enabled: Bool) {
        guard isAvailable else { return }
        followUpTask?.cancel()
        followUpTask = nil
        didFailLastOperation = false
        failedOperationTarget = nil

        do {
            if enabled {
                if !isEnabled {
                    try service.register()
                }
            } else if isEnabled {
                try service.unregister()
            }
        } catch {
            if Self.isAlreadyInRequestedState(error, enabled: enabled) {
                launchAtLoginLogger.notice(
                    "launch-at-login operation was already satisfied by the system"
                )
            } else {
                let nsError = error as NSError
                launchAtLoginLogger.error(
                    "launch-at-login operation failed: domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)"
                )
                didFailLastOperation = true
                failedOperationTarget = enabled
            }
        }

        refresh()

        // BTM can take a moment to publish the result of the call above, and
        // the immediate read can still show the old state. Re-read a bounded
        // number of times for the user's explicit toggle only; at rest nothing
        // polls, and returning from System Settings refreshes via app activation.
        let matchesRequest = enabled ? isEnabled : !isEnabled
        if didFailLastOperation || !matchesRequest {
            scheduleFollowUpRefresh(expectedEnabled: enabled)
        }
    }

    /// `register()` can report that the item is already registered, and
    /// `unregister()` that there is no job left to remove. Neither is a failed
    /// update: the system is already in the requested state. Other errors stay
    /// visible; in particular a rejected register that lands in
    /// `requiresApproval` must not masquerade as success.
    private static func isAlreadyInRequestedState(_ error: Error, enabled: Bool) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == "SMAppServiceErrorDomain" else { return false }
        let expectedCode = enabled ? Int(kSMErrorAlreadyRegistered) : Int(kSMErrorJobNotFound)
        return nsError.code == expectedCode
    }

    private func scheduleFollowUpRefresh(expectedEnabled: Bool) {
        guard !followUpDelays.isEmpty else { return }

        followUpTask = Task { [weak self] in
            for delay in self?.followUpDelays ?? [] {
                do {
                    try await self?.sleep(delay)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                self.refresh()
                if !self.didFailLastOperation {
                    let matchesRequest = expectedEnabled ? self.isEnabled : !self.isEnabled
                    if matchesRequest {
                        return
                    }
                }
            }
        }
    }

    /// Re-reads the system state and retires a failure the system has since
    /// satisfied. `requiresApproval` is not enough to retire a failed
    /// registration: a rejected `register()` leaves the item in exactly that
    /// state, so the banner stays until the item is really `.enabled`. A failed
    /// unregister is settled by the item disappearing.
    func refresh() {
        let nextStatus = service.status
        if status != nextStatus {
            status = nextStatus
        }

        guard let target = failedOperationTarget else { return }
        let satisfied = target ? status == .enabled : status == .notRegistered
        guard satisfied else { return }

        failedOperationTarget = nil
        didFailLastOperation = false
    }

    func openLoginItemsSettings() {
        service.openLoginItemsSettings()
    }
}
