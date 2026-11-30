import Foundation

enum CollectionMetricValue: Equatable, Sendable {
    case number(Double)
    case integer(Int)
    case bytes(UInt64)
    case text(String)
}

enum CollectionMetricAvailability: Equatable, Sendable {
    case available
    case unavailable(reason: String)
}

enum CollectionMetricQuality: Equatable, Sendable {
    case exact
    case estimated
    case partial
}

struct CollectionMetricSample: Equatable, Sendable {
    let metricID: CollectionMetricID
    let sampledAt: Date
    let value: CollectionMetricValue?
    let availability: CollectionMetricAvailability
    let quality: CollectionMetricQuality
}

struct CollectionReadRequest: Sendable {
    let jobID: CollectionJobID
    let metrics: Set<CollectionMetricID>
    let requestedAt: Date
}

struct CollectionReadResult: Sendable {
    let jobID: CollectionJobID
    let samples: [CollectionMetricSample]
    let jobError: String?
}

protocol CollectionJobReader: Sendable {
    func read(_ request: CollectionReadRequest) async throws -> CollectionReadResult
}

struct CollectionPluginJobDescriptor: Identifiable, Sendable {
    let id: CollectionJobID
    let titleKey: String
    let metrics: [CollectionMetricID]
    let minimumIntervalSeconds: Int
    var pluginID: String? = nil
    var budgetReadsPerMinute: Int? = nil
}

protocol CollectionPlugin: Sendable {
    var id: String { get }
    var jobs: [CollectionPluginJobDescriptor] { get }
    func reader(for jobID: CollectionJobID) throws -> any CollectionJobReader
}

enum CollectionPluginRegistrationError: Error, Equatable {
    case duplicateJob(CollectionJobID)
    case unknownJob(CollectionJobID)
    case missingReader(CollectionJobID)
}

@MainActor
final class CollectionPluginRuntime {
    private struct Entry {
        let descriptor: CollectionPluginJobDescriptor
        let reader: any CollectionJobReader
    }

    private var entries: [CollectionJobID: Entry] = [:]
    private(set) var samples: [CollectionJobID: [CollectionMetricSample]] = [:]
    private(set) var lastError: [CollectionJobID: String] = [:]
    let demands = CollectionPluginDemandRegistry()

    var registeredJobIDs: [CollectionJobID] { Array(entries.keys).sorted { $0.rawValue < $1.rawValue } }

    func descriptor(for jobID: CollectionJobID) -> CollectionPluginJobDescriptor? {
        entries[jobID]?.descriptor
    }

    func register(_ plugin: any CollectionPlugin) throws {
        var staged: [CollectionJobID: Entry] = [:]
        for job in plugin.jobs {
            guard entries[job.id] == nil, staged[job.id] == nil else {
                throw CollectionPluginRegistrationError.duplicateJob(job.id)
            }
            let reader = try plugin.reader(for: job.id)
            staged[job.id] = Entry(descriptor: job, reader: reader)
        }
        entries.merge(staged) { current, _ in current }
    }

    func readIfDemanded(_ jobID: CollectionJobID, now: Date = Date()) async throws -> CollectionReadResult? {
        guard demands.hasDemand(for: jobID) else { return nil }
        return try await read(jobID, now: now)
    }

    func read(_ jobID: CollectionJobID, now: Date = Date()) async throws -> CollectionReadResult {
        guard let entry = entries[jobID] else {
            throw CollectionPluginRegistrationError.unknownJob(jobID)
        }
        let request = CollectionReadRequest(
            jobID: jobID,
            metrics: Set(entry.descriptor.metrics),
            requestedAt: now)
        do {
            let result = try await entry.reader.read(request)
            samples[jobID] = result.samples
            lastError[jobID] = result.jobError
            return result
        } catch {
            lastError[jobID] = String(describing: error)
            throw error
        }
    }
}

struct FakeCollectionPlugin: CollectionPlugin {
    let id = "builtin.test.fake"
    let jobID = CollectionJobID("builtin.test.fake.value")
    let metricID = CollectionMetricID("builtin.test.fake.value")

    var jobs: [CollectionPluginJobDescriptor] {
        [CollectionPluginJobDescriptor(
            id: jobID,
            titleKey: "fake",
            metrics: [metricID],
            minimumIntervalSeconds: 1)]
    }

    func reader(for jobID: CollectionJobID) throws -> any CollectionJobReader {
        guard jobID == self.jobID else {
            throw CollectionPluginRegistrationError.unknownJob(jobID)
        }
        return FakeCollectionJobReader(jobID: jobID, metricID: metricID)
    }
}

private struct FakeCollectionJobReader: CollectionJobReader {
    let jobID: CollectionJobID
    let metricID: CollectionMetricID

    func read(_ request: CollectionReadRequest) async throws -> CollectionReadResult {
        let sample = CollectionMetricSample(
            metricID: metricID,
            sampledAt: request.requestedAt,
            value: .number(42),
            availability: .available,
            quality: .exact)
        return CollectionReadResult(jobID: jobID, samples: [sample], jobError: nil)
    }
}

struct CollectionPluginDemandToken: Hashable, Sendable {
    let rawValue: UUID
}

@MainActor
final class CollectionPluginDemandRegistry {
    private var tokens: [CollectionJobID: Set<CollectionPluginDemandToken>] = [:]

    func acquire(_ jobID: CollectionJobID) -> CollectionPluginDemandToken {
        let token = CollectionPluginDemandToken(rawValue: UUID())
        tokens[jobID, default: []].insert(token)
        return token
    }

    func release(_ token: CollectionPluginDemandToken, for jobID: CollectionJobID) {
        tokens[jobID]?.remove(token)
        if tokens[jobID]?.isEmpty == true { tokens[jobID] = nil }
    }

    func hasDemand(for jobID: CollectionJobID) -> Bool {
        tokens[jobID]?.isEmpty == false
    }
}


@MainActor
final class CollectionPluginScheduler {
    let runtime: CollectionPluginRuntime
    private var lastRead: [CollectionJobID: Date] = [:]
    private var readHistory: [CollectionJobID: [Date]] = [:]

    init(runtime: CollectionPluginRuntime) {
        self.runtime = runtime
    }

    /// One deterministic host tick. Production can call this from the shared
    /// scheduler; tests call it with an explicit clock.
    @discardableResult
    func tick(now: Date = Date()) async -> [CollectionJobID] {
        var read: [CollectionJobID] = []
        for jobID in runtime.registeredJobIDs {
            guard runtime.demands.hasDemand(for: jobID),
                  let descriptor = runtime.descriptor(for: jobID)
            else { continue }
            if let last = lastRead[jobID],
               now.timeIntervalSince(last) < Double(descriptor.minimumIntervalSeconds) {
                continue
            }
            if let budget = descriptor.budgetReadsPerMinute {
                let recent = (readHistory[jobID] ?? []).filter {
                    now.timeIntervalSince($0) < 60
                }
                readHistory[jobID] = recent
                if recent.count >= budget { continue }
            }
            do {
                _ = try await runtime.read(jobID, now: now)
                lastRead[jobID] = now
                readHistory[jobID, default: []].append(now)
                read.append(jobID)
            } catch {
                lastRead[jobID] = now
            }
        }
        return read
    }
}
