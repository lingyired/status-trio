🎄 Merry Christmas, everyone!

# Version %VERSION% (Build %BUILD%)

## New Features & Improvements

### Menu Bar Groups

- New Menu Bar Groups: merge icons and text into one group and freely control the gap inside the group — great if you want a more compact menu bar.
- Multiple groups are supported, so any icon and text can be mixed and matched freely.

### Display Position

- The old four-way display position setting is now three independent switches: "Show Icon in Dock", "Show Icons in Menu Bar" (includes the main icon and icon instances) and "Show Text Instances in Menu Bar". The settings entry is renamed "Display Position & Dock".

### Menu Bar Text and Icons

- "Menu Bar Layout" is renamed "Menu Bar Text Layout". Text instances are now drawn directly in a view, so text snaps to device pixels and looks sharper, and its colour follows system light/dark appearance immediately.
- Text instances gain a "Line Spacing" setting (0–8 pt), saved per instance.
- Align the AirPods split outer ring with the closed battery ring: fix the top gap width and vertical position on square rings (#457).

### Quick Actions

- "Clean Keyboard" now also blocks the F1–F12 function keys; Power, Sleep, Restart and Shut Down still work.
- New "Also Block Trackpad and Mouse" option (off by default): clicks, drags and scrolling are ignored while cleaning to avoid accidental touches.
- Exit keyboard cleaning by holding Esc for 3 seconds (release or press another key to cancel) instead of ⌃⌥⇧⌘+Return; the exit hint stays visible while cleaning.

### Settings

- "Launch at Login" now stays in sync with the system: already-registered or already-removed items count as settled, the status is re-read when the app becomes active, and a brief delay after toggling triggers an automatic recheck (#450).

## Fixes

### Panel and Menu Bar

- Fixed the first open showing the summary at the top with a large blank area below; after a system wake or a delayed external display wake, the menu bar and panel now run the post-wake refresh again (#459).
- The panel's CPU/GPU/memory/SSD rings show `--` until the first sample instead of a fake 0%; missing metrics get one follow-up sample 0.4 s later, so opening the panel no longer waits for the next refresh cycle.
- Fixed the Wi-Fi disclosure chevron not being clickable.
- The selected checkmark in Wi-Fi details now refreshes immediately after switching networks (#460).
- Fixed the version row in the right-click menu possibly being collapsed on macOS 26 and later.
- Improved the positioning of top indicators when the menu bar icon is smaller than 26 pt.

### Monitoring

- Restored top GPU apps sampling: it is no longer limited by CPU architecture, supports macOS versions that expose accumulated GPU time directly on the client node, and raises the sample interval cap to 60 seconds.
