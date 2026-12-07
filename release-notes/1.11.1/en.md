This release is dedicated to my clever wife. We're getting married — thank you for your patience and company all along. From now on, I want to update every version with you.

# Version %VERSION% (Build %BUILD%)

## New Features & Improvements

### Menu Bar Layout

- The menu bar can now hold multiple independent instances, each its own status item; built-in presets cover network, CPU, GPU, memory, disk, power and fan, and stay editable after adding.
- An instance supports two lines, mixing data sources, text and inline icons, with font, size, color and alignment set per line; values change without jitter.
- Export all instances or import them in bulk; each instance can define separate click and hover actions, and be disabled on its own from the context menu.

### Sampling Frequency

- A new Sampling Frequency page manages the refresh cadence of the panel, menu bar, Dock and background history in one place, with one slider per collector.
- Three presets — Power Saver, Balanced, Responsive — set the whole set at once; the UI refresh can be throttled separately, and collectors with no consumers pause automatically.

### Quick Actions

- The keep-awake pills are now a reorderable Quick Actions grid, adding keep system awake, Dark Mode, Night Shift, lock screen and screen saver.
- The grid can show 4 or 5 per row; with "Prevent sleep when the lid is closed" and only the built-in display, closing the lid now turns the display off, and this can be disabled in Settings.

### Appearance

- New Settings › Status Panel › Appearance: Follow System, Light or Dark. It only affects Status Trio's own windows and applies immediately.

### Setup and Settings

- The first-run guide gains a page for ticking status-panel sections and menu-bar presets.
- The settings sidebar now has three collapsible groups with pages reorganized, with Status Panel and App Settings pinned at the bottom; new speed unit styles (standard/compact/minimal) apply to both the panel and the menu bar.

### CPU Frequency

- Estimated frequency now covers M1–M6, fixing M4/M5 showing `0.00 GHz`, with multi-cluster detection and super-core display for M5 Pro/Max and M6.

## Fixes

- Bluetooth device battery levels appear instantly from cache when the panel opens, no longer flash on reopen, and keep a stable row order across re-reads and radio toggles.
- Fixed Spatial Audio writes being ignored for AirPods.
- A collapsed listening row now occupies at most one line, so the panel height no longer jumps.
- The top-apps list on the network card follows your configured refresh cadence instead of a fixed 5 seconds.
- Fixed the choice-card column at the 940 pt settings width, the fixed footer on panel and app pages, and colored tile rendering.
- Hidden panels now release their content, idle CPU for menu-bar instances is lower, rendering only repaints on changed values, and volume listeners are event-driven.
