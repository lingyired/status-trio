import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Two-column editor for the app's own menu-bar items.
///
/// The left column is the instance list; the right column is the selected
/// instance's editor. The element library lives inside the editor, under the
/// menu-bar strip, so the whole page fits the Settings window without a third
/// column.
struct MenuBarInstancesSectionView: View {
    @ObservedObject var store: SettingsStore
    /// A plain reference. The row previews observe the store themselves, so
    /// unrelated status publishes must not rebuild the editor page.
    let statusStore: SystemStatusStore
    let localization: Localization
    @Binding var previewIsDark: Bool
    /// Returns the queued instance without clearing it. Only this page's text
    /// rows may consume it; a ring link belongs to the App Icon page.
    var peekPendingMenuBarInstanceID: () -> UUID? = { nil }
    var consumePendingMenuBarInstance: () -> UUID? = { nil }

    @State private var selectedID: UUID?
    @State private var model: MenuBarInstanceEditorModel?
    @State private var instancePendingDeletion: MenuBarInstance?

    private var listModel: MenuBarInstancesListModel { MenuBarInstancesListModel(store: store) }

    private func L(_ key: LocalizationKey) -> String { localization.string(key) }

    var body: some View {
        GeometryReader { geometry in
            // The instance list is never hidden. When a window is narrower
            // than the usual detail column, the list gives up width first and
            // the editor keeps a usable minimum instead of replacing the list
            // with a chooser.
            HStack(spacing: 0) {
                instanceColumn
                    .frame(width: min(252, max(200, geometry.size.width * 0.34)))
                Divider()
                editorColumn
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            applyPendingInstance()
            synchronizeSelection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsSelectSection)) { _ in
            applyPendingInstance()
        }
        .onChange(of: store.menuBarInstances) { _ in synchronizeSelection() }
        .onChange(of: selectedID) { _ in rebuildModel() }
        .alert(
            L(.menuBarEditorDelete),
            isPresented: Binding(
                get: { instancePendingDeletion != nil },
                set: { if !$0 { instancePendingDeletion = nil } }
            ),
            presenting: instancePendingDeletion
        ) { instance in
            Button(L(.commonCancel), role: .cancel) {
                instancePendingDeletion = nil
            }
            Button(L(.menuBarEditorDelete), role: .destructive) {
                listModel.delete(id: instance.id)
                instancePendingDeletion = nil
            }
        } message: { instance in
            Text(MenuBarInstanceNaming.displayName(for: instance, localization: localization))
        }
    }

    // MARK: - Left column

