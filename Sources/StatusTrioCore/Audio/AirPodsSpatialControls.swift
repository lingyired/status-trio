import AppKit
import CoreAudio

/// Current BTAudio ABI: UInt32 saved mode, one head-tracking byte, padding.
/// Saved Automatic/Multichannel Only do not imply that stereo is spatialized.
enum AirPodsSpatialState {
    enum Mode: CaseIterable { case off, fixed, headTracked }

    /// `headTracking` is the device's live `htst` value. Control Center can show
    /// Fixed while the client's saved `spcf` head-tracking byte still says 1, so
    /// the live value wins whenever it is a valid 0/1; the saved byte is only a
    /// fallback when `htst` cannot be read.
    static func mode(configuration: [UInt8], active: Bool, headTracking: UInt32? = nil) -> Mode? {
        guard configuration.count == 8, configuration[0] <= 3,
              configuration[1...3].allSatisfy({ $0 == 0 }), configuration[4] <= 1 else { return nil }
        guard active else { return .off }
        let tracked = headTracking.flatMap { $0 <= 1 ? $0 == 1 : nil } ?? (configuration[4] == 1)
        return tracked ? .headTracked : .fixed
    }

    static func command(_ mode: Mode, pid: UInt32) -> [UInt8]? {
        guard pid > 0, pid <= UInt32(Int32.max) else { return nil }
        return withUnsafeBytes(of: pid.littleEndian) { Array($0) }
            + [mode == .headTracked ? 1 : 0, mode == .off ? 0 : 1, 0, 0]
    }

    /// BTAudio has separate multichannel (`spcs`) and stereo-upmix (`spss`)
    /// control paths, and each path ignores overlapping Control Centre
    /// transitions for several seconds. Writing both selectors back-to-back
    /// therefore lets the driver drop the second one. Prefer the path that is
    /// active for the current content; only fall back to the other path when
    /// neither is active.
    static func writeSelectors(multichannelActive: Bool, stereoActive: Bool) -> [UInt32] {
        switch (multichannelActive, stereoActive) {
        case (true, true): return [0x73706373, 0x73707373] // spcs, then spss
        case (true, false): return [0x73706373] // spcs
        case (false, true): return [0x73707373] // spss
        case (false, false): return [0x73707373, 0x73706373] // common stereo path first
        }
    }

    /// One write-confirmation window's decision state. Production feeds it the
    /// reads the HAL returns after a write; tests feed the same sequence without
    /// hardware. A transient `.unavailable` read (BTAudio briefly drops
    /// `spav`/`acsc` while the engine reconfigures) is skipped and does not
    /// reset the streak; a read for another client is still a route change.
    struct Confirmation {
        typealias State = AirPodsSpatialControls.State

        let mode: Mode
        let pid: UInt32
        let bundleID: String
        private(set) var last: State?
        private var matchingReads = 0

        init(mode: Mode, expected: State) {
            self.mode = mode
            self.pid = expected.pid
            self.bundleID = expected.bundleID
        }

        /// Feeds one read-back result. Returns the confirmed state once three
        /// consecutive successful reads agree on the target mode.
        mutating func observe(_ read: Result<State, Error>) throws -> State? {
            switch read {
            case .failure(let error):
                guard let controlError = error as? AirPodsSystemControlError,
                      controlError == .unavailable else { throw error }
                return nil
            case .success(let state):
                guard state.pid == pid, state.bundleID == bundleID else {
                    throw AirPodsSystemControlError.routeChanged
                }
                last = state
                guard state.mode == mode else {
                    matchingReads = 0
                    return nil
                }
                matchingReads += 1
                return matchingReads >= 3 ? state : nil
            }
        }
    }
}

/// Short-lived, current-client CoreAudio access. No player activation, routing,
/// preferences writes, reconnects, or UI automation.
@MainActor
struct AirPodsSpatialControls {
    struct State {
        let pid: UInt32
        let bundleID: String
        let mode: AirPodsSpatialState.Mode
        let multichannelActive: Bool
        let stereoActive: Bool

        init(pid: UInt32, bundleID: String, mode: AirPodsSpatialState.Mode,
             multichannelActive: Bool = false, stereoActive: Bool = false) {
            self.pid = pid
            self.bundleID = bundleID
            self.mode = mode
            self.multichannelActive = multichannelActive
            self.stereoActive = stereoActive
        }
    }
    let deviceID: AudioDeviceID

