# Visibility Compatibility Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox syntax for tracking.

**Goal:** Make the three-switch icon visibility migration explicit, keep the legacy placement in settings exports for older builds, and document the real upgrade and AppKit acceptance cases.

**Architecture:** `AppIconVisibility` remains the runtime source of truth. `SettingsPreferenceCatalog` will carry `appIconPlacement` as a compatibility projection while the three new booleans remain authoritative when both forms are present. Runtime rendering stays unchanged. Tests and verification docs will pin the accepted `.dock` migration behavior and the remaining real-AppKit validation boundary.

**Tech Stack:** Swift 6.4, Swift Testing, XCTest, AppKit, UserDefaults, Markdown documentation.

**Spec:** `docs/settings/settings-inventory.md`, `Sources/StatusTrioCore/Models/AppIconPlacement.swift`, and the current review findings for commits `0ba6350e` and `54c30bb5`.

## Global Constraints

- Preserve macOS 13+ compatibility and the existing three-switch product semantics.
- Keep `AppIconVisibility` as the source of truth for current builds.
- Keep `appIconPlacement` readable for telemetry and downgrade compatibility.
- Explicit new visibility keys win over a legacy placement during import.
- Do not change production defaults or menu-bar runtime rendering in this plan.
- Run focused tests while iterating and `bash scripts/verify-local.sh quick` before delivery.
- Keep all work on `codex/visibility-compat-fix` until user acceptance.

## Review Focus

- A new export must contain the legacy projection so an older build can recover the closest placement.
- An import containing both forms must keep the three explicit booleans even when the legacy value differs.
- A legacy `.dock` install must make the accepted ring-hidden and text-visible behavior observable in tests and docs.
- Documentation must refer to `appIconVisibility.showsDockIcon` while explaining the retained legacy field.
- The manual checklist must cover autosave position, group visibility, sleep/wake, and both independent instance switches.

### Task 1: Preserve the legacy placement in settings exports

**Files:**
- Modify: `Sources/StatusTrioCore/Settings/SettingsPreferenceCatalog.swift`
- Test: `Tests/StatusTrioCoreTests/SettingsPreferenceCatalogTests.swift`

**Interfaces:**
- Keep the existing `SettingsPreferenceCatalog.prepare` migration for old documents.
- Add `appIconPlacement` to the explicit export catalog as a compatibility projection using `SettingsStore.appIconPlacement`.
- Place the legacy preference before the three new visibility preferences so `apply` writes the projection first and then applies explicit new values.
- Keep the existing `prepare` rule where explicit `showsDockIcon`, `showsMenuBarIcons`, and `showsMenuBarTextInstances` win over values seeded from `appIconPlacement`.

- [ ] **Step 1: Add failing tests**

  Extend `testSnapshotUsesAnExplicitPortableAllowlist` to require `appIconPlacement`. Add a test that sets `showsDockIcon = true`, `showsMenuBarIcons = false`, and `showsMenuBarTextInstances = true`, then asserts the snapshot contains both the three booleans and `appIconPlacement == "dock"`. Add a test that applies a snapshot containing `appIconPlacement == "dockOnly"` plus explicit `showsMenuBarIcons == true`, then asserts the target keeps the explicit new combination.

- [ ] **Step 2: Run the focused tests and verify the new assertions fail**

  Run `bash scripts/test.sh 'SettingsPreferenceCatalogTests'`.

  Expected result is a failure because the current snapshot omits `appIconPlacement`.

- [ ] **Step 3: Add the compatibility preference**

  In `SettingsPreferenceCatalog.generalPreferences`, add `enumeration("appIconPlacement", \.appIconPlacement, default: .menuBar)` before the three `shows*` preferences. Do not remove or weaken the legacy migration branch in `prepare`.

- [ ] **Step 4: Run the focused tests and verify they pass**

  Run `bash scripts/test.sh 'SettingsPreferenceCatalogTests'`.

  Expected result is PASS with no new warnings related to the catalog.

- [ ] **Step 5: Commit**

  Commit with `fix(settings): keep legacy icon placement in transfer exports`.

### Task 2: Pin the accepted legacy `.dock` migration behavior

**Files:**
- Test: `Tests/StatusTrioCoreTests/RingIconInstancesRuntimeTests.swift`
- Test: `Tests/StatusTrioCoreTests/SettingsStoreTests.swift`
- Modify: `docs/settings/settings-inventory.md`

