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

    func register(_ plugin: any CollectionPlugin) throws {
        for job in plugin.jobs {
            guard entries[job.id] == nil else {
                throw CollectionPluginRegistrationError.duplicateJob(job.id)
            }
            let reader = try plugin.reader(for: job.id)
            entries[job.id] = Entry(descriptor: job, reader: reader)
        }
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
