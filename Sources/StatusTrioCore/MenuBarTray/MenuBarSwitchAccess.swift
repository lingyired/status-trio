import AppKit
import CoreFoundation
import Darwin

/// Local development bundles only. Ask for a specific container through the
/// system picker before resolving any preferences. Never import a whole domain.
@MainActor
final class MenuBarSwitchAccess: MenuBarSwitchStore {
    private let defaults: UserDefaults
    private let bookmarkKey = "menuBarTray.controlCenterAccess.v1"
    private static let domain = "group.com.apple.controlcenter"
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers", isDirectory: true)
        .appendingPathComponent(domain, isDirectory: true)

    static var supported: Bool {
        AppMetadata.isDevelopmentBuild && ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var hasBookmark: Bool { defaults.data(forKey: bookmarkKey) != nil }

    static func matches(_ url: URL) -> Bool {
        url.isFileURL && url.standardizedFileURL.path == folder.standardizedFileURL.path &&
            url.resolvingSymlinksInPath().path == folder.path
    }

    /// Called only by an explicit user action, never on startup or refresh.
    func requestAccess(message: String, prompt: String) throws -> Bool {
        guard Self.supported else { throw MenuBarSwitchError.unavailable }
        let chooser = NSOpenPanel()
        chooser.canChooseDirectories = true
        chooser.canChooseFiles = false
        chooser.canCreateDirectories = false
        chooser.allowsMultipleSelection = false
        chooser.directoryURL = Self.folder.deletingLastPathComponent()
        chooser.nameFieldStringValue = Self.domain
        chooser.message = message
        chooser.prompt = prompt
        guard chooser.runModal() == .OK, let folder = chooser.url else { return false }
        guard Self.matches(folder) else { throw MenuBarSwitchError.access }
        let bookmark = try folder.bookmarkData(options: [.withSecurityScope])
        defaults.set(bookmark, forKey: bookmarkKey)
        do {
            _ = try read()
            return true
        } catch {
            defaults.removeObject(forKey: bookmarkKey)
            throw error
        }
    }

    private func withAccess<T>(_ operation: (Functions, CFString) throws -> T) throws -> T {
        guard Self.supported, let functions = Functions.shared else { throw MenuBarSwitchError.unavailable }
        guard let data = defaults.data(forKey: bookmarkKey) else { throw MenuBarSwitchError.access }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              Self.matches(url) else { throw MenuBarSwitchError.access }
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw MenuBarSwitchError.access }
        if stale { defaults.set(try url.bookmarkData(options: .withSecurityScope), forKey: bookmarkKey) }
        return try operation(functions, url.path as CFString)
    }

    func read() throws -> Data {
        try withAccess { api, path in
            try api.flush(path)
            guard let value = api.copy("trackedApplications" as CFString, Self.domain as CFString,
                                       kCFPreferencesCurrentUser, kCFPreferencesAnyHost, path)?.takeRetainedValue(),
                  let bytes = value as? Data else { throw MenuBarSwitchError.access }
            return bytes
        }
    }

    func write(_ data: Data) throws {
        try withAccess { api, path in
            api.set("trackedApplications" as CFString, data as CFData, Self.domain as CFString,
                    kCFPreferencesCurrentUser, kCFPreferencesAnyHost, path)
            try api.flush(path)
        }
    }

    /// Resolve the container-aware CFPreferences SPI only on demand. The public
    /// suite-name API does not address another group's preferences container.
    @MainActor
    private struct Functions {
        typealias Read = @convention(c) (CFString, CFString, CFString, CFString, CFString) -> Unmanaged<CFPropertyList>?
        typealias Write = @convention(c) (CFString, CFPropertyList, CFString, CFString, CFString, CFString) -> Void
        typealias Sync = @convention(c) (CFString, CFString, CFString, CFString) -> Bool
        let copy: Read
        let set: Write
        let sync: Sync
        static let shared = Functions()

        private init?() {
            // CoreFoundation is already loaded and linked for the process lifetime.
            let scope = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
            guard let read = dlsym(scope, "_CFPreferencesCopyValueWithContainer"),
                  let write = dlsym(scope, "_CFPreferencesSetValueWithContainer"),
                  let flush = dlsym(scope, "_CFPreferencesSynchronizeWithContainer") else { return nil }
            copy = unsafeBitCast(read, to: Read.self)
            set = unsafeBitCast(write, to: Write.self)
            sync = unsafeBitCast(flush, to: Sync.self)
        }

        func flush(_ path: CFString) throws {
            guard sync(MenuBarSwitchAccess.domain as CFString, kCFPreferencesCurrentUser,
                       kCFPreferencesAnyHost, path) else { throw MenuBarSwitchError.access }
        }
    }
}
