# Issue #467: merged menu-bar group idle CPU

## Result

v1.13 moved the main icon into the default menu-bar group. The group rendering
path had no render cache: every status/hardware tick re-rasterized the main
icon and every merged member, then recomposed and rewrote both status layers.
During charging the grouped main icon also bypassed `StatusBarChargingFrameCache`,
so each 20-Hz phase frame repeated the full rasterization.

The grouped path now reuses unchanged member bitmaps, composed layers, the
main icon's static base/overlay, the main icon's pre-rendered charging frames,
and the animated ring instance's pre-rendered steady charging frames. Fonts are
cached, and merged layers are drawn directly into DeviceRGB bitmaps instead of
through `NSImage.lockFocus`.

Local paired measurements (panel closed, Dock effect off, synthetic charging
input through `STATUS_TRIO_FORCE_CHARGING_INPUT=1`):

| Fixture | Mode | Baseline v1.13.1 mean / peak | Fixed mean / peak | RSS baseline → fixed |
| --- | --- | ---: | ---: | ---: |
| Default: main icon only | Resting (effect off) | 0.92% / 1.70% | 0.54% / 1.40% | 50–51 → 51–51 MB |
| Default: main icon only | Charging (effect on) | 4.38% / 5.30% | 1.77% / 2.50% | 51–52 → 52–52 MB |
| Main icon + 3 ring + 2 text instances | Resting (effect off) | 3.00% / 4.20% | 2.14% / 3.40% | 58–60 → 57–59 MB |
| Main icon + 3 ring + 2 text instances | Charging (effect on) | 10.04% / 12.30% | 3.10% / 4.60% | 58–61 → 58–59 MB |

The multi-instance charging run still pays for the one budgeted live ring
instance, but its 36 steady charging frames are now rasterized once per static
scene and reused across ticks (see the follow-up section below).

## Follow-up: single-ring steady frame cache

A second optimization pass pre-renders the budgeted animated ring instance's
36 steady charging frames once per static key (scene, size, theme) and reuses
them across ticks. Burst phases stay direct, heartbeat variants stay bounded
like the main icon's cache, and frames are dropped when the instance is
disabled, hidden, over budget, stopped, or under memory pressure.

Measured on 2026-12-26 under heavy background load (load average ~20–30, so
sub-point differences are noisy; each run used the same fixture, panel closed,
Dock effect off, `SETTLE_SECONDS=14`, `SAMPLE_SECONDS=20`, 21 one-second
samples, synthetic charging input):

| Build | Fixture / mode | Mean / peak (median) | RSS |
| --- | --- | ---: | ---: |
| `opt` (before ring cache) | Main icon + 3 ring + 2 text / charging | 3.20% / 5.40% (earlier round) | 58–60 MB |
| `opt2` (ring cache only) | Main icon + 3 ring + 2 text / charging | 2.31% / 3.40% (2.50%); 2.05% / 2.80% (2.30%) | 57–60 MB |
| `opt2` repeat, alternating pair | Main icon + 3 ring + 2 text / charging | 3.34% / 4.50% (3.50%); 3.10% / 4.10% (3.20%) | 58–60 MB |
| `final` (ring cache only, group frame cache reverted) | Main icon + 3 ring + 2 text / charging | 2.85% / 4.00% (3.00%); 3.19% / 4.10% (3.40%) | 58–60 MB |
| `final` | Main icon only / charging | 0.86% / 1.00% (0.90%); 0.84% / 1.00% (0.90%) | 52 MB |
| `final` | Main icon + 3 ring + 2 text / resting (effect off) | 1.99% / 3.60% (2.00%); 1.55% / 3.00% (1.70%) | 58–59 MB |
| `final` | Main icon only / resting (effect off) | 1.32% / 1.90% (1.50%); 0.99% / 1.80% (1.20%) | 51–53 MB |

An experimental full-group 36-frame composite cache (`opt3`) was also
measured: 2.61% / 4.50% (2.50%) and 2.32% / 3.40% (2.50%) heavy charging,
with 60–62 MB RSS. It gave no consistent CPU gain over caching just the ring
frames while adding ~1–2 MB RSS and an extra invalidation surface (main icon,
ring and text sources each had to prove the composite frame set unchanged).
That experiment was reverted before final verification; the final tree keeps
only the single-ring frame cache. The resting main-icon runs fluctuate more
than their charging runs under this load (the `opt2` main-icon resting control
measured 0.15% mean / 0.00% median on the identical idle path), so those rows
are reported as observed rather than treated as a regression.

## Environment and method

- Machine: Mac15,9, Apple M3 Max, 128 GB, macOS 27.3 (26C60).
- Baseline: `/Applications/Status Trio.app` v1.13.1 (133), copied to a separate
  measurement bundle id and ad-hoc signed; no code changes.
- Fixed: release build `com.lingsmbp.StatusTrio.dev.issue467final` from
  `origin/main` (`82af888a`) plus this branch's working-tree changes (earlier
  rounds used `issue467measure`, `issue467opt` and `issue467opt2`).
- Settings: identical fixture plists imported into each isolated bundle-id
  domain. The default fixture leaves all built-in presets disabled (main icon
  only); the heavy fixture enables `appIcon.cpu`, `appIcon.batteryPower`,
  `appIcon.fanTemperature`, `network`, and `cpu`.
