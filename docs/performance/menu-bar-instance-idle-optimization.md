# Menu-bar instance idle CPU optimization

## Result

With five menu-bar instances enabled (CPU, GPU, RAM, SSD, network) and the
status panel closed, the clean `c1010c65` build and the optimized build were
measured under the same settings domain and bundle identity:

| Metric (61 × 1 s) | Baseline `c1010c65` | Optimized | Change |
| --- | ---: | ---: | ---: |
| Mean CPU | 2.57% | 1.55% | −39.7% |
| Median CPU | 3.30% | 2.20% | −33.3% |
| Peak CPU | 8.7% | 4.4% | −49.4% |

Physical footprint stayed at about 30.5–31.3 MiB in both runs; this change does
not reduce steady-state memory.

## Environment and method

- Date: 2026-12-02, Asia/Shanghai.
- Machine: Mac15,9, Apple M3 Max, 128 GB, macOS 27.3 (26C5056a), Xcode 27.
- App: release development bundle
  `com.lingsmbp.StatusTrio.dev.perf-menu-bar-idle` built from this worktree.
- Settings: system monitor and battery panel enabled, five menu-bar instances
  (CPU, GPU, RAM, SSD, network), panel closed, no temperature/fan/power
  instances, no background history.
- Baseline: the same worktree and bundle ID built from a clean `c1010c65` tree
  after stashing the optimization. Both builds embedded the same
  `.dev-profile.json` and shared one settings domain, so only the code differed.
- CPU: `top -l 61 -s 1 -pid <pid> -stats pid,command,cpu,mem,threads,csw,faults,time`.
- Memory: `scripts/measure-memory.py` and `vmmap -summary`.

Limitation: the Mac was at the login window for both runs, so the menu-bar
items were not visible. AppKit still produced its status-item replicant
snapshots. A second run with an unlocked, visible menu bar is still required
before treating this as a full acceptance measurement.

## What changed

1. **Stable status-item footprint.** Each instance now keeps a cached clear
   footprint image and the controller remembers the last image object it
   assigned. A reading update no longer reassigns `NSStatusItem.image`, so
   AppKit does not rebuild the item's menu-bar replicant snapshot for every
   tick.
2. **Text-only ink in a CALayer.** Instances whose rendered content is a single
   system-ink layer (the five presets) now write that layer through
   `StatusBarAnimationLayerPresenter` instead of an `NSImageView`. This avoids
   the image-view invalidation path that also drives replicant snapshots.
   Mixed system/custom-colour instances keep the template image view.
3. **Background disk-capacity floor.** A menu-bar SSD percentage no longer asks
   CacheDelete to validate every APFS volume every 15 s. While only background
   demand exists, disk capacity is read at most once per 60 s; the visible panel
   keeps the configured foreground cadence.
4. **Cheaper background energy scan.** `ProcessAppResolver.canonicalPath` now
   normalizes paths lexically instead of calling
   `URL(fileURLWithPath:).standardizedFileURL`, which performed an `lstat` for
   every process. `SystemProcessMetadataReader` reads `PROC_PIDTBSDINFO` once
   per process instead of twice.
5. **Stable accessibility name.** The status button keeps a spoken instance
   name even though its image is only a clear footprint.

## Stage measurements (locked session)

| Build | Mean CPU |
| --- | ---: |
| Clean `c1010c65` | 2.57% |
| + status-item footprint/layer changes | 2.01% |
| + 60 s background disk-capacity floor | 1.75% |
| + energy-scan path/syscall changes | 1.55% |

Each stage used the same five instances and settings. The stage rows are
diagnostic, not separate release claims.

## Known pre-existing failure

`SettingsVisualChoicePickerTests.testSharedCardWidthFitsMiddleRowAndDoesNotStretchTwoOptions`
fails on a clean `c1010c65` worktree as well as on this branch. It is unrelated
to the menu-bar/energy changes and is recorded here so the local test result is
not mistaken for a regression.

## Verification

- Focused tests: `MenuBarInstancesControllerTests` (9), `HardwareMetricsServiceTests`
  (39), `MenuBarInstanceRendererTests` (24), `ProcessAppResolverTests` and
  `TopAppCommandReaderTests` all pass.
- Full Swift suite: 4336 tests, 106 skipped, one pre-existing failure
  (`SettingsVisualChoicePickerTests.testSharedCardWidthFitsMiddleRowAndDoesNotStretchTwoOptions`),
  reproduced on a clean `c1010c65` worktree.
- Native contract checks: all 29 scripts pass, including the macOS 13 bundle,
  Sparkle, privileged-helper, MobileBattery and release-pipeline checks.
- Notarized development bundle: `dist-dev/Status Trio Dev.app`,
  `com.lingsmbp.StatusTrio.dev.perf-menu-bar-idle`, Developer ID signed,
  notarized and stapled, codename `Menu Bar Idle`.
