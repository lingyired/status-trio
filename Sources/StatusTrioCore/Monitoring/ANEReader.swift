import Foundation
import IOKit

/// One interval from the system-wide Neural Engine counters. A bandwidth
/// histogram can indicate activity even when compute utilization is unavailable.
struct ANEReading: Equatable, Sendable {
    static let metrics: Set<HardwareMetricID> = [.anePower, .aneUsage, .aneMemoryActivity]
    var watts: Double?
    var usage: Double?
    var memoryActivity: Double?

    static func percent(_ buckets: [(String, Int64)], compute: Bool) -> Double? {
        guard buckets.count >= 2 else { return nil }
        let suffix = compute ? "%" : "GB/s"
        var total = 0.0, weighted = 0.0
        var previous = -1
        for (index, bucket) in buckets.enumerated() {
            let label = bucket.0.trimmingCharacters(in: .whitespaces)
            guard label.hasSuffix(suffix), let level = Int(label.dropLast(suffix.count)),
                  level > previous, bucket.1 >= 0,
                  !compute || (index > 0 || level == 0) else { return nil }
            previous = level
            total += Double(bucket.1)
            // The first bandwidth bin includes idle and light traffic.
            weighted += Double(bucket.1) * (compute ? Double(level) : (index == 0 ? 0 : 100))
        }
        guard total > 0, !compute || previous == 100 else { return nil }
        return min(100, weighted / total)
    }
}

/// Owned by HardwareSampler's serial queue, only for the visible ANE row.
final class ANEReader {
    private var subscription: CFTypeRef?
    private var channels: CFMutableDictionary?
    private var previous: (sample: CFDictionary, uptime: TimeInterval)?
    private var energyAdvanced = false
    init() {
        subscribe()
    }

