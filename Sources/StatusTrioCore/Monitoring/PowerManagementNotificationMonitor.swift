import Foundation
import notify

/// Listens for `powerd`'s "power preferences changed" signal.
///
/// `pmset -a disablesleep` is a system-wide setting, so another tool can turn
/// it off while Status Trio still owns an active lid-sleep session. `powerd`
/// publishes a Darwin notify key for every such preference write; observing it
/// turns the external change into an event instead of a poll. The key carries
/// no state — the controller still reads the authoritative value through the
/// helper.
protocol PowerManagementNotificationMonitoring: AnyObject, Sendable {
    /// Starts delivering `handler` on the main actor whenever a monitored key
    /// changes. Calling it again while running does nothing.
    func start(handler: @escaping @MainActor () -> Void)
    /// Stops observing and releases every notification token.
    func stop()
}

/// Production monitor backed by `notify_register_dispatch`.
///
/// Like `PowerModeNotificationMonitor` it is not main-actor isolated: `stop`
/// can arrive from any thread, so the token array is lock-guarded.
final class PowerManagementNotificationMonitor:
    PowerManagementNotificationMonitoring, @unchecked Sendable {
    static let notificationNames = ["com.apple.system.powermanagement.prefschange"]

    private let names: [String]
    private let tokenLock = NSLock()
    /// Guarded by `tokenLock`.
    private var tokens: [Int32] = []

    init(names: [String] = PowerManagementNotificationMonitor.notificationNames) {
        self.names = names
    }

    func start(handler: @escaping @MainActor () -> Void) {
        tokenLock.lock()
        defer { tokenLock.unlock() }
        guard tokens.isEmpty else { return }
        for name in names {
            var token: Int32 = 0
            let status = notify_register_dispatch(name, &token, DispatchQueue.main) { _ in
                Task { @MainActor in handler() }
            }
            if status == 0 {
                tokens.append(token)
            }
        }
    }

    func stop() {
        let tokens = tokenLock.withLock {
            let tokens = self.tokens
            self.tokens.removeAll()
            return tokens
        }
        for token in tokens {
            notify_cancel(token)
        }
    }
}