- Sampling: `bash scripts/measure-menu-bar-charging-cpu.sh <on|off> <prefix>`
  with `SETTLE_SECONDS=10`, `SAMPLE_SECONDS=20` for the four-instance table and
  `SETTLE_SECONDS=8`, `SAMPLE_SECONDS=15` for the default/minimal fixture, or
  15–20 one-second `top -pid` samples after the settle window.
- Both runs had the status panel closed, no detail window, Dock charging effect
  disabled, and no background history change.

Limitations: synthetic charging input was used because the machine was on AC
and held at 80%. This is a local comparison, not a formal release or runtime
compatibility pass.

## Reference against v1.12.0 (ungrouped)

`v1.12.0` predates ring-icon menu-bar instances: its `menuBarInstances.v1`
configuration stores only text instances, and it has no menu-bar groups. Two
configurations were measured against the official `v1.12.0` (build 120) release:

1. **Main icon only**: the default/minimal fixture already used above.
2. **Five legacy instances**: the heavy fixture with the `v3` state and group
   state omitted, so `v1.12.0` shows the five enabled instances as independent
   text instances. The fixed build migrates the same plist with all five as
   text instances; its default group contains only the main icon and the five
   instances stay independent. This is the closest like-for-like ungrouped
   comparison, because `v1.12.0` cannot represent the heavy fixture's three
   ring menu-bar instances.

| Build / configuration | Resting mean / peak | Charging mean / peak | RSS |
| --- | ---: | ---: | ---: |
| v1.12.0 release, main icon only | 0.89% / 1.80%; repeat 1.01% / 1.80% | 1.41% / 2.30%; repeat 0.78% / 2.10% | 48–50 MB |
| v1.13.1 baseline, main icon only | 0.92% / 1.70% | 4.38% / 5.30% | 50–52 MB |
| Fixed, main icon only | 0.54% / 1.40% | 1.77% / 2.50% | 51–52 MB |
| v1.12.0 release, five legacy text instances (ungrouped) | 1.85% / 3.10% | 1.88% / 3.20% | 56–58 MB |
| v1.13.1 baseline, same legacy config migrated (ungrouped) | 2.00% / 4.00% | 5.28% / 7.70% | 58–60 MB |
| Fixed, same legacy config migrated (ungrouped) | 1.91% / 3.20% | 2.52% / 3.80% | 58–60 MB |

The official `StatusTrio-1.12.0.zip` was downloaded from the v1.12.0 GitHub
release, its SHA-256 matched the published checksum
(`ff8b89703169f32007c936d17b14bb7a7fe7365b426d0082a950144e6f8fe7af`), then it
was copied to an isolated bundle id and ad-hoc signed for the measurement.
Sampling used the same `scripts/measure-menu-bar-charging-cpu.sh` and settle /
sample counts as the table above. The machine was under heavy background load
during this follow-up (load average about 30), and the v1.12.0 charging repeat
ranged from 0.78% to 1.41%; treat sub-point differences as approximate.

Reading the comparison: the fixed build matches or beats v1.12.0 for the
resting main icon and matches it for ungrouped text instances at rest. With
charging enabled, the fixed build is close to v1.12.0 but still slightly above
it in this synthetic-input run (about +0.4 points for the main icon and +0.6
points for the legacy five-instance configuration). Both are far below the
v1.13.1 baseline. v1.12.0 has no equivalent for the heavy fixture's grouped
ring instances, so that row cannot be compared directly with v1.12.0.

## What changed

1. `MenuBarInstancesRuntime` fingerprints each composed group (layout, member
   bitmaps, size). An identical frame returns before touching items or layers;
   a phase-only change recomposes only the layer whose member bitmap changed.
2. Grouped text and ring members keep their own fingerprint-keyed bitmaps, so
   a charging overlay does not re-rasterize sibling text or rings.
3. `StatusBarController.menuBarInkForGroup` now caches the main icon's static
   base and overlay and reuses `StatusBarChargingFrameCache` for steady charging
   frames, matching the standalone menu-bar path.
4. `MenuBarGroupRenderer` composes `CGImage` members into DeviceRGB bitmaps,
   avoiding `NSImage.lockFocus` and per-image colour conversion.
5. `MenuBarFontCatalog` keeps a bounded font cache keyed by family, size,
   weight and monospaced-digit setting.
6. The animated ring instance's steady charging frames are pre-rendered once
   per static scene/size/theme and released with the instance, its animation
   eligibility, or memory pressure.

## Verification

- Focused tests: `MenuBarGroupTests`, `RingIconInstancesRuntimeTests`,
  `MenuBarInstanceRendererTests`.
- New regressions: unchanged text group and unchanged default main-icon group
  do not rewrite their layers or re-rasterize the main icon; a changed reading
  still repaints the group; composed custom ink lands in one DeviceRGB bitmap;
  steady ring frames are built once (1 rebuild / 36 rasters) and dropped when
  the instance is disabled.
- Full local profile: see the branch delivery report.
  `bash scripts/verify-local.sh full` at `82af888a` plus this working tree
  passed with EXIT=0 on 2026-12-26: shell syntax, forbidden-pattern checks,
  120 XCTest + 1500 Swift Testing tests in 209 suites, Release build, local
  non-Universal app bundle, and native compatibility/dependency contracts.
  Visible AppKit UI tests remain skipped by default; signing, notarization,
  DMG, formal release CI and macOS 13 runtime checks are not covered.
