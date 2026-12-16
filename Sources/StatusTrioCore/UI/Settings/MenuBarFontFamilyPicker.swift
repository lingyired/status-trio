import SwiftUI

/// Shared font-family picker for menu-bar rows and per-data-source overrides.
/// `nil` means the row default; installed families are listed after the three
/// system design presets already used by character icons.
struct MenuBarFontFamilyPicker: View {
    let localization: Localization
    @Binding var family: String?
    var emptyTitleKey: LocalizationKey = .menuBarEditorSystemDefault

    private func L(_ key: LocalizationKey) -> String { localization.string(key) }

    private var families: [String] {
        let installed = MenuBarFontCatalog.installedFamilies
        guard let family, !family.isEmpty,
              !MenuBarFontCatalog.designFamilies.contains(family),
              !installed.contains(family) else {
            return installed
        }
        return ([family] + installed).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    var body: some View {
        Picker("", selection: $family) {
            Text(L(emptyTitleKey)).tag(Optional<String>.none)
            Text(L(.menuBarEditorRoundedFont)).tag(Optional("rounded"))
            Text(L(.menuBarEditorSerifFont)).tag(Optional("serif"))
            Text(L(.menuBarEditorMonospacedFont)).tag(Optional("monospaced"))
            ForEach(families, id: \.self) { name in
                Text(name).tag(Optional(name))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(minWidth: 110, idealWidth: 130, maxWidth: 160, alignment: .trailing)
        .accessibilityLabel(L(.menuBarEditorFontFamily))
    }
}
