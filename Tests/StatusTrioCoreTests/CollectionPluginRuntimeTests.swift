import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class CollectionPluginRuntimeTests: XCTestCase {
    func testFakePluginRegistersDemandsReadsAndStoresSamples() async throws {
        let runtime = CollectionPluginRuntime()
        let plugin = FakeCollectionPlugin()
        try runtime.register(plugin)

        let idle = try await runtime.readIfDemanded(plugin.jobID)
        XCTAssertNil(idle)
        let token = runtime.demands.acquire(plugin.jobID)
        let demanded = try await runtime.readIfDemanded(plugin.jobID)
        let result = try XCTUnwrap(demanded)
        XCTAssertEqual(result.samples.count, 1)
        XCTAssertEqual(runtime.samples[plugin.jobID]?.first?.availability, .available)
        runtime.demands.release(token, for: plugin.jobID)
        let released = try await runtime.readIfDemanded(plugin.jobID)
        XCTAssertNil(released)
    }

    func testDuplicateRegistrationAndUnknownJobAreRejected() async throws {
        let runtime = CollectionPluginRuntime()
        try runtime.register(FakeCollectionPlugin())
        XCTAssertThrowsError(try runtime.register(FakeCollectionPlugin())) { error in
            guard case CollectionPluginRegistrationError.duplicateJob = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        let unknown = CollectionJobID("missing")
        do {
            _ = try await runtime.read(unknown)
            XCTFail("expected unknown job")
        } catch {
            guard case CollectionPluginRegistrationError.unknownJob = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }
}
