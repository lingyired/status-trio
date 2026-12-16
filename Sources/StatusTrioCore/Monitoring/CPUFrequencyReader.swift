import CoreFoundation
import Darwin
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
    /// Core-count-weighted average across every readable cluster, i.e. the one
    /// number the menu bar shows. Detail views keep the per-cluster fields.
    var overallGHz: Double? = nil
    var sampledAt: Date

    /// IOReport residency is always an estimate, recorded so the UI can label it.
    var isEstimated: Bool { true }
}

/// Physical core counts per cluster type, used to weight the per-cluster
/// averages into one chip-wide estimate (the same shape Stats reports).
struct CPUClusterCoreCounts: Equatable, Sendable {
    var efficiency: Double = 0
    var performance: Double = 0
    var superCluster: Double = 0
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

    enum CPUClusterRole: Equatable {
        case efficiency
        case performance
        case superCluster
    }

    /// Classifies one IOReport CPU cluster channel. On M1–M4 and the base M5,
    /// `PCPU*` is the top (performance) cluster. On the M5 Pro/Max and M6,
    /// `MCPU*` is the performance tier and `PCPU*` is the super tier; M6 adds an
    /// `ECPU*` efficiency tier. Multi-die chips prefix every channel with
    /// `DIE_<n>_`, and chips with more than one cluster of a type number the
    /// clusters, so the match is by substring, not equality.
    static func clusterRole(forChannelName name: String, hasMidCluster: Bool) -> CPUClusterRole? {
        let name = stripDiePrefix(name.uppercased())
        if name.contains("ECPU") { return .efficiency }
        if name.contains("MCPU") { return .performance }
        if name.contains("PCPU") { return hasMidCluster ? .superCluster : .performance }
        if name.contains("SCPU") { return .superCluster }
        return nil
    }

    /// Strips the `DIE_<n>_` prefix that multi-die packages put on every channel.
    private static func stripDiePrefix(_ name: String) -> String {
        guard name.hasPrefix("DIE_") else { return name }
        let rest = name.dropFirst(4)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return name }
        return String(rest.dropFirst(digits.count).drop(while: { $0 == "_" }))
    }

    /// Every CPU cluster channel in the delta: one per cluster, including the
    /// second cluster of a core type and the per-die channels of an Ultra chip.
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
            let upper = name.uppercased()
            guard !name.isEmpty, !seen.contains(name), !upper.contains("IDLE") else { continue }
            // Recognition only; the final PCPU role depends on whether the sample
            // also carries MCPU channels, which is resolved after collecting all.
            guard clusterRole(forChannelName: name, hasMidCluster: false) != nil else { continue }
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
        let hasMidCluster = clusters.contains {
            Self.stripDiePrefix($0.name.uppercased()).contains("MCPU")
        }
        var grouped: [CPUClusterRole: [ClusterChannel]] = [:]
        for cluster in clusters {
            guard let role = Self.clusterRole(forChannelName: cluster.name,
                                              hasMidCluster: hasMidCluster) else { continue }
            grouped[role, default: []].append(cluster)
        }
        let efficiency = Self.averageFrequency(for: grouped[.efficiency] ?? [],
                                               tables: frequencyTables,
                                               preferHighestPeak: false)
        // The super and performance tiers of an M5 Pro/Max or M6 can publish the
        // same number of DVFS steps, so resolve the super table first and keep
        // it away from the performance lookup; otherwise performance would take
        // the faster super table.
        let superTable = Self.resolvedTable(for: grouped[.superCluster] ?? [],
                                            tables: frequencyTables,
                                            preferHighestPeak: true)
        let performanceTables = Self.removing(superTable, from: frequencyTables)
        let performance = Self.averageFrequency(for: grouped[.performance] ?? [],
                                                tables: performanceTables,
                                                preferHighestPeak: true)
        let superFrequency = Self.averageFrequency(for: grouped[.superCluster] ?? [],
                                                   tables: frequencyTables,
                                                   preferHighestPeak: true)
        return CPUFrequencyReading(
            efficiencyGHz: efficiency,
            performanceGHz: performance,
            superGHz: superFrequency,
            overallGHz: Self.overallFrequency(efficiency: efficiency,
                                             performance: performance,
                                             superCluster: superFrequency,
                                             coreCounts: Self.hardwareCoreCounts),
            sampledAt: date)
    }

    /// Core-count-weighted mean of the cluster averages. E and P cores do not
    /// share a clock domain, so a plain P-first pick overstates the chip: on a
    /// 12P+4E M3 Max it reports the P clock (~4 GHz) while the whole chip sits
    /// around 3.5 GHz. Counts come from `hw.perflevel*`, which macOS exposes per
    /// core type; when no count is known the old P-first fallback is kept.
    static func overallFrequency(efficiency: Double?, performance: Double?,
                                 superCluster: Double?,
                                 coreCounts: CPUClusterCoreCounts) -> Double? {
        let entries: [(value: Double?, count: Double)] = [
            (efficiency, coreCounts.efficiency),
            (performance, coreCounts.performance),
            (superCluster, coreCounts.superCluster)
        ]
        var weighted = 0.0
        var total = 0.0
        for entry in entries {
            guard let value = entry.value, value.isFinite, value > 0, entry.count > 0 else {
                continue
            }
            weighted += value * entry.count
            total += entry.count
        }
        if total > 0 { return weighted / total }
        return performance ?? efficiency ?? superCluster
    }

    /// Resolved once: core topology does not change while the app runs.
    private static let hardwareCoreCounts: CPUClusterCoreCounts = {
        var counts = CPUClusterCoreCounts()
        for index in 0..<8 {
            guard let name = sysctlString("hw.perflevel\(index).name"),
                  let cores = sysctlInt("hw.perflevel\(index).physicalcpu"),
                  cores > 0 else { break }
            let count = Double(cores)
            if name.localizedCaseInsensitiveContains("Efficiency") {
                counts.efficiency += count
            } else if name.localizedCaseInsensitiveContains("Super") {
                counts.superCluster += count
            } else if name.localizedCaseInsensitiveContains("Performance") {
                counts.performance += count
            }
        }
        return counts
    }()

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private static func resolvedTable(for clusters: [ClusterChannel],
                                      tables: [[Int32]],
                                      preferHighestPeak: Bool) -> [Int32]? {
        for cluster in clusters {
            if let table = table(forActiveStateCount: cluster.activeStateCount,
                                 tables: tables,
                                 preferHighestPeak: preferHighestPeak) {
                return table
            }
        }
        return nil
    }

    static func removing(_ table: [Int32]?, from tables: [[Int32]]) -> [[Int32]] {
        guard let table else { return tables }
        return tables.filter { $0 != table }
    }

    /// Residency-weighted average frequency (GHz) across the clusters of one
    /// core type. Chips such as the M3 Pro/Max/Ultra and the M5 Max expose more
    /// than one performance cluster (and Ultra chips one per die); Stats
    /// averages every matching channel, and so do we.
    private static func averageFrequency(for clusters: [ClusterChannel],
                                         tables: [[Int32]],
                                         preferHighestPeak: Bool) -> Double? {
        let frequencies = clusters.compactMap { cluster -> Double? in
            guard let table = table(forActiveStateCount: cluster.activeStateCount,
                                    tables: tables,
                                    preferHighestPeak: preferHighestPeak) else { return nil }
            return averageFrequency(channel: cluster.channel, table: table)
        }
        guard !frequencies.isEmpty else { return nil }
        return frequencies.reduce(0, +) / Double(frequencies.count)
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
