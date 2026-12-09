import AppKit
import Combine
import SwiftUI

/// One segment of the App Icon editor.
///
/// The main icon owns the shared appearance segment; a ring instance starts at
/// its outer arc and has no appearance segment. Both kinds end with the
/// interaction segment, which is the only place an instance's click menu lives.
enum IconEditorSegment: String, CaseIterable, Identifiable, Hashable {
    case appearance
    case ring
    case middle
    case bottom
    case interaction

    var id: Self { self }

    static let mainIconSegments: [IconEditorSegment] = [.appearance, .ring, .middle, .bottom]
    static let instanceSegments: [IconEditorSegment] = [
        .appearance, .ring, .middle, .bottom, .interaction
    ]

    static func segments(forMainIcon isMain: Bool) -> [IconEditorSegment] {
        isMain ? mainIconSegments : instanceSegments
    }

    @MainActor
    func title(_ localization: Localization) -> String {
        switch self {
        case .appearance: return localization.string(.settingsAppIconSegmentAppearance)
        case .ring: return localization.string(.settingsAppIconSegmentArc)
        case .middle: return localization.string(.settingsAppIconSegmentMiddle)
        case .bottom: return localization.string(.settingsAppIconSegmentBottom)
        case .interaction: return localization.string(.settingsAppIconSegmentInteraction)
        }
    }
}

/// Builds the box the three editor leaves observe.
///
/// The main icon keeps the store-backed context. One instance gets a fresh
/// in-memory context whose writes are copied back into that instance only, so
/// an instance edit can never touch the main icon's flat settings.
@MainActor
enum IconInstancesEditorContextFactory {
    static func mainIcon(store: SettingsStore) -> IconEditorContextBox {
        IconEditorContextBox(SettingsIconEditorContext(store: store))
    }

    static func instance(
        _ instance: MenuBarInstance,
        store: SettingsStore
    ) -> IconEditorContextBox {
        let id = instance.id
        let fields = instance.content.ring ?? IconLayerFields(settings: store)
        return IconEditorContextBox(
            InstanceIconEditorContext(initial: fields) { newFields in
                guard var current = store.menuBarInstances.instances.first(where: { $0.id == id }) else {
                    return
                }
                current.content = .ring(newFields)
                store.updateMenuBarInstance(current)
            }
        )
    }
}

/// The App Icon page: the live preview, then a two-column body with the icon
/// list on the left and a segmented editor on the right.
///
/// The list holds the synthesized main-icon row first and every `.ring`
/// instance after it. Text instances keep their own Menu Bar Layout page; this
/// page only edits icons, so their rows never appear here.
struct IconInstancesSectionView: View {
    @ObservedObject var store: SettingsStore
    let statusStore: SystemStatusStore
    @ObservedObject var localization: Localization
    var inputSourceController: InputSourceController? = nil
    @Binding var previewIsDark: Bool
    let onShowIconGuide: () -> Void
    /// Deep links that target one ring instance. The window controller routes a
    /// ring instance here instead of the text-instance page. The id is peeked
    /// first so a text-instance link stays queued for the other page.
    var peekPendingMenuBarInstanceID: () -> UUID? = { nil }
    var consumePendingMenuBarInstance: () -> UUID? = { nil }

    @StateObject private var listModel: IconInstancesListModel
    @StateObject private var mainEditor: IconEditorContextBox
    @State private var instanceEditor: IconEditorContextBox?
    @State private var segment: IconEditorSegment = .appearance
    @State private var hasBatterySlice: Bool?
    @State private var instancePendingDeletion: IconInstanceRowID?
    @State private var renamingRowID: IconInstanceRowID?
    @State private var renameText = ""
    /// The inline name editor in the header; committed on submit so a rename
    /// does not write the store on every keystroke.
    @State private var editorName = ""
    /// The instance the name field currently edits. Captured so a blur that
    /// arrives after the selection moved cannot rename the newly selected row.
    @State private var editorNameInstanceID: UUID?
    @FocusState private var isNameFieldFocused: Bool