**Interfaces:**
- Use the existing `SettingsStore` legacy defaults keys and `MenuBarInstancesRuntime` test fixtures.
- Keep the current migration mapping from `.dock` to `showsDockIcon = true`, `showsMenuBarIcons = false`, and `showsMenuBarTextInstances = true`.
- The test must make the product tradeoff explicit so a future refactor cannot silently change the upgrade behavior.

- [ ] **Step 1: Add a failing runtime regression test**

  Add a test that seeds `SettingsStore.appIconPlacementDefaultsKey` with `AppIconPlacement.dock.rawValue`, creates one ring instance and one text instance, starts the runtime, and asserts the ring status item is hidden while the text status item is visible. Assert that the legacy projection remains `.dock`.

- [ ] **Step 2: Run the focused runtime test and verify it fails or exposes the missing assertion**

  Run `bash scripts/test.sh 'RingIconInstancesRuntimeTests/testLegacyDockMigration'`.

  Expected result is either a failing test until the exact fixture is wired or a no-match failure if the test has not yet been added. After adding the test, the implementation must pass without changing runtime code.

- [ ] **Step 3: Add the store-level migration assertion**

  Add a focused `SettingsStoreTests` case that seeds only the legacy `.dock` value and asserts all three visibility fields. Include an inline comment that the ring-hidden and text-visible result is the accepted compatibility policy for the current three-switch model.

- [ ] **Step 4: Document the migration policy**

  Update the `程序坞` section in `docs/settings/settings-inventory.md` to state that an old `.dock` preference maps to Dock visible, menu-bar icon and ring instances hidden, and menu-bar text instances visible. State that the legacy field remains in transfer exports for older builds.

- [ ] **Step 5: Run focused tests**

  Run `bash scripts/test.sh 'SettingsStoreTests|RingIconInstancesRuntimeTests'`.

  Expected result is PASS.

- [ ] **Step 6: Commit**

  Commit with `test(settings): pin legacy dock visibility migration`.

### Task 3: Update routing and manual verification documentation

**Files:**
- Modify: `docs/dock-activation-routing.md`
- Modify: `docs/verification/1.13.0-manual-test-checklist.md`

**Interfaces:**
- Keep the existing Dock activation routing behavior and decision table.
- Replace the active documentation reference to `SettingsStore.appIconPlacement.showsDockIcon` with `SettingsStore.appIconVisibility.showsDockIcon`.
- Keep historical references clearly marked as historical when they describe the retired four-way setting.

- [ ] **Step 1: Update the active Dock routing reference**

  Change the opening preference reference in `docs/dock-activation-routing.md` to `SettingsStore.appIconVisibility.showsDockIcon`. Add one sentence explaining that `appIconPlacement` remains a legacy projection for telemetry and older settings files.

- [ ] **Step 2: Extend the manual checklist**

  Add a short checklist section for the three visibility switches. Cover Dock visibility, menu-bar icon visibility, text-instance visibility, preservation of saved instance positions, the accepted legacy `.dock` migration, default-group hide/show, sleep/wake repair, and a multi-display check. Keep the checklist bounded and place it beside the existing icon-instance checks.

- [ ] **Step 3: Review the documentation diff**

  Run `git diff --check` and inspect the changed sections for old product wording. Do not rewrite historical design documents that intentionally describe the retired four-way UI.

- [ ] **Step 4: Commit**

  Commit with `docs(settings): document visibility compatibility checks`.

### Task 4: Final verification

**Files:**
- No source changes expected.

- [ ] **Step 1: Run the focused regression set**

  Run `bash scripts/test.sh 'SettingsPreferenceCatalogTests|SettingsStoreTests|RingIconInstancesRuntimeTests|AppIconPlacementTests|SettingsSearchIndexTests'`.

  Expected result is PASS.

- [ ] **Step 2: Run the delivery profile**

  Run `bash scripts/verify-local.sh quick`.

  Expected result is PASS. Record any pre-existing compiler warnings without presenting them as new failures.

- [ ] **Step 3: Inspect the final branch**

  Run `git diff --check`, `git status --short --branch`, and `git log --oneline -5`. Confirm the branch contains only this plan and its implementation commits, with no changes in `main`.

- [ ] **Step 4: Report the remaining manual boundary**

  Report that real AppKit menu-bar, Dock, sleep/wake, multi-display, and upgrade testing still require an authorized manual session. Keep the worktree and branch for user acceptance.
