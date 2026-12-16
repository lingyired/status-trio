# Native design rule

Read this before changing a Settings page structure, layout, control styling,
or before a visual review of any window, sidebar, popover, toolbar, or panel.
This rule adapts the upstream BAMA design skills to Status Trio; the project
architecture always wins where they disagree.

Load the skills as needed:

- `mac-design` — HIG, native controls, hierarchy, color, keyboard, dark mode,
  Liquid Glass, and the Settings/toolbar/menu guidance.
- `layout-grid` — spacing scale, container alignment, and the checks. In this
  project the principles apply; the template tools do not (see below).
- `design-system` — tokens and the one page that says which token to use.
  Status Trio's tokens already live in code (see "Tokens" below).

`swiftui-pro` reviews code, API use, state, and performance. `macos-patterns`
covers AppKit and system behavior. Neither replaces this visual rule.

## Architecture overrides

- Status Trio is AppKit + SwiftUI. Window lifecycle, the Settings window, the
  status item, the panel, and system-level window behavior stay with the
  existing AppKit controllers.
- Do not migrate the Settings root to a `Settings` scene, `TabView`, or
  `NavigationSplitView`, and do not replace the custom sidebar/subtopic
  navigation, unless the user explicitly asks for that architecture change.
- BAMA examples that assume its `new-mac-app` template (`Theme.swift`,
  `AppearanceSettings.swift`, `Grid.swift`, snapshot tooling) are not the
  project's starting point. Do not copy them in.

## Existing components first

- Reuse `SettingsGroup`, `SettingsRow`, `SettingsHintRow`, `SettingsMetrics`,
  and `SettingsSidebarMetrics` from
  `Sources/StatusTrioCore/UI/Settings/SettingsChrome.swift`.
- Do not add a second general-purpose Group / Row / Hint / metrics set. A new
  reusable component needs a design review and a documented reason; a
  page-specific view is fine.
- `Form`, `Section`, `LabeledContent`, and `Grid` are optional layout tools,
  not a template every page must adopt. Choose by page type: plain setting,
  complex configuration, visual picker, hardware monitor, permission
  explanation.

## Tokens

- The runtime tokens are the existing metrics enums, not a second token layer.
  `docs/design/STATUS-TRIO-DESIGN-SYSTEM.md` records where each value lives and
  when to use it.
- New or substantially reworked layouts follow the 4 pt scale and the shared
  margins in `SettingsMetrics` (page margin 24, top margin 20, group spacing
  20, card corner 10, row padding 14/10, icon slot 26).
- Existing screenshot-tuned values stay as documented exceptions (6.5, 10,
  11.5, 14, and sidebar-specific values). Keep them centralized; do not
  mechanically rewrite them to the scale, and do not copy a literal
  everywhere a shared constant already exists.
- Do not run the upstream grid lint over `Sources/` or bulk-replace numbers.

## Alignment

- Every column has one leading edge. Titles, text, cards, and controls in a
  column start on the same x; indent only on purpose, by a step of the scale.
- Let containers align. Use stacks, `Grid`, and `LabeledContent` rather than
  fixing each row by hand.
- Do not patch alignment with ad-hoc `.offset` / `.position` or per-page magic
  numbers. Fix the parent layout, the shared metric, or the control column.
- The Settings control column stays consistent: the shared menu width and the
  visual-choice card sizes in `SettingsMetrics` exist for this reason.

## Liquid Glass and color

- Liquid Glass belongs to navigation, toolbars, popovers, and control layers.
  Do not add glass, backgrounds, strokes, or nested containers to ordinary
  content rows, settings cards, or data content.
- Prefer system semantic colors and materials. Custom color only where the
  system has no semantic equivalent, and it must follow Light/Dark and
  Increase Contrast.
- macOS 26+ appearance APIs, including Liquid Glass APIs, must be isolated with
  `#available(macOS 26.0, *)` (or the exact availability of the API used). The
  project still compiles and runs on macOS 13.

## BAMA layout-grid boundary

Status Trio does not have BAMA's `Grid.swift`, `tools/grid-lint.sh`,
`tools/check-layout.swift`, the `APP_SNAPSHOT` / layout JSON contract, the
layout probe, or the grid overlay.

- Do not claim those checks exist or ran. Do not copy the template
  `Grid.swift`; it uses `@Observable` and `onGeometryChange`, which are not
  available on the macOS 13 floor.
- Adopt the principles only: one scale, one margin, one leading edge per
  column, containers align, and rows/controls share a column.
- A future probe or overlay must use a verified macOS 13-compatible path
  (e.g. `GeometryReader` / `PreferenceKey`), be enabled only in a diagnostic
  mode, and add no continuous geometry sampling, timer, or background polling
  to the production path. That work needs its own plan and a minimal prototype
  first; this rule does not implement it.

## Verification

- Static review and non-GUI tests do not need a live app.
- For a UI change that needs the app: follow
  `.agents/skills/background-ui-testing/SKILL.md` and `AGENTS.md`. Use the
  instance-scoped provider available to the session; do not use
  `osascript`/System Events, `CGEventPost`, `cliclick`, or global input.
- With the installed `agent-desktop` provider, inspect the real rendering of
  the affected screens at minimum in Light and Dark, with long copy, at the
  supported window sizes, and check that labels and controls share their
  columns.
- Report what was checked and what was not. A screenshot review is not proof of
  runtime behavior on macOS 13; record that separately.

## References

- `docs/design/STATUS-TRIO-DESIGN-SYSTEM.md`
- `.agents/rules/rendering.md` (icon scene and menu-bar/Dock parity)
- `.agents/skills/mac-design/SKILL.md`, `settings.md`, `design-rules.md`,
  `patterns.md`
- `.agents/skills/layout-grid/SKILL.md`
- `.agents/skills/design-system/SKILL.md`
- `.agents/skills/background-ui-testing/SKILL.md`
