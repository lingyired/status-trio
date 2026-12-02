import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class CollectionPluginManifestTests: XCTestCase {
    private func manifest(
        id: String = "com.example.plugin.value",
        jobID: String = "com.example.plugin.value",
        metric: String = "com.example.plugin.value",
        permissions: [String] = ["hardware.read"],
        cadence: CollectionPluginManifest.Job.Cadence? = .init(min: 1, max: 20, default: 2)
    ) -> CollectionPluginManifest {
        CollectionPluginManifest(
            schemaVersion: 1,
            id: id,
            version: "1.0.0",
            minHostVersion: 1,
            jobs: [.init(
                id: jobID,
                metrics: [metric],
                foreground: cadence,
                background: cadence,
                single: nil,
                permissions: nil)],
            permissions: permissions,
            budgets: .init(readsPerMinute: 60))
    }

    func testValidManifestLoadsAndValidates() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("CollectionPluginManifestTests-\(UUID())")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let data = try JSONEncoder().encode(manifest())
        try data.write(to: temp.appendingPathComponent("plugin.json"))
        let loaded = try CollectionPluginManifestLoader.load(from: temp)
        XCTAssertEqual(loaded.first?.id, "com.example.plugin.value")
    }

    func testRejectsUnknownPermissionAndBuiltinNamespace() {
        XCTAssertThrowsError(try CollectionPluginManifestValidator.validate(
            manifest(permissions: ["root"])))
        XCTAssertThrowsError(try CollectionPluginManifestValidator.validate(
            manifest(id: "builtin.plugin.value")))
    }

    func testRejectsUnknownHostVersionAndInvalidCadence() {
        var future = manifest()
        future = CollectionPluginManifest(
            schemaVersion: future.schemaVersion,
            id: future.id,
            version: future.version,
            minHostVersion: 99,
            jobs: future.jobs,
            permissions: future.permissions,
            budgets: future.budgets)
        XCTAssertThrowsError(try CollectionPluginManifestValidator.validate(future))
        XCTAssertThrowsError(try CollectionPluginManifestValidator.validate(
            manifest(cadence: .init(min: 10, max: 2, default: 5))))
    }

    func testExternalPackageRunsReaderAndReturnsSamples() async throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("CollectionExternalPluginTests-\(UUID())")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let packageDir = temp.appendingPathComponent("com.example.plugin")
        try FileManager.default.createDirectory(at: packageDir, withIntermediateDirectories: true)
        let manifestValue = manifest()
        let data = try JSONEncoder().encode(manifestValue)
        try data.write(to: packageDir.appendingPathComponent("plugin.json"))

        let script = """
        #!/bin/sh
        cat >/dev/null
        printf '%s' '{"samples":[{"metricID":"com.example.plugin.value","value":42,"available":true,"quality":"exact"}]}'
        """
        let reader = packageDir.appendingPathComponent("reader")
        try script.write(to: reader, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: reader.path)

        let packages = try CollectionPluginManifestLoader.loadPackages(from: temp)
        let plugin = try XCTUnwrap(packages.first.map(ExternalProcessCollectionPlugin.init))
        let runtime = CollectionPluginRuntime()
        try runtime.register(plugin)
        let jobID = CollectionJobID("com.example.plugin.value")
        _ = runtime.demands.acquire(jobID)
        let result = try await runtime.readIfDemanded(jobID)
        XCTAssertEqual(result?.samples.first?.value, .number(42))
    }

    func testHostIsolatesBadPackageAndLoadsGoodPackage() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CollectionPluginHostTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        func makePackage(id: String, executableName: String) throws -> URL {
            let dir = root.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let value = manifest(id: id, jobID: id + ".job", metric: id + ".metric")
            try JSONEncoder().encode(value).write(to: dir.appendingPathComponent("plugin.json"))
            let script = """
            #!/bin/sh
            cat >/dev/null
            printf '%s' '{"samples":[{"metricID":"\(id).metric","value":1,"available":true}]}'
            """
            let reader = dir.appendingPathComponent(executableName)
            try script.write(to: reader, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: reader.path)
            return dir
        }

        _ = try makePackage(id: "com.example.good", executableName: "reader")
        _ = try makePackage(id: "com.example.bad", executableName: "bad-reader")

        struct RejectingVerifier: CollectionPluginPackageVerifying {
            func verify(_ executableURL: URL) throws {
                if executableURL.lastPathComponent == "bad-reader" {
                    throw CollectionPluginHostError.invalidSignature
                }
            }
        }

        let runtime = CollectionPluginRuntime()
        let host = CollectionPluginHost(
            directory: root,
            runtime: runtime,
            verifier: RejectingVerifier())
        let result = try host.load()
        XCTAssertTrue(result.loadedPluginIDs.contains("com.example.good"))
        XCTAssertEqual(result.failures.keys.sorted(), ["com.example.bad"])
        XCTAssertNotNil(runtime.descriptor(for: CollectionJobID("com.example.good.job")))
        XCTAssertNil(runtime.descriptor(for: CollectionJobID("com.example.bad.job")))
    }

    func testRejectsDuplicateMetrics() {
        let duplicate = CollectionPluginManifest(
            schemaVersion: 1,
            id: "com.example.plugin.a",
            version: "1.0.0",
            minHostVersion: 1,
            jobs: [
                .init(id: "com.example.plugin.a.one", metrics: ["com.example.plugin.m"],
                      foreground: .init(min: 1, max: 20, default: 2),
                      background: nil, single: nil, permissions: nil),
                .init(id: "com.example.plugin.a.two", metrics: ["com.example.plugin.m"],
                      foreground: nil, background: .init(min: 1, max: 20, default: 2),
                      single: nil, permissions: nil)
            ],
            permissions: ["hardware.read"],
            budgets: nil)
        XCTAssertThrowsError(try CollectionPluginManifestValidator.validate(duplicate))
    }

    func testSystemVerifierRejectsUnsignedExecutable() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("plugin-verifier-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let executable = dir.appendingPathComponent("reader")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)

        // `anchor apple generic` must reject ad-hoc/unsigned code; only an
        // Apple-rooted signing identity may pass.
        XCTAssertThrowsError(
            try SystemCollectionPluginPackageVerifier().verify(executable)
        ) { error in
            XCTAssertEqual(error as? CollectionPluginHostError, .invalidSignature)
        }
    }
}
