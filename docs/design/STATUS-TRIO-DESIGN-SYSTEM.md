# Status Trio design system

This page describes the design system Status Trio already ships. It is a rule
page, not runtime code: the values below come from
`Sources/StatusTrioCore/UI/Settings/SettingsChrome.swift`, and that file is the
source of truth. When a value changes there, update this page in the same
change.

It adapts the upstream BAMA `mac-design`, `layout-grid`, and `design-system`
skills to this project. Read `.agents/rules/native-design.md` first; the project
architecture and these values override the upstream templates.

## Architecture

- The app is AppKit + SwiftUI. The Settings window is managed by the existing
  AppKit window controller; its content is SwiftUI.
- The Settings navigation is a custom folder sidebar with its own chrome: three
  collapsible folders (Icon & Menu Bar, System & Devices, Monitoring & Data)
  plus a fixed footer list (Status Panel, App Settings, About). App Icon keeps
  its four leaf pages. Do not replace it with a `Settings` scene, `TabView`, or
  `NavigationSplitView` unless an architecture change is explicitly requested.
- The menu bar and Dock share one icon scene source; see `.agents/rules/rendering.md`.
- Minimum deployment target is macOS 13. macOS 26 appearance APIs are isolated
  with availability checks; a newer compile SDK does not raise the floor.

## What is a token here

The tokens are the existing metrics enums and the system semantic styles they
use. There is no second `Theme.swift` / `Palette` layer, and BAMA's template
tokens are not copied in.

| Kind | Authority |
| --- | --- |
| Settings spacing, card, row, icon, picker sizes | `SettingsMetrics` (`SettingsChrome.swift:5`) |
| Sidebar spacing, row heights, tile, type sizes, motion | `SettingsSidebarMetrics` (`SettingsChrome.swift:1129`) |
| Surfaces | `SettingsGroup` card, `SidebarMaterial`, `Color(nsColor:)` system colors |
| Type | Inline `.font(.system(size:weight:))` in the shared components |
| Accent | The system accent via `.accentColor`, passed through `SettingsIcon(tint:)`; feature-specific colors (battery, arc) are product semantics, not a global theme |

## Layout and spacing

From `SettingsMetrics`:

| Token | Value | Use |
| --- | --- | --- |
| `pageMargin` | 24 | Outer leading/trailing/bottom margin of a settings page |
| `pageTopMargin` | 20 | Top margin, owned by the pinned menu bar preview when present |
| `groupSpacing` | 20 | Vertical gap between card groups |
| `cardCorner` | 10 | Card corner radius (continuous) |
| `rowPaddingH` | 14 | Row horizontal padding |
| `rowPaddingV` | 10 | Row vertical padding |
| `iconSize` | 26 | Row icon tile side |
| `iconCorner` | 6.5 | Icon tile corner for the default 26 pt tile; `SettingsIcon` derives `size * 0.25` |
| `dividerInset` | 52 | Divider start: `rowPaddingH + iconSize + 12` |
| `selectionRingInset` | 5 | Selection ring outside a card edge |
| `menuPickerWidth` | 160 | Shared pop-up menu width in Settings |
| `compactMenuPickerWidth` | 96 | Data-collection cadence table only; two pickers share one card |
| `visualChoiceCardWidth` / `MinWidth` / `Height` | 106 / 88 / 42 | Wrapping picture-card picker |
| `visualChoiceSpacing` | 8 | Gap between visual-choice cards |
| `appIconPictureOptionPreviewSize` | 64 × 42 | App-icon picture option preview |
| `appIconPictureOptionSpacing` | 6 | Gap for app-icon picture options |

Group internals: `SettingsGroup` uses a 7 pt title-to-card gap, an 11.5 pt
semibold secondary title, a `controlBackgroundColor` card, a 0.07-opacity
primary hairline, and an 11 pt tertiary footnote. `SettingsHintRow` uses 11 pt
secondary text with an 11 pt `info.circle`, 6 pt spacing, `rowPaddingH`
horizontal and 8 pt vertical padding.

The 4 pt scale from `layout-grid` is the design basis for new layouts. The
existing values above are screenshot-tuned and stay as documented exceptions:
do not mechanically rewrite them to multiples of 4, and do not duplicate them
as literals when a shared metric exists.

The data-collection hardware table is the one deliberate compact-control
exception: it uses `compactMenuPickerWidth` and splits into two side-by-side
cards only when the content column can give each card 800 pt. The table is a
page-specific view; ordinary settings rows keep `menuPickerWidth`.

## Sidebar

From `SettingsSidebarMetrics`:

- `topInset` 42 (below traffic lights), `horizontalPadding` 10,
  `rowHorizontalPadding` 8, `subtopicRowHorizontalPadding` 6.
