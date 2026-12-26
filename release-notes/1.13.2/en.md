# Version %VERSION% (Build %BUILD%)

## Optimizations

### Menu Bar

- Optimized menu bar group rendering: unchanged icons, text bitmaps, and charging animation frames are now cached to avoid repeated redraws, reducing idle CPU usage and power consumption, with a more noticeable improvement while charging.

## Fixes

### Monitoring

- Fixed the memory ranking dropping root-owned and other-user processes: when the physical-memory footprint cannot be read, the ranking now falls back to the resident memory (RSS) still reported by the system, so processes such as Parallels virtual machines no longer disappear from the list.
