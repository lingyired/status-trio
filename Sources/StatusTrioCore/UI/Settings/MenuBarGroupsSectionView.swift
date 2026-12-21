import SwiftUI

/// Settings → 菜单栏分组 (issue #454).
///
/// Same two-column skeleton as Menu Bar Text Layout and App Icon: the left column is
/// the instance list, the right column is what the page is about. Only here the
/// right column holds groups instead of one editor, and the instance list is a
/// drag source: dragging a row onto a group merges it into that group.
///
/// The left column deliberately reuses the rows those two pages already ship
/// (`MenuBarInstanceRowContent` and `IconInstanceListRow`) instead of a
/// hand-built row, so an instance looks the same in all three pages.
///
/// A group is a *placement*, not an owner. Members keep their own
/// configuration, click behaviour and enabled state; the group only decides
/// that they share one status item, in what order, and with what gap.
struct MenuBarGroupsSectionView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var statusStore: SystemStatusStore
    let localization: Localization

    @Environment(\.colorScheme) private var colorScheme
    @State private var targetedGroupID: UUID?
    @State private var memberFrames: [String: MemberFrameInfo] = [:]
    @State private var disclosure = MenuBarGroupDisclosure()
    @State private var groupPendingDeletion: MenuBarGroup?
    @State private var renamingGroupID: UUID?
    @State private var renameDraft = ""
    @State private var autoJoinPrompt: MenuBarDefaultGroupAutoJoinPrompt?

    private func L(_ key: LocalizationKey) -> String { localization.string(key) }

    private var groups: [MenuBarGroup] { store.menuBarGroups.groups }
    private var orderedGroups: [MenuBarGroup] { MenuBarGroupUI.orderedGroups(groups) }
    private var customGroups: [MenuBarGroup] { MenuBarGroupUI.customGroups(groups) }
    private var allInstances: [MenuBarInstance] { store.menuBarInstances.instances }

    private var ungroupedInstances: [MenuBarInstance] {
        let grouped = store.menuBarGroups.groupedInstanceIDs
        return allInstances.filter { !grouped.contains($0.id) }
    }

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                instanceColumn
                    .frame(width: min(252, max(200, geometry.size.width * 0.34)))
                Divider()
                groupColumn
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .alert(
            L(.menuBarGroupsDelete),
            isPresented: Binding(
                get: { groupPendingDeletion != nil },
                set: { if !$0 { groupPendingDeletion = nil } }
            ),
            presenting: groupPendingDeletion
        ) { group in
            Button(L(.commonCancel), role: .cancel) {
                groupPendingDeletion = nil
            }
            Button(L(.menuBarGroupsDelete), role: .destructive) {
                disclosure.remove(group.id)
                store.deleteMenuBarGroup(id: group.id)
                groupPendingDeletion = nil
            }
        } message: { _ in
            Text(L(.menuBarGroupsDeleteMessage))
        }
    }

    // MARK: - Left column: instances

    private var instanceColumn: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(L(.menuBarGroupsUngrouped))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("\(ungroupedInstances.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(localization.format(.menuBarGroupsInstances, allInstances.count))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 10.5))
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, SettingsMetrics.rowPaddingV)

            Divider()

            List {
                Section(footer: instanceFooter) {
                    if ungroupedInstances.isEmpty {
                        Text(L(.menuBarGroupsEmpty))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(ungroupedInstances) { instance in
                        MenuBarGroupInstanceRow(instance: instance, store: store, localization: localization) {
                            rowMenu(instance)
                        }
                        .draggable(MenuBarGroupMemberDragPayload.instance(instance.id))
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
        .contentShape(Rectangle())
        .dropDestination(for: MenuBarGroupMemberDragPayload.self) { payloads, _ in
            var changed = false
            for payload in payloads {
                guard MenuBarGroupUI.canDrop(payload.member, into: nil, groups: groups) else {
                    continue
                }
                changed = payload.drop(in: store, groupID: nil) || changed
            }
            return changed
        }
    }

    @ViewBuilder
    private var instanceFooter: some View {
        if ungroupedInstances.count > 0 {
            Text(L(.menuBarGroupsDragHint))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    /// The per-row menu the two instance pages already use, here with the
    /// group actions: a member of a group can be pulled back out, and an
    /// ungrouped instance can join any existing group without dragging.
    private func rowMenu(_ instance: MenuBarInstance) -> some View {
        Menu {
            if let group = store.menuBarGroups.group(containingInstance: instance.id) {
                Button(L(.menuBarGroupsRemove)) {
                    store.removeMenuBarGroupMember(.instance(instance.id))
                }
                Button(displayName(group)) {
                    store.removeMenuBarGroupMember(.instance(instance.id))
                }
                .disabled(true)
            } else {
                Menu(L(.menuBarGroupsAddTo)) {
                    ForEach(orderedGroups) { group in
                        Button(displayName(group)) {
                            store.addMenuBarGroupMember(.instance(instance.id), to: group.id)
                        }
                    }
                    Divider()
                    Button(L(.menuBarGroupsNew)) {
                        if let created = store.addMenuBarGroup() {
                            store.addMenuBarGroupMember(.instance(instance.id), to: created.id)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L(.menuBarGroupsAddTo))
    }

    // MARK: - Right column: groups

    private var groupColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(L(.menuBarGroupsGrouped))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("\(customGroups.count) / \(MenuBarGroupsConfiguration.maximumGroups)")
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 8)
                    Button {
                        addGroup()
                    } label: {
                        Label(L(.menuBarGroupsNew), systemImage: "plus")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.borderless)
                    .disabled(customGroups.count >= MenuBarGroupsConfiguration.maximumGroups)
                    .help(
                        customGroups.count >= MenuBarGroupsConfiguration.maximumGroups
                            ? L(.menuBarGroupsLimit)
                            : L(.menuBarGroupsNew)
                    )
                }

                autoJoinGroup

                if orderedGroups.isEmpty {
                    Text(L(.menuBarGroupsEmptyGroupHint))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(orderedGroups) { group in
                        groupSection(group)
                    }
                }

                Text(L(.menuBarGroupsFootnote))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, SettingsMetrics.pageMargin)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
        .onPreferenceChange(MemberFramesKey.self) { frames in
            memberFrames = frames
        }
    }

    private var autoJoinGroup: some View {
        SettingsGroup {
            SettingsToggleRow(
                symbol: "rectangle.3.group",
                tint: .teal,
                title: L(.menuBarGroupsAutoJoin),
                subtitle: L(.menuBarGroupsAutoJoinHint),
                isOn: autoJoinBinding
            )
            .settingsRowAnchor("menubar.groups.autoJoinToggle")
        }
        .alert(
            autoJoinAlertTitle,
            isPresented: Binding(
                get: { autoJoinPrompt != nil },
                set: { if !$0 { autoJoinPrompt = nil } }
            ),
            presenting: autoJoinPrompt
        ) { prompt in
            Button(L(.commonCancel), role: .cancel) {
                autoJoinPrompt = nil
            }
            switch prompt {
            case .enableFirstTime:
                Button(L(.menuBarGroupsAutoJoinOnlyNew)) {
                    applyAutoJoinChoice(.enableNewOnly, for: prompt)
                }
                Button(L(.menuBarGroupsAutoJoinAddExisting)) {
                    applyAutoJoinChoice(.enableAndAddExisting, for: prompt)
                }
            case .disable:
                Button(L(.menuBarGroupsAutoJoinKeepExisting)) {
                    applyAutoJoinChoice(.disableKeepCurrent, for: prompt)
                }
                Button(L(.menuBarGroupsAutoJoinShowIndependently)) {
                    applyAutoJoinChoice(.disableShowIndependently, for: prompt)
                }
            }
        } message: { prompt in
            Text(autoJoinMessage(for: prompt))
        }
    }

    private var autoJoinBinding: Binding<Bool> {
        Binding(
            get: { store.menuBarGroups.autoJoinDefaultGroup },
            set: { requested in
                let action = MenuBarDefaultGroupAutoJoinUI.action(
                    requestedEnabled: requested,
                    currentEnabled: store.menuBarGroups.autoJoinDefaultGroup,
                    hasPrompted: store.menuBarGroups.hasPromptedForAutoJoin
                )
                switch action {
                case .none:
                    break
                case .prompt(let prompt):
                    autoJoinPrompt = prompt
                case .update(let update):
                    store.setAutoJoinDefaultGroup(
                        update.enabled,
                        applyToExisting: update.applyToExisting
                    )
                }
            }
        )
    }

    private var autoJoinAlertTitle: String {
        switch autoJoinPrompt {
        case .enableFirstTime:
            return L(.menuBarGroupsAutoJoinEnableTitle)
        case .disable:
            return L(.menuBarGroupsAutoJoinDisableTitle)
        case nil:
            return ""
        }
    }

    private func autoJoinMessage(for prompt: MenuBarDefaultGroupAutoJoinPrompt) -> String {
        switch prompt {
        case .enableFirstTime:
            return L(.menuBarGroupsAutoJoinEnableMessage)
        case .disable:
            return L(.menuBarGroupsAutoJoinDisableMessage)
        }
    }

    private func applyAutoJoinChoice(
        _ choice: MenuBarDefaultGroupAutoJoinChoice,
        for prompt: MenuBarDefaultGroupAutoJoinPrompt
    ) {
        guard let update = choice.update(for: prompt) else { return }
        autoJoinPrompt = nil
        store.setAutoJoinDefaultGroup(
            update.enabled,
            applyToExisting: update.applyToExisting
        )
    }

    private func groupSection(_ group: MenuBarGroup) -> some View {
        let expanded = disclosure.isExpanded(group.id, first: orderedGroups.first?.id)
        return SettingsGroup {
            VStack(spacing: 0) {
                groupHeader(group, expanded: expanded)
                    .padding(.horizontal, SettingsMetrics.rowPaddingH)
                    .padding(.vertical, SettingsMetrics.rowPaddingV)
                if MenuBarGroupUI.isDefaultGroup(group) {
                    Divider()
                    SettingsHintRow(text: L(.menuBarGroupsDefaultGroupHint))
                        .settingsRowAnchor("menubar.groups.defaultGroupHint")
                }
                if group.members.isEmpty {
                    emptyMembersRow
                } else {
                    previewRow(group)
                        .padding(.bottom, SettingsMetrics.rowPaddingV)
                }
                if expanded {
                    VStack(spacing: 0) {
                        ForEach(Array(group.members.enumerated()), id: \.element.key) { position, member in
                            if position > 0 { Divider() }
                            memberRow(group: group, member: member, position: position)
                        }
                    }
                    .padding(.horizontal, SettingsMetrics.rowPaddingH)
                    Divider()
                    groupControls(group)
                }
            }
        }
        .contentShape(Rectangle())
        // Native drop locations are local to this card, even after scrolling.
        .coordinateSpace(name: group.id)
        .background(targetedGroupID == group.id ? Color.accentColor.opacity(0.10) : Color.clear)
        .dropDestination(for: MenuBarGroupMemberDragPayload.self) { payloads, location in
            let target = MemberFrameInfo.destination(at: location, in: group, frames: memberFrames.values)
            var changed = false
            for payload in payloads {
                guard MenuBarGroupUI.canDrop(payload.member, into: group.id, groups: groups) else {
                    continue
                }
                changed = payload.drop(in: store, groupID: group.id, row: target) || changed
            }
            if changed { disclosure.setExpanded(true, for: group.id) }
            return changed
        } isTargeted: { targeted in
            if targeted {
                targetedGroupID = group.id
            } else if targetedGroupID == group.id {
                targetedGroupID = nil
            }
        }
    }

    private func groupHeader(_ group: MenuBarGroup, expanded: Bool) -> some View {
        HStack(spacing: 8) {
            if renamingGroupID == group.id {
                TextField(
                    L(.menuBarGroupsName),
                    text: $renameDraft
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))
                .frame(maxWidth: 220)
                .onSubmit { commitRename(group) }
                .onExitCommand { renamingGroupID = nil }
                Spacer(minLength: 0)
            } else {
                Button {
                    disclosure.setExpanded(!expanded, for: group.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 20)
                        Text(displayName(group))
                            .font(.system(size: 13, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text("\(group.members.count)")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(Text(L(expanded ? .commonExpanded : .commonCollapsed)))
                .help(L(expanded ? .commonCollapse : .commonExpand))
            }

            if MenuBarGroupUI.canDisable(group) {
                Toggle(
                    L(.menuBarGroupsEnabled),
                    isOn: Binding(
                        get: { group.isEnabled },
                        set: { newValue in
                            var updated = group
                            updated.isEnabled = newValue
                            store.updateMenuBarGroup(updated)
                        }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }

            Menu {
                Button(L(.menuBarGroupsRename)) {
                    renameDraft = group.name
                    renamingGroupID = group.id
                }
                if MenuBarGroupUI.canDelete(group) {
                    Button(L(.menuBarGroupsDelete), role: .destructive) {
                        groupPendingDeletion = group
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    /// The group's own menu-bar strip: just the members in their configured
    /// order and spacing. No system icon, no clock — those belong to a full bar
    /// preview, and repeating them here made the group look like a second menu
    /// bar rather than one item inside it.
    private func previewRow(_ group: MenuBarGroup) -> some View {
        ZStack {
            MenuBarPreviewBackdrop(isDarkBackground: colorScheme == .dark, cornerRadius: 8)
            ViewThatFits(in: .horizontal) {
                groupStrip(group).fixedSize()
                ScrollView(.horizontal, showsIndicators: false) {
                    groupStrip(group).fixedSize()
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 40)
        .opacity(group.isEnabled ? 1 : 0.5)
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
    }

    private func groupStrip(_ group: MenuBarGroup) -> some View {
        // A disabled member draws nothing in the menu bar, so it draws nothing
        // here either; the gap is the real point spacing between what is left.
        let visible = group.members.filter { member in
            guard let instance = instance(for: member) else { return true }
            return instance.isEnabled && instance.hasVisibleContent
        }
        return HStack(spacing: CGFloat(group.gap)) {
            ForEach(visible, id: \.key) { member in
                GroupPreviewMember(member: member, instance: instance(for: member), store: store)
            }
        }
    }

    private var emptyMembersRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.right")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
            Text(L(.menuBarGroupsDragIntoGroup))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, 12)
    }

    private func memberRow(
        group: MenuBarGroup, member: MenuBarGroupMember, position: Int
    ) -> some View {
        let instance = instance(for: member)
        let name = memberName(member)
        let canRemove = MenuBarGroupUI.canRemove(member, from: group)
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 24)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
            if member == .mainIcon || instance != nil {
                MenuBarGroupInstanceRow(
                    instance: instance, store: store, localization: localization, wrapsName: true
                ) {
                    if canRemove {
                        Button {
                            store.removeMenuBarGroupMember(member)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(L(.menuBarGroupsRemove) + " " + name))
                        .help(L(.menuBarGroupsRemove))
                    }
                }
                .contentShape(Rectangle())
            }
        }
        .contentShape(Rectangle())
        .draggable(MenuBarGroupMemberDragPayload(member: member))
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: MemberFramesKey.self,
                    value: [member.key: MemberFrameInfo(
                        groupID: group.id, member: member,
                        rect: proxy.frame(in: .named(group.id))
                    )]
                )
            }
        }
        .contextMenu {
            Button(L(.menuBarGroupsMoveUp)) {
                store.moveMenuBarGroupMember(in: group.id, from: position, to: position - 1)
            }
            .disabled(position == 0)

            Button(L(.menuBarGroupsMoveDown)) {
                store.moveMenuBarGroupMember(in: group.id, from: position, to: position + 1)
            }
            .disabled(position >= group.members.count - 1)

            if canRemove {
                Divider()
                Button(L(.menuBarGroupsRemove)) {
                    store.removeMenuBarGroupMember(member)
                }
            }
        }
    }

    private func groupControls(_ group: MenuBarGroup) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                gapRow(group)
                rightClickRow(group)
            }
            VStack(alignment: .trailing, spacing: 12) {
                gapRow(group)
                rightClickRow(group)
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .padding(.horizontal, SettingsMetrics.rowPaddingH)
        .padding(.vertical, SettingsMetrics.rowPaddingV)
    }

    private func gapRow(_ group: MenuBarGroup) -> some View {
        HStack(spacing: 8) {
            Text(L(.menuBarGroupsGap))
            Slider(
                value: Binding(
                    get: { group.gap },
                    set: { newValue in
                        var updated = group
                        updated.gap = newValue
                        store.updateMenuBarGroup(updated)
                    }
                ),
                in: MenuBarGroup.gapRange,
                step: 1
            )
            .frame(minWidth: 72, idealWidth: 108)
            .accessibilityLabel(Text(L(.menuBarGroupsGap)))
            Text("\(Int(group.gap)) pt")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
    }

    private func rightClickRow(_ group: MenuBarGroup) -> some View {
        HStack(spacing: 8) {
            Text(L(.menuBarGroupsRightClick))
            Picker(L(.menuBarGroupsRightClick), selection: rightClickBinding(for: group)) {
                Text(L(.menuBarGroupsFollowMainIcon)).tag(MenuBarGroupRightClickChoice.followMainIcon)
                ForEach(MenuBarRightClickAction.allCases.filter { $0 != .contextMenu }) { action in
                    Text(localization.string(action.titleKey))
                        .tag(MenuBarGroupRightClickChoice.quick(action))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 190, alignment: .trailing)
            .fixedSize(horizontal: true, vertical: false)
        }
        .help(L(.menuBarGroupsRightClickHint))
    }

    // MARK: - Actions and helpers

    private func addGroup() {
        guard let created = store.addMenuBarGroup() else { return }
        disclosure.setExpanded(true, for: created.id)
        renameDraft = ""
        renamingGroupID = created.id
    }

    private func commitRename(_ group: MenuBarGroup) {
        var updated = group
        updated.name = renameDraft
        store.updateMenuBarGroup(updated)
        renamingGroupID = nil
    }

    private func instance(for member: MenuBarGroupMember) -> MenuBarInstance? {
        guard let id = member.instanceID else { return nil }
        return allInstances.first { $0.id == id }
    }

    private func displayName(_ group: MenuBarGroup) -> String {
        MenuBarGroupUI.displayName(
            for: group,
            allGroups: groups,
            localization: localization
        )
    }

    private func memberName(_ member: MenuBarGroupMember) -> String {
        switch member {
        case .mainIcon:
            return L(.menuBarGroupsMainIcon)
        case .instance:
            guard let instance = instance(for: member) else { return "—" }
            return MenuBarInstanceNaming.displayName(for: instance, localization: localization)
        }
    }

    private func rightClickBinding(for group: MenuBarGroup) -> Binding<MenuBarGroupRightClickChoice> {
        Binding(
            get: { MenuBarGroupRightClickChoice(rightClick: group.rightClick) },
            set: { choice in
                var updated = group
                updated.rightClick = choice.rightClick
                store.updateMenuBarGroup(updated)
            }
        )
    }
}

/// Both columns share the same instance controls. A nil instance is the main icon.
struct MenuBarGroupInstanceRow<Actions: View>: View {
    let instance: MenuBarInstance?
    @ObservedObject var store: SettingsStore
    let localization: Localization
    var wrapsName = false
    @ViewBuilder let actions: () -> Actions

    private var kindLabel: String? {
        guard let key = MenuBarGroupUI.kindChipKey(for: instance) else { return nil }
        return localization.string(key)
    }

    var body: some View {
        if let instance, !instance.content.isRing {
            MenuBarInstanceRowContent(
                instance: instance, store: store, localization: localization,
                isEnabled: enabledBinding(instance), nameLineLimit: wrapsName ? nil : 2,
                kindLabel: kindLabel,
                actions: actions
            )
        } else {
            IconInstanceListRow(
                row: instance.map { .instance($0) } ?? .main,
                store: store, localization: localization,
                isEnabled: instance.map { enabledBinding($0) }, nameLineLimit: wrapsName ? nil : 1,
                kindLabel: kindLabel, showsDockBadge: false,
                actions: actions
            )
        }
    }

    private func enabledBinding(_ instance: MenuBarInstance) -> Binding<Bool> {
        Binding(
            get: { instance.isEnabled },
            set: { newValue in
                var updated = instance
                updated.isEnabled = newValue
                store.updateMenuBarInstance(updated)
            }
        )
    }
}

/// Disclosure is local to this page and independent of menu-bar visibility.
struct MenuBarGroupDisclosure {
    private var overrides: [UUID: Bool] = [:]

    func isExpanded(_ id: UUID, first: UUID?) -> Bool {
        overrides[id] ?? (id == first)
    }

    mutating func setExpanded(_ expanded: Bool, for id: UUID) {
        overrides[id] = expanded
    }

    mutating func remove(_ id: UUID) {
        overrides[id] = nil
    }
}

/// The group's right-click action: the main icon's current setting, or one of
/// the quick actions. `.contextMenu` is not offered because that is what
/// "follow the main icon" already falls back to.
enum MenuBarGroupRightClickChoice: Hashable {
    case followMainIcon
    case quick(MenuBarRightClickAction)

    var rightClick: InstanceRightClick {
        switch self {
        case .followMainIcon: return .sameAsMainIcon
        case .quick(let action): return .quickAction(action.rawValue)
        }
    }

    init(rightClick: InstanceRightClick) {
        switch rightClick {
        case .sameAsMainIcon:
            self = .followMainIcon
        case .quickAction(let raw):
            if let action = MenuBarRightClickAction(rawValue: raw) {
                self = .quick(action)
            } else {
                self = .followMainIcon
            }
        }
    }
}

/// A member row measured in its own group card's coordinate space.
struct MemberFrameInfo: Equatable {
    var groupID: UUID
    var member: MenuBarGroupMember
    var rect: CGRect

    // Use the model index regardless of the order geometry preferences arrive in.
    static func destination(
        at location: CGPoint, in group: MenuBarGroup, frames: some Sequence<MemberFrameInfo>
    ) -> Int? {
        guard let hit = frames.first(where: { $0.groupID == group.id && $0.rect.contains(location) })
        else { return nil }
        return group.members.firstIndex(of: hit.member)
    }
}

struct MemberFramesKey: PreferenceKey {
    static let defaultValue: [String: MemberFrameInfo] = [:]
    static func reduce(
        value: inout [String: MemberFrameInfo],
        nextValue: () -> [String: MemberFrameInfo]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// One member's ink inside the group preview: the same renderer the standalone
/// thumbnail uses, without the plate, so consecutive members read as one strip
/// and the gap between them is exactly the configured gap.
private struct GroupPreviewMember: View {
    let member: MenuBarGroupMember
    let instance: MenuBarInstance?
    @ObservedObject var store: SettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image, image.size.width > 0 {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(height: 20)
        .onAppear { render() }
        .onChange(of: instance) { _ in render() }
        .onChange(of: store.iconSize) { _ in render() }
        .onChange(of: store.ringShape) { _ in render() }
        .onChange(of: store.ringStrokeStyle) { _ in render() }
        .onChange(of: colorScheme) { _ in render() }
        .accessibilityHidden(true)
    }

    private func render() {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        let isRing = instance?.content.isRing ?? true
        if isRing {
            guard IconInstanceSceneBuilder.installedEnvironment.isInstalled else { return }
            let theme = SystemIconAppearanceTheme(
                style: .defaultStyle,
                appearance: colorScheme == .dark ? .dark : .light
            )
            let fields = instance?.content.ring ?? IconLayerFields(settings: store)
            let scene = IconInstanceSceneBuilder.samplePreviewScene(fields: fields, store: store)
            image = RingIconInstanceRenderer.render(
                scene: scene,
                size: CGFloat(store.iconSize),
                scale: 2,
                appearance: theme,
                phase: nil
            )?.image
        } else if let instance {
            image = MenuBarInstanceRenderer.render(
                MenuBarRenderInput(
                    instance: instance,
                    readings: MenuBarPreviewReadings.readings(
                        for: instance.allMetrics,
                        style: store.hardwareSpeedUnitStyle,
                        temperatureStyle: store.hardwareRingConfiguration.temperatureUnitStyle
                    ),
                    colorOverrides: store.hardwareMonitorMetricColors,
                    batteryContext: .preview(options: store.batteryIconOptions)
                ),
                appearance: appearance ?? NSAppearance(named: .aqua)!,
                scale: 2
            )
        }
    }
}
