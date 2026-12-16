# Version %VERSION% (Build %BUILD%)

## New Features & Improvements

### Multiple Icon Instances

- Add multiple icon instances. Each icon can define its own rings, center icon, bottom display, and click interaction.
- New "Square" and "Rounded Square" ring shapes.

### Menu Bar and Icon Appearance

- CPU frequency is now available as a center icon reading: it shows the chip-wide clock weighted by P/E/S core counts; when a reading is missing or stale it keeps the last estimate instead of flashing `--`.
- The input-source center icon can display English letter case as Follow Caps Lock / Shift, Always A, or Always a; this is set per icon, and old instances inherit the main icon's choice.
- When the menu bar's Battery element uses the "Follow Data Source" color, it now reuses the battery ring's status color.
- On first install and first run, the main icon defaults to the right side of the menu bar (about 200 pt from the right edge).

### Menu Bar Instances

- Each menu bar element can override the font size, bold and monospaced digits; unset values follow the current row style.
- Detail actions can open "Detail Only" or "Summary + Detail" side by side, saved per instance.

### Quick Actions

- New "Clean Keyboard": blocks regular keyboard input while the mouse and trackpad keep working; press ⌃⌥⇧⌘+Return to exit. Requires Accessibility permission.

### Settings and Search

- New "Colors" page to manage every icon and panel color in one place; "Primary" follows the system appearance and fixed colors keep their transparency.
- Search the settings sidebar: type a keyword to see results and click one to jump to the setting; multi-word and metric-name queries work too.
- The Settings window now has a minimum width of 1000 pt and can be dragged down to 900 pt.
- "App Settings → Window → Restore Settings Window Size" is available in release builds and can be found by search.
- Improved Traditional Chinese translations.

### Panel

- Clickable regions now share a hover highlight; glass panels use native Liquid Glass.
- Fixed AirPods row-height measurement, and the Bluetooth listening-mode placeholder and discovery process.
- In Automatic appearance, toggling dark mode no longer turns off the system's automatic schedule; "Keep Automatic" is off by default and follows external theme changes.

### Hardware and Memory

- "Memory Used" now matches Activity Monitor; new "Include Purgeable in Memory Used" option (off by default).
- Memory pressure is now sampled for the RAM ring and memory page, keeping the last value during slow reads.
- CPU temperature thresholds now default to Warning 75°C and Critical 90°C.
- Hardware ring cards follow the chosen display unit; unavailable external DDC displays are no longer repeatedly probed, and each display can retry brightness separately.

### Sleep and Wake

- Lid-sleep protection now reads back and restores itself after an external reset, and state writes use independent readback confirmation.
- Fixed battery or menu bar not refreshing after the lid has been closed overnight.

### Performance

- Reduced overhead from disk sampling, menu bar rebuilds, and settings writes; hardware sampling resumes after display wake.
- Limited battery-read concurrency after timeouts so stale readings cannot overwrite the current one.
