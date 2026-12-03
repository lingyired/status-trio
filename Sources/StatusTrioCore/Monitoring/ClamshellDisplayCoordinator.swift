import CoreGraphics
import Foundation
import os

private let clamshellDisplayLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "SleepControl"
)

/// What the online display list says about the built-in panel's company.
///
/// `.unknown` must never be treated as `.internalOnly`: a global display-sleep
/// command is only safe when CoreGraphics positively reports that every online
/// display is built in.
enum DisplayTopology: Equatable, Sendable {
    case internalOnly
    case externalPresent
    case unknown
}

protocol DisplayTopologyProviding: Sendable {
    func currentTopology() -> DisplayTopology
}

protocol DisplaySleepCommandRunning: Sendable {
    /// Requests display sleep. Cancellation of the calling task cancels the
    /// command where the runner supports it.
    @discardableResult
    func sleepDisplays() async -> Bool
}

/// `CGGetOnlineDisplayList` includes sleeping but still-connected displays, so
/// a sleeping external monitor is not mistaken for an unplugged one.
struct CoreGraphicsDisplayTopologyProvider: DisplayTopologyProviding {
    func currentTopology() -> DisplayTopology {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else {
            return .unknown
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success, count > 0 else {
            return .unknown
        }
        var sawBuiltin = false
        for display in displays.prefix(Int(count)) {
            guard CGDisplayIsBuiltin(display) != 0 else { return .externalPresent }
            sawBuiltin = true
        }
        return sawBuiltin ? .internalOnly : .unknown
    }
}

/// The production `displaysleepnow` invocation. No privilege is needed; the
/// command asks the power manager to sleep every display, which is why the
/// coordinator only runs it when no external display is online.
struct PMSetDisplaySleepCommand: DisplaySleepCommandRunning {
    func sleepDisplays() async -> Bool {
        let outcome = await BoundedProcessInvocation.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/pmset"),
            arguments: ["displaysleepnow"],
            timeout: .seconds(5)
        )
        switch outcome {
        case .exited:
            return true
        case .cancelled:
            clamshellDisplayLogger.debug("displaysleepnow cancelled")
            return false
        case .timedOut:
            clamshellDisplayLogger.error("displaysleepnow timed out")
            return false
        case .failed:
            clamshellDisplayLogger.error("displaysleepnow failed")
            return false
        case .outputTooLarge:
            clamshellDisplayLogger.error("displaysleepnow produced unexpected output")
            return false
        }
    }
}

/// Owns the "lid closed while lid-sleep prevention is active" display policy.
///
/// The user-facing setting and the runtime toggle are pushed in by
/// `SleepControlController`; this type never reads them itself. Every request
/// carries a generation, and opening the lid or switching either input off
/// invalidates it, so a late command cannot sleep the panel after the user has
/// already opened the Mac.
@MainActor
protocol ClamshellDisplayCoordinating: AnyObject {
    /// The independent "turn off the built-in display when the lid closes"
    /// setting.
    var isEnabled: Bool { get set }
    /// Whether `SleepControlController` has confirmed lid-sleep prevention is
    /// actually active (the helper write succeeded).
    var isLidSleepActive: Bool { get set }

    func start()
    func stop()
}

@MainActor
final class ClamshellDisplayCoordinator: ClamshellDisplayCoordinating {
    private let lidMonitor: any LidStateMonitoring
    private let topologyProvider: any DisplayTopologyProviding
    private let displaySleepCommand: any DisplaySleepCommandRunning

    var isEnabled: Bool = true {
        didSet {
            guard oldValue != isEnabled else { return }
            if isEnabled {
                evaluate(reason: "setting enabled")
            } else {
                cancelPending(reason: "setting disabled")
            }
        }
    }

    var isLidSleepActive: Bool = false {
        didSet {
            guard oldValue != isLidSleepActive else { return }
            if isLidSleepActive {
                evaluate(reason: "lid-sleep prevention active")
            } else {
                cancelPending(reason: "lid-sleep prevention inactive")
            }
        }
    }

    private var lidState: ClamshellLidState = .unknown
    private var generation: UInt64 = 0
    private var pending: Task<Void, Never>?
    private var hasStarted = false
    private var isStopped = false

    init(
        lidMonitor: any LidStateMonitoring = ClamshellMonitor(),
        topologyProvider: any DisplayTopologyProviding = CoreGraphicsDisplayTopologyProvider(),
        displaySleepCommand: any DisplaySleepCommandRunning = PMSetDisplaySleepCommand()
    ) {
        self.lidMonitor = lidMonitor
        self.topologyProvider = topologyProvider
        self.displaySleepCommand = displaySleepCommand
    }

    func start() {
        guard !hasStarted, !isStopped else { return }
        hasStarted = true
        lidMonitor.start { [weak self] state in
            Task { @MainActor [weak self] in
                self?.handleLidState(state)
            }
        }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        hasStarted = false
        cancelPending(reason: "coordinator stopped")
        lidMonitor.stop()
    }

    private func handleLidState(_ state: ClamshellLidState) {
        guard !isStopped else { return }
        let previous = lidState
        lidState = state
        clamshellDisplayLogger.debug(
            "lid state \(String(describing: state), privacy: .public) (was \(String(describing: previous), privacy: .public)), generation \(self.generation, privacy: .public)"
        )

        switch state {
        case .closed:
            guard previous != .closed else { return }
            evaluate(reason: "lid closed")
        case .open, .unknown:
            cancelPending(reason: state == .open ? "lid opened" : "lid state unknown")
        }
    }

    private func evaluate(reason: String) {
        guard hasStarted, !isStopped, isEnabled, isLidSleepActive, lidState == .closed else {
            return
        }
        guard pending == nil else { return }

        generation &+= 1
        let requestGeneration = generation
        clamshellDisplayLogger.debug(
            "requesting display sleep policy (\(reason, privacy: .public)), generation \(requestGeneration, privacy: .public)"
        )

        pending = Task { [weak self] in
            guard let self else { return }
            let topology = await Task.detached(priority: .userInitiated) { [topologyProvider] in
                topologyProvider.currentTopology()
            }.value
            await self.finish(generation: requestGeneration, topology: topology)
        }
    }

    private func finish(generation requestGeneration: UInt64, topology: DisplayTopology) async {
        guard requestGeneration == generation,
              !isStopped,
              isEnabled,
              isLidSleepActive,
              lidState == .closed
        else {
            if requestGeneration == generation {
                pending = nil
            }
            return
        }

        switch topology {
        case .externalPresent:
            clamshellDisplayLogger.debug("skipping displaysleepnow: external display online")
            pending = nil
        case .unknown:
            clamshellDisplayLogger.debug("skipping displaysleepnow: display topology unknown")
            pending = nil
        case .internalOnly:
            let succeeded = await displaySleepCommand.sleepDisplays()
            // A newer generation owns the pending slot; do not clear it.
            guard requestGeneration == generation else { return }
            pending = nil
            clamshellDisplayLogger.debug(
                "displaysleepnow \(succeeded ? "succeeded" : "did not complete", privacy: .public)"
            )
        }
    }

    private func cancelPending(reason: String) {
        generation &+= 1
        guard let task = pending else { return }
        pending = nil
        task.cancel()
        clamshellDisplayLogger.debug(
            "cancelled pending display sleep (\(reason, privacy: .public)), generation \(self.generation, privacy: .public)"
        )
    }
}
