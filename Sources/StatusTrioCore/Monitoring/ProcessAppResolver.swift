import Foundation

/// A resolved lookup table for mapping processes onto running applications.
///
/// Building this once per sample avoids re-deriving the same PID and bundle-path
/// dictionaries for every process in a list that can easily hold hundreds of
/// entries; the per-process resolver then only performs lookups.
struct ProcessApplicationIndex {
    private let byPID: [Int32: ProcessApplication]
    private let byCanonicalPath: [String: ProcessApplication]

    init(applications: [ProcessApplication]) {
        var byPID: [Int32: ProcessApplication] = [:]
        var byPath: [String: ProcessApplication] = [:]
        byPID.reserveCapacity(applications.count)
        byPath.reserveCapacity(applications.count)
        for app in applications {
            if byPID[app.pid] == nil {
                byPID[app.pid] = app
            }
            let path = ProcessAppResolver.canonicalPath(app.path)
            if byPath[path] == nil {
                byPath[path] = app
            }
        }
        self.byPID = byPID
        self.byCanonicalPath = byPath
    }

    func resolve(_ metadata: ProcessMetadata,
                 parentMetadata: ((Int32) -> ProcessMetadata?)? = nil) -> ProcessAppResolution {
        if let responsiblePID = metadata.responsiblePID,
           responsiblePID > 0,
           responsiblePID != metadata.identity.pid,
           let app = byPID[responsiblePID] {
            return resolution(for: app)
        }
        if let app = byPID[metadata.identity.pid] {
            return resolution(for: app)
        }
        if let bundlePath = ProcessAppResolver.owningApplicationPath(for: metadata.executablePath) {
            if let app = byCanonicalPath[bundlePath] {
                return resolution(for: app)
            }
            return ProcessAppResolution(
                identity: .application(path: bundlePath),
                name: ProcessAppResolver.applicationName(fromBundlePath: bundlePath),
                applicationPath: bundlePath
            )
        }
        if let parentMetadata {
            var parent = metadata.parentPID
            var seen: Set<Int32> = []
            for _ in 0..<4 {
                guard let pid = parent, pid > 0, seen.insert(pid).inserted,
                      let parentInfo = parentMetadata(pid),
                      parentInfo.identity.startedAt != nil else { break }
                if let app = byPID[pid] {
                    return resolution(for: app)
                }
                if let bundlePath = ProcessAppResolver.owningApplicationPath(for: parentInfo.executablePath),
                   let app = byCanonicalPath[bundlePath] {
                    return resolution(for: app)
                }
                parent = parentInfo.parentPID
            }
        }
        return ProcessAppResolution(identity: .process(metadata.identity),
                                    name: metadata.name,
                                    applicationPath: nil)
    }

    private func resolution(for app: ProcessApplication) -> ProcessAppResolution {
        let path = ProcessAppResolver.canonicalPath(app.path)
        return ProcessAppResolution(identity: .application(path: path),
                                    name: app.name,
                                    applicationPath: path)
    }
}

/// Maps a process onto the application that owns it.
///
/// The order is deliberate: the responsibility PID is the strongest signal for
/// helpers and XPC children; an exact PID match covers the app's own process;
/// the bundle path is a last resort for processes whose owner app is not in the
/// running-application table. A failed lookup never collapses processes into a
/// shared fallback bucket.
enum ProcessAppResolver {
    /// One-shot lookup for callers that only resolve a single process.
    /// Per-process loops should build a `ProcessApplicationIndex` once instead.
    static func resolve(_ metadata: ProcessMetadata,
                        applications: [ProcessApplication],
                        parentMetadata: ((Int32) -> ProcessMetadata?)? = nil) -> ProcessAppResolution {
        ProcessApplicationIndex(applications: applications)
            .resolve(metadata, parentMetadata: parentMetadata)
    }

    /// Standardizes a path lexically without resolving symlinks, so two launch
    /// paths that name the same bundle still compare equal.
    ///
    /// `URL(fileURLWithPath:).standardizedFileURL` asks the file system whether
    /// each path is a directory (an `lstat` per process) and was a measurable
    /// part of the background energy scan. Process and bundle paths are already
    /// absolute, so collapsing `.`/`..`, duplicate separators and a trailing
    /// slash is equivalent for this lookup and much cheaper.
    static func canonicalPath(_ path: String) -> String {
        guard !path.isEmpty else { return path }
        let isAbsolute = path.hasPrefix("/")
        if isAbsolute,
           !path.contains("//"),
           !path.contains("/./"),
           !path.contains("/../"),
           !path.hasSuffix("/."),
           !path.hasSuffix("/..") {
            return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        }
        var components: [Substring] = []
        components.reserveCapacity(8)
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." {
                if !components.isEmpty { components.removeLast() }
                continue
            }
            components.append(component)
        }
        let joined = components.joined(separator: "/")
        return isAbsolute ? "/" + joined : joined
    }

    /// The outermost `.app` bundle containing an executable path. Nested
    /// Helper.app bundles must collapse into the outer app, so the first
    /// `.app/` component wins, not the longest one.
    static func owningApplicationPath(for executablePath: String?) -> String? {
        guard let executablePath, !executablePath.isEmpty else { return nil }
        let lowercased = executablePath.lowercased()
        guard let range = lowercased.range(of: ".app/") else {
            if lowercased.hasSuffix(".app") { return canonicalPath(executablePath) }
            return nil
        }
        let end = lowercased.index(range.lowerBound, offsetBy: 4)
        return canonicalPath(String(executablePath[..<end]))
    }

    static func applicationName(fromBundlePath path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}
