import AppKit
import Combine
import SwiftUI

/// The App Icon page: the live preview, then a two-column body with the icon
/// list on the left and a segmented editor on the right.
///
/// The list holds the synthesized main-icon row first and every `.ring`
/// instance after it. Text instances keep their own Menu Bar Text Layout page; this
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

    @Environment(\.settingsSearchReveal) private var revealRequest

    @StateObject private var listModel: IconInstancesListModel
    @StateObject private var mainEditor: IconEditorContextBox
    @State private var instanceEditor: IconEditorContextBox?
    @State private var segment: IconEditorSegment = .appearance
    /// The concrete row a sidebar-search result wants to scroll to. Kept
    /// separate from `segment` because switching to the main icon's ring page
    /// recreates the editor's scroll view before it can scroll.
    @State private var pendingRevealScroll: IconRevealScroll?
    /// The last search token applied here, so a deep link that mounts the page
    /// cannot replay a stale search target over the linked instance.
    @State private var appliedRevealToken = 0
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
            // Same master-detail shape as the Menu Bar Text Layout page: the list on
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
            let consumedInstance = applyPendingInstance()
            rebuildEditorForSelection()
            if !consumedInstance {
                applyRevealIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsSelectSection)) { _ in
            let consumedInstance = applyPendingInstance()
            if !consumedInstance {
                applyRevealIfNeeded()
            }
        }
        .onChange(of: revealRequest) { request in
            applyReveal(request)
        }
        .onChange(of: listModel.selection) { _ in rebuildEditorForSelection() }
        .onChange(of: localization.resolvedLanguage) { _ in
            listModel.updateLocalization(localization)
            // Built-in ring names follow the interface language. Keep the
            // name field in step with the row label so focusing and leaving it
            // cannot pin the previous language's text as a custom override.
            refreshInstanceEditorIfChanged()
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
            Text(listModel.instance(for: id).map {
                MenuBarInstanceNaming.displayName(
                    for: $0, localization: localization
                )
            } ?? "")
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
                name: MenuBarInstanceNaming.displayName(
                    for: instance, localization: localization
                ),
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

            // Same list treatment as the Menu Bar Text Layout page: a system `List`
            // supplies the row insets and the selected-row colour, so both
            // pages share one look instead of two hand-tuned highlight styles.
            List(selection: selectionBinding) {
                ForEach(listModel.rows) { row in
                    rowView(row)
                        // The main icon owns the primary status item, so only
                        // the ring rows below it are draggable.
                        .moveDisabled(row.isMain)
                        .tag(row.id)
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
        // Keyboard and pointer fallback for the drag above, with the same
        // wording and the same `onMove` coordinates as the Menu Bar Text Layout page.
        let rowIndex = listModel.rows.firstIndex { $0.id == id } ?? 0
        Button(L(.menuBarEditorMoveUp)) {
            listModel.move(from: rowIndex, to: rowIndex - 1)
        }
        .disabled(rowIndex <= 1)
        Button(L(.menuBarEditorMoveDown)) {
            // One step down is past the following row, i.e. `index + 2`.
            listModel.move(from: rowIndex, to: rowIndex + 2)
        }
        .disabled(rowIndex >= listModel.rows.count - 1)
        Divider()
        if let instance = listModel.instance(for: id), instance.isBuiltInPreset {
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
                instancePendingDeletion = id
            }
        }
    }

    private func beginRename(_ id: IconInstanceRowID) {
        guard let instance = listModel.instance(for: id) else { return }
        renameText = MenuBarInstanceNaming.displayName(
            for: instance, localization: localization
        )
        renamingRowID = id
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
        _ = listModel.restorePreset(id: .instance(instance.id))
    }

    private func restoreDefaultName(_ instance: MenuBarInstance) {
        _ = listModel.restoreDefaultName(id: .instance(instance.id))
    }

    // MARK: - Import / export

    private func exportIconInstances() {
        let instances = listModel.ringInstancesForExport
        guard !instances.isEmpty else { return }
        MenuBarInstanceTransferService.exportDocument(
            suggestedName: "Status Trio Icon Instances.statustrio-instances.json",
            store: store,
            localization: localization
        ) {
            try MenuBarInstanceTransfer.encodeAll(instances)
        }
    }

    private func importIconInstances() {
        guard listModel.canAdd else {
            MenuBarInstanceTransferService.presentWarning(
                title: L(.menuBarEditorImportFailed),
                message: L(.menuBarEditorInstanceLimit),
                store: store
            )
            return
        }
        guard let scan = MenuBarInstanceTransferService.chooseAndDecode(store: store) else {
            return
        }

        // The App Icon page only owns ring instances; a document that also holds
        // text instances still imports the ring ones.
        let outcome = listModel.importRingInstances(scan.instances)
        if outcome.isEmpty {
            MenuBarInstanceTransferService.presentWarning(
                title: L(.menuBarEditorImportFailed),
                message: scan.failedFiles == scan.fileCount && scan.fileCount > 0
                    ? L(.menuBarEditorImportInvalidFiles)
                    : L(.settingsAppIconImportRingEmpty),
                store: store
            )
        }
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
            return MenuBarInstanceNaming.displayName(
                for: instance, localization: localization
            )
        }
        return L(.settingsAppIconMainIcon)
    }

    private var selectionBinding: Binding<IconInstanceRowID?> {
        Binding(
            get: { listModel.selection },
            set: { newValue in
                if let newValue, newValue != listModel.selection {
                    commitEditorName()
                    pendingRevealScroll = nil
                    listModel.selection = newValue
                }
            }
        )
    }

    private var segmentBinding: Binding<IconEditorSegment> {
        Binding(
            get: { segment },
            set: { newValue in
                guard newValue != segment else { return }
                pendingRevealScroll = nil
                segment = newValue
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
                    pendingRevealScroll = nil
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

                Picker("", selection: segmentBinding) {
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

            ScrollViewReader { proxy in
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
                .onAppear { revealScroll(proxy) }
                .onChange(of: pendingRevealScroll) { _ in revealScroll(proxy) }
            }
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

    /// Maps a sidebar-search reveal to this page's editor. Plain entries switch
    /// to the named segment; main-icon-only entries commit any pending name
    /// edit first, select the main icon and its segment, and then target the
    /// concrete control (or the source selector that hides it).
    private func applyRevealIfNeeded() {
        applyReveal(revealRequest)
    }

    private func applyReveal(_ request: SettingsSearchRevealRequest) {
        let token = request.token
        guard token != 0, token != appliedRevealToken else { return }
        guard let target = request.target,
              target.hasPrefix("appIcon.segment.") else {
            appliedRevealToken = token
            return
        }
        let name = String(target.dropFirst("appIcon.segment.".count))
        guard let requestedSegment = IconEditorSegment(rawValue: name) else {
            appliedRevealToken = token
            return
        }

        if let mainIcon = request.mainIcon, mainIcon.segment == name {
            guard IconEditorSegment.mainIconSegments.contains(requestedSegment) else {
                return
            }
            // Commit before the selection changes so a rename still targets the
            // instance whose name field was being edited.
            commitEditorName()
            appliedRevealToken = token
            if listModel.selection != .main {
                listModel.selection = .main
            }
            if segment != requestedSegment {
                segment = requestedSegment
            }
            pendingRevealScroll = IconRevealScroll(
                anchor: mainIcon.resolvedAnchor(for: store.outerRingContent),
                token: token
            )
            return
        }

        appliedRevealToken = token
        guard availableSegments.contains(requestedSegment),
              requestedSegment != segment else { return }
        segment = requestedSegment
    }

    /// Scrolls after the row/segment switch has installed the new scroll view.
    private func revealScroll(_ proxy: ScrollViewProxy) {
        guard let pendingRevealScroll else { return }
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(pendingRevealScroll.anchor, anchor: .top)
            }
        }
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
    /// row the Menu Bar Text Layout editor uses (tag tile, label, rounded field).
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

            if let instance = listModel.selectedInstance {
                SettingsDivider()
                MenuBarInstanceGroupPicker(
                    store: store,
                    instanceID: instance.id,
                    localization: localization
                )
            }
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

    @discardableResult
    private func applyPendingInstance() -> Bool {
        // Only a ring row belongs to this page. Peek first: the text-instance
        // page owns every other link, and taking it here would clear its
        // request before that page appears.
        guard let id = peekPendingMenuBarInstanceID(),
              listModel.instance(for: .instance(id)) != nil else {
            return false
        }
        _ = consumePendingMenuBarInstance()
        listModel.selection = .instance(id)
        rebuildEditorForSelection()
        return true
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

/// One pending sidebar-search scroll. The token keeps repeated selections of
/// the same result distinct for `.onChange`.
private struct IconRevealScroll: Equatable {
    let anchor: String
    let token: Int
}
