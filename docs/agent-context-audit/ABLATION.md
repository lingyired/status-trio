# C. Ablation Evaluation Report

Status: **NOT RUN**. No task was executed under A/B/C, so this report contains
no scores. It records the pre-registered design, the context costs that could
be measured, and the concrete blockers. Nothing here should be read as
evidence that one context configuration is better.

## Pre-registered decision rule (frozen before any run)

100-point task score. A larger text set is retained only if its median score is
at least **2 points higher** than the smaller set **and** it introduces no
critical regression (safety, correctness, build). Pairwise: A vs B, then B vs C.
Report every run, not only the mean. Any critical regression cancels an average
gain. The threshold is not changed after seeing results. These rules are copied
from the task specification and were not tuned to this repository.

## Candidate real tasks

Both are already-merged changes; a run would start at the parent commit and be
scored against the merged result and its held-out tests.

| Task | Source commit | Parent | Size | Why representative |
|---|---|---|---:|---|
| T1 menu-bar status item placement | `080de1ba` | `88ec77df` | +357 / 4 files | Core UI lifecycle, tests, `StatusBarController` |
| T2 wrap visual choice pickers | `32c090c7` | `88ec77df` | +60/−44 / 6 files | Settings layout, localization, design system, tests |

Acceptance for T1: the main status item keeps its placement across the
scenarios covered by `StatusItemPlacementTests`; no new polling or window
activation; existing menu-bar tests pass. Acceptance for T2: picker cards wrap
instead of compressing at the supported widths, localized strings stay in
sync, `SettingsVisualChoicePickerTests` pass, and the design-system note is
updated. Forbidden errors: weakening/skipping a test, adding a background
timer, changing unrelated settings, or editing the held-out tests.

## Configurations

| Config | Contents | Files | Bytes | Est. tokens |
|---|---|---:|---:|---:|
| A Full | AGENTS.md + all rules + all skill markdown + all referenced docs | 156 | 1,125,446 | 290,133 |
| B1 Domain (T1/T2 settings UI) | AGENTS.md + native-design rule + mac-design/layout-grid/design-system/swiftui-pro + design-system and icon-sizing docs | 26 | 215,056 | 53,773 |
| B2 Domain (T1 menu bar) | AGENTS.md + rendering/performance rules + mac-design/swiftui-pro/performance/macos-patterns + icon presentation/sizing/state docs | 31 | 266,307 | 67,570 |
| C Minimal | AGENTS.md only | 1 | 21,511 | 5,378 |

These are cost ceilings from [inventory.csv](inventory.csv). They are not
measured context consumption: an agent may open fewer files. A Full alone is
~290k est. tokens, which may exceed a practical context budget; that is a
finding about the "Full" configuration, not a quality result.

## Isolation protocol (would be required)

Fresh worktree per run from the same baseline; clean tree; identical source,
dependencies, lockfiles, toolchain and environment; only the visible
instruction set differs; fresh conversation; randomized run order; frozen task
text and rubric; code-only diffs collected, stripped of branch/commit/config
metadata, and scored blind by an independent reviewer; automated tests run
separately from the reviewer.

## Scorecard

| Task | Condition | Run 1 | Run 2 | Run 3 | Median | Pass/Fail |
|---|---|---|---:|---:|---:|---|
| T1 | A | NOT RUN | NOT RUN | NOT RUN | — | — |
| T1 | B | NOT RUN | NOT RUN | NOT RUN | — | — |
| T1 | C | NOT RUN | NOT RUN | NOT RUN | — | — |
| T2 | A | NOT RUN | NOT RUN | NOT RUN | — | — |
| T2 | B | NOT RUN | NOT RUN | NOT RUN | — | — |
| T2 | C | NOT RUN | NOT RUN | NOT RUN | — | — |

Which text improved task quality, and by enough to justify its context cost?
**Unknown.** The experiment needed to answer that was not run; see the
blockers below.

## Why it was not run

1. **Context cannot be varied per run in this harness.** DSH injects the
   workspace `AGENTS.md` automatically, and the skill catalog is session-level.
   There is no per-session `AGENTS.md` override, skills allowlist, or context
   isolation exposed to this agent. Subagents share this session's workspace
   and catalog. `execute` (which could call `opencode.session.move`) is not
   available in this session.
2. **No independent judge.** Only this model/instance is available. Using it to
   grade its own runs would not be blind and would violate the protocol; no
   separate judge model is exposed.
3. **No token accounting or full trace.** No tokenizer is installed and the
   harness does not report per-file/context token counts, so only the
   documented heuristic estimate is available.
4. **Scale and time.** 3 configurations × 3 runs × 2 tasks = 18 fresh
   implementations, plus randomized ordering and blind review. That is not
   achievable in this session, and running a subset would not satisfy the
   pre-registered comparison.
5. **Parameter identity.** The protocol requires identical model version and
   inference parameters; this session does not expose enough control to prove
   that across runs.

A reduced "pilot" with one run per config would produce unblinded, underpowered
numbers and would invite exactly the post-hoc reasoning the protocol forbids,
so none was run.

## What would make it runnable

Per-session instruction-set override and skills allowlist; isolated worktrees
with the override applied; a second model/instance for blind scoring; harness
token accounting; and enough time for 18 runs. With those, the design above is
ready to execute without changing the thresholds.
