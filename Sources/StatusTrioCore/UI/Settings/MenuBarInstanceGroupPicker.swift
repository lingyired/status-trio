import SwiftUI

/// The one group picker shared by the Menu Bar Text Layout and App Icon instance
/// editors. It reads the live membership rather than an editor draft, so
/// canceling a name draft cannot undo a group change and deleting the selected
/// group immediately falls back to Standalone.
struct MenuBarInstanceGroupPicker: View {
    @ObservedObject var store: SettingsStore
    let instanceID: UUID
    let localization: Localization

    private func L(_ key: LocalizationKey) -> String { localization.string(key) }

    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(
                "rectangle.3.group",
                tint: .teal,
                title: L(.menuBarInstanceGroup)
            ) {
                Picker("", selection: selectionBinding) {
                    Text(L(.menuBarInstanceGroupStandalone))
                        .tag(MenuBarInstanceGroupAssignment.standalone)
                    ForEach(orderedGroups) { group in
                        Text(displayName(group))
                            .tag(MenuBarInstanceGroupAssignment.group(group.id))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .settingsMenuPickerWidth()
                .accessibilityLabel(L(.menuBarInstanceGroup))
            }
            .settingsRowAnchor("menubar.instance.group.\(instanceID.uuidString)")

            SettingsDivider()
            SettingsHintRow(text: L(.menuBarInstanceGroupHint))
                .settingsRowAnchor("menubar.instance.groupHint.\(instanceID.uuidString)")
        }
    }

    private var orderedGroups: [MenuBarGroup] {
        MenuBarGroupUI.orderedGroups(store.menuBarGroups.groups)
    }

    private var selectionBinding: Binding<MenuBarInstanceGroupAssignment> {
        Binding(
            get: {
                MenuBarInstanceGroupAssignment(
                    groupID: MenuBarGroupUI.selectedGroupID(
                        for: instanceID,
                        in: store.menuBarGroups
                    )
                )
            },
            set: { assignment in
                let resolved = MenuBarGroupUI.resolvedGroupID(
                    assignment.groupID,
                    in: store.menuBarGroups
                )
                store.setMenuBarInstanceGroup(instanceID, groupID: resolved)
            }
        )
    }

    private func displayName(_ group: MenuBarGroup) -> String {
        MenuBarGroupUI.displayName(
            for: group,
            allGroups: store.menuBarGroups.groups,
            localization: localization
        )
    }
}
