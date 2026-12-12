# D. Final Pruning Report

## Root instruction size

| Metric | Before | After | Change |
|---|---:|---:|---:|
| `AGENTS.md` bytes | 25,620 | 21,511 | −4,109 (−16.0%) |
| `AGENTS.md` est. tokens | 6,405 | 5,378 | −1,027 (−16.0%) |

Auto-loaded context in this session also includes the global files
`~/.dsh/AGENTS.md` (721 B / ~217 est. tokens) and `~/.agents/AGENTS.md`
(11,636 B / ~3,539 est. tokens); those are outside the repository and were not
changed.

## What changed

| Change | Reason | Evidence |
|---|---|---|
| `weak let` and `isolated deinit` details replaced by a pointer to `scripts/check-agent-context.sh` | Now mechanically enforced | Guard self-test + `AgentContextGuardTests` |
| Skill-directory naming rule replaced by the same guard pointer | Now mechanically enforced | Guard self-test |
| Toolchain section restructured around the two guards; historical detail left to `docs/swift-ci-compatibility.md` | Removed duplicated prose, kept the irreducible rules | `docs/swift-ci-compatibility.md` remains the record |
| Release boundaries condensed; candidate/publish invariants kept | `.agents/rules/release.md` and `release-validation.md` own the detail | Rules remain reachable from the risk table |
| Background UI procedure condensed; skill and docs own the steps | The skill already carries the procedure | `.agents/skills/background-ui-testing/SKILL.md` |
| Native design details condensed into the rule pointer | `.agents/rules/native-design.md` owns the detail | Rule file |
| `SettingsSemanticCatalog` field list removed | The catalog schema is the source of truth | `SettingsSemanticCatalog` |
| Menu Bar/Dock parity and icon sizing kept in compressed form | Cross-surface invariant with product consequences | Parity/alignment tests |

## What was deliberately kept

- Every rule classified C that had no other home: local-first process, merge
  and worktree safety, low-power ownership, release honesty, background-testing
  safety, architecture decisions, and product judgment.
- The risk-based routing table, because it is the mechanism that decides which
  rule file is loaded at all.
- Non-negotiable invariants (macOS 13, SDK 26, Universal/Helper/Sparkle,
  codename placement, no test weakening), because a mistake there is expensive
  and not fully checkable.
- All 8 rule files and all 27 skills. No skill was deleted: they are on-demand,
  and the ablation that could justify deletion was not run.
- All 310 non-referenced project docs. They are not injected context; deleting
  them would destroy project knowledge for no context saving.

## Not done, with reason

- `docs/swift-ci-compatibility.md` (140 KB) still mixes current rules with a
  long incident archive. Splitting it is a reasonable follow-up; it was not
  done here because it is a referenced historical record, not auto-injected
  context.
- No rule that existed only in `AGENTS.md` was deleted. Without an ablation,
  there is no pre-registered evidence to justify removing a judgment rule, and
  the specification forbids pretending there is.

## Context overhead after pruning

- Always-on repository instructions: ~5.4k est. tokens (was ~6.4k).
- Full instruction set if everything is loaded: ~287k est. tokens, dominated by
  skills (~172k) and referenced docs (~109k); this is a ceiling, not typical
  usage.
- Skills and docs remain on demand, so the reduction is entirely in the text
  that is paid for on every turn.
