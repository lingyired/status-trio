# Agent Context Audit

Audit of Status Trio's agent-facing text: what is loaded, what it costs, what
was converted into automation, what was pruned, and what could not be
evaluated. Reports follow the requested deliverables:

| Deliverable | Report |
|---|---|
| A. Inventory | [INVENTORY.md](INVENTORY.md) + [inventory.csv](inventory.csv) |
| B. Automation | [AUTOMATION.md](AUTOMATION.md) |
| C. Ablation | [ABLATION.md](ABLATION.md) — **NOT RUN**, blockers recorded |
| D. Pruning | [PRUNING.md](PRUNING.md) |
| E. Verification | [VERIFICATION.md](VERIFICATION.md) |
| Rule classification | [CLASSIFICATION.md](CLASSIFICATION.md) |

## Result in one paragraph

`AGENTS.md` is the only auto-loaded repository instruction file. It was
reduced from 25,620 to 21,511 bytes (~6.4k to ~5.4k estimated tokens, −16%).
Three rules (`weak let`, `isolated deinit`, skill-directory naming) and two
consistency checks (referenced paths, rule reachability) are now enforced by
`scripts/check-agent-context.sh`, which runs from `scripts/test.sh` and from
`swift test` through `AgentContextGuardTests`. The A/B/C ablation could not be
run in this harness: instruction sets and skill catalogs cannot be varied per
run, no independent judge is exposed, and no token accounting is available.
No quality claim is made from that missing experiment, and no judgment rule was
deleted on the strength of it.
