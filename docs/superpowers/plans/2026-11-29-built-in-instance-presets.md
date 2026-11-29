# Built-in Menu Bar Preset Instances Implementation Plan

- Spec: `docs/superpowers/specs/2026-11-29-built-in-instance-presets-design.md`
- Date: 2026-11-29
- Branch: `dsh-22af0bcb-5a55`
- Scope: menu-bar instance model, seeding, settings list/editor, localization, tests

## Goal

Replace the template grid under 新建 with nine real built-in menu-bar instances. Built-ins can be enabled, edited, reordered and duplicated, but not deleted. Add restore-preset and restore-default-name actions. Show a single blank-instance button at the top of the instance list.

## Non-goals

- No migration for released versions; the app has not shipped.
- No read-only preset mode, custom preset library, or trash/recovery UI.
- No renderer, sampling, Dock, Helper or release-pipeline changes.

## File map

Create:

- `Sources/StatusTrioCore/MenuBar/MenuBarPreset.swift` — move the preset enum here; add built-in/restore factories.
- `Sources/StatusTrioCore/MenuBar/MenuBarInstanceNaming.swift` — display/editing name resolution.
- `Sources/StatusTrioCore/App/MenuBarInstancePresetSeeder.swift` — idempotent built-in seeding.
- `Tests/StatusTrioCoreTests/MenuBarInstanceNamingTests.swift`
- `Tests/StatusTrioCoreTests/MenuBarInstancePresetSeederTests.swift`

Modify:

- `Sources/StatusTrioCore/MenuBar/MenuBarInstanceModels.swift`
- `Sources/StatusTrioCore/MenuBar/MenuBarInstanceTransfer.swift` (only if import normalization lives here)
- `Sources/StatusTrioCore/Settings/SettingsStore.swift`
- `Sources/StatusTrioCore/App/MenuBarInstancesRuntime.swift`
- `Sources/StatusTrioCore/UI/Settings/MenuBarInstancesListModel.swift`
- `Sources/StatusTrioCore/UI/Settings/MenuBarInstancesSectionView.swift`
- `Sources/StatusTrioCore/UI/Settings/MenuBarInstanceEditorModel.swift`
- `Sources/StatusTrioCore/UI/Settings/MenuBarInstanceEditorView.swift`
- `Sources/StatusTrioCore/UI/Settings/MenuBarInstancePreviewCard.swift`
- `Sources/StatusTrioCore/Localization/LocalizationKey.swift`
- `Sources/StatusTrioCore/Resources/*.lproj/Localizable.strings` (12 files)
- `Tests/StatusTrioCoreTests/MenuBarInstancesListModelTests.swift`
- `Tests/StatusTrioCoreTests/MenuBarInstanceTransferTests.swift`
- `docs/menubar-instances-acceptance.md`

## Task 1: Persist built-in identity and name override

Files: `MenuBarInstanceModels.swift`, `MenuBarInstanceTransferTests.swift`.

1. Add to `MenuBarInstance`:
   - `var presetID: String?`
   - `var nameOverride: String?`
   - `var isBuiltInPreset: Bool { presetID != nil }`
2. Add both parameters to the memberwise `init` after `rightClick`, defaulting to `nil`.
3. Add both keys to the custom `Codable` keys, use `decodeIfPresent` and `encodeIfPresent`.
4. Add tests:
   - round-trip preserves `presetID` and `nameOverride`;
   - decoding a document without either field yields `nil`.
5. Run `bash scripts/test.sh 'MenuBarInstanceTransferTests'`.
6. Commit: `feat(menubar): persist built-in preset metadata`.

## Task 2: Move and extend the preset catalog

Files: new `MenuBar/MenuBarPreset.swift`, remove enum from `MenuBarInstancesListModel.swift`.

1. Move `MenuBarPreset` unchanged into the new file, importing Foundation.
2. Keep the nine cases, `titleKey`, resource-backed `makeInstance()` and the GPU click-route correction.
3. Add:
   ```swift
   func makeBuiltIn(localization: Localization) -> MenuBarInstance
   func restoredInstance(_ source: MenuBarInstance, localization: Localization) -> MenuBarInstance
   ```