    init(
        store: SettingsStore,
        statusStore: SystemStatusStore,
        localization: Localization,
        previewIsDark: Binding<Bool>,
        onShowIconGuide: @escaping () -> Void,
        inputSourceController: InputSourceController? = nil,
        peekPendingMenuBarInstanceID: @escaping () -> UUID? = { nil },
        consumePendingMenuBarInstance: @escaping () -> UUID? = { nil }
    ) {
        self.store = store
        self.statusStore = statusStore
        _localization = ObservedObject(wrappedValue: localization)
        self.inputSourceController = inputSourceController
        self._previewIsDark = previewIsDark
        self.onShowIconGuide = onShowIconGuide
        self.peekPendingMenuBarInstanceID = peekPendingMenuBarInstanceID
        self.consumePendingMenuBarInstance = consumePendingMenuBarInstance
        _listModel = StateObject(wrappedValue: IconInstancesListModel(
            store: store,
            localization: localization
        ))
        _mainEditor = StateObject(wrappedValue: IconInstancesEditorContextFactory.mainIcon(store: store))
    }

    private func L(_ key: LocalizationKey) -> String {
        localization.string(key)
    }

    private var hasBattery: Bool {
        hasBatterySlice ?? statusStore.snapshot.battery.isPresent
    }

    var body: some View {
        GeometryReader { geometry in
            // Same master-detail shape as the Menu Bar Layout page: the list on
            // the left, and the live preview pinned above the editor on the
            // right. The list never disappears at the minimum window width: it
            // gives up width first, leaving the editor a usable column.
            HStack(spacing: 0) {
                listColumn
                    .frame(width: min(252, max(200, geometry.size.width * 0.34)))
                Divider()
                editorColumn
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            applyPendingInstance()
            rebuildEditorForSelection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsSelectSection)) { _ in
            applyPendingInstance()
        }
        .onChange(of: listModel.selection) { _ in rebuildEditorForSelection() }
        .onChange(of: localization.resolvedLanguage) { _ in
            listModel.updateLocalization(localization)
        }
        .onChange(of: store.menuBarInstances) { _ in
            listModel.synchronizeSelection()
            refreshInstanceEditorIfChanged()
        }
        .onReceive(statusStore.$snapshot.map { $0.battery.isPresent }.removeDuplicates()) {
            hasBatterySlice = $0
        }
        .alert(
            L(.settingsAppIconRename),
            isPresented: Binding(
                get: { renamingRowID != nil },
                set: { if !$0 { renamingRowID = nil } }
            )
        ) {
            TextField(L(.menuBarEditorName), text: $renameText)
            Button(L(.commonCancel), role: .cancel) {
                renamingRowID = nil
            }
            Button(L(.commonSave)) {
                if let renamingRowID {
                    listModel.rename(renamingRowID, to: renameText)
                }
                renamingRowID = nil
            }
        } message: {
            Text(L(.settingsAppIconRenameDescription))
        }
        .alert(
            L(.menuBarEditorDelete),
            isPresented: Binding(
                get: { instancePendingDeletion != nil },
                set: { if !$0 { instancePendingDeletion = nil } }
            ),
            presenting: instancePendingDeletion
        ) { id in
            Button(L(.commonCancel), role: .cancel) {
                instancePendingDeletion = nil
            }
            Button(L(.menuBarEditorDelete), role: .destructive) {
                listModel.delete(id)
                instancePendingDeletion = nil
            }
        } message: { id in
            Text(listModel.instance(for: id)?.name ?? "")
        }
    }

    // MARK: - Preview

    /// Every `.ring` row in list order, so the preview strip can draw the whole
    /// menu bar. The card resolves the scenes; the page only says what the rows
    /// are and which one is selected.
    private var previewRingInstances: [IconPreviewInstance] {
        listModel.ringInstances.compactMap { instance in
            guard let fields = instance.content.ring else { return nil }
            return IconPreviewInstance(
                id: instance.id,
                name: instance.name,
                fields: fields,
                isEnabled: instance.isEnabled
            )
        }
    }

    private var selectedPreviewIconID: UUID {
        switch listModel.selection {
        case .main: return IconPreviewItem.mainIconID
        case .instance(let id): return id
        }
    }

    // MARK: - List column

