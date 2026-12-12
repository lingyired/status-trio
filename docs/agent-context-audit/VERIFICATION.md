# E. Verification

All results below are from this worktree (`dsh-5a889aa5-67e6`, base
`080de1ba`), executed during this audit. Nothing is inferred from another
run.

## Executed

| Command | Result |
|---|---|
| `bash scripts/check-agent-context.sh` | `Agent context checks passed`; ~1 s |
| `bash scripts/check-agent-context.sh --self-test` | `agent-context self-test passed` (clean fixture + 6 failing fixtures) |
| `bash scripts/check-workflow-policy.sh` | `workflow policy check passed` |
| `bash scripts/test-workflow-policy.sh` | `workflow policy contract passed` |
| `bash scripts/test-verify-local.sh` | `verify-local contract passed` (fixture updated with the new guard stub) |
| `bash scripts/test.sh AgentContextGuardTests` | final guard revision: 2 tests, 0 failures |
| `bash scripts/verify-local.sh quick 'AgentContextGuardTests\|ForbiddenPatternGuardTests'` | `Local verification passed: mode=quick head=080de1ba…`; 4 tests, 0 failures |
| `python3 docs/agent-context-audit/tools/inventory.py .` | wrote `inventory.csv`; totals in [INVENTORY.md](INVENTORY.md) |
| `git diff --stat` | `AGENTS.md` and `scripts/test.sh` modified; new guard, test, and audit reports untracked |

The quick profile also ran shell syntax over every `scripts/*.sh`, the
forbidden-pattern guard, and both `AgentContextGuardTests` (2) and
`ForbiddenPatternGuardTests` (2). Toolchain observed: Xcode 27.0
(27A266a), Swift 6.4, macOS SDK 27.0. The local SDK being newer than the 26
floor is allowed; the full profile's platform contract was not run.

## Not run

| Check | Status |
|---|---|
| `verify-local.sh full` / `release` | NOT RUN — no build-pipeline, signing, or release code changed |
| Real Developer ID signing / notarization / DMG / appcast | NOT RUN — no credentials used, no release side effects |
| macOS 13 runtime check | NOT RUN — static deployment contract only |
| Live UI / computer-use testing | NOT RUN — no UI change |
| A/B/C ablation | NOT RUN — see [ABLATION.md](ABLATION.md) |

## Working tree

Tracked changes (`git diff --stat`: 4 files, +139/−175):
`AGENTS.md`, `scripts/test.sh` (+6), `scripts/test-verify-local.sh` (+5, a stub
for the new guard in its fixture), and
`.agents/skills/background-ui-testing/SKILL.md` (+5, the Bluetooth background
exclusion moved here from AGENTS.md). New files:
`scripts/check-agent-context.sh`,
`Tests/StatusTrioCoreTests/AgentContextGuardTests.swift`, and the
`docs/agent-context-audit/` reports and inventory tool. No commit, push, tag,
or release was made.