4. Built-in factory:
   - call `makeInstance()`;
   - assign a new UUID;
   - `presetID = rawValue`;
   - `nameOverride = nil`;
   - `name = localization.string(titleKey)`;
   - `isEnabled = true`.
5. Restore factory:
   - preserve source `id` and `isEnabled`;
   - replace every other field from `makeInstance()`;
   - set `presetID`, clear `nameOverride`, set localized `name`.
6. Add a catalog test in `MenuBarInstancesListModelTests` or a new test:
   - nine presets;
   - each built-in has its preset ID and a localized name;
   - restore preserves id/enabled but resets edited content and name.
7. Run `bash scripts/test.sh 'MenuBarInstancesListModelTests'`.
8. Commit: `refactor(menubar): add built-in preset factories`.

## Task 3: Centralize display and editing names

Files: new `MenuBarInstanceNaming.swift`, `MenuBarInstanceNamingTests.swift`.

1. Add:
   ```swift
   enum MenuBarInstanceNaming {
       static func displayName(for: MenuBarInstance, localization: Localization) -> String
       static func editingName(for: MenuBarInstance, localization: Localization) -> String
   }
   ```
2. `displayName` priority:
   - trimmed non-empty `nameOverride`;
   - localized `MenuBarPreset` title for `presetID`;
   - trimmed `name`;
   - localized `menuBarEditorUntitled`.
3. `editingName` is the override if present, otherwise the localized preset title, otherwise the raw `name` (empty stays empty for the placeholder).
4. Tests: override wins; preset follows language; ordinary falls back to name; empty shows 未命名.
5. Run `bash scripts/test.sh 'MenuBarInstanceNamingTests'`.
6. Commit: `feat(menubar): resolve localized preset names`.

## Task 4: Seed built-ins at runtime

Files: new `MenuBarInstancePresetSeeder.swift`, `MenuBarInstancesRuntime.swift`.

1. Add a `@MainActor` seeder:
   ```swift
   enum MenuBarInstancePresetSeeder {
       static func ensureBuiltIns(store: SettingsStore, localization: Localization)
   }
   ```
2. For each preset in `MenuBarPreset.allCases`:
   - skip if an instance already has that `presetID`;
   - otherwise adopt an unmarked instance whose `name` equals the localized preset title, setting only `presetID` and `nameOverride = nil`;
   - otherwise append `preset.makeBuiltIn(localization:)` while count < 20.
3. Assign the resulting config once through `store.menuBarInstances`; do not call `validated()` because seeds already have valid content.
4. Call `ensureBuiltIns` at the start of `MenuBarInstancesRuntime.start()` before subscribing to `$menuBarInstances`.
5. Tests in `MenuBarInstancePresetSeederTests`:
   - empty store → 9 built-ins in catalog order;
   - calling twice does not duplicate;
   - an ordinary instance named like a preset is adopted, not duplicated;
   - 20 existing instances → no append.
6. Run `bash scripts/test.sh 'MenuBarInstancePresetSeederTests'`.
7. Commit: `feat(menubar): seed built-in preset instances`.

## Task 5: Store and list-model protection

Files: `SettingsStore.swift`, `MenuBarInstancesListModel.swift`, tests.

1. In `SettingsStore.deleteMenuBarInstance(id:)`, return early when the instance has a non-nil `presetID`.
2. In `MenuBarInstancesListModel`:
   - `delete(id:)` keeps calling the store;
   - `duplicate(id:)` clears `presetID` and `nameOverride` on the copy;
   - `importInstance(_:)` clears both fields before saving;
   - remove `addPreset(_:)` (the template grid is gone);
   - add `restorePreset(id:localization:) -> MenuBarInstance?`;
   - add `restoreDefaultName(id:localization:) -> MenuBarInstance?`.
3. `restorePreset` replaces the stored instance at its current index via `store.updateMenuBarInstance`, preserving order.
4. Tests:
   - deleting a built-in does nothing;
   - ordinary deletion still works;
   - duplicating a built-in yields `presetID == nil` and can be deleted;
   - imported instance loses built-in markers;
   - restore preset preserves id/enabled/order;
   - restore default name clears only the override.
5. Run `bash tests` filter: `bash scripts/test.sh 'MenuBarInstancesListModelTests'`.
6. Commit: `feat(menubar): protect built-ins and support restore`.