    private var listColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Text(L(.settingsAppIconListTitle))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text("\(listModel.ringInstances.count) / \(IconInstancesListModel.limit)")
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)

                Spacer(minLength: 8)

                Button {
                    listModel.addRingInstance()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderless)
                .disabled(!listModel.canAdd)
                .help(
                    listModel.canAdd
                        ? L(.settingsAppIconAddRing)
                        : localization.format(.settingsAppIconLimit, IconInstancesListModel.limit)
                )
                .accessibilityLabel(L(.settingsAppIconAddRing))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider()

            if listModel.ringInstances.isEmpty {
                Divider()
                Text(L(.settingsAppIconEmpty))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .settingsRowAnchor("appIcon.emptyState")
            }

            if !listModel.canAdd {
                Divider()
                Text(localization.format(.settingsAppIconLimit, IconInstancesListModel.limit))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .settingsRowAnchor("appIcon.limitHint")
            }

            // Same list treatment as the Menu Bar Layout page: a system `List`
            // supplies the row insets and the selected-row colour, so both
            // pages share one look instead of two hand-tuned highlight styles.
            List(selection: selectionBinding) {
                ForEach(listModel.rows) { row in
                    rowView(row)
                        .tag(row.id)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 44)

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Button {
                    importIconInstances()
                } label: {
                    Label(L(.settingsAppIconImportRing), systemImage: "square.and.arrow.down")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.borderless)
                .disabled(!listModel.canAdd)
                .settingsRowAnchor("appIcon.importRings")

                Button {
                    exportIconInstances()
                } label: {
                    Label(
                        L(.settingsAppIconExportRings),
                        systemImage: "square.and.arrow.up.on.square"
                    )
                    .font(.system(size: 11.5))
                }
                .buttonStyle(.borderless)
                .disabled(listModel.ringInstancesForExport.isEmpty)
                .settingsRowAnchor("appIcon.exportRings")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    @ViewBuilder
    private func rowView(_ row: IconInstanceRow) -> some View {
        let base = IconInstanceListRow(
            row: row,
            store: store,
            localization: localization,
            isEnabled: row.instance.map { instance in
                Binding(
                    get: {
                        listModel.instance(for: row.id)?.isEnabled ?? instance.isEnabled
                    },
                    set: { listModel.setEnabled(row.id, $0) }
                )
            }
        ) {
            Menu {
                if row.instance == nil {
                    mainIconMenu()
                } else {
                    instanceMenu(for: row.id)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 18)
            .settingsRowAnchor(
                row.isMain ? "appIcon.row.main.menu" : "appIcon.row.instance.menu"
            )
            .help(L(.settingsAppIconRowMenu))
            .accessibilityIdentifier(
                row.isMain ? "appIcon.row.main.menu" : "appIcon.row.instance.menu"
            )
        }

        // The main-icon row keeps a menu: it cannot be renamed, duplicated into
        // another identity or deleted, but its configuration can be copied into a
        // new ring instance. Attaching an empty `contextMenu` would claim a
        // right-click and show a blank menu, so the menu lives on the button.
        if row.instance != nil {
            base.contextMenu {
                instanceMenu(for: row.id)
            }
        } else {
            base
        }
    }

    @ViewBuilder
    private func mainIconMenu() -> some View {
        Button(L(.menuBarEditorDuplicate)) {
            _ = listModel.addRingInstance()
        }
        .disabled(!listModel.canAdd)
    }

    @ViewBuilder
    private func instanceMenu(for id: IconInstanceRowID) -> some View {
        Button(L(.settingsAppIconRename)) {
            beginRename(id)
        }
        Button(L(.menuBarEditorDuplicate)) {
            listModel.duplicate(id)
        }
        .disabled(!listModel.canAdd)
        Divider()
        Button(L(.menuBarEditorDelete), role: .destructive) {
            instancePendingDeletion = id
        }
    }

    private func beginRename(_ id: IconInstanceRowID) {
        guard let instance = listModel.instance(for: id) else { return }
        renameText = instance.name
        renamingRowID = id
    }

    // MARK: - Import / export

    private func exportIconInstances() {
        let instances = listModel.ringInstancesForExport
        guard !instances.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "Status Trio Icon Instances.statustrio-instances.json"
        panel.applyStatusTrioAppearance(store.statusTrioAppearance)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try MenuBarInstanceTransfer.encodeAll(instances)
            try data.write(to: url, options: .atomic)
        } catch {
            presentTransferError(title: L(.menuBarEditorExportFailed), error: error)
        }
    }

    private func importIconInstances() {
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
        for url in panel.urls {
            do {
                let data = try Data(contentsOf: url)
                let result = try MenuBarInstanceTransfer.decodeAllLenient(data)
                decoded.append(contentsOf: result.instances)
            } catch {
                failures += 1
            }
        }

        // The App Icon page only owns ring instances; a document that also holds
        // text instances still imports the ring ones.
        let outcome = listModel.importRingInstances(decoded)
        if outcome.isEmpty {
            let alert = NSAlert()
            alert.messageText = L(.menuBarEditorImportFailed)
            alert.informativeText = failures == panel.urls.count
                ? L(.menuBarEditorImportInvalidFiles)
                : L(.settingsAppIconImportRingEmpty)
            alert.alertStyle = .warning
            alert.applyingStatusTrioAppearance(store.statusTrioAppearance).runModal()
        }
    }

    private func presentTransferError(title: String, error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.applyingStatusTrioAppearance(store.statusTrioAppearance).runModal()
    }

    // MARK: - Editor column

    private var selectedIsMain: Bool {
        listModel.selection == .main
    }

    private var availableSegments: [IconEditorSegment] {
        IconEditorSegment.segments(forMainIcon: selectedIsMain)
    }

    private var selectedName: String {
        if let instance = listModel.selectedInstance {
            return instance.name.isEmpty ? L(.menuBarEditorUntitled) : instance.name
        }
        return L(.settingsAppIconMainIcon)
    }

    private var selectionBinding: Binding<IconInstanceRowID?> {
        Binding(
            get: { listModel.selection },
            set: { newValue in
                if let newValue, newValue != listModel.selection {
                    commitEditorName()
                    listModel.selection = newValue
                }
            }
        )
    }

    private var editorColumn: some View {
        VStack(spacing: 0) {
            StatusIconPreviewCard(
                store: store,
                statusStore: statusStore,
                inputSourceController: inputSourceController,
                isDarkBackground: $previewIsDark,
                previewRingInstances: previewRingInstances,
                selectedPreviewIconID: selectedPreviewIconID,
                onSelectPreviewIcon: { id in
                    commitEditorName()
                    listModel.selectPreviewIcon(id: id)
                }
            )
            .padding(.horizontal, SettingsMetrics.pageMargin)
            .padding(.top, SettingsMetrics.pageTopMargin)
            .padding(.bottom, SettingsMetrics.groupSpacing)
            .settingsRowAnchor("appIcon.editor.preview")

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text(selectedName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .settingsRowAnchor(editorAnchorID)

                Picker("", selection: $segment) {
                    ForEach(availableSegments) { item in
                        Text(item.title(localization)).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                if !selectedIsMain {
                    sharedAppearanceNotice
                }
            }
            // Fill the column: a narrow header (title + four segments) would
            // otherwise be centred by the enclosing stack, while the instance
            // header looks left aligned only because its shared-appearance
            // notice happens to carry a Spacer.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: SettingsMetrics.groupSpacing) {
                    editorContent
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, SettingsMetrics.groupSpacing)
            }
            // A new row or segment opens at the top. Without a fresh identity
            // the scroll view keeps the previous page's offset, so switching
            // from a long segment lands halfway down the next one.
            .id(editorScrollPosition)
        }
    }

    /// The current identifier of the editor header, for the rendered-layout
    /// tests that need to prove which row the page selected.
    private var editorAnchorID: String {
        switch listModel.selection {
        case .main: return "appIcon.editor.main"
        case .instance(let id): return "appIcon.editor.instance.\(id.uuidString)"
        }
    }

    private var editorScrollPosition: IconEditorScrollPosition {
        IconEditorScrollPosition(selection: listModel.selection, segment: segment)
    }

    private var sharedAppearanceNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
            Text(L(.settingsAppIconSharedAppearanceHint))
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .settingsRowAnchor("appIcon.sharedAppearanceHint")
    }

    @ViewBuilder
    private var editorContent: some View {
        if selectedIsMain {
            editor(for: mainEditor)
        } else if let instanceEditor {
            instanceNameGroup
            editor(for: instanceEditor)
        }
    }

    /// The instance's name, as its own card at the top of the editor — the same
    /// row the Menu Bar Layout editor uses (tag tile, label, rounded field).
    private var instanceNameGroup: some View {
        SettingsGroup {
            SettingsRow("tag", tint: .blue, title: L(.menuBarEditorName)) {
                TextField(
                    L(.menuBarEditorUntitled),
                    text: Binding(
                        get: { editorName },
                        set: { editorName = $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 100, maxWidth: 180)
                .focused($isNameFieldFocused)
                .onSubmit { commitEditorName() }
                .accessibilityLabel(L(.menuBarEditorName))
            }
            .settingsRowAnchor("appIcon.editor.nameRow")
        }
        .onChange(of: isNameFieldFocused) { focused in
            // Commit on blur too, so a typed name is not lost by clicking away.
            if !focused { commitEditorName() }
        }
    }

    private func commitEditorName() {
        guard let id = editorNameInstanceID else { return }
        listModel.rename(.instance(id), to: editorName)
        editorName = selectedName
        editorNameInstanceID = listModel.selectedInstance?.id
    }

    @ViewBuilder
    private func editor(for box: IconEditorContextBox) -> some View {
        switch segment {
        case .appearance:
            IconAppearanceSettingsGroup(
                store: store,
                context: box,
                statusStore: statusStore,
                isMainIcon: selectedIsMain,
                onShowIconGuide: onShowIconGuide,
                previewIsDark: $previewIsDark
            )
        case .ring:
            AppIconRingView(
                store: store,
                context: box,
                statusStore: statusStore,
                bluetoothDevices: statusStore.bluetoothDevices,
                hasBattery: hasBattery,
                showsRingContentTitle: false
            )
        case .middle:
            MiddleIconSettingsGroup(
                store: store,
                context: box,
                statusStore: statusStore,
                showsGroupTitle: false
            )
        case .bottom:
            AppIconBottomIndicatorView(
                store: store,
                context: box,
                statusStore: statusStore,
                previewIsDark: $previewIsDark
            )
        case .interaction:
            if let instance = listModel.selectedInstance {
                // Shared with the text-instance editor. A ring's width comes
                // from its image, so only the activation row applies here. The
                // initializer owns the store write-back; the rendered tests
                // invoke the same closure instead of a parallel store call.
                MenuBarInstanceInteractionGroup(
                    ringInstance: instance,
                    localization: localization,
                    store: store
                )
            }
        }
    }

    // MARK: - Selection

    private func applyPendingInstance() {
        // Only a ring row belongs to this page. Peek first: the text-instance
        // page owns every other link, and taking it here would clear its
        // request before that page appears.
        guard let id = peekPendingMenuBarInstanceID(),
              listModel.instance(for: .instance(id)) != nil else {
            return
        }
        _ = consumePendingMenuBarInstance()
        listModel.selection = .instance(id)
        rebuildEditorForSelection()
    }

    /// Rebuilds the in-memory context whenever the selected row changes. A
    /// fresh box per selection is what keeps an edit from leaking into the
    /// previously edited instance.
    private func rebuildEditorForSelection() {
        editorName = selectedName
        editorNameInstanceID = listModel.selectedInstance?.id
        normalizeSegment()
        if let instance = listModel.selectedInstance {
            instanceEditor = IconInstancesEditorContextFactory.instance(instance, store: store)
        } else {
            instanceEditor = nil
        }
    }

    /// Adopts an external write (import, normalization, a row rename) without
    /// writing it back. An unchanged snapshot is left alone so a checkbox
    /// toggle does not rebuild the editor.
    private func refreshInstanceEditorIfChanged() {
        guard let instance = listModel.selectedInstance,
              let fields = instance.content.ring else {
            instanceEditor = nil
            normalizeSegment()
            return
        }
        if let context = instanceEditor?.context as? InstanceIconEditorContext,
           context.fields == fields {
            if !isNameFieldFocused {
                editorName = selectedName
                editorNameInstanceID = listModel.selectedInstance?.id
            }
            return
        }
        instanceEditor = IconInstancesEditorContextFactory.instance(instance, store: store)
        editorName = selectedName
        editorNameInstanceID = listModel.selectedInstance?.id
        normalizeSegment()
    }

    private func normalizeSegment() {
        let segments = availableSegments
        if !segments.contains(segment) {
            segment = segments.first ?? .appearance
        }
    }
}

/// The identity that resets the editor's scroll offset when the row or segment
/// changes.
private struct IconEditorScrollPosition: Hashable {
    let selection: IconInstanceRowID
    let segment: IconEditorSegment
}