    private func integer(_ selector: UInt32) throws -> UInt32 {
        var address = BluetoothListeningModeProperty.address(selector)
        var value: UInt32 = 0, size: UInt32 = 4
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr,
              size == 4 else { throw AirPodsSystemControlError.unavailable }
        return value
    }

    func read() throws -> State {
        try Task.checkCancellation()
        guard try integer(0x73706176) == 1 else { throw AirPodsSystemControlError.unavailable } // spav
        let pid = try integer(0x61637363) // acsc
        guard pid > 0, pid <= UInt32(Int32.max),
              let bundleID = NSRunningApplication(processIdentifier: pid_t(pid))?.bundleIdentifier else {
            throw AirPodsSystemControlError.unavailable
        }
        var address = BluetoothListeningModeProperty.address(0x73706366) // spcf
        let bundle = bundleID as CFString
        var qualifier = Unmanaged.passUnretained(bundle).toOpaque()
        var size: UInt32 = 8
        var configuration = [UInt8](repeating: 0, count: 8)
        let status = withExtendedLifetime(bundle) { configuration.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(deviceID, &address, UInt32(MemoryLayout.size(ofValue: qualifier)),
                                       &qualifier, &size, $0.baseAddress!)
        } }
        let spatial = try integer(0x73706373), stereo = try integer(0x73707373)
        let headTracking = try? integer(0x68747374) // htst: live head tracking
        guard status == noErr, size == 8, spatial <= 1, stereo <= 1,
              let mode = AirPodsSpatialState.mode(configuration: configuration,
                                                  active: spatial == 1 || stereo == 1,
                                                  headTracking: headTracking),
              try integer(0x61637363) == pid else { throw AirPodsSystemControlError.unavailable }
        return State(pid: pid, bundleID: bundleID, mode: mode,
                     multichannelActive: spatial == 1, stereoActive: stereo == 1)
    }

    func set(_ mode: AirPodsSpatialState.Mode, expected: State,
             validateRoute: () throws -> Void) async throws -> State {
        try validateRoute()
        let before = try read()
        guard before.pid == expected.pid, before.bundleID == expected.bundleID else {
            throw AirPodsSystemControlError.routeChanged
        }
        guard before.mode != mode else { return before }
        guard let bytes = AirPodsSpatialState.command(mode, pid: before.pid) else {
            throw AirPodsSystemControlError.unavailable
        }
        func write(_ selector: UInt32) throws {
            try Task.checkCancellation()
            try validateRoute()
            guard try integer(0x61637363) == before.pid else { throw AirPodsSystemControlError.routeChanged }
            var address = BluetoothListeningModeProperty.address(selector)
            var settable = DarwinBoolean(false)
            guard AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr, settable.boolValue else {
                throw AirPodsSystemControlError.unavailable
            }
            let status = bytes.withUnsafeBytes {
                AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(bytes.count), $0.baseAddress!)
            }
            guard status == noErr else { throw AirPodsSystemControlError.unavailable }
        }

        // BTAudio acknowledges before the media engine updates and coalesces
        // overlapping transitions for up to five seconds. Wait for the mode to
        // settle, then try only the other path if the current one did not take.
        func confirm() async throws -> State? {
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(6))
            var confirmation = AirPodsSpatialState.Confirmation(mode: mode, expected: before)
            while clock.now < deadline {
                try await Task.sleep(for: .milliseconds(250))
                try Task.checkCancellation()
                try validateRoute()
                if let confirmed = try confirmation.observe(Result { try read() }) {
                    return confirmed
                }
            }
            return confirmation.last
        }

        let selectors = AirPodsSpatialState.writeSelectors(
            multichannelActive: before.multichannelActive,
            stereoActive: before.stereoActive)
        var lastResult: State?
        for (index, selector) in selectors.enumerated() {
            if index > 0 {
                // Stay clear of the driver's five-second coalescing window.
                try await Task.sleep(for: .seconds(5))
            }
            try write(selector)
            let result = try await confirm()
            if result?.mode == mode { return result! }
            lastResult = result
        }
        guard let lastResult, lastResult.mode == mode else { throw AirPodsSystemControlError.unconfirmed }
        return lastResult
    }
}
