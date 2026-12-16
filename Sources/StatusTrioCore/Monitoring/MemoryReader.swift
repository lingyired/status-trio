import Foundation
import Darwin

/// Read-only machine memory usage, expressed as a 0–100 percentage of physical RAM.
///
/// Mirrors the number Activity Monitor actually displays for "Memory Used":
/// physical RAM minus free pages minus non-speculative file-backed external
/// pages (speculative pages count as used). That is not the sum of its own App +
/// Wired + Compressed rows, because purgeable pages are counted in both "Cached
/// Files" and "Memory Used". Reproducing the displayed total keeps every row
/// directly comparable with Activity Monitor. It is an instantaneous gauge, not
/// a differential, and needs no privilege.
struct MemoryReader: Sendable {
    struct Reading: Equatable, Sendable {
        let percent: Double
        let usedBytes: UInt64
        let totalBytes: UInt64
        let sampledAt: Date
    }

    func read(at date: Date = Date(), includePurgeable: Bool = true) -> Reading? {
        // One `host_statistics64` call; the detail path reuses the same struct so
        // opening the memory page never reads the VM statistics a second time.
        guard let stats = Self.detailStatistics() else { return nil }
        return Self.reading(from: stats, at: date, includePurgeable: includePurgeable)
    }

    /// Pure conversion from one VM statistics snapshot to the gauge reading.
    static func reading(from stats: MemoryStatistics, at date: Date,
                        includePurgeable: Bool = true) -> Reading? {
        guard let percent = Self.percentage(freeBytes: stats.freeBytes,
                                            externalBytes: stats.externalBytes,
                                            speculativeBytes: stats.speculativeBytes,
                                            purgeableBytes: stats.purgeableBytes,
                                            includePurgeable: includePurgeable,
                                            totalBytes: stats.totalBytes) else { return nil }
        let used = Self.usedBytes(freeBytes: stats.freeBytes,
                                  externalBytes: stats.externalBytes,
                                  speculativeBytes: stats.speculativeBytes,
                                  purgeableBytes: stats.purgeableBytes,
                                  includePurgeable: includePurgeable,
                                  totalBytes: stats.totalBytes)
        return Reading(percent: percent, usedBytes: used, totalBytes: stats.totalBytes, sampledAt: date)
    }

    /// One-shot combined read for the memory detail page: the gauge and the
    /// breakdown come from a single VM statistics read. Swap and pressure are
    /// detail-only fields, read here but never on the summary path.
    struct Snapshot: Equatable, Sendable {
        let reading: Reading
        let detail: MemoryDetailReading
    }

    func readWithDetail(at date: Date = Date(), includePurgeable: Bool = true) -> Snapshot? {
        guard let stats = Self.detailStatistics(),
              let reading = Self.reading(from: stats, at: date, includePurgeable: includePurgeable) else { return nil }
        let swap = Self.swapUsage()
        let detail = Self.detail(from: stats,
                                 swapUsedBytes: swap.used,
                                 swapTotalBytes: swap.total,
                                 pressure: Self.pressureLevel(),
                                 includePurgeable: includePurgeable,
                                 at: date)
        return Snapshot(reading: reading, detail: detail)
    }

    /// Pure formula so the semantics are unit-testable without host statistics.
    ///
    /// Activity Monitor's displayed "Memory Used" is physical RAM minus free
    /// pages minus file-backed external pages *excluding speculative ones*
    /// (measured against the live window: the residual matches
    /// `speculative_count` within 0.2 GiB). Purgeable pages stay counted, as they
    /// also appear under "Cached Files". Its App Memory row stays separate:
    /// anonymous/internal pages minus purgeable.
    /// With `includePurgeable` on (the default, matching Activity Monitor)
    /// purgeable pages count as used. Off treats them as reclaimable too, so the
    /// figure drops by roughly what Activity Monitor counts as purgeable.
    static func usedBytes(freeBytes: UInt64, externalBytes: UInt64,
                          speculativeBytes: UInt64, purgeableBytes: UInt64 = 0,
                          includePurgeable: Bool = true, totalBytes: UInt64) -> UInt64 {
        let (reclaimable, overflow) = freeBytes.addingReportingOverflow(externalBytes)
        guard !overflow else { return 0 }
        var occupied = reclaimable > speculativeBytes ? reclaimable - speculativeBytes : 0
        if !includePurgeable {
            let (sum, sumOverflow) = occupied.addingReportingOverflow(purgeableBytes)
            occupied = sumOverflow ? UInt64.max : sum
        }
        guard totalBytes > occupied else { return 0 }
        return totalBytes - occupied
    }

    static func percentage(freeBytes: UInt64, externalBytes: UInt64, speculativeBytes: UInt64,
                           purgeableBytes: UInt64 = 0, includePurgeable: Bool = true,
                           totalBytes: UInt64) -> Double? {
        guard totalBytes > 0 else { return nil }
        let used = usedBytes(freeBytes: freeBytes, externalBytes: externalBytes,
                             speculativeBytes: speculativeBytes, purgeableBytes: purgeableBytes,
                             includePurgeable: includePurgeable, totalBytes: totalBytes)
        let percent = Double(used) / Double(totalBytes) * 100.0
        return percent.isFinite ? percent : nil
    }

