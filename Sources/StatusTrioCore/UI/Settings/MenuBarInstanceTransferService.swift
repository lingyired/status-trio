import AppKit
import Foundation

/// Shared file panels and document IO for menu-bar instance transfer.
///
/// Both settings pages move `MenuBarInstance` values through the same
/// `.statustrio-instances.json` document: the Menu Bar Text Layout page handles text
/// instances, the App Icon page handles ring instances. Only *which* instances
/// are exported/imported differs, so the panels, decoding policy and error
/// alerts live here once instead of twice.
@MainActor
enum MenuBarInstanceTransferService {
    /// What reading the chosen files produced. `nil` (not an empty scan) means
    /// the user cancelled the open panel.
    struct ImportScan {
        var instances: [MenuBarInstance] = []
        /// Entries a lenient decode had to skip inside otherwise valid files.
        var unreadableEntries: Int = 0
        var failedFiles: Int = 0
        /// How many files the picker handed over; lets a page tell "every file
        /// failed" apart from "no importable entries in a readable file".
        var fileCount: Int = 0

        var isEmpty: Bool { instances.isEmpty }
    }

    /// Writes one encoded document, asking for a destination first.
    ///
    /// `false` means the user cancelled or the write failed (an alert is shown).
    @discardableResult
    static func exportDocument(
        suggestedName: String,
        store: SettingsStore,
        localization: Localization,
        encode: () throws -> Data
    ) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.applyStatusTrioAppearance(store.statusTrioAppearance)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            let data = try encode()
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            presentError(
                title: localization.string(.menuBarEditorExportFailed),
                error: error,
                store: store
            )
            return false
        }
    }

    /// Opens the picker and decodes every chosen file leniently: a broken file
    /// or a malformed entry never blocks the readable ones.
    static func chooseAndDecode(
        store: SettingsStore
    ) -> ImportScan? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.applyStatusTrioAppearance(store.statusTrioAppearance)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return nil }

        var scan = ImportScan()
        scan.fileCount = panel.urls.count
        for url in panel.urls {
            do {
                let data = try Data(contentsOf: url)
                let result = try MenuBarInstanceTransfer.decodeAllLenient(data)
                scan.instances.append(contentsOf: result.instances)
                scan.unreadableEntries += result.skipped
            } catch {
                scan.failedFiles += 1
            }
        }
        return scan
    }

    /// The failure alert both pages show for a transfer error.
    static func presentError(title: String, error: Error, store: SettingsStore) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.applyingStatusTrioAppearance(store.statusTrioAppearance).runModal()
    }

    /// A short warning used for import problems the page explains itself.
    static func presentWarning(
        title: String,
        message: String,
        store: SettingsStore
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.applyingStatusTrioAppearance(store.statusTrioAppearance).runModal()
    }
}
