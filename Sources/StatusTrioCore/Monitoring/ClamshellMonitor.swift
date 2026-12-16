import Foundation
import IOKit
import IOKit.pwr_mgt
import os

/// The physical lid position as reported by the power-management root domain.
///
/// `.unknown` is a real answer, not a missing one: a desktop Mac has no lid,
/// and a registry read can fail. Callers must treat it as "do not act" rather
/// than as `.open` or `.closed`.
enum ClamshellLidState: Equatable, Sendable {
    case open
    case closed
    case unknown
}

/// Reports lid changes on the main queue.
protocol LidStateMonitoring: AnyObject {
    /// The state read when monitoring started; `.unknown` until then.
    var currentState: ClamshellLidState { get }

    /// Starts monitoring and delivers the current state once. Repeated calls
    /// are ignored.
    func start(onChange: @escaping (ClamshellLidState) -> Void)

    /// Stops monitoring and releases the IOKit interest notification. Repeated
    /// calls are ignored.
    func stop()
}

/// Decoding for the `IOPMrootDomain` general-interest messages. Kept separate
/// from the IOKit plumbing so the bit layout is unit-testable.
enum ClamshellMessage {
    /// `kIOPMMessageClamshellStateChange`. The macro expands through
    /// `iokit_family_msg(sub_iokit_powermanagement, 0x100)`, which the Swift
    /// importer cannot see; this is its computed value.
    static let stateChangeMessage: UInt32 = 0xE003_4100

    /// `nil` means the message is not a clamshell notification.
    static func lidState(
        messageType: UInt32,
        argument: UnsafeMutableRawPointer?
    ) -> ClamshellLidState? {
        guard messageType == stateChangeMessage else { return nil }
        let bits = UInt(bitPattern: argument)
        return bits & UInt(kClamshellStateBit) != 0 ? .closed : .open
    }
}

/// Reads the initial lid state from the `IOPMrootDomain` registry entry.
///
/// `AppleClamshellState` is only published by laptops, so a missing property
/// (desktop, unusual hardware, registry failure) maps to `.unknown`.
enum ClamshellStateReader {
    static func read() -> ClamshellLidState {
        read(propertyReader: registryProperty)
    }

    static func read(propertyReader: () -> Bool?) -> ClamshellLidState {
        guard let isClosed = propertyReader() else { return .unknown }
        return isClosed ? .closed : .open
    }

    private static func registryProperty() -> Bool? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else { return nil }
        return (property as? NSNumber)?.boolValue
    }
}

/// The production lid monitor: one general-interest notification on
/// `IOPMrootDomain`, delivered through the main run loop.
///
/// It owns no timer and no polling: the only wake-ups are the power
/// management messages the system already sends.
final class ClamshellMonitor: LidStateMonitoring {
    private let readInitialState: () -> ClamshellLidState
    private var onChange: ((ClamshellLidState) -> Void)?
    private var notificationPort: IONotificationPortRef?
    private var runLoopSource: CFRunLoopSource?
    private var rootDomain: io_object_t = 0
    private var notifier: io_object_t = 0
    private var hasStarted = false

    private(set) var currentState: ClamshellLidState = .unknown

    init(readInitialState: @escaping () -> ClamshellLidState = ClamshellStateReader.read) {
        self.readInitialState = readInitialState
    }

    func start(onChange: @escaping (ClamshellLidState) -> Void) {
        guard !hasStarted else { return }
        hasStarted = true
        self.onChange = onChange

        // Read before registering the interest so an already-closed lid is
        // reported exactly once and cannot be overwritten by a stale initial
        // value after the first notification.
        currentState = readInitialState()
        onChange(currentState)

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notificationPort = port
        if let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != 0 else { return }
        rootDomain = service

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let result = IOServiceAddInterestNotification(
            port,
            service,
            kIOGeneralInterest,
            clamshellInterestCallback,
            refcon,
            &notifier
        )
        if result != kIOReturnSuccess {
            notifier = 0
        }
    }

    func stop() {
        guard hasStarted else { return }
        hasStarted = false
        onChange = nil

        if notifier != 0 {
            IOObjectRelease(notifier)
            notifier = 0
        }
        if rootDomain != 0 {
            IOObjectRelease(rootDomain)
            rootDomain = 0
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let port = notificationPort {
            IONotificationPortDestroy(port)
            notificationPort = nil
        }
    }

    fileprivate func handle(messageType: UInt32, argument: UnsafeMutableRawPointer?) {
        guard let state = ClamshellMessage.lidState(
            messageType: messageType,
            argument: argument
        ) else { return }
        // The port is scheduled on the main run loop, so the interest callback
        // already runs there. Delivering inline keeps the class main-thread
        // confined and avoids sending it across an isolation boundary.
        precondition(Thread.isMainThread, "clamshell interest must arrive on the main run loop")
        guard hasStarted else { return }
        currentState = state
        onChange?(state)
    }
}

private let clamshellInterestCallback: IOServiceInterestCallback = {
    refcon, _, messageType, argument in
    guard let refcon else { return }
    let monitor = Unmanaged<ClamshellMonitor>.fromOpaque(refcon).takeUnretainedValue()
    monitor.handle(messageType: messageType, argument: argument)
}
