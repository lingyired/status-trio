# Version %VERSION% (Build %BUILD%)

Built with ❤️ my clever wife.

## New Features & Improvements

### Panel and Menu Bar

- Choose the status panel's open animation in Settings: Fade (default), Drop, Slide, Quick, or None.
- The menu bar instance width is now a true minimum: longer readings widen the item instead of being clipped, and idle network rates below 1 KB/s read as B/s.
- Quick Actions can show 2–5 tiles per row, with a separate tile height (Compact, Standard, Loose); a short action list stretches across its row.
- Quick Actions includes a screen-cleaning overlay that covers the current display and shows its exit shortcut.
- The memory ranking now shows the physical-memory footprint and RSS side by side.
- Battery temperature can use the full °C unit in the menu bar and Dock rings (Settings › Hardware Monitor).
- A new option lets the mouse wheel adjust the volume, brightness and input sliders; turn it off and the wheel scrolls the panel instead.
- The attached detail page keeps its height between opens, fades in together with the summary, and the panel stays scrollable while its height settles.
- Vendor headset rows no longer keep an empty listening-mode placeholder once a read settles without a control.
- Settings keeps the menu-bar instance list reachable at narrow window widths, and the speed-unit choices now show examples.

### Battery and Charging

- “Charge to Full Now” has its own cancel switch, off by default; turning it on asks for confirmation. Cancelling writes the charge limit configured in Settings.
- The panel summary and the battery details page now share the same charge action button.
- High Power Mode now follows the unified `powermode` write key on systems whose `pmset -g` reports it (macOS 15.8 and later firmware).

### Charge Limit on macOS 13–15 (Beta)

- A new experimental charge limit holds an 80–100% ceiling through the power helper: `BCLM` on Intel, `CH0B`/`CH0C`/`CHTE` on Apple Silicon, or the `bfD0`/`bfE0`/`bfF0` firmware band on macOS 15.7 and later.
- Choose whether closing the lid pauses charging or keeps the Mac awake until the ceiling is reached.
- “Charge to Full Now” ends at 100% and restores the ceiling.
- After a macOS update the limit turns off automatically; turn it on again if you still want it.
- This is a beta: real-hardware behaviour is still being validated. Turn off macOS Optimized Battery Charging so it does not fight the limit, and use the restore action in Settings if a write is interrupted.
