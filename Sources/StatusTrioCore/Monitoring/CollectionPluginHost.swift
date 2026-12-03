import Foundation
import Security

protocol CollectionPluginPackageVerifying: Sendable {
    func verify(_ executableURL: URL) throws
}

struct SystemCollectionPluginPackageVerifier: CollectionPluginPackageVerifying {
    /// A valid-but-unsigned check is not a boundary: `SecStaticCodeCheckValidity`
    /// with no requirement accepts any intact signature, including ad-hoc.
    /// Plugins must chain to an Apple-issued signing identity (Developer ID
    /// included) before they may run. When external plugin distribution
    /// becomes real, tighten this further by anchoring the distribution
    /// TeamID instead of any Apple-rooted identity.
    static let requirement = "anchor apple generic"

    func verify(_ executableURL: URL) throws {
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(
            executableURL as CFURL,
            [],
            &staticCode)
        guard createStatus == errSecSuccess, let staticCode else {
            throw CollectionPluginHostError.invalidSignature
        }
        var requirement: SecRequirement?
        let requirementStatus = SecRequirementCreateWithString(
            Self.requirement as CFString,
            [],
            &requirement)
        guard requirementStatus == errSecSuccess, let requirement else {
            throw CollectionPluginHostError.invalidSignature
        }
        let status = SecStaticCodeCheckValidity(staticCode, [], requirement)
        guard status == errSecSuccess else {
            throw CollectionPluginHostError.invalidSignature
        }
    }
}

struct AllowAllCollectionPluginPackageVerifier: CollectionPluginPackageVerifying {
    func verify(_ executableURL: URL) throws {}
}

enum CollectionPluginHostError: Error, Equatable {
    case missingExecutable
    case executableNotExecutable
    case missingPermission(String)
    case invalidSignature
}

@MainActor
final class CollectionPluginHost {
    struct Result {
        let loadedPluginIDs: [String]
        let failures: [String: String]
    }

    let directory: URL
    let runtime: CollectionPluginRuntime
    let verifier: any CollectionPluginPackageVerifying
    private(set) var lastResult = Result(loadedPluginIDs: [], failures: [:])

    init(
        directory: URL,
        runtime: CollectionPluginRuntime,
        verifier: any CollectionPluginPackageVerifying = SystemCollectionPluginPackageVerifier()
    ) {
        self.directory = directory
        self.runtime = runtime
        self.verifier = verifier
    }

    @discardableResult
    func load() -> Result {
        var loaded: [String] = []
        var failures: [String: String] = [:]
        let packages: [ExternalCollectionPluginPackage]
        do {
            packages = try CollectionPluginManifestLoader.loadPackages(from: directory)
        } catch {
            lastResult = Result(loadedPluginIDs: [], failures: ["<directory>": String(describing: error)])
            return lastResult
        }

        for package in packages {
            do {
                try validate(package)
                let plugin = ExternalProcessCollectionPlugin(package: package)
                try runtime.register(plugin)
                loaded.append(package.manifest.id)
            } catch {
                failures[package.manifest.id] = String(describing: error)
            }
        }
        let result = Result(loadedPluginIDs: loaded, failures: failures)
        lastResult = result
        return result
    }

    private func validate(_ package: ExternalCollectionPluginPackage) throws {
        guard package.manifest.permissions.contains("hardware.read") else {
            throw CollectionPluginHostError.missingPermission("hardware.read")
        }
        let executable = package.executableURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: executable.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw CollectionPluginHostError.missingExecutable
        }
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CollectionPluginHostError.executableNotExecutable
        }
        try verifier.verify(executable)
    }
}
