import AppKit

/// Brings a ranked row's application to the front.
@MainActor
enum AppActivator {
    /// The running copy behind the row. Nil for process rows and for apps
    /// without a Dock icon, which have no window to bring forward.
    static func target(for row: TopAppRow,
                       running: [NSRunningApplication] = NSWorkspace.shared.runningApplications)
        -> NSRunningApplication? {
        guard case .application(let path) = row.id else { return nil }
        let canonical = canonicalPath(URL(fileURLWithPath: path))
        return running.first { app in
            guard !app.isTerminated, app.activationPolicy == .regular,
                  let url = app.bundleURL else { return false }
            return canonicalPath(url) == canonical
        }
    }

    /// Opens the running copy like a click on its Dock icon, so hidden and
    /// minimized windows return as well.
    @discardableResult
    static func activate(_ row: TopAppRow) -> Bool {
        guard let url = target(for: row)?.bundleURL else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        return true
    }

    /// True when the action being handled came from the second click of a
    /// double click. `clickCount` raises for non-mouse events, so check first.
    static func isDoubleClick(_ event: NSEvent? = NSApp.currentEvent) -> Bool {
        guard let event, event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
        return event.clickCount == 2
    }

    private static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }
}