    private var instanceColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Text(L(.menuBarEditorInstances))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                // The ceiling is shared by every instance kind, including the
                // ring rows this page hides, so the header and `canAdd` use the
                // same total instead of the visible text-only count.
                Text("\(listModel.totalCount) / \(MenuBarInstancesListModel.limit)")
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)

                Spacer(minLength: 8)

                Button {
                    addBlankInstance()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderless)
                .disabled(!listModel.canAdd)
                .help(
                    listModel.canAdd
                        ? L(.menuBarEditorNewBlankInstance)
                        : L(.menuBarEditorInstanceLimit)
                )
                .accessibilityLabel(L(.menuBarEditorNewBlankInstance))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            if !listModel.canAdd {
                Divider()
                Text(L(.menuBarEditorInstanceLimit))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .settingsRowAnchor("menuBarInstances.limitHint")
            }

            Divider()

            List(selection: $selectedID) {
                ForEach(listModel.instances) { instance in
                    instanceRow(instance)
                        .tag(instance.id)
                        .listRowInsets(
                            EdgeInsets(
                                top: 0,
                                leading: SettingsMetrics.listRowInsetH,
                                bottom: 0,
                                trailing: SettingsMetrics.listRowInsetH
                            )
                        )
                }
                .onMove { offsets, destination in
                    guard let source = offsets.first else { return }
                    listModel.move(from: source, to: destination)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 44)

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Button {
                    importInstances()
                } label: {
                    Label(L(.menuBarEditorImportInstance), systemImage: "square.and.arrow.down")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.borderless)
                .disabled(!listModel.canAdd)

                Button {
                    exportAllInstances()
                } label: {
                    Label(L(.menuBarEditorExportAllInstances), systemImage: "square.and.arrow.up.on.square")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.borderless)
                .disabled(listModel.instances.isEmpty)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func instanceRow(_ instance: MenuBarInstance) -> some View {
        MenuBarInstanceRowContent(
            instance: instance,
            store: store,
            localization: localization,
            isEnabled: Binding(
                get: { instance.isEnabled },
                set: { listModel.setEnabled($0, id: instance.id) }
            )
        ) {
            instanceActions(instance)
        }
    }

    private func instanceActions(_ instance: MenuBarInstance) -> some View {
        let index = listModel.instances.firstIndex { $0.id == instance.id } ?? 0
        let lastIndex = listModel.instances.count - 1

        return Menu {
            Button(L(.menuBarEditorDuplicate)) {
                duplicateInstance(instance)
            }
            Button(L(.menuBarEditorExportInstance)) {
                exportInstance(instance)
            }
            Divider()
            Button(L(.menuBarEditorMoveUp)) {
                listModel.move(from: index, to: index - 1)
            }
            .disabled(index == 0)
            Button(L(.menuBarEditorMoveDown)) {
                // `move` takes the `onMove` insertion index in the list before
                // the removal: one step down is past the following row, i.e.
                // `index + 2`, not `index + 1`.
                listModel.move(from: index, to: index + 2)
            }
            .disabled(index >= lastIndex)
            Divider()
            if instance.isBuiltInPreset {
                Button(L(.menuBarEditorRestorePreset)) {
                    restorePreset(instance)
                }
                if instance.nameOverride != nil {
                    Button(L(.menuBarEditorRestoreDefaultName)) {
                        restoreDefaultName(instance)
                    }
                }
            } else {
                Button(L(.menuBarEditorDelete), role: .destructive) {
                    instancePendingDeletion = instance
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L(.menuMore))
        .help(L(.menuMore))
    }

    // MARK: - Right column

    @ViewBuilder
    private var editorColumn: some View {
        if let model {
            SettingsPage(pinnedHeader: {
                MenuBarInstancePreviewCard(
                    model: model,
                    store: store,
                    statusStore: statusStore,
                    hardwareObservable: statusStore.hardwareMetrics.observable,
                    powerSampling: statusStore.powerSampling,
                    isDarkBackground: $previewIsDark,
                    localization: localization
                )
            }) {
                MenuBarInstanceEditorView(model: model, localization: localization)
                    .id(model.instance.id)
                    .settingsRowAnchor("menuBarInstances.editor.\(model.instance.id.uuidString)")
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "menubar.rectangle")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.tertiary)

                Text(L(.menuBarEditorAddOrSelect))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)

                Button(L(.menuBarEditorNewBlankInstance)) {
                    addBlankInstance()
                }
                .controlSize(.small)
                .disabled(!listModel.canAdd)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .settingsRowAnchor("menuBarInstances.editor.empty")
        }
    }

    // MARK: - Mutations

    private func exportInstance(_ instance: MenuBarInstance) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        let base = MenuBarInstanceNaming.displayName(for: instance, localization: localization)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(base).statustrio-instance.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try MenuBarInstanceTransfer.encode(instance)
            try data.write(to: url, options: .atomic)
        } catch {
            presentTransferError(title: L(.menuBarEditorExportFailed), error: error)
        }
    }

    private func exportAllInstances() {
        guard !listModel.instances.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "Status Trio Menu Bar Instances.statustrio-instances.json"
        panel.applyStatusTrioAppearance(store.statusTrioAppearance)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try MenuBarInstanceTransfer.encodeAll(listModel.instances)
            try data.write(to: url, options: .atomic)
        } catch {
            presentTransferError(title: L(.menuBarEditorExportFailed), error: error)
        }
    }

    private func importInstances() {
        guard listModel.canAdd else {
            let alert = NSAlert()
            alert.messageText = L(.menuBarEditorImportFailed)
            alert.informativeText = L(.menuBarEditorInstanceLimit)
            alert.alertStyle = .warning
            alert.applyingStatusTrioAppearance(store.statusTrioAppearance).runModal()
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.applyStatusTrioAppearance(store.statusTrioAppearance)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        var decoded: [MenuBarInstance] = []
        var failures = 0
        var unreadable = 0
        for url in panel.urls {
            do {
                let data = try Data(contentsOf: url)
                let result = try MenuBarInstanceTransfer.decodeAllLenient(data)
                decoded.append(contentsOf: result.instances)
                unreadable += result.skipped
            } catch {
                failures += 1
            }
        }
        if decoded.isEmpty {
            let alert = NSAlert()
            alert.messageText = L(.menuBarEditorImportFailed)
            alert.informativeText = L(.menuBarEditorImportInvalidFiles)
            alert.alertStyle = .warning
            alert.applyingStatusTrioAppearance(store.statusTrioAppearance).runModal()
            return
        }

        // The ceiling is shared with the hidden ring instances, so use the
        // store's full count instead of the text-only rows.
        let remaining = max(
            0,
            MenuBarInstancesListModel.limit - store.menuBarInstances.instances.count
        )
        let accepted = Array(decoded.prefix(remaining))
        let skipped = max(0, decoded.count - accepted.count)
        var existingNames = Set(store.menuBarInstances.instances.map {
            MenuBarInstanceNaming.displayName(for: $0, localization: localization)
        })
        // A ring instance is listed on the App Icon page, not here. Importing
        // one still succeeds, so the summary must say where it went instead of
        // leaving the click with no visible result.
        var lastImportedTextID: UUID?
        var importedRingCount = 0
        for var instance in accepted {
            let isRing = instance.content.isRing
            instance.id = UUID()
            instance.presetID = nil
            instance.nameOverride = nil
            instance.name = uniqueImportedName(for: instance.name, existing: &existingNames)
            if let imported = listModel.importInstance(instance) {
                if isRing {
                    importedRingCount += 1
                } else {
                    lastImportedTextID = imported.id
                }
            }
        }
        if let lastImportedTextID { selectedID = lastImportedTextID }

        if failures > 0 || skipped > 0 || unreadable > 0 || importedRingCount > 0 {
            let alert = NSAlert()
            alert.messageText = L(.menuBarEditorImportSummary)
            var detail = String(
                format: L(.menuBarEditorImportSummaryDetail),
                accepted.count,
                failures,
                skipped
            )
            if importedRingCount > 0 {
                detail += "\n" + String(
                    format: L(.menuBarEditorImportRingHint),
                    importedRingCount
                )
            }
            if unreadable > 0 {
                detail += "\n" + String(
                    format: L(.menuBarEditorImportUnreadableEntries),
                    unreadable
                )
            }
            alert.informativeText = detail
            alert.alertStyle = .informational
            alert.applyingStatusTrioAppearance(store.statusTrioAppearance).runModal()
        }
    }

    private func uniqueImportedName(for rawName: String, existing: inout Set<String>) -> String {
        let base = rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L(.menuBarEditorUntitled)
            : rawName
        if !existing.contains(base) {
            existing.insert(base)
            return base
        }
        let imported = "\(base) \(L(.menuBarEditorImported))"
        if !existing.contains(imported) {
            existing.insert(imported)
            return imported
        }
        var index = 2
        while existing.contains("\(imported) \(index)") {
            index += 1
        }
        let unique = "\(imported) \(index)"
        existing.insert(unique)
        return unique
    }

    private func presentTransferError(title: String, error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.applyingStatusTrioAppearance(store.statusTrioAppearance).runModal()
    }

    private func addBlankInstance() {
        guard listModel.canAdd else { return }
        let blank = MenuBarInstance(
            name: "",
            layoutMode: .doubleLine,
            top: MenuBarLine()
        )
        store.updateMenuBarInstance(blank)
        selectedID = blank.id
    }

    private func duplicateInstance(_ instance: MenuBarInstance) {
        guard listModel.canAdd else { return }
        listModel.duplicate(id: instance.id)
        guard let raw = store.menuBarInstances.instances.last, raw.id != instance.id else { return }

        // The store-level copy starts with the source name; give it a localized
        // duplicate suffix instead.
        var copy = raw
        let base = MenuBarInstanceNaming.displayName(for: instance, localization: localization)
        copy.name = "\(base) (\(L(.menuBarEditorDuplicate)))"
        store.updateMenuBarInstance(copy)
        selectedID = copy.id
    }

    private func restorePreset(_ instance: MenuBarInstance) {
        let alert = NSAlert()
        alert.messageText = L(.menuBarEditorRestorePreset)
        alert.informativeText = L(.menuBarEditorRestorePresetMessage)
        alert.alertStyle = .warning
        alert.addButton(withTitle: L(.menuBarEditorRestorePreset))
        alert.addButton(withTitle: L(.commonCancel))
        alert.applyingStatusTrioAppearance(store.statusTrioAppearance)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let restored = listModel.restorePreset(id: instance.id, localization: localization) else {
            return
        }
        selectedID = restored.id
        rebuildModel()
    }

    private func restoreDefaultName(_ instance: MenuBarInstance) {
        guard let restored = listModel.restoreDefaultName(id: instance.id, localization: localization) else {
            return
        }
        selectedID = restored.id
        rebuildModel()
    }

    // MARK: - Selection

    /// Consumes the queued deep link only when it targets a text row listed
    /// here. A ring link belongs to the App Icon page; taking it here would
    /// clear the request before that page can select the row.
    private func applyPendingInstance() {
        guard let id = peekPendingMenuBarInstanceID(),
              listModel.instances.contains(where: { $0.id == id }) else {
            return
        }
        _ = consumePendingMenuBarInstance()
        selectedID = id
    }

    private func synchronizeSelection() {
        if let selectedID, listModel.instances.contains(where: { $0.id == selectedID }) {
            if model == nil { rebuildModel() }
            return
        }
        selectedID = listModel.instances.first?.id
        rebuildModel()
    }

    private func rebuildModel() {
        guard let id = selectedID,
              let instance = store.menuBarInstances.instances.first(where: { $0.id == id })
        else {
            model = nil
            return
        }
        model = MenuBarInstanceEditorModel(instance: instance, store: store)
    }
}
