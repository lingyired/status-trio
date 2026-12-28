import Foundation
import Network

/// One interface `NWPath` reports as usable for the current path.
struct NetworkPathInterface: Equatable, Sendable {
    let name: String
    let type: NWInterface.InterfaceType
}

struct NetworkPathSnapshot: Equatable, Sendable {
    let connected: Bool
    let wired: Bool
    let wireless: Bool
    /// `NWPath.isConstrained`: the system has marked this path as
    /// bandwidth-restricted — Low Data Mode, and some tethered links. It
    /// describes the path rather than the interface carrying it, so it sits
    /// beside `connection` instead of being folded into it, and the popover
    /// reads it only for the row it is describing.
    let constrained: Bool

    init(
        connected: Bool,
        wired: Bool,
        wireless: Bool,
        constrained: Bool = false
    ) {
        self.connected = connected
        self.wired = wired
        self.wireless = wireless
        self.constrained = constrained
    }

    var connection: NetworkConnection {
        NetworkConnection.resolve(
            connected: connected,
            wired: wired,
            wireless: wireless
        )
    }

    /// Resolves a snapshot from `NWPath` signals.
    ///
    /// Explicit `.wiredEthernet` and `.wifi` reports from the system are
    /// authoritative and are returned unchanged. When neither is reported but
    /// `usesOther` is true, a tunnel may still be carrying the path over a
    /// physical link. Only when the first `.other` interface is tunnel-like
    /// does the resolver infer one physical type, choosing the first
    /// `.wiredEthernet` or `.wifi` in `availableInterfaces` order and setting
    /// only its corresponding flag. Non-tunnel `.other` paths keep the existing
    /// fallback, as do tunnel paths without a physical interface.
    static func resolve(
        connected: Bool,
        usesWired: Bool,
        usesWireless: Bool,
        usesOther: Bool,
        availableInterfaces: [NetworkPathInterface],
        constrained: Bool = false
    ) -> NetworkPathSnapshot {
        guard connected else {
            return NetworkPathSnapshot(
                connected: false,
                wired: usesWired,
                wireless: usesWireless,
                constrained: constrained
            )
        }

        if usesWired || usesWireless {
            return NetworkPathSnapshot(
                connected: true,
                wired: usesWired,
                wireless: usesWireless,
                constrained: constrained
            )
        }

        if usesOther,
           let preferredOther = availableInterfaces.first(where: { $0.type == .other }),
           TunnelInterfaceClassifier.isTunnelInterface(preferredOther.name),
           let inferredPhysical = availableInterfaces.first(where: {
               $0.type == .wiredEthernet || $0.type == .wifi
           }) {
            return NetworkPathSnapshot(
                connected: true,
                wired: inferredPhysical.type == .wiredEthernet,
                wireless: inferredPhysical.type == .wifi,
                constrained: constrained
            )
        }

        return NetworkPathSnapshot(
            connected: true,
            wired: false,
            wireless: false,
            constrained: constrained
        )
    }
}

protocol NetworkPathMonitoring: AnyObject {
    func start(
        queue: DispatchQueue,
        handler: @escaping (NetworkPathSnapshot) -> Void
    )
    func cancel()
}

final class NWPathConnectionMonitor: @unchecked Sendable, NetworkPathMonitoring {
    private let lock = NSLock()
    private var monitor: NWPathMonitor?
    private var handler: ((NetworkPathSnapshot) -> Void)?

    func start(
        queue: DispatchQueue,
        handler: @escaping (NetworkPathSnapshot) -> Void
    ) {
        let monitor = NWPathMonitor()
        lock.withLock {
            self.monitor = monitor
            self.handler = handler
        }
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            guard
                let self,
                let monitor,
                self.lock.withLock({ self.monitor === monitor })
            else { return }

            let snapshot = NetworkPathSnapshot.resolve(
                connected: path.status == .satisfied,
                usesWired: path.usesInterfaceType(.wiredEthernet),
                usesWireless: path.usesInterfaceType(.wifi),
                usesOther: path.usesInterfaceType(.other),
                availableInterfaces: path.availableInterfaces.map {
                    NetworkPathInterface(name: $0.name, type: $0.type)
                },
                constrained: path.isConstrained
            )
            let handler = self.lock.withLock { self.handler }
            handler?(snapshot)
        }
        monitor.start(queue: queue)
    }

    func cancel() {
        let monitor = lock.withLock { () -> NWPathMonitor? in
            let monitor = self.monitor
            self.monitor = nil
            handler = nil
            return monitor
        }
        monitor?.cancel()
    }
}

@MainActor
final class NetworkConnectionMonitor: NetworkConnectionMonitoring {
    private enum Lifecycle {
        case idle
        case running
        case stopped
    }

    let updates: AsyncStream<NetworkPathSnapshot>

    nonisolated(unsafe) private let pathMonitor: any NetworkPathMonitoring
    private let queue = DispatchQueue(label: "StatusTrio.NetworkConnection")
    private let continuation: AsyncStream<NetworkPathSnapshot>.Continuation
    private var lifecycle = Lifecycle.idle

    init(pathMonitor: any NetworkPathMonitoring = NWPathConnectionMonitor()) {
        self.pathMonitor = pathMonitor
        (updates, continuation) = MonitorStream.make(of: NetworkPathSnapshot.self)
    }

    deinit {
        if lifecycle != .stopped {
            pathMonitor.cancel()
            continuation.finish()
        }
    }

    func start() {
        guard lifecycle == .idle else { return }
        lifecycle = .running
        startPathMonitoring()
    }

    func recover() {
        guard lifecycle == .running else { return }
        pathMonitor.cancel()
        startPathMonitoring()
    }

    func stop() {
        guard lifecycle != .stopped else { return }
        lifecycle = .stopped
        pathMonitor.cancel()
        continuation.finish()
    }

    private func startPathMonitoring() {
        pathMonitor.start(queue: queue) { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self, self.lifecycle == .running else { return }
                self.continuation.yield(snapshot)
            }
        }
    }
}