## Task 6: Restructure the left column

Files: `MenuBarInstancesSectionView.swift`.

1. Replace the List-only column with a small top toolbar above the List:
   - leading `Button` labeled with `menuBarEditorBlankInstance` and a plus icon, disabled when `!listModel.canAdd`;
   - trailing ellipsis `Menu` containing import and export-all actions;
   - divider below.
2. Remove the entire `Section(L(.menuBarEditorNew))` block (blank button and nine preset buttons).
3. Keep the `实例` section as the only list section.
4. Replace the private `displayName(for:)` with `MenuBarInstanceNaming.displayName(for:localization:)` everywhere:
   - rows, delete alert, duplicate base name, export filename, unique import names.
5. `duplicateInstance` must clear built-in markers via the list model and use the localized display name as the base.
6. Keep the top toolbar within the existing 214–280 pt column and preserve list sidebar styling.
7. Build verification after the UI task; no new localization keys are needed for the toolbar (reuse existing keys).
8. Commit: `feat(menubar): replace the template grid with a blank-instance toolbar`.

## Task 7: Restore actions in the row menu

Files: `MenuBarInstancesSectionView.swift`, localization keys/strings.

1. Add localization keys:
   - `menuBarEditorRestorePreset` = 恢复预设…
   - `menuBarEditorRestorePresetMessage` = 将恢复默认布局、元素、颜色和名称。开关状态和位置会保留。
   - `menuBarEditorRestoreDefaultName` = 恢复默认名称
2. Add all keys to the 12 `.lproj` files with translated strings.
3. In `instanceActions`:
   - always keep duplicate, export, move up/down;
   - for built-ins show `恢复预设…`;
   - if `nameOverride != nil`, also show `恢复默认名称`;
   - do not show delete for built-ins;
   - keep delete for ordinary instances.
4. Restore preset asks for confirmation with an `NSAlert`:
   - title: restore key;
   - message: restore message;
   - cancel + destructive restore buttons.
   On confirm call `listModel.restorePreset`, set `selectedID`, call `rebuildModel()` so the right pane refreshes.
5. Restore default name runs immediately, then selects and rebuilds the editor.
6. Update deletion alert message to use the display name.
7. Commit: `feat(menubar): add restore actions to built-in presets`.

## Task 8: Editor, preview and file names

Files: `MenuBarInstanceEditorModel.swift`, `MenuBarInstanceEditorView.swift`, `MenuBarInstancePreviewCard.swift`.

1. Change `MenuBarInstanceEditorModel.setName` to:
   ```swift
   func setName(_ name: String, defaultPresetName: String? = nil)
   ```
   For built-ins:
   - trimmed empty or equal to `defaultPresetName` → `nameOverride = nil`;
   - otherwise set `nameOverride` to the trimmed value;
   - always update the legacy `name` field.
   For ordinary instances, update `name` only.
2. In the editor name row, use `MenuBarInstanceNaming.editingName` as the binding get and pass the localized preset title as `defaultPresetName`.
3. Replace the preview card’s direct `model.instance.name` display with `displayName`.
4. Export single instance filename uses `displayName`.
5. Add editor-model tests:
   - typing a custom name sets override;
   - typing the default localized name clears override;
   - ordinary names remain ordinary.
6. Run `bash scripts/test.sh 'MenuBarInstanceEditorModelTests'`.
7. Commit: `feat(menubar): edit preset names with localized fallback`.

## Task 9: Acceptance docs and final verification

1. Update `docs/menubar-instances-acceptance.md`:
   - remove the template-grid step;
   - built-ins are seeded and cannot be deleted;
   - blank-instance button at the top;
   - restore preset / restore name cases;
   - name follows language until overridden.
2. Check all 12 localization files have identical key sets.
3. Run focused tests for every changed suite.
4. Run `bash scripts/verify-local.sh full` on the final tree.
5. Manually build/run with codename `Built-in Presets` and verify:
   - first launch shows nine built-ins;
   - built-in rows have no delete action;
   - restore preset resets content and name, preserves switch and position;
   - blank button creates an ordinary deletable instance;
   - language switch changes unmodified built-in names.
6. Commit docs/test adjustments; do not push or merge until user acceptance.