- `categoryRowHeight` 32 minimum (one folder row; long localized folder names
  wrap to two lines), `subtopicRowHeight` 26 (one page row),
  `categoryGroupSpacing` 4 between folders, `pinnedGroupVerticalPadding` 6 and
  `groupSeparatorInset` 18 around the fixed footer list.
- `tileSize` 22, `iconSlotWidth` 18, `iconPointSize` 16, `iconTextSpacing` 10,
  `runeFrame` 26, `runeStroke` 1.8.
- Type: category 13, subtopic 12, About version 10, chevron 10.
- `subtopicIndent` 34, `subtopicCornerRadius` 6, `categoryCornerRadius` 6.
- Motion: `expandAnimationDuration` 0.17; selected-row accent opacity 0.18.

Page text lines up with the folder text (not its tile): outer padding +
indent + page row padding = folder text x. Keep that alignment when touching
the sidebar. Folder expansion is window-only state, and every scrolling folder
opens by default. The panel/app pages stay
pinned below a hairline as a fixed list of coloured-tile rows, so Settings and
About never scroll away and cannot be collapsed.

## Typography

The Settings chrome uses one small type ladder. Do not add a new size without a
reason; prefer these:

| Role | Size / weight | Color |
| --- | --- | --- |
| Group title | 11.5 semibold | `.secondary` |
| Row title | 13 regular | primary |
| Row description / status | 11 regular | `.secondary` (status may carry its own color) |
| Card footnote | 11 regular | `.tertiary` |
| Hint row | 11 regular | `.secondary` |
| Sidebar category | 13 | per selection state |
| Sidebar subtopic | 12 | per selection state |
| About version | 10 | `.secondary` |

Numbers and live values follow the surrounding text size; use a monospaced digit
font only where a changing number would otherwise shift layout.

## Color and materials

- Prefer system semantic colors and materials first: `.primary`, `.secondary`,
  `.tertiary`, `.accentColor`, `Color(nsColor: .windowBackgroundColor)`,
  `.controlBackgroundColor`, and `SidebarMaterial` (`.sidebar`, behind-window).
- Custom color only where the system has no semantic equivalent. It must remain
  legible in Light and Dark and under Increase Contrast.
- Liquid Glass belongs to navigation, toolbars, popovers, and control layers.
  Do not add glass, extra backgrounds, strokes, or nested containers to content
  rows, settings cards, or data content.
- Status colors (battery, Bluetooth, network, memory, etc.) are product
  semantics and keep their existing definitions; the generic card chrome does
  not gain per-status tinting.
- Approved exception: the menu-bar instance editor's row-style and spacing
  rows use per-function icon tints (indigo, orange, teal, purple, blue, cyan,
  green, brown, pink) so the long editor is scannable by color. This is limited
  to that editor; new generic settings rows still use `.accentColor`.

## States

| State | Treatment |
| --- | --- |
| Hover | Only where interaction is otherwise invisible; do not animate content rows |
| Selected | Accent fill at `activeSelectionOpacity` (0.18) in the key window; sidebar rows use their existing ring/fill |
| Disabled | System `.disabled`; keep contrast, do not gray out explanatory text that is still needed |
| Focus | System focus ring; do not draw a custom one on top of AppKit/SwiftUI controls |
| Warning / error | Text plus symbol or color already used by the feature; never color alone |

## System control or custom view

Use the system control when it already expresses the choice: `Toggle`,
`Picker`, `Menu`, `TextField`, `Button`, `LabeledContent`, `Form` in its Mac
form. Custom views are for product-specific rendering that the system cannot
express: the visual-choice picture cards, live previews, color wells,
hardware-monitor rings, and the menu bar simulation.

A new reusable chrome component (group, row, hint, metric set) needs a design
review and a documented reason. A page-specific view is fine.

## Change process

1. Read `.agents/rules/native-design.md`.
2. Reuse the existing components and metrics; change a shared value once, not
   per page.
3. Align through containers and a single leading edge per column; no ad-hoc
   `.offset` / `.position` or per-page magic numbers.
4. Isolate macOS 26+ APIs with availability checks; keep macOS 13 compiling.
5. Review the real rendering in Light and Dark, with long copy and supported
   window sizes, using the background UI testing flow and the installed
   `agent-desktop` provider.
6. Update this page if a documented value or rule changes.

## Upstream mapping

| Upstream | Status Trio use |
| --- | --- |
| `mac-design` | Read for HIG, native controls, hierarchy, menus, toolbars, Liquid Glass; project architecture overrides its Settings templates |
| `layout-grid` | Principles only (scale, margins, one leading edge, containers align); its `Grid.swift`, lint, probe, and overlay are not installed |
| `design-system` | Concept only; the tokens are `SettingsMetrics` / `SettingsSidebarMetrics`, and this page is the "which token when" reference |

Upstream template files (`Theme.swift`, `AppearanceSettings.swift`,
`Grid.swift`, snapshot tools) are not part of this project and must not be
copied in as-is.
