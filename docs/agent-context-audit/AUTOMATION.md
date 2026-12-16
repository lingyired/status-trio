# B. Automation Report

Principle: a rule that a machine can decide should not depend on an agent
remembering prose.

## Added by this audit

| Rule (source) | Mechanism | Positive case | Negative case |
|---|---|---|---|
| No `weak let` (AGENTS.md) | `scripts/check-agent-context.sh`, wired into `scripts/test.sh` and `AgentContextGuardTests` | `weak var` passes | fixture with `weak let` fails |
| No `isolated deinit` / experimental `IsolatedDeinit` | same guard | `nonisolated deinit` comment/code is not a match | fixture with `isolated deinit` and `IsolatedDeinit` fails |
| Skill directory name equals frontmatter `name` | same guard | 27 real skills pass | fixture declares `beta` in `alpha/SKILL.md` and fails |
| Referenced repo paths exist | same guard | all backticked paths/links in AGENTS.md and rules resolve | deleting `docs/guide.md` in the fixture fails |
| Every `.agents/rules/*.md` is reachable from AGENTS.md | same guard | all 8 rules are mentioned | fixture orphan rule fails |

Implementation: [scripts/check-agent-context.sh](../../scripts/check-agent-context.sh).
It supports `--root <dir>` for fixtures and `--self-test`, which builds one
clean fixture and one failing fixture per check. `AgentContextGuardTests`
([Tests/StatusTrioCoreTests/AgentContextGuardTests.swift](../../Tests/StatusTrioCoreTests/AgentContextGuardTests.swift))
runs the clean check and the self-test inside `swift test`, so deleting or
renaming the script fails the suite instead of silently retiring the rules.

`scripts/test.sh` calls both guards unconditionally, including on filtered
runs. Runtime of the new guard on this tree: ~1 s.

## Already automated before this audit

| Rule | Mechanism |
|---|---|
| No actor-isolated method passed as a function value | `scripts/check-forbidden-patterns.sh` + `ForbiddenPatternGuardTests` |
| Local-first policy text, release-only CI, mode contract, rule-file reachability from AGENTS.md | `scripts/check-workflow-policy.sh` + `test-workflow-policy.sh` |
| macOS deployment target and SDK floor | `scripts/verify-platform-version.sh`, `scripts/build-app.sh` |
| `Info.plist` version/appcast agreement | `scripts/check-info-plist-version-sync.sh` |
| Release workflow policy and provenance | `check-release-workflow-policy.sh`, `validate-candidate-provenance.sh`, `test-release-*` |
| Visible UI tests cannot present windows by default | `VisibleUITestCase` / `VisibleUITests.isEnabled` + `test-background-ui-configuration.sh` |
| Settings export/import allowlist | `SettingsPreferenceCatalogTests` + transfer tests |
| Settings pane route order | `StatusMenuBuilderTests.testSystemSettingsURLFallbackOrder` |
| Menu Bar/Dock icon parity and Wi-Fi alignment | `IconSurfaceIntegrationTests`, `Issue30WiFiAlignmentTests` |
| Development codename placement | `AppMetadataTests` + build scripts |

## Considered but not automated

| Rule | Why not |
|---|---|
| `Bundle.module` casing / `lproj` fallback | A grep would flag legitimate code; the real oracle is a packaged build with the resource layout, which is a `full` profile concern. |
| Low-power idle, ownership and stop paths | Requires understanding lifetime and demand; not decidable from source shape. |
| Menu-bar-only setting needs a product decision | Product judgment. |
| Do not use `defaults write` to configure a dev task | It is an agent action, not repository code; a grep of the repo cannot see a shell command the agent runs. |
| Never weaken/skip/retry a test | Legitimate skips exist; a reviewer must judge intent. |
| Worktree safety, merge order, background-testing ownership | Process and human coordination. |
| Release honesty (Ad-hoc, notarization claims) | Evidence claims need judgment; the scripts can only check what was produced. |

No rule was converted into a test that cannot actually fail: every new check
has a failing fixture in `--self-test`, and the self-test is executed by
`swift test`.
