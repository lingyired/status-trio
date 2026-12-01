import Foundation

struct CollectionPluginManifest: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let supportedHostVersion = 1

    struct Job: Codable, Equatable, Sendable {
        struct Cadence: Codable, Equatable, Sendable {
            let min: Int
            let max: Int
            let `default`: Int
        }

        let id: String
        let metrics: [String]
        let foreground: Cadence?
        let background: Cadence?
        let single: Cadence?
        let permissions: [String]?
    }

    struct Budgets: Codable, Equatable, Sendable {
        let readsPerMinute: Int
    }

    let schemaVersion: Int
    let id: String
    let version: String
    let minHostVersion: Int
    let jobs: [Job]
    let permissions: [String]
    let budgets: Budgets?
}

enum CollectionPluginManifestError: Error, Equatable {
    case unsupportedSchema(Int)
    case unsupportedHostVersion(Int)
    case invalidIdentifier(String)
    case duplicateJob(String)
    case duplicateMetric(String)
    case emptyJobs
    case invalidCadence(String)
    case unknownPermission(String)
    case invalidBudget
}

enum CollectionPluginManifestValidator {
    static let allowedPermissions: Set<String> = ["hardware.read"]

    static func validate(_ manifest: CollectionPluginManifest) throws {
        guard manifest.schemaVersion == CollectionPluginManifest.currentSchemaVersion else {
            throw CollectionPluginManifestError.unsupportedSchema(manifest.schemaVersion)
        }
        guard manifest.minHostVersion <= CollectionPluginManifest.supportedHostVersion else {
            throw CollectionPluginManifestError.unsupportedHostVersion(manifest.minHostVersion)
        }
        guard isNamespaced(manifest.id) else {
            throw CollectionPluginManifestError.invalidIdentifier(manifest.id)
        }
        guard !manifest.jobs.isEmpty else {
            throw CollectionPluginManifestError.emptyJobs
        }
        var jobs = Set<String>()
        var metrics = Set<String>()
        for job in manifest.jobs {
            guard isNamespaced(job.id) else {
                throw CollectionPluginManifestError.invalidIdentifier(job.id)
            }
            guard jobs.insert(job.id).inserted else {
                throw CollectionPluginManifestError.duplicateJob(job.id)
            }
            for metric in job.metrics {
                guard isNamespaced(metric) else {
                    throw CollectionPluginManifestError.invalidIdentifier(metric)
                }
                guard metrics.insert(metric).inserted else {
                    throw CollectionPluginManifestError.duplicateMetric(metric)
                }
            }
            for cadence in [job.foreground, job.background, job.single].compactMap({ $0 }) {
                guard cadence.min > 0, cadence.max >= cadence.min,
                      cadence.default >= cadence.min, cadence.default <= cadence.max else {
                    throw CollectionPluginManifestError.invalidCadence(job.id)
                }
            }
        }
        for permission in manifest.permissions {
            guard allowedPermissions.contains(permission) else {
                throw CollectionPluginManifestError.unknownPermission(permission)
            }
        }
        if let budgets = manifest.budgets, budgets.readsPerMinute <= 0 {
            throw CollectionPluginManifestError.invalidBudget
        }
    }

    private static func isNamespaced(_ value: String) -> Bool {
        value.contains(".") && !value.hasPrefix("builtin.")
    }
}

enum CollectionPluginManifestLoader {
    static func load(from directory: URL) throws -> [CollectionPluginManifest] {
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }
        var manifests: [CollectionPluginManifest] = []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let data = try Data(contentsOf: file)
            let manifest = try JSONDecoder().decode(CollectionPluginManifest.self, from: data)
            try CollectionPluginManifestValidator.validate(manifest)
            manifests.append(manifest)
        }
        return manifests
    }
}

struct ExternalCollectionPluginPackage: Sendable {
    let manifest: CollectionPluginManifest
    let executableURL: URL
}