    // MARK: - Detail

    /// Raw page-state inputs for the detail breakdown, in bytes.
    struct MemoryStatistics: Equatable, Sendable {
        var activeBytes: UInt64
        var speculativeBytes: UInt64
        var purgeableBytes: UInt64
        var wiredBytes: UInt64
        var compressedBytes: UInt64
        var internalBytes: UInt64
        var externalBytes: UInt64
        var freeBytes: UInt64
        var totalBytes: UInt64
    }

    func readDetail(at date: Date = Date(), includePurgeable: Bool = true) -> MemoryDetailReading? {
        guard let stats = Self.detailStatistics() else { return nil }
        let swap = Self.swapUsage()
        return Self.detail(from: stats,
                           swapUsedBytes: swap.used,
                           swapTotalBytes: swap.total,
                           pressure: Self.pressureLevel(),
                           includePurgeable: includePurgeable,
                           at: date)
    }

    /// Pure breakdown so the category maths is unit-testable without host stats.
    /// App Memory is internal pages minus purgeable (Activity Monitor's figure);
    /// `usedBytes` reproduces Activity Monitor's displayed total (physical RAM
    /// minus free and non-speculative external pages); cached files are shown
    /// separately and overlap with `usedBytes` through purgeable and speculative
    /// pages, exactly as in the system tool.
    static func detail(from stats: MemoryStatistics,
                       swapUsedBytes: UInt64,
                       swapTotalBytes: UInt64,
                       pressure: MemoryPressureLevel,
                       includePurgeable: Bool = true,
                       at date: Date) -> MemoryDetailReading {
        let app = stats.internalBytes > stats.purgeableBytes ? stats.internalBytes - stats.purgeableBytes : 0
        let used = usedBytes(freeBytes: stats.freeBytes, externalBytes: stats.externalBytes,
                             speculativeBytes: stats.speculativeBytes,
                             purgeableBytes: stats.purgeableBytes,
                             includePurgeable: includePurgeable,
                             totalBytes: stats.totalBytes)
        let percent = stats.totalBytes > 0 ? Double(used) / Double(stats.totalBytes) * 100 : 0
        let cached = stats.externalBytes &+ stats.purgeableBytes
        return MemoryDetailReading(percent: percent.isFinite ? percent : 0,
                                   usedBytes: used,
                                   totalBytes: stats.totalBytes,
                                   appBytes: app,
                                   wiredBytes: stats.wiredBytes,
                                   compressedBytes: stats.compressedBytes,
                                   cachedBytes: cached,
                                   swapUsedBytes: swapUsedBytes,
                                   swapTotalBytes: swapTotalBytes,
                                   pressure: pressure,
                                   sampledAt: date)
    }

    private static func detailStatistics() -> MemoryStatistics? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = UInt64(getpagesize())
        return MemoryStatistics(
            activeBytes: UInt64(stats.active_count) * page,
            speculativeBytes: UInt64(stats.speculative_count) * page,
            purgeableBytes: UInt64(stats.purgeable_count) * page,
            wiredBytes: UInt64(stats.wire_count) * page,
            compressedBytes: UInt64(stats.compressor_page_count) * page,
            internalBytes: UInt64(stats.internal_page_count) * page,
            externalBytes: UInt64(stats.external_page_count) * page,
            freeBytes: UInt64(stats.free_count) * page,
            totalBytes: ProcessInfo.processInfo.physicalMemory
        )
    }

    private static func swapUsage() -> (used: UInt64, total: UInt64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else {
            return (0, 0)
        }
        return (UInt64(usage.xsu_used), UInt64(usage.xsu_total))
    }

    /// Activity Monitor-style pressure percentage: `kern.memorystatus_level` is
    /// the available-memory percentage, so pressure is 100 minus that level.
    /// Mirrors macmon / exelban-stats. `nil` means unavailable or out of range.
    static func pressurePercent() -> Int? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0,
              size == MemoryLayout<Int32>.size else { return nil }
        return pressurePercent(fromRawLevel: level)
    }

    /// Pure conversion kept separate from the sysctl read so the range guard is
    /// unit-testable without a host.
    static func pressurePercent(fromRawLevel level: Int32) -> Int? {
        guard level >= 0, level <= 100 else { return nil }
        return 100 - Int(level)
    }

    static func pressureLevel() -> MemoryPressureLevel {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
            return .unknown
        }
        return MemoryPressureLevel.from(rawLevel: level)
    }

    private static func statistics() -> (active: UInt64, purgeable: UInt64, wired: UInt64, compressed: UInt64, total: UInt64)? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = UInt64(getpagesize())
        return (
            active: UInt64(stats.active_count) * page,
            purgeable: UInt64(stats.purgeable_count) * page,
            wired: UInt64(stats.wire_count) * page,
            compressed: UInt64(stats.compressor_page_count) * page,
            total: ProcessInfo.processInfo.physicalMemory
        )
    }
}
