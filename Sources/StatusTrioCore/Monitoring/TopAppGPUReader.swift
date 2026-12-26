// Collection strategy adapted from Stats (MIT License):
// https://github.com/exelban/stats

import Foundation
import IOKit

struct GPUClientCounter: Equatable, Sendable {
    let entryID: UInt64
    let metadata: ProcessMetadata
    let gpuTime: UInt64
    let queueCount: Int
    /// The newest GPU submission in uptime nanoseconds; nil when the driver
    /// does not publish it.
    var lastSubmittedTime: UInt64? = nil
}

/// Converts cumulative GPU execution time into a percentage of wall time.
/// A client that disappears, changes owner or has a counter reset must not
/// carry its old baseline forward.
struct GPUAppUsageTracker: Sendable {
    /// The top-apps cadence is user-configurable up to 20 seconds. Keep enough
    /// margin for scheduling jitter and slow reads, while still dropping a
    /// baseline after a long suspension.
    private static let maximumSampleIntervalNanoseconds: UInt64 = 60_000_000_000

    private struct Baseline: Sendable {
        let identity: ProcessIdentity
        let gpuTime: UInt64
        let queueCount: Int
    }

    private var baselines: [UInt64: Baseline] = [:]
    private var timestamp: UInt64?

    mutating func reset() {
        baselines.removeAll()
        timestamp = nil
    }

    mutating func sample(_ clients: [GPUClientCounter],
                         at uptimeNanoseconds: UInt64) -> [ProcessUsageSample]? {
        let previous = baselines
        let previousTimestamp = timestamp

        var next: [UInt64: Baseline] = [:]
        for client in clients {
            next[client.entryID] = Baseline(identity: client.metadata.identity,
                                            gpuTime: client.gpuTime,
                                            queueCount: client.queueCount)
        }

        guard let previousTimestamp,
              uptimeNanoseconds > previousTimestamp else {
            timestamp = uptimeNanoseconds
            baselines = next
            return nil
        }
        let elapsed = uptimeNanoseconds - previousTimestamp
        guard elapsed <= Self.maximumSampleIntervalNanoseconds else {
            timestamp = uptimeNanoseconds
            baselines = next
            return nil
        }
        guard elapsed >= 250_000_000 else { return nil }

        timestamp = uptimeNanoseconds
        baselines = next

        var samples: [ProcessUsageSample] = []
        for client in clients {
            guard let baseline = previous[client.entryID],
                  baseline.identity == client.metadata.identity,
                  baseline.queueCount == client.queueCount,
                  client.gpuTime >= baseline.gpuTime else { continue }
            let delta = client.gpuTime - baseline.gpuTime
            let percent = Double(delta) * 100 / Double(elapsed)
            samples.append(ProcessUsageSample(metadata: client.metadata, value: percent))
        }
        return samples
    }
}

enum GPUClientParseResult: Equatable, Sendable {
    case noCreator
    case noUsage
    case client(GPUClientCounter)
}

enum GPUClientParser {
    static func parse(properties: [String: Any],
                      entryID: UInt64,
                      metadataReader: any ProcessMetadataReading) -> GPUClientParseResult {
        guard let creator = properties["IOUserClientCreator"] as? String,
              let parsed = parseCreator(creator) else {
            return .noCreator
        }

        let totalTime: UInt64
        let queueCount: Int
        if let directTime = numberValue(properties["accumulatedGPUTime"]) {
            // Some macOS versions expose one cumulative value directly on the
            // client node instead of per-queue entries in AppUsage.
            totalTime = directTime
            queueCount = 0
        } else {
            guard let usage = properties["AppUsage"] as? [Any], !usage.isEmpty else {
                return .noUsage
            }

            var summedTime: UInt64 = 0
            var countedQueues = 0
            for element in usage {
                guard let entry = element as? [String: Any] else { continue }
                if let value = numberValue(entry["accumulatedGPUTime"]) {
                    summedTime &+= value
                    countedQueues += 1
                }
            }
            guard countedQueues > 0 else { return .noUsage }
            totalTime = summedTime
            queueCount = countedQueues
        }

        let lastSubmittedTime = (properties["AppUsage"] as? [Any])?
            .compactMap { numberValue(($0 as? [String: Any])?["lastSubmittedTime"]) }
            .max()

        let metadata = metadataReader.metadata(for: parsed.pid, fallbackName: parsed.name)
            ?? ProcessMetadata(identity: ProcessIdentity(pid: parsed.pid, startedAt: nil),
                               name: parsed.name, executablePath: nil, responsiblePID: nil)
        return .client(GPUClientCounter(entryID: entryID,
                                         metadata: metadata,
                                         gpuTime: totalTime,
                                         queueCount: queueCount,
                                         lastSubmittedTime: lastSubmittedTime))
    }

