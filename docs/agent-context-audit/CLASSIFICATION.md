# Rule-Level Classification

Classes (from the task specification):

- **A. Code Duplication** — the rule restates something source, types, config,
  or generated artifacts already express. Code is the source of truth.
- **B. Mechanically Enforceable** — a type, compiler check, lint, test, or CI
  check can decide it.
- **C. Irreducible Judgment** — architecture, product, process, or context
  judgment that no check can decide reliably.

`Action` is `Keep`, `Rewrite` (condensed), `Convert` (now automated), or
`Delete` (removed because another source owns it). "Done" means this audit
already applied it.

## AGENTS.md

| ID | Rule | Class | Mechanism / disposition | Action |
|---|---|---|---|---|
| A01 | Ordinary development needs no GitHub Actions; use focused local tests | C | Process policy; workflow policy check guards the text contract | Keep |
| A02 | Full profile is a delivery gate, not a per-edit step | C | Judgment about iteration cost | Keep |
| A03 | Four profile definitions (`quick`/`docs`/`full`/`release`) | A | `scripts/verify-local.sh` implements them | Rewrite (Done) |
| A04 | Choose the profile by change risk | C | Requires judgment; table maps paths to rules | Keep |
| A05 | Script reports SHA, branch, toolchain, unverified items | A | `verify-local.sh` output | Rewrite (Done) |
| A06 | PR size policy; small changes may go to `main` | C | Team process | Keep |
| A07 | Fetch `origin/main`; run profile; coordinate shared files; merge order | C | Process, no reliable checker | Keep |
| A08 | Never force-push `main` or rewrite another agent's branch | C | Could be a hook later; not enforceable in-tree today | Keep |
| A09 | Non-publishing remote diagnostic is an exception | C | Requires maintainer approval | Keep |
| A10 | `merged`/`built`/`released` vocabulary | C | Shared semantics prevent false claims | Keep |
| A11 | Path → rule → profile routing table | C | Decision support; each rule file owns the detail | Keep |
| A12 | `scripts/test.sh` is the single test entry; guards always run | B | `scripts/test.sh` calls both guards unconditionally | Convert (Done) |
| A13 | Visible UI tests are opt-in and report skipped coverage | B | `VisibleUITestCase` / `VisibleUITests.isEnabled` boundary | Keep (code boundary) |
| A14 | Icon work keeps isolated-ink/full-composite tests honest | B | `Issue30WiFiAlignmentTests`, `ChargingEffectRenderingTests` | Keep |
| A15 | macOS 13 runtime is not proven by the static contract | B/C | Deployment contract exists; runtime evidence is judgment | Keep |
| A16 | Release runner `xcode-27`, SDK 26 floor, keep build guards | B | `scripts/build-app.sh`, `verify-platform-version.sh` | Keep |
| A17 | Menu Bar and Dock share one scene source | B/C | Parity tests; menu-bar-only needs a product decision | Keep |
| A18 | Universal release, Helper minimums, Sparkle, signing fallbacks | B | Release scripts and workflow policy | Keep |
| A19 | Low-power idle; no polling/cache without owner and stop path | C | Architecture review; no mechanical oracle | Keep |
| A20 | Development codename in About, not status-panel label, not Release | B | `AppMetadataTests`, build scripts | Keep |
| A21 | Never weaken, skip, or retry a test to go green | C | A reviewer decision; legitimate skips exist | Keep |
| A22 | Release runner/Xcode/SDK are defined by `release.yml` | A | Workflow file is the source | Rewrite (Done) |
| A23 | No `isolated deinit` / `IsolatedDeinit` | B | `scripts/check-agent-context.sh` | Convert (Done) |
| A24 | No `weak let` | B | `scripts/check-agent-context.sh` | Convert (Done) |
| A25 | No actor-isolated method as a function value | B | `scripts/check-forbidden-patterns.sh` | Convert (already) |
| A26 | Do not assume `Bundle.module` casing; use `Bundle(path:)` + `lproj` | C | Needs build-context knowledge; a naive grep would be wrong | Keep |
| A27 | Reduce IRGen crash code shapes; do not hide with flags | C | Compiler diagnosis | Keep |
| A28 | Use `DeinitProbe` for teardown observations | C | Test-design judgment | Keep |
| A29 | Record failed release diagnostics by root cause | C | Documentation process | Keep |
| A30 | Every icon change updates both surfaces and their tests | B/C | Parity tests; the file list needs judgment | Keep |
| A31 | Menu-bar-only setting needs product decision, docs, test | C | Product judgment | Keep |
| A32 | Icon sizing scale and legacy-storage rule | C | `docs/icon-sizing-standard.md`; visual judgment | Keep |
| A33 | Read the native-design rule before Settings/visual work | C | Routing | Keep |
| A34 | Project architecture wins over upstream templates | C | Design judgment | Keep |
| A35 | Reuse Settings chrome; no second token layer | C | Design review; not a lint today | Keep |
| A36 | Upstream layout-grid tools are not installed | A/C | Repository fact; "do not claim" is judgment | Keep |
| A37 | Wi-Fi/Network pane route order | B | `StatusMenuBuilderTests` | Keep |
| A38 | Route must not depend on the macOS version | B/C | Test alignment; intent needs review | Keep |
| A39 | First route decides; verify the loaded extension | C | Runtime observation | Keep |
| A40 | Keep the fallback-order test aligned | B | Existing test | Keep |
| A41 | Settings transfer is an explicit allowlist, not UserDefaults | C | Architectural decision | Keep |
| A42 | Decide export/import membership when a setting changes | C | Requires product judgment | Keep |
| A43 | Never assume `@Published` is transferable; exclusion list | C | Catalog tests cover the allowlist, not the decision | Keep |
| A44 | Exported settings round-trip through published setters | B | Transfer tests | Keep |
| A45 | Release CI only before a formal release | C | Policy; workflow policy guards the text | Keep |
| A46 | Manual workflows; a tag push never publishes | B | Release workflow policy checks | Keep |
| A47 | Candidate SHA → one artifact → publish without rebuild | B | `build-candidate`/`publish-candidate` scripts | Keep |
| A48 | Legacy `release.yml` stays compatible | A | Workflow files | Rewrite (Done) |
| A49 | `fast`/`strict` verification status | B | Release scripts | Keep |
| A50 | No signing secrets in verify/native; `distribution` Environment | B | Workflow policy | Keep |
| A51 | Retry only the same verified artifact | B | Release scripts | Keep |
| A52 | Never publish a different SHA or rebuild during publish | B | Release provenance checks | Keep |
| A53 | No real Release/tag/DMG/appcast while testing workflow logic | C | Process discipline | Keep |
| A54 | Version/build numbers increase | B | `check-info-plist-version-sync.sh` | Keep |
| A55 | Release notes languages and appcast variant order | B | `validate-appcast-notes.sh`, workflow policy | Keep |
| A56 | No first-launch `xattr` for notarized releases | B | Release packaging checks | Keep |
| A57 | Report Ad-hoc honestly; no unproven claims | C | Honesty judgment | Keep |
| A58 | Worktree reuse/cleanup/no destructive deletion | C | Process | Keep |
| A59 | `build-worktree.sh` for manual dev bundles | B | Script exists; choice is process | Keep |
| A60 | Background UI testing defaults; read the skill | C | Process | Keep |
| A61 | Bind to an owned Debug instance; collision stops launch | B/C | Launcher script checks identity; ownership is process | Keep |
| A62 | Instance-scoped input only; no global input | B/C | Provider capability; prohibition list | Keep |
| A63 | Bounded observation; disclose blind spots | C | Evidence judgment | Keep |
| A64 | Stop affected steps; never activate then restore | C | Safety judgment | Keep |
| A65 | Skill directory name equals frontmatter name | B | `scripts/check-agent-context.sh` | Convert (Done) |
| A66 | `skills-lock.json` update procedure | C | Tooling process | Keep |
| A67 | Native design trio targeted install | C | Upstream maintenance | Keep |
| A68 | `swiftui-pro`/`swift-testing-pro` hand update | A/C | Upstream layout fact | Keep |
| A69 | `performance` skill scope | C | Reference guidance | Keep |
| A70 | Dev profile architecture and `status-trio-settings` skill | B/C | App code applies profiles; task setup is judgment | Keep |
| A71 | Declare Feature before raw preferences; parents auto-added | B | Profile schema/code | Keep |
| A72 | No unrelated monitoring, production defaults, `defaults write` | C | Intent; a grep for `defaults write` would be weak | Keep |
| A73 | `accessPolicy.developmentProfile == false` settings are rejected | B | App code rejects them | Keep |
| A74 | Verify the dev build before delivery | C | Process | Keep |
| A75 | `SettingsSemanticCatalog` descriptor fields | A | The catalog schema is the source | Rewrite (Done) |
| A76 | Decide `SettingsPreferenceCatalog` membership | C | Product decision | Keep |
| A77 | Regenerate schema/skill artifacts and settings inventory | B | `SettingsSchemaExporter` | Keep |
| A78 | Reference list | C | Navigation aid | Keep |

