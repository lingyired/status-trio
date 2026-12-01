import CoreFoundation
import Foundation
import IOKit

// Private but long-stable IOReport entry points, linked from the system
// `IOReport` stub. These are not a public frequency API; every read is guarded
// and failure degrades to "unavailable" instead of affecting CPU utilisation.
@_silgen_name("IOReportCopyChannelsInGroup")
private func IOReportCopyChannelsInGroup(_ group: CFString?, _ subgroup: CFString?,
                                         _ a: UInt64, _ b: UInt64, _ c: UInt64) -> Unmanaged<CFMutableDictionary>?
@_silgen_name("IOReportMergeChannels")
private func IOReportMergeChannels(_ a: CFMutableDictionary, _ b: CFMutableDictionary,
                                   _ c: UnsafeRawPointer?) -> Void
@_silgen_name("IOReportCreateSubscription")
private func IOReportCreateSubscription(_ a: UnsafeMutableRawPointer?, _ channels: CFMutableDictionary,
                                        _ subbed: UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?,
                                        _ n: UInt64, _ b: CFTypeRef?) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOReportCreateSamples")
private func IOReportCreateSamples(_ subscription: CFTypeRef, _ channels: CFMutableDictionary,
                                   _ a: CFTypeRef?) -> Unmanaged<CFDictionary>?
@_silgen_name("IOReportCreateSamplesDelta")
private func IOReportCreateSamplesDelta(_ previous: CFDictionary, _ current: CFDictionary,
                                        _ a: CFTypeRef?) -> Unmanaged<CFDictionary>?
@_silgen_name("IOReportChannelGetGroup")
private func IOReportChannelGetGroup(_ channel: CFDictionary) -> Unmanaged<CFString>?
@_silgen_name("IOReportChannelGetSubGroup")
private func IOReportChannelGetSubGroup(_ channel: CFDictionary) -> Unmanaged<CFString>?
@_silgen_name("IOReportChannelGetChannelName")
private func IOReportChannelGetChannelName(_ channel: CFDictionary) -> Unmanaged<CFString>?
@_silgen_name("IOReportStateGetCount")
private func IOReportStateGetCount(_ channel: CFDictionary) -> Int32
@_silgen_name("IOReportStateGetNameForIndex")
private func IOReportStateGetNameForIndex(_ channel: CFDictionary, _ index: Int32) -> Unmanaged<CFString>?
@_silgen_name("IOReportStateGetResidency")
private func IOReportStateGetResidency(_ channel: CFDictionary, _ index: Int32) -> Int64

/// Estimated operating frequency of each CPU core cluster.
///
/// Values are a residency-weighted average over the DVFS performance states
/// seen between two adjacent IOReport samples, so they are an *estimate* of the
/// live clock, never the chip's nominal peak. Any unsupported or mismatched
/// state list yields `nil` for that cluster and the UI shows "—".
struct CPUFrequencyReading: Equatable, Sendable {
    var efficiencyGHz: Double?
    var performanceGHz: Double?
    var superGHz: Double?
    var sampledAt: Date

    /// IOReport residency is always an estimate, recorded so the UI can label it.
    var isEstimated: Bool { true }
}

/// Owns the IOReport subscription for CPU complex performance states. Lives on
/// the sampler's utility queue; nothing here blocks (no fixed sleep) — each read
/// diffs against the previous tick's sample, so a 2–5 s cadence costs one cheap
/// state read per tick.
final class CPUFrequencyReader: @unchecked Sendable {
    /// Minimum spacing between two residency samples used for one average.
    static let minimumSampleInterval: TimeInterval = 2.0

    /// A raw `voltage-states` frequency at or above this value is encoded in Hz
    /// (M1–M3); smaller values are encoded in kHz (M4 and later). Real cores run
    /// at 0.5–6 GHz, so the two encodings never overlap this threshold.
    static let hertzEncodingThreshold: UInt32 = 100_000_000

    /// Plausible bounds for one decoded DVFS step, in MHz. The lower bound
    /// rejects the zero terminator some accelerator tables start with, and the
    /// upper bound rejects an implausible unit.
    static let plausibleFrequencyMHz: ClosedRange<Int32> = 500...20_000

