import CoreFoundation
import Foundation

/// Turns cumulative per-display frame counters into frames per second.
///
/// Displays are never added together: two screens at 60 frames per second are
/// not one screen at 120, so the busiest display is the one reported.
struct FrameRateTracker: Sendable {
    /// Below this the counter step is too coarse; above it the average covers
    /// a suspension or a closed page rather than the current frame rate.
    static let acceptedInterval: ClosedRange<TimeInterval> = 0.25...60

    private var baseline: (frames: [String: Int64], uptime: TimeInterval)?

    private var lastRate: Double?

    mutating func reset() {
        baseline = nil
        lastRate = nil
    }

    mutating func sample(_ frames: [String: Int64], at uptime: TimeInterval) -> Double? {
        guard let previous = baseline else {
            baseline = (frames, uptime)
            return nil
        }
        let elapsed = uptime - previous.uptime
        // Called again too soon: keep the older baseline and the last answer.
        guard elapsed < 0 || elapsed >= Self.acceptedInterval.lowerBound else { return lastRate }
        baseline = (frames, uptime)
        lastRate = nil
        guard Self.acceptedInterval.contains(elapsed) else { return nil }
        lastRate = frames.compactMap { display, count -> Double? in
            guard let old = previous.frames[display], count >= old else { return nil }
            return Double(count - old) / elapsed
        }.max()
        return lastRate
    }
}

/// Reads how many frames the display controllers put on screen from IOReport's
/// `DCP*` / `swap` channels. Symbols are loaded with `dlopen`/`dlsym`, and a Mac
/// without these channels simply reports no frame rate.
final class FrameRateReader: @unchecked Sendable {
    private typealias CopyChannelsInGroupFunction =
        @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias CreateSubscriptionFunction =
        @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary,
                        UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?,
                        UInt64, CFTypeRef?) -> Unmanaged<CFTypeRef>?
    private typealias CreateSamplesFunction =
        @convention(c) (CFTypeRef, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias SimpleValueFunction =
        @convention(c) (CFDictionary, UnsafeMutablePointer<Int32>?) -> Int64

    private struct Symbols {
        let copyChannelsInGroup: CopyChannelsInGroupFunction
        let createSubscription: CreateSubscriptionFunction
        let createSamples: CreateSamplesFunction
        let simpleGetIntegerValue: SimpleValueFunction
    }

    private static let symbols: Symbols? = {
        guard let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }
        guard let copyChannels = symbol("IOReportCopyChannelsInGroup",
                                        as: CopyChannelsInGroupFunction.self),
              let createSubscription = symbol("IOReportCreateSubscription",
                                              as: CreateSubscriptionFunction.self),
              let createSamples = symbol("IOReportCreateSamples",
                                         as: CreateSamplesFunction.self),
              let getInteger = symbol("IOReportSimpleGetIntegerValue",
                                      as: SimpleValueFunction.self) else {
            return nil
        }
        return Symbols(copyChannelsInGroup: copyChannels,
                       createSubscription: createSubscription,
                       createSamples: createSamples,
                       simpleGetIntegerValue: getInteger)
    }()

    /// One group per display controller: the built-in panel, then externals.
    private static let displayGroups = ["DCP", "DCP0", "DCPEXT", "DCPEXT0", "DCPEXT1", "DCPEXT2", "DCPEXT3"]

    /// Handed from the lookup queue to the owner once, then never mutated.
    private struct ChannelGroup: @unchecked Sendable {
        let group: String
        let list: CFMutableDictionary
    }

    private struct Display {
        let group: String
        let subscription: CFTypeRef
        let channels: CFMutableDictionary
    }

    /// Runs the channel lookup, never the reads.
    private let lookupQueue = DispatchQueue(label: "com.lingsmbp.StatusTrio.frame-rate-lookup", qos: .utility)
    /// The caller's queue; it owns all state below.
    private let queue: DispatchQueue
    /// Channel descriptions per display. Finding them walks every IOReport
    /// driver and costs hundreds of milliseconds, so it happens once, away from
    /// `queue`, and outlives `reset()`. They hold no kernel subscription.
    private var channels: [ChannelGroup]?
    private var isLookingUp = false
    private var isWanted = false
    /// Held only while the frame rate is being read.
    private var displays: [Display]?
    private var tracker = FrameRateTracker()

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    /// Releases the subscriptions and the baseline.
    func reset() {
        isWanted = false
        displays = nil
        tracker.reset()
    }

    /// The busiest display's frame rate, or nil while the channels are looked
    /// up, while the baseline is being established, and on Macs that do not
    /// expose the counters. Never waits for the lookup. Call on `queue`.
    func read() -> Double? {
        guard let symbols = Self.symbols else { return nil }
        isWanted = true
        guard let channels else {
            lookUpChannels(symbols: symbols)
            return nil
        }
        let displays = self.displays ?? channels.compactMap {
            Self.subscribe($0.group, channels: $0.list, symbols: symbols)
        }
        self.displays = displays

        var frames: [String: Int64] = [:]
        for display in displays {
            frames[display.group] = Self.frameCount(of: display, symbols: symbols)
        }
        return frames.isEmpty ? nil : tracker.sample(frames, at: ProcessInfo.processInfo.systemUptime)
    }

    private func lookUpChannels(symbols: Symbols) {
        guard !isLookingUp else { return }
        isLookingUp = true
        lookupQueue.async { [self] in
            let found = Self.displayGroups.compactMap { group in
                symbols.copyChannelsInGroup(group as CFString, "swap" as CFString, 0, 0, 0)
                    .map { ChannelGroup(group: group, list: $0.takeRetainedValue()) }
            }
            queue.async { [self] in
                isLookingUp = false
                channels = found
                // Start the baseline now, unless the page closed meanwhile.
                if isWanted { _ = read() }
            }
        }
    }

    private static func subscribe(_ group: String, channels: CFMutableDictionary, symbols: Symbols) -> Display? {
        var subscribed: Unmanaged<CFMutableDictionary>?
        let subscription = symbols.createSubscription(nil, channels, &subscribed, 0, nil)?.takeRetainedValue()
        subscribed?.release()
        return subscription.map { Display(group: group, subscription: $0, channels: channels) }
    }

    /// Frames are split over channels by subframe count; the sum is every frame.
    private static func frameCount(of display: Display, symbols: Symbols) -> Int64? {
        guard let sample = symbols.createSamples(display.subscription, display.channels, nil)?.takeRetainedValue(),
              let list = (sample as NSDictionary)["IOReportChannels"] as? NSArray,
              list.count > 0 else { return nil }
        let array = list as CFArray
        var total: Int64 = 0
        for index in 0..<CFArrayGetCount(array) {
            let channel = unsafeBitCast(CFArrayGetValueAtIndex(array, index), to: CFDictionary.self)
            total &+= max(0, symbols.simpleGetIntegerValue(channel, nil))
        }
        return total
    }
}