## .agents/rules

| ID | Rule | Class | Mechanism | Action |
|---|---|---|---|---|
| RB1 (bluetooth) | Keep IOBluetooth/CoreBluetooth/HID behind demand and permission boundaries | C | Lifecycle/permission judgment | Keep |
| RB2 | Test denial, unavailable hardware, empty lists, disconnect | B | Tests can encode each path | Keep |
| RB3 | Focused Bluetooth tests; full profile for lifecycle | C | Test choice | Keep |
| RM1 (macos-compat) | Deployment target stays macOS 13 | B | `Package.swift`, platform contract | Keep |
| RM2 | Formal builds need SDK 26; do not remove guards | B | `build-app.sh`, `verify-platform-version.sh` | Keep |
| RM3 | Run `full` for build/compat changes; record runtime gaps | C | Process | Keep |
| RN1 (native-design) | Load the design skills as needed | C | Routing | Keep |
| RN2 | Status Trio is AppKit + SwiftUI; keep existing controllers | C | Architecture | Keep |
| RN3 | Do not migrate to `Settings` scene/`TabView`/`NavigationSplitView` | C | Architecture | Keep |
| RN4 | Do not copy BAMA template files | C | Provenance judgment | Keep |
| RN5 | Reuse Settings chrome; no second general-purpose layer | C | Design review | Keep |
| RN6 | `Form`/`Section`/`Grid` are optional tools | C | Page-type judgment | Keep |
| RN7 | 4 pt scale and shared margins; keep documented exceptions | C | Visual judgment; `layout-grid` template tools absent | Keep |
| RN8 | Do not run upstream grid lint over `Sources/` | C | Tooling boundary | Keep |
| RN9 | One leading edge per column; containers align | C | Visual judgment | Keep |
| RN10 | No ad-hoc offsets to patch alignment | C | Review | Keep |
| RN11 | Liquid Glass only in navigation/toolbars/popovers/control layers | C | Design | Keep |
| RN12 | Availability-gate macOS 26 APIs | B/C | Compiler on macOS 13 target catches some misuse | Keep |
| RN13 | BAMA grid tools are not installed; do not claim them | A/C | Repository fact | Keep |
| RN14 | Any future probe must be macOS 13 compatible and diagnostic-only | C | Architecture | Keep |
| RN15 | Static review does not need a live app | C | Process | Keep |
| RN16 | UI verification uses background testing and instance-scoped input | C | Process | Keep |
| RN17 | Inspect Light/Dark, long copy, supported sizes | C | Visual judgment | Keep |
| RN18 | Report what was checked; screenshot is not runtime proof | C | Evidence discipline | Keep |
| RNET1 (network) | Wi-Fi extension first, wired Network extension first | B | `StatusMenuBuilderTests` | Keep |
| RNET2 | Never choose route from the macOS version | C | Intent | Keep |
| RNET3 | Location permission boundary; no SSID persistence/passwords | C | Privacy judgment | Keep |
| RNET4 | Focused network tests + `StatusMenuBuilderTests` | B | Tests | Keep |
| RP1 (performance) | Keep low-power at rest; stop work with its surface | C | Architecture | Keep |
| RP2 | Compare before publishing `@Published` values | C | Code review; no reliable lint for all shapes | Keep |
| RP3 | Dedupe at the publisher, not each subscriber | C | Design | Keep |
| RP4 | Do not clear a surface to a loading state | C | UX judgment | Keep |
| RP5 | Timestamp values may re-publish | C | Semantic exception | Keep |
| RP6 | Reuse measurement scripts; record hardware/scenario/baseline | B/C | Scripts exist; evidence is judgment | Keep |
| RRV1 (release-validation) | Local full is not Universal/signing/notarization/DMG/runtime proof | C | Evidence vocabulary | Keep |
| RRV2 | `release.yml` verifies a frozen SHA, builds once, publishes the artifact | B | Release scripts | Keep |
| RRV3 | Distribution Environment and secret boundaries | B | Workflow policy | Keep |
| RRV4 | Tag/manifest/digest/appcast checks are fail-closed | B | Release validation scripts | Keep |
| RRV5 | Diagnostic run is an exception, not a PR gate | C | Process | Keep |
| RREL1 (release) | Merged/built/released are different states | C | Vocabulary | Keep |
| RREL2 | Local full is not a Universal release | C | Evidence | Keep |
| RREL3 | Release CI only on explicit dispatch for a frozen SHA | B | Workflow policy | Keep |
| RREL4 | Verify/native parallel, one Universal artifact, publish downloads it | B | Release scripts | Keep |
| RREL5 | SHA/tag/digest/appcast/download must agree; fail closed | B | Release checks | Keep |
| RREL6 | No tags/releases/DMGs/appcast during ordinary verification | C | Process | Keep |
| RREL7 | Developer ID + notarization is the signed path; Ad-hoc fallback honest | C | Evidence | Keep |
| RREL8 | Update `Info.plist` version with the appcast write | B | `check-info-plist-version-sync.sh` | Keep |
| RREN1 (rendering) | Menu Bar and Dock share one scene/settings source | B/C | Parity tests | Keep |
| RREN2 | Run alignment/integration tests | B | Tests | Keep |
| RREN3 | Iterate focused, run full before delivery | C | Test choice | Keep |
| RREN4 | Visible ink lands on `artworkCenterX` | B | `Issue30WiFiAlignmentTests` | Keep |

