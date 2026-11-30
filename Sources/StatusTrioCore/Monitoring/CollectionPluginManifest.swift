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

    func read(_ request: CollectionReadRequest) async throws -> CollectionReadResult {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = executableURL
            let stdin = Pipe()
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = stderr

            let payload = ExternalReadPayload(
                jobID: request.jobID.rawValue,
                metrics: request.metrics.map(\.rawValue).sorted())
            let input = try JSONEncoder().encode(payload)
            try process.run()
            stdin.fileHandleForWriting.write(input)
            try? stdin.fileHandleForWriting.close()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
                throw ExternalPluginError.processFailed(
                    String(decoding: errorData, as: UTF8.self))
            }
            let data = stdout.fileHandleForReading.readDataToEndOfFile()
            let response = try JSONDecoder().decode(ExternalReadResponse.self, from: data)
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
        }.value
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
}
