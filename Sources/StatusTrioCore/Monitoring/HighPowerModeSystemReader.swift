import Foundation
import PowerHelperProtocol

/// Read-only High Power Mode state from `pmset`. The details page only needs
/// the system's answer; the privileged helper stays responsible for writes.
struct HighPowerModeSystemStatus: Equatable, Sendable {
    let supported: Bool
    let enabled: Bool?
}

enum HighPowerModeSystemReader {
    /// The capabilities answer is fixed for the machine, but the enabled state
    /// can change through the helper or System Settings. The details page
    /// refreshes every two seconds on battery machines; caching both for a few
    /// seconds avoids spawning two `pmset` processes per refresh without
    /// holding a stale toggle state for long.
    static let stateTTL: TimeInterval = 5

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var supported: Bool?
        var status: HighPowerModeSystemStatus?
        var statusAt: Date?
    }

    private static let cache = Cache()

    static func read(timeout: Duration = .seconds(3)) -> HighPowerModeSystemStatus? {
        let now = Date()
        if let cached = cache.lock.withLock({ () -> HighPowerModeSystemStatus? in
            guard let status = cache.status, let statusAt = cache.statusAt,
                  now.timeIntervalSince(statusAt) < stateTTL else { return nil }
            return status
        }) {
            return cached
        }

        let supported: Bool
        if let cachedSupported = cache.lock.withLock({ cache.supported }) {
            supported = cachedSupported
        } else {
            guard let capabilities = run(["-g", "cap"], timeout: timeout) else { return nil }
            guard !capabilities.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            supported = HighPowerModeCommand.isSupported(fromCapabilitiesOutput: capabilities)
            cache.lock.withLock { cache.supported = supported }
        }
        guard supported else {
            let status = HighPowerModeSystemStatus(supported: false, enabled: nil)
            store(status, at: now)
            return status
        }
        // A failed `-g` read is reported as unknown, not as Off.
        let enabled = run(["-g"], timeout: timeout)
            .flatMap(HighPowerModeCommand.parseEnabled(fromPmsetOutput:))
        let status = HighPowerModeSystemStatus(supported: supported, enabled: enabled)
        store(status, at: now)
        return status
    }

    /// Test seam. Cache misses are otherwise indistinguishable from a fresh
    /// system read.
    static func resetCacheForTesting() {
        cache.lock.withLock {
            cache.supported = nil
            cache.status = nil
            cache.statusAt = nil
        }
    }

    private static func store(_ status: HighPowerModeSystemStatus, at date: Date) {
        cache.lock.withLock {
            cache.status = status
            cache.statusAt = date
        }
    }

    private static func run(_ arguments: [String], timeout: Duration) -> String? {
        let outcome = BoundedProcessInvocation.runSync(
            executableURL: URL(fileURLWithPath: "/usr/bin/pmset"),
            arguments: arguments,
            timeout: timeout
        )
        guard case let .exited(data) = outcome else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