## Skills (27)

All skills are on-demand; none is auto-injected. "Domain" is judged from the
skill description against this repository's work. Skills are classified at
file granularity because each is a self-contained workflow: splitting 27
upstream skills into individual rules would not change any action without an
ablation, and none is loaded by default.

| Skill | Domain fit | Class of content | Action |
|---|---|---|---|
| `background-ui-testing` | high (project-specific) | C, with B script boundaries | Keep |
| `status-trio-settings` | high (project-specific) | B/C, generated schema | Keep |
| `mac-design`, `layout-grid`, `design-system` | high | C | Keep |
| `swiftui-pro`, `swift-testing-pro`, `macos-patterns`, `performance` | high | C | Keep |
| `brainstorming`, `writing-plans`, `executing-plans`, `subagent-driven-development`, `dispatching-parallel-agents` | medium (process) | C | Keep |
| `test-driven-development`, `systematic-debugging`, `verification-before-completion`, `requesting-code-review`, `receiving-code-review` | medium (process) | C | Keep |
| `using-superpowers`, `using-git-worktrees`, `writing-skills`, `diagnosing-superpowers` | medium (tooling) | C | Keep |
| `app-store-audit`, `app-store-compliance`, `gitee-release-sync`, `github-actions-efficiency` | task-specific | C | Keep (not default) |

No skill was deleted. They are not auto-injected, and a single task not loading
one is not evidence of no value; the ablation that could test that was not run.

## Referenced docs

The 19 referenced docs are project knowledge, not instructions. They are
classified `retain-not-injected`: they cost nothing until an agent opens one.
The one notable size issue is `docs/swift-ci-compatibility.md` (140 KB, 1,411
lines), which mixes current rules with a long historical failure log. Splitting
the archive from the current rules is a reasonable follow-up; deleting the
history would destroy release evidence, so it is not done here.
