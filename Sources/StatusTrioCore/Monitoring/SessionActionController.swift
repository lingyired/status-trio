import AppKit
import Foundation

/// The lock-screen entry point, injectable so tests never lock the real Mac.
protocol ScreenLocking: AnyObject {
    var isAvailable: Bool { get }
    /// Locks the session immediately; returns whether the request was issued.
    @discardableResult
    func lock() -> Bool
}

/// Starts the system screen saver, injectable for the same reason.
@MainActor
protocol ScreenSaverLaunching: AnyObject {
    var isAvailable: Bool { get }
    func start() async -> Bool
}

/// `login.framework`'s guarded lock entry point. It is the same private call
/// macOS itself uses for the Lock Screen menu command; the symbol is resolved at
/// runtime so a system that moves it only makes the action unavailable.
final class LoginFrameworkScreenLocker: ScreenLocking {
    private typealias LockImplementation = @convention(c) () -> Void

    private static let frameworkPath =
        "/System/Library/PrivateFrameworks/login.framework/Versions/A/login"

    private let handle: UnsafeMutableRawPointer?
    private let implementation: LockImplementation?

    var isAvailable: Bool { implementation != nil }

    init(osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        guard osVersion.majorVersion >= 13,
              let handle = dlopen(Self.frameworkPath, RTLD_NOW | RTLD_LOCAL) else {
            self.handle = nil
            self.implementation = nil
            return
        }
        self.handle = handle
        if let symbol = dlsym(handle, "SACLockScreenImmediate") {
            self.implementation = unsafeBitCast(symbol, to: LockImplementation.self)
        } else {
            self.implementation = nil
        }
    }

    deinit {
        if let handle { dlclose(handle) }
    }

    func lock() -> Bool {
        guard let implementation else { return false }
        implementation()
        return true
    }
}

/// Launches the built-in screen saver bundle. No helper, no scripting: this is
/// the same `ScreenSaverEngine.app` the system menu uses.
@MainActor
final class WorkspaceScreenSaverLauncher: ScreenSaverLaunching {
    private static let bundlePath = "/System/Library/CoreServices/ScreenSaverEngine.app"

    private let url = URL(fileURLWithPath: WorkspaceScreenSaverLauncher.bundlePath)

    var isAvailable: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    func start() async -> Bool {
        guard isAvailable else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(
                at: url,
                configuration: configuration
            ) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
    }
}

/// Owns the two one-shot session commands. They have no persisted on/off state:
/// a click runs the command, and the tile only reports whether the request was
/// issued or rejected.
@MainActor
final class SessionActionController: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?

    private let locker: any ScreenLocking
    private let launcher: any ScreenSaverLaunching

    init(
        locker: any ScreenLocking = LoginFrameworkScreenLocker(),
        launcher: any ScreenSaverLaunching = WorkspaceScreenSaverLauncher()
    ) {
        self.locker = locker
        self.launcher = launcher
    }

    var isLockAvailable: Bool { locker.isAvailable }
    var isScreenSaverAvailable: Bool { launcher.isAvailable }

    func lockScreen() {
        guard locker.isAvailable, !isRunning else { return }
        isRunning = true
        lastError = nil
        if !locker.lock() {
            lastError = "The screen did not lock."
        }
        // Locking is synchronous; the session is already locked by the time the
        // call returns, so there is nothing left to wait for.
        isRunning = false
    }

    func startScreenSaver() {
        guard launcher.isAvailable, !isRunning else { return }
        isRunning = true
        lastError = nil
        Task { [weak self] in
            guard let self else { return }
            let started = await launcher.start()
            if !started {
                lastError = "The screen saver did not start."
            }
            isRunning = false
        }
    }
}
