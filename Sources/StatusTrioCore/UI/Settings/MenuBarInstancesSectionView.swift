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
    var consumePendingMenuBarInstance: () -> UUID? = { nil }

    @State private var selectedID: UUID?
    @State private var model: MenuBarInstanceEditorModel?
    @State private var instancePendingDeletion: MenuBarInstance?

    private var listModel: MenuBarInstancesListModel { MenuBarInstancesListModel(store: store) }

    private func L(_ key: LocalizationKey) -> String { localization.string(key) }

    var body: some View {
        GeometryReader { geometry in
            Group {
                if geometry.size.width >= 620 {
                    HStack(spacing: 0) {
                        instanceColumn
                            .frame(width: 230)
                        Divider()
                        editorColumn
                    }
                } else {
                    VStack(spacing: 0) {
                        compactInstanceBar
                        Divider()
                        editorColumn
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if let id = consumePendingMenuBarInstance(),
               store.menuBarInstances.instances.contains(where: { $0.id == id }) {
                selectedID = id
            }
            synchronizeSelection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsSelectSection)) { _ in
            if let id = consumePendingMenuBarInstance(),
               store.menuBarInstances.instances.contains(where: { $0.id == id }) {
                selectedID = id
            }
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

                Text("\(listModel.instances.count)")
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
                .help(L(.menuBarEditorNewBlankInstance))
                .accessibilityLabel(L(.menuBarEditorNewBlankInstance))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider()

            List(selection: $selectedID) {
                ForEach(listModel.instances) { instance in
                    instanceRow(instance)
                        .tag(instance.id)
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

    /// Narrow detail columns use a compact instance chooser instead of the
    /// master list, so the editor keeps a usable width at the window minimum.
    private var compactInstanceBar: some View {
        HStack(spacing: 8) {
            if listModel.instances.isEmpty {
                Text(L(.menuBarEditorAddOrSelect))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                Picker("", selection: $selectedID) {
                    ForEach(listModel.instances) { instance in
                        Text(MenuBarInstanceNaming.displayName(
                            for: instance,
                            localization: localization
                        ))
                        .tag(Optional(instance.id))
                    }
                }
                .labelsHidden()
                .frame(width: 180, alignment: .leading)
                .accessibilityLabel(L(.menuBarEditorInstances))
            }

            Button {
                addBlankInstance()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderless)
            .disabled(!listModel.canAdd)
            .help(L(.menuBarEditorNewBlankInstance))
            .accessibilityLabel(L(.menuBarEditorNewBlankInstance))

            Spacer(minLength: 8)

            Menu {
                Button(L(.menuBarEditorImportInstance)) {
                    importInstances()
                }
                .disabled(!listModel.canAdd)

                Button(L(.menuBarEditorExportAllInstances)) {
                    exportAllInstances()
                }
                .disabled(listModel.instances.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(L(.menuMore))
            .help(L(.menuBarEditorInstances))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func instanceRow(_ instance: MenuBarInstance) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(MenuBarInstanceNaming.displayName(for: instance, localization: localization))
                    .font(.system(size: 12.5, weight: .medium))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .help(MenuBarInstanceNaming.displayName(for: instance, localization: localization))

                Text(summary(for: instance))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: Binding(
                get: { instance.isEnabled },
                set: { listModel.setEnabled($0, id: instance.id) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .accessibilityLabel(L(.menuBarEditorShowInMenuBar))

            instanceActions(instance)
        }
        .padding(.vertical, 3)
    }

    private func summary(for instance: MenuBarInstance) -> String {
        switch instance.layoutMode {
        case .singleLine: return L(.menuBarEditorSingleLine)
        case .doubleLine: return L(.menuBarEditorDoubleLine)
        case .doubleLineLargeTop: return L(.menuBarEditorDoubleLineLargeTop)
        case .doubleLineLargeBottom: return L(.menuBarEditorDoubleLineLargeBottom)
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
                listModel.move(from: index, to: index + 1)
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
            alert.runModal()
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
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
            alert.runModal()
            return
        }

        let remaining = max(0, MenuBarInstancesListModel.limit - listModel.instances.count)
        let accepted = Array(decoded.prefix(remaining))
        let skipped = max(0, decoded.count - accepted.count)
        var existingNames = Set(store.menuBarInstances.instances.map {
            MenuBarInstanceNaming.displayName(for: $0, localization: localization)
        })
        var lastImportedID: UUID?
        for var instance in accepted {
            instance.id = UUID()
            instance.presetID = nil
            instance.nameOverride = nil
            instance.name = uniqueImportedName(for: instance.name, existing: &existingNames)
            if let imported = listModel.importInstance(instance) {
                lastImportedID = imported.id
            }
        }
        if let lastImportedID { selectedID = lastImportedID }

        if failures > 0 || skipped > 0 || unreadable > 0 {
            let alert = NSAlert()
            alert.messageText = L(.menuBarEditorImportSummary)
            var detail = String(
                format: L(.menuBarEditorImportSummaryDetail),
                accepted.count,
                failures,
                skipped
            )
            if unreadable > 0 {
                detail += "\n" + String(
                    format: L(.menuBarEditorImportUnreadableEntries),
                    unreadable
                )
            }
            alert.informativeText = detail
            alert.alertStyle = .informational
            alert.runModal()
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
        alert.runModal()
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

    private func synchronizeSelection() {
        if let selectedID, store.menuBarInstances.instances.contains(where: { $0.id == selectedID }) {
            if model == nil { rebuildModel() }
            return
        }
        selectedID = store.menuBarInstances.instances.first?.id
        rebuildModel()
    }

    private func rebuildModel() {
        guard let id = selectedID,
              let instance = store.menuBarInstances.instances.first(where: { $0.id == id })
        else {
            model = nil
            return
        }
        let provider = MenuBarMetricValueProvider(
            localize: { localization.string($0) },
            externalVolumePaths: { store.hardwareSSDExternalVolumePaths },
            systemPower: { statusStore.powerSampling.systemPower },
            inputPower: { statusStore.powerSampling.inputPower },
            batteryPower: { statusStore.powerSampling.batteryPower },
            speedUnitStyle: { store.hardwareSpeedUnitStyle }
        )
        model = MenuBarInstanceEditorModel(
            instance: instance,
            store: store,
            readingsProvider: { metrics in
                provider.readings(
                    for: metrics,
                    hardware: statusStore.hardwareMetrics.observable.snapshot,
                    status: statusStore.snapshot
                )
            }
        )
    }
}
