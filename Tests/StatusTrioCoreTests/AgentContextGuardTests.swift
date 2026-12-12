import Foundation
import XCTest

/// Runs the agent-context guard as part of `swift test`.
///
/// The guard is the mechanical half of the AGENTS.md rules it names; this test
/// keeps `swift test` from going green when the script is deleted, renamed, or
/// stops reporting its clean-run contract. It deliberately fails instead of
/// skipping for the same reason as `ForbiddenPatternGuardTests`: a skip would
/// retire the rules silently.
final class AgentContextGuardTests: XCTestCase {
    private static let cleanOutput = "Agent context checks passed"

    func testAgentContextGuardPasses() throws {
        let result = try runGuard(arguments: [])
        XCTAssertEqual(result.status, 0, "scripts/check-agent-context.sh reported failures:\n\(result.output)")
        XCTAssertTrue(result.output.contains(Self.cleanOutput), "guard exited 0 without its clean-run confirmation:\n\(result.output)")
    }

    func testAgentContextGuardSelfTestPasses() throws {
        let result = try runGuard(arguments: ["--self-test"])
        XCTAssertEqual(result.status, 0, "the guard's self-test failed:\n\(result.output)")
    }

    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func runGuard(arguments: [String]) throws -> (status: Int32, output: String) {
        let script = packageRoot.appendingPathComponent("scripts/check-agent-context.sh")
        guard FileManager.default.isReadableFile(atPath: script.path) else {
            throw GuardUnavailable(expectedPath: script.path)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path] + arguments
        process.currentDirectoryURL = packageRoot
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private struct GuardUnavailable: Error, CustomStringConvertible {
        let expectedPath: String
        var description: String {
            "the agent-context guard script is missing or unreadable: \(expectedPath)"
        }
    }
}