extension CollectionPluginManifestLoader {
    /// Loads manifest-backed packages from a plugin root. Each direct child
    /// directory is one package with `plugin.json` and `reader`.
    static func loadPackages(from directory: URL) throws -> [ExternalCollectionPluginPackage] {
        let children = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles])
        var packages: [ExternalCollectionPluginPackage] = []
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let values = try child.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory == true else { continue }
            let manifestURL = child.appendingPathComponent("plugin.json")
            guard FileManager.default.fileExists(atPath: manifestURL.path) else { continue }
            let data = try Data(contentsOf: manifestURL)
            let manifest = try JSONDecoder().decode(CollectionPluginManifest.self, from: data)
            try CollectionPluginManifestValidator.validate(manifest)
            packages.append(ExternalCollectionPluginPackage(
                manifest: manifest,
                executableURL: child.appendingPathComponent("reader")))
        }
        return packages
    }
}

struct ExternalProcessCollectionPlugin: CollectionPlugin {
    let package: ExternalCollectionPluginPackage

    var id: String { package.manifest.id }

    var jobs: [CollectionPluginJobDescriptor] {
        package.manifest.jobs.map { job in
            let cadence = job.foreground ?? job.background ?? job.single
            return CollectionPluginJobDescriptor(
                id: CollectionJobID(job.id),
                titleKey: job.id,
                metrics: job.metrics.map { CollectionMetricID($0) },
                minimumIntervalSeconds: cadence?.min ?? 1,
                pluginID: package.manifest.id,
                budgetReadsPerMinute: package.manifest.budgets?.readsPerMinute)
        }
    }

    func reader(for jobID: CollectionJobID) throws -> any CollectionJobReader {
        ExternalProcessCollectionJobReader(
            executableURL: package.executableURL,
            jobID: jobID)
    }
}

private struct ExternalProcessCollectionJobReader: CollectionJobReader {
    let executableURL: URL
    let jobID: CollectionJobID
    /// Hard ceiling for one plugin read. A hung process must not pin the job's
    /// schedule forever: it is terminated (SIGTERM, then SIGKILL) and reported
    /// as an error instead.
    static let readTimeout: TimeInterval = 10
    /// Grace period for SIGTERM before escalating to SIGKILL.
    static let terminateGrace: TimeInterval = 2

    func read(_ request: CollectionReadRequest) async throws -> CollectionReadResult {
        let payload = try JSONEncoder().encode(
            ExternalReadPayload(
                jobID: request.jobID.rawValue,
                metrics: request.metrics.map(\.rawValue).sorted()))

        let process = Process()
        process.executableURL = executableURL
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        // Attach before launch: an instantly-exiting plugin must never lose its
        // termination callback.
        let termination = ExternalProcessTerminationBox()
        process.terminationHandler = { exited in
            termination.recordExit(status: exited.terminationStatus)
        }
        try process.run()

        // Deliver the request and close stdin. A plugin that exits without
        // reading reports its own failure through the exit status; a broken
        // pipe here never surfaces as a crash.
        if process.isRunning {
            do {
                try stdin.fileHandleForWriting.write(contentsOf: payload)
                try stdin.fileHandleForWriting.close()
            } catch {
                // The plugin is already gone; its exit status tells the story.
            }
        }

        // Drain both pipes on dispatch threads so a chatty plugin cannot fill
        // the 64 KB pipe buffer and deadlock against termination. Never block a
        // cooperative-pool thread with `waitUntilExit` or a pipe read.
        async let stdoutData = ExternalProcessCollectionJobReader.drain(
            stdout.fileHandleForReading)
        async let stderrData = ExternalProcessCollectionJobReader.drain(
            stderr.fileHandleForReading)

        let status = try await Self.exitStatus(of: process, box: termination)
        let (outData, errData) = await (stdoutData, stderrData)
        guard status == 0 else {
            throw ExternalPluginError.processFailed(
                String(decoding: errData, as: UTF8.self))
        }
        let response = try JSONDecoder().decode(ExternalReadResponse.self, from: outData)
        let samples = response.samples.map { sample in
            CollectionMetricSample(
                metricID: CollectionMetricID(sample.metricID),
                sampledAt: sample.sampledAt ?? Date(),
                value: sample.value.map { CollectionMetricValue.number($0) },
                availability: sample.available
                    ? .available
                    : .unavailable(reason: sample.reason ?? "unavailable"),
                quality: sample.quality == "estimated" ? .estimated
                    : sample.quality == "partial" ? .partial : .exact)
        }
        return CollectionReadResult(
            jobID: request.jobID,
            samples: samples,
            jobError: response.error)
    }