    /// The CPU cluster tables only. `voltage-states*-sram` also describes the
    /// GPU and other accelerators: every CPU cluster shipped so far peaks above
    /// 2 GHz, while those peers stay below it.
    static let minimumClusterPeakMHz: Int32 = 2_000

    private var channels: CFMutableDictionary?
    private var subscription: CFTypeRef?
    private var previousSample: CFDictionary?
    private var previousAt: Date?
    private var lastReading: CPUFrequencyReading?
    private var frequencyTablesLoaded = false
    /// Distinct CPU cluster DVFS tables in MHz, ascending by peak. The M5 family
    /// renumbered Apple's `voltage-states` tables, so this list is discovered
    /// from the registry rather than hardcoding table 1 and table 5.
    private var frequencyTables: [[Int32]] = []
    private var setupFailed = false

    /// Releases every CoreFoundation object. Idempotent; called on sleep/teardown
    /// and when the CPU detail page stops needing frequency.
    func reset() {
        channels = nil
        subscription = nil
        previousSample = nil
        previousAt = nil
        lastReading = nil
        frequencyTablesLoaded = false
        frequencyTables = []
        setupFailed = false
    }

    deinit { reset() }

    /// One read on the sampling tick. Returns a new average only once a full
    /// interval has elapsed since the baseline sample; otherwise returns the
    /// cached reading (or `nil` while warming up / unavailable).
    func read(at date: Date) -> CPUFrequencyReading? {
        guard ensureReady() else { return nil }
        if let previousSample, let previousAt {
            let elapsed = date.timeIntervalSince(previousAt)
            guard elapsed >= Self.minimumSampleInterval else { return lastReading }
            guard let current = sample() else { return lastReading }
            defer {
                self.previousSample = current
                self.previousAt = date
            }
            guard let delta = IOReportCreateSamplesDelta(previousSample, current, nil)?.takeRetainedValue() else {
                return lastReading
            }
            let reading = makeReading(from: delta, at: date)
            lastReading = reading
            return reading
        }
        // First tick: establish the baseline, no average yet.
        if let initial = sample() {
            previousSample = initial
            previousAt = date
        }
        return lastReading
    }

    private func ensureReady() -> Bool {
        if subscription != nil { return true }
        guard !setupFailed else { return false }
        let created = Self.createChannels()
        guard let created else {
            setupFailed = true
            return false
        }
        var subbed: Unmanaged<CFMutableDictionary>?
        guard let rawSubscription = IOReportCreateSubscription(nil, created, &subbed, 0, nil) else {
            subbed?.release()
            setupFailed = true
            return false
        }
        subbed?.release()
        channels = created
        subscription = rawSubscription.takeRetainedValue()
        loadFrequencyTablesIfNeeded()
        return true
    }

    private func sample() -> CFDictionary? {
        guard let subscription, let channels else { return nil }
        return IOReportCreateSamples(subscription, channels, nil)?.takeRetainedValue()
    }

    private static func createChannels() -> CFMutableDictionary? {
        let groups: [(String, String)] = [
            ("CPU Stats", "CPU Complex Performance States"),
            ("CPU Stats", "CPU Core Performance States")
        ]
        var merged: CFMutableDictionary?
        for (group, subgroup) in groups {
            guard let channel = IOReportCopyChannelsInGroup(group as CFString, subgroup as CFString, 0, 0, 0)?
                .takeRetainedValue() else { continue }
            if let merged {
                IOReportMergeChannels(merged, channel, nil)
            } else {
                merged = channel
            }
        }
        guard let merged else { return nil }
        let size = CFDictionaryGetCount(merged)
        guard size > 0 else { return nil }
        return CFDictionaryCreateMutableCopy(kCFAllocatorDefault, size, merged)
    }

    private struct ClusterChannel {
        let name: String
        let channel: CFDictionary
        let activeStateCount: Int
    }

    private static let clusterChannelNames: Set<String> = ["ECPU", "MCPU", "PCPU", "SCPU"]