    static func parseCreator(_ creator: String) -> (pid: Int32, name: String)? {
        let trimmed = creator.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("pid "),
              let comma = trimmed.firstIndex(of: ",") else { return nil }
        let pidText = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 4)..<comma]
            .trimmingCharacters(in: .whitespaces)
        guard let pid = Int32(pidText) else { return nil }
        let name = trimmed[trimmed.index(after: comma)...].trimmingCharacters(in: .whitespaces)
        return (pid, name)
    }

    private static func numberValue(_ value: Any?) -> UInt64? {
        if let number = value as? NSNumber { return number.uint64Value }
        if let value = value as? UInt64 { return value }
        if let value = value as? Int { return value >= 0 ? UInt64(value) : nil }
        return nil
    }
}

struct TopAppGPUReader: Sendable {
    let isSupported: @Sendable () -> Bool
    let metadataReader: any ProcessMetadataReading

    init(isSupported: @escaping @Sendable () -> Bool = Self.supportsGPUUsageClients,
         metadataReader: any ProcessMetadataReading = SystemProcessMetadataReader()) {
        self.isSupported = isSupported
        self.metadataReader = metadataReader
    }

    static func supportsGPUUsageClients() -> Bool {
        // Whether a driver publishes GPU client counters is a runtime
        // capability, not an architecture guarantee. The read path still
        // returns .unsupported when no accelerator child exposes them.
        return true
    }

    func read() -> Result<[GPUClientCounter], TopAppReadError> {
        guard isSupported() else { return .failure(.unsupported) }
        return readClients()
    }

    private func readClients() -> Result<[GPUClientCounter], TopAppReadError> {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOAccelerator"),
                                           &iterator) == kIOReturnSuccess else {
            return .failure(.malformedOutput)
        }
        defer { IOObjectRelease(iterator) }

        var clients: [GPUClientCounter] = []
        var seenEntryIDs: Set<UInt64> = []
        var sawAccelerator = false
        var sawUsageField = false
        var accelerator = IOIteratorNext(iterator)
        while accelerator != 0 {
            sawAccelerator = true
            let service = accelerator
            defer { IOObjectRelease(service) }
            var children: io_iterator_t = 0
            guard IORegistryEntryCreateIterator(
                accelerator,
                kIOServicePlane,
                IOOptionBits(kIORegistryIterateRecursively),
                &children
            ) == KERN_SUCCESS else {
                return .failure(.malformedOutput)
            }
            defer { IOObjectRelease(children) }

            var child = IOIteratorNext(children)
            while child != 0 {
                var properties: Unmanaged<CFMutableDictionary>?
                var entryID: UInt64 = 0
                if IORegistryEntryGetRegistryEntryID(child, &entryID) == kIOReturnSuccess,
                   IORegistryEntryCreateCFProperties(child, &properties, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                   let dictionary = properties?.takeRetainedValue() as? [String: Any] {
                    if seenEntryIDs.insert(entryID).inserted {
                        switch GPUClientParser.parse(properties: dictionary,
                                                     entryID: entryID,
                                                     metadataReader: metadataReader) {
                        case .client(let client):
                            sawUsageField = true
                            clients.append(client)
                        case .noUsage:
                            if dictionary["AppUsage"] != nil
                                || dictionary["accumulatedGPUTime"] != nil {
                                sawUsageField = true
                            }
                        case .noCreator:
                            break
                        }
                    }
                }
                IOObjectRelease(child)
                child = IOIteratorNext(children)
            }
            guard IOIteratorIsValid(children) != 0 else { return .failure(.malformedOutput) }
            accelerator = IOIteratorNext(iterator)
        }
        guard IOIteratorIsValid(iterator) != 0 else { return .failure(.malformedOutput) }
        guard sawAccelerator else { return .failure(.unsupported) }
        guard sawUsageField else { return .failure(.unsupported) }
        return .success(clients)
    }
}