    /// Reads a pipe to EOF on a global dispatch thread. Blocking a dispatch
    /// worker is fine; blocking a Swift cooperative thread is not.
    private static func drain(_ handle: FileHandle) async -> Data {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: handle.readDataToEndOfFile())
            }
        }
    }

    private enum ExitOutcome {
        case exited(Int32)
        case timedOut
    }

    /// Awaits the termination callback with a timeout. On timeout the process
    /// gets SIGTERM, then SIGKILL once the grace period lapses, so the awaited
    /// continuation always resumes.
    private static func exitStatus(
        of process: Process,
        box: ExternalProcessTerminationBox
    ) async throws -> Int32 {
        try await withThrowingTaskGroup(of: ExitOutcome.self) { group in
            group.addTask {
                .exited(await withCheckedContinuation { continuation in
                    box.attach(continuation)
                })
            }
            // `try?`: cancellation of an already-decided race must not throw out
            // of the group's implicit drain.
            group.addTask {
                _ = try? await Task.sleep(
                    nanoseconds: UInt64(readTimeout * 1_000_000_000))
                return .timedOut
            }
            let outcome = try await group.next() ?? .timedOut
            group.cancelAll()
            switch outcome {
            case .exited(let status):
                return status
            case .timedOut:
                process.terminate()
                let deadline = Date().addingTimeInterval(terminateGrace)
                while process.isRunning, Date() < deadline {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
                throw ExternalPluginError.readTimedOut
            }
        }
    }
}

/// Bridges the Process termination callback to a continuation safely on both
/// orderings: the callback may fire before the waiter attaches (an instantly
/// exiting plugin) or after.
private final class ExternalProcessTerminationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Int32, Never>?
    private var earlyStatus: Int32?
    private var finished = false

    func recordExit(status: Int32) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        if let continuation {
            finished = true
            self.continuation = nil
            continuation.resume(returning: status)
        } else {
            earlyStatus = status
        }
    }

    func attach(_ continuation: CheckedContinuation<Int32, Never>) {
        lock.lock()
        defer { lock.unlock() }
        if let earlyStatus {
            finished = true
            self.earlyStatus = nil
            continuation.resume(returning: earlyStatus)
        } else if finished {
            // A previous waiter already consumed the status; this cannot
            // happen with a single reader, but fail loud rather than hang.
            continuation.resume(returning: -1)
        } else {
            self.continuation = continuation
        }
    }
}

private struct ExternalReadPayload: Codable, Sendable {
    let jobID: String
    let metrics: [String]
}

private struct ExternalReadResponse: Codable, Sendable {
    struct Sample: Codable, Sendable {
        let metricID: String
        let value: Double?
        let sampledAt: Date?
        let quality: String?
        let available: Bool
        let reason: String?

        private enum CodingKeys: String, CodingKey {
            case metricID, value, sampledAt, quality, available, reason
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            metricID = try container.decode(String.self, forKey: .metricID)
            value = try container.decodeIfPresent(Double.self, forKey: .value)
            sampledAt = try container.decodeIfPresent(Date.self, forKey: .sampledAt)
            quality = try container.decodeIfPresent(String.self, forKey: .quality)
            available = try container.decodeIfPresent(Bool.self, forKey: .available) ?? true
            reason = try container.decodeIfPresent(String.self, forKey: .reason)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(metricID, forKey: .metricID)
            try container.encodeIfPresent(value, forKey: .value)
            try container.encodeIfPresent(sampledAt, forKey: .sampledAt)
            try container.encodeIfPresent(quality, forKey: .quality)
            try container.encode(available, forKey: .available)
            try container.encodeIfPresent(reason, forKey: .reason)
        }
    }

    let samples: [Sample]
    let error: String?
}

enum ExternalPluginError: Error, Equatable {
    case processFailed(String)
    case readTimedOut
}
