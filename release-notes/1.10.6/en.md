# Version %VERSION% (Build %BUILD%)

## New Features & Improvements

### Icons and Rings

- Added a memory-pressure percentage that can be used as the data source for the top marker, top arc, bottom indicator, and System Monitor → Ring Display.
- AirPods rings can now use separate colors for the left earbud, right earbud, and single-arc layout; the AirPods settings page now shows hints for Bluetooth permission and "Show Bluetooth device battery".
- "Charging" and "Connected to power" now have separate status colors and can be set independently; existing configurations automatically keep their previous charging color.

### System Monitor and Status Panel

- Hardware monitoring refresh intervals can now be set per metric: CPU usage, GPU usage, memory, network, temperature, and disk I/O. The high-usage apps list has its own interval. The panel now reads the latest values at the configured cadence while icons stay real-time, and the old single interval is migrated automatically.
- The app energy list on the Battery details page has been improved: it now estimates energy using both CPU and GPU, making app energy calculations more accurate, and the statistics window is now the last minute.
- The energy ranking keeps the top 10 apps, shows 5 by default, and can be expanded or collapsed with the state remembered; when background monitoring is enabled, the sampling interval can be set as low as 5 seconds (the page still refreshes every 5 seconds while open).
- Bluetooth device battery rows now show a charging bolt next to the percentage (separately for AirPods left, right, and case).
- The power flow diagram now shows battery supplementation by wattage when the adapter cannot supply enough power and the battery discharges at the same time; the status panel label "System Power" is renamed "Whole-machine Power".

## Fixes

- Automatic update checks no longer show a prompt or steal focus while another app is full screen (for example, a game); the check is deferred and retried once after leaving full screen. Manual checks are unaffected.
- Fixed the first line (version number) being clipped and a scroll arrow appearing in the status bar right-click menu on macOS 15; the menu is now anchored below the status item.
- Fixed High Power Mode being incorrectly limited to macOS 26.4; it is now gated by Apple Silicon and `pmset` capability, with the correct command used on macOS 26 and earlier.
- When the system is muted, the volume number and arc at the top of the hardware ring now show 0 instead of the pre-mute percentage.
- Fixed AirPods battery dropping back to the Mac battery or staying on a loading placeholder after about 60 seconds when AirPods is selected as the top arc data source.
- Fixed horizontal trackpad scrolling on the panel being affected by "natural scrolling"; it is now fixed to increase on right and decrease on left.
- Fixed the Wi-Fi local IP being hidden when location permission is not granted; the IP is now still shown (Connected · IP), and only the Wi-Fi name requires location permission.
- Fixed hardware detail pages opening blank and disk/memory data waiting for the next refresh; they now restore a cached reading from the last 5 minutes and show disk/memory data immediately.
- Fixed the AirPods ring color picker not showing the currently effective color.
- Fixed a false DS-R4 error on Macs that had never enabled keep-awake with the lid closed; the toggle now shows the correct initial state and works on the first click.
