# Performance rule

Read this before changing polling, timers, animation, image caches, memory
ownership, observation subscriptions, or anything that runs while the popover
and windows are closed.

- Keep the app low-power at rest. Stop demand-driven work when its surface,
  permission, or device disappears, and bound caches and retry loops.

## Publish only on change

An `@Published` write notifies every observer even when the value is identical, so
an unconditional assignment in a poller re-renders the menu bar icon, the panel,
or a settings page once per tick for no change. Every periodic reader must
compare before it writes:

```swift
let next = panelState(from: snapshot)
if battery != next { battery = next }
```

- Build the value into a local `next` first, then publish it only when `!=`
  says so. Do this for scalars, lists, level maps and summary structs alike.
- The dedupe belongs at the publisher, not at each subscriber: a guard in
  `SystemStatusStore.publish(_:)` or a panel `publish…` helper covers every view.
- A periodic round must not empty a surface as a "loading" state. Keep the last
  answer on screen and replace it whole when the new one lands; clearing first
  is what makes a list flash once per cycle
  (`AppleDeviceDiscoveryController.startDiscovery`).
- Values whose meaning is a timestamp (`batteryLevelsUpdatedAt`,
  `nextRefreshAt`) may still publish when re-confirmed. The rule is about values
  a view renders.
- Reuse the existing measurement scripts rather than inventing a benchmark:
  `scripts/measure-menu-bar-charging-cpu.sh`,
  `scripts/measure-dock-charging-cpu.sh`, and `scripts/measure-memory.py`.
- Record hardware, process provenance, scenario, duration, and baseline. An
  offline render or test count is not a runtime performance pass.

See `docs/performance/menu-bar-charging-cpu-optimization.md`,
`docs/performance/dock-charging-cpu-optimization.md`, and
`docs/performance/memory-audit-2026-10-20.md`.