    func read() -> ANEReading? {
        guard let subscription, let channels,
              let sample = IOReportCreateSamples(subscription, channels, nil)?.takeRetainedValue() else {
            previous = nil
            energyAdvanced = false
            return nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        defer { previous = (sample, now) }
        guard let previous else { return nil }
        let elapsed = now - previous.uptime
        guard let delta = IOReportCreateSamplesDelta(previous.sample, sample, nil)?.takeRetainedValue(),
              let list = (delta as NSDictionary)["IOReportChannels"] as? [NSDictionary] else {
            energyAdvanced = false
            return nil
        }
        var result = ANEReading()
        var joules: Double?
        var invalidEnergy = false
        for item in list {
            let channel = item as CFDictionary
            let group = IOReportChannelGetGroup(channel)?.takeUnretainedValue() as String?
            if group == "CLPC" || group == "Energy Model" {
                guard let value = GPUEnergyReader.joules(in: channel) else {
                    invalidEnergy = true
                    continue
                }
                joules = (joules ?? 0) + value
                continue
            }
            let count = IOReportStateGetCount(channel)
            guard (2...256).contains(count) else { continue }
            let buckets = (0..<count).map { index in
                (IOReportStateGetNameForIndex(channel, index)?.takeUnretainedValue() as String? ?? "",
                 IOReportStateGetResidency(channel, index))
            }
            let subgroup = IOReportChannelGetSubGroup(channel)?.takeUnretainedValue() as String?
            if subgroup == "Fast-Die CE" {
                result.usage = ANEReading.percent(buckets, compute: true)
            } else if subgroup == "AF BW" {
                result.memoryActivity = ANEReading.percent(buckets, compute: false)
            }
        }
        result.watts = Self.power(joules: invalidEnergy ? nil : joules, elapsed: elapsed,
                                  activity: result.usage ?? result.memoryActivity, advanced: &energyAdvanced)
        return result
    }

    // Frozen channels also report zero. Require progress in this session
    // and an independent idle reading before accepting a zero delta.
    static func power(joules: Double?, elapsed: TimeInterval,
                      activity: Double?, advanced: inout Bool) -> Double? {
        guard (0.1...30).contains(elapsed), let joules, (0...100).contains(joules / elapsed) else {
            advanced = false
            return nil
        }
        if joules > 0 { advanced = true }
        guard advanced, joules > 0 || activity == 0 else { return nil }
        return joules / elapsed
    }

    private func subscribe() {
        #if arch(arm64)
        var selected: [NSDictionary] = []
        func descriptors(_ group: String, _ subgroup: String? = nil) -> [NSDictionary] {
            guard let dict = IOReportCopyChannelsInGroup(group as CFString, subgroup as CFString?, 0, 0, 0)?
                .takeRetainedValue() else { return [] }
            return (dict as NSDictionary)["IOReportChannels"] as? [NSDictionary] ?? []
        }
        func name(_ item: NSDictionary) -> String {
            IOReportChannelGetChannelName(item as CFDictionary)?.takeUnretainedValue() as String? ?? ""
        }
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        if major == 27 {
            if let energy = Self.clpcChannel() { selected.append(energy) }
        } else if major < 27 {
            selected += descriptors("Energy Model").filter {
                name($0).wholeMatch(of: /ANE[0-9]*(_[0-9]+)?/) != nil
            }
        }
        // Only accept unambiguous single-engine histograms.
        for (subgroup, suffix) in [("Fast-Die CE", ""), ("AF BW", " RD+WR")] {
            let matches = descriptors("PMP", subgroup).filter { item in
                let channel = name(item)
                guard channel.hasSuffix(suffix) else { return false }
                return channel.dropLast(suffix.count).wholeMatch(of: /ANE[0-9]*/) != nil
            }
            if matches.count == 1 { selected.append(matches[0]) }
        }
        guard !selected.isEmpty else { return }
        let request = NSMutableDictionary(dictionary: ["IOReportChannels": selected])
        var subscribed: Unmanaged<CFMutableDictionary>?
        subscription = IOReportCreateSubscription(nil, request, &subscribed, 0, nil)?.takeRetainedValue()
        channels = subscribed?.takeRetainedValue()
        #endif
    }

    // macOS 27 Energy Model can freeze. Use only known AppleCLPC report IDs.
    // https://github.com/vladkens/macmon/blob/main/src/clpc.rs
    // The nJ scale is inferred, so this is always presented as an estimate.
    private static func clpcChannel() -> NSDictionary? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleCLPC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var driver: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &driver) == KERN_SUCCESS,
              let bundle = IORegistryEntryCreateCFProperty(service, "CFBundleIdentifier" as CFString, nil, 0)?
                .takeRetainedValue() as? String else { return nil }
        let reports: [String: UInt64] = [
            "com.apple.driver.AppleT6000CLPCv3": 0x189aaa17f8,
            "com.apple.driver.AppleT6002CLPC": 0x1814d5a574,
            "com.apple.driver.AppleT6020CLPC": 0x187415fb0f,
            "com.apple.driver.AppleT6022CLPC": 0x183c097307,
            "com.apple.driver.AppleT6030CLPC": 0x18b8990c38,
            "com.apple.driver.AppleT6031CLPC": 0x18313a3be1,
            "com.apple.driver.AppleT6032CLPC": 0x1863dc8e25,
            "com.apple.driver.AppleT6041CLPC": 0x187849fb5c,
            "com.apple.driver.AppleT6050CLPC": 0x188c0f1c59,
            "com.apple.driver.AppleT6050dCLPC": 0x18188bd883,
            "com.apple.driver.AppleT8103CLPCv3": 0x180667fb81,
            "com.apple.driver.AppleT8112CLPC": 0x18ea089c36,
            "com.apple.driver.AppleT8122CLPC": 0x18960afe2f,
            "com.apple.driver.AppleT8132CLPC": 0x181ff4a9ec,
            "com.apple.driver.AppleT8140CLPC": 0x18569d941b,
            "com.apple.driver.AppleT8142CLPC": 0x18bc5efdf0,
            "com.apple.driver.AppleT8152CLPC": 0x189380c6bb,
        ]
        guard let report = reports[bundle] else { return nil }
        let type: UInt64 = 1 | (2 << 16) | (1 << 32)
        let nanojoules: UInt64 = (3 << 56) | (118 << 32)
        return ["DriverID": driver, "DriverName": "AppleCLPC", "IOReportGroupName": "CLPC",
                "IOReportSubGroupName": "Energy Counters",
                "IOReportChannelInfo": ["IOReportChannelUnit": nanojoules],
                "LegendChannel": [report, type, "ANE"] as [Any]]
    }
}