    /// One channel per CPU cluster in the delta. On the M5 Pro/Max the
    /// performance cluster reports `MCPU` and the fastest (`PCPU`) is the super
    /// cluster; on every earlier chip the top cluster is `PCPU` itself.
    private static func clusterChannels(in delta: CFDictionary) -> [ClusterChannel] {
        let dictionary = delta as NSDictionary
        guard let list = dictionary["IOReportChannels"] as? NSArray else { return [] }
        let array = list as CFArray
        var seen: Set<String> = []
        var clusters: [ClusterChannel] = []
        for index in 0..<CFArrayGetCount(array) {
            let channel = unsafeBitCast(CFArrayGetValueAtIndex(array, index), to: CFDictionary.self)
            let group = IOReportChannelGetGroup(channel)?.takeUnretainedValue() as String? ?? ""
            let subgroup = IOReportChannelGetSubGroup(channel)?.takeUnretainedValue() as String? ?? ""
            guard group == "CPU Stats", subgroup.contains("Complex") else { continue }
            let name = IOReportChannelGetChannelName(channel)?.takeUnretainedValue() as String? ?? ""
            guard clusterChannelNames.contains(name), !seen.contains(name) else { continue }
            guard let activeStateCount = activeStateCount(of: channel) else { continue }
            seen.insert(name)
            clusters.append(ClusterChannel(name: name,
                                           channel: channel,
                                           activeStateCount: activeStateCount))
        }
        return clusters
    }

    private func makeReading(from delta: CFDictionary, at date: Date) -> CPUFrequencyReading {
        let clusters = Self.clusterChannels(in: delta)
        let hasMidCluster = clusters.contains { $0.name == "MCPU" }
        let efficiency = clusters.first { $0.name == "ECPU" }.flatMap {
            Self.averageFrequency(for: $0, tables: frequencyTables, preferHighestPeak: false)
        }
        let performance = clusters.first { $0.name == (hasMidCluster ? "MCPU" : "PCPU") }.flatMap {
            Self.averageFrequency(for: $0, tables: frequencyTables, preferHighestPeak: true)
        }
        let superChannel = hasMidCluster
            ? (clusters.first { $0.name == "PCPU" } ?? clusters.first { $0.name == "SCPU" })
            : clusters.first { $0.name == "SCPU" }
        let superFrequency = superChannel.flatMap {
            Self.averageFrequency(for: $0, tables: frequencyTables, preferHighestPeak: true)
        }
        return CPUFrequencyReading(efficiencyGHz: efficiency,
                                   performanceGHz: performance,
                                   superGHz: superFrequency,
                                   sampledAt: date)
    }

    /// Residency-weighted average frequency (GHz) for one channel. Mirrors the
    /// Stats SystemKit approach: skip leading IDLE/DOWN/OFF states, then require
    /// the remaining state count to match the DVFS table exactly.
    private static func averageFrequency(for cluster: ClusterChannel,
                                         tables: [[Int32]],
                                         preferHighestPeak: Bool) -> Double? {
        guard let table = table(forActiveStateCount: cluster.activeStateCount,
                                tables: tables,
                                preferHighestPeak: preferHighestPeak) else { return nil }
        return averageFrequency(channel: cluster.channel, table: table)
    }

    /// Picks the cluster table whose step count matches the channel's active
    /// state count. The efficiency cluster is the lowest-peaking match; a
    /// performance or super cluster is the highest-peaking one.
    static func table(forActiveStateCount count: Int,
                      tables: [[Int32]],
                      preferHighestPeak: Bool) -> [Int32]? {
        let matches = tables.filter { $0.count == count }
        guard !matches.isEmpty else { return nil }
        return preferHighestPeak
            ? matches.max { ($0.max() ?? 0) < ($1.max() ?? 0) }
            : matches.min { ($0.max() ?? 0) < ($1.max() ?? 0) }
    }

    /// Number of DVFS states after the leading idle/power-gated states.
    private static func activeStateCount(of channel: CFDictionary) -> Int? {
        let count = Int(IOReportStateGetCount(channel))
        guard count > 0 else { return nil }
        for index in 0..<count {
            let name = IOReportStateGetNameForIndex(channel, Int32(index))?
                .takeUnretainedValue() as String? ?? ""
            let upper = name.uppercased()
            if upper != "IDLE" && upper != "DOWN" && upper != "OFF" {
                return count - index
            }
        }
        return nil
    }

    private static func averageFrequency(channel: CFDictionary, table: [Int32]) -> Double? {
        guard !table.isEmpty else { return nil }
        let count = Int(IOReportStateGetCount(channel))
        guard count > 0 else { return nil }
        var residencies: [(name: String, value: Int64)] = []
        residencies.reserveCapacity(count)
        for index in 0..<count {
            let name = IOReportStateGetNameForIndex(channel, Int32(index))?.takeUnretainedValue() as String? ?? ""
            residencies.append((name, IOReportStateGetResidency(channel, Int32(index))))
        }
        guard let offset = residencies.firstIndex(where: {
            let name = $0.name.uppercased()
            return name != "IDLE" && name != "DOWN" && name != "OFF"
        }) else { return nil }
        guard residencies.count - offset == table.count else { return nil }
        let activeStates = residencies[offset...]
        let total = activeStates.reduce(Int64(0)) { $0 + max(0, $1.value) }
        guard total > 0 else {
            // Every active-state residency is zero: report the idle floor rather
            // than inventing a clock. This is still an estimate.
            return table.first.map { Double($0) / 1000 }
        }
        var weighted = 0.0
        for (index, entry) in activeStates.enumerated() {
            let share = Double(max(0, entry.value)) / Double(total)
            weighted += share * Double(table[index])
        }
        return weighted / 1000
    }

    private func loadFrequencyTablesIfNeeded() {
        guard !frequencyTablesLoaded else { return }
        frequencyTablesLoaded = true
        frequencyTables = Self.clusterTables(from: Self.voltageStateTables())
    }

    /// Every `voltage-states<N>-sram` blob on the power manager. Apple
    /// renumbered these tables on the M5 family, so they are discovered by name
    /// instead of assuming that table 1 and table 5 are the CPU clusters.
    /// Accelerator tables are filtered out by `clusterTables(from:)`.
    private static func voltageStateTables() -> [[Int32]] {
        var decoded: [[Int32]] = []
        // M6-family chips reportedly split the power manager across a child node.
        for serviceName in ["pmgr", "pmgr-child"] {
            var iterator = io_iterator_t(0)
            guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                               IOServiceNameMatching(serviceName),
                                               &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            var service = io_iterator_t(0)
            while true {
                service = IOIteratorNext(iterator)
                guard service != 0 else { break }
                defer { IOObjectRelease(service) }
                var unmanaged: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let properties = unmanaged?.takeRetainedValue() as? [String: Any] else { continue }
                for (key, value) in properties {
                    guard key.hasPrefix("voltage-states"), key.hasSuffix("-sram"),
                          let data = value as? Data,
                          let table = decodeFrequencyTable(data) else { continue }
                    decoded.append(table)
                }
            }
        }
        return decoded
    }

    /// Keeps distinct CPU cluster tables, ascending by peak. Different clusters
    /// of the same core type publish identical tables, so duplicates collapse;
    /// the GPU shares the `voltage-states` naming but peaks well below 2 GHz.
    static func clusterTables(from decoded: [[Int32]]) -> [[Int32]] {
        var tables: [[Int32]] = []
        for table in decoded {
            guard let peak = table.max(), peak >= minimumClusterPeakMHz else { continue }
            guard !tables.contains(table) else { continue }
            tables.append(table)
        }
        return tables.sorted { ($0.max() ?? 0) < ($1.max() ?? 0) }
    }

    /// Decodes a `voltage-states` blob. Every entry is 8 bytes: a little-endian
    /// UInt32 frequency followed by a UInt32 voltage. Apple encoded the
    /// frequency in Hz through the M3 and in kHz from the M4 on, so the unit is
    /// inferred per value by magnitude rather than by chip generation.
    ///
    /// A blob with a different layout, a zero terminator, or an implausible step
    /// is rejected as a whole so the remaining entries cannot shift out of step
    /// with the IOReport residency list.
    static func decodeFrequencyTable(_ data: Data) -> [Int32]? {
        guard !data.isEmpty, data.count % 8 == 0 else { return nil }
        var frequencies: [Int32] = []
        frequencies.reserveCapacity(data.count / 8)
        var rejected = false
        data.withUnsafeBytes { raw in
            for offset in stride(from: 0, to: raw.count, by: 8) {
                let encoded = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                let megahertz = encoded >= hertzEncodingThreshold ? encoded / 1_000_000 : encoded / 1_000
                guard plausibleFrequencyMHz.contains(Int32(megahertz)) else {
                    rejected = true
                    return
                }
                frequencies.append(Int32(megahertz))
            }
        }
        return rejected ? nil : frequencies
    }
}
