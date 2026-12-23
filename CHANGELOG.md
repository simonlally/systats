# Changelog

## 1.1 (Unreleased)

### Changed

- Systats samples only visible metrics. With only SSD visible, it checks disk space once a minute and skips the two-second CPU and memory checks.
- Small changes that leave the displayed percentages unchanged no longer trigger a menu bar redraw.

### Fixed

- Showing CPU again starts a fresh measurement. The first reading excludes time spent hidden.
- Systats discards readings still in progress when you hide metrics or the Mac goes to sleep. On wake, it refreshes visible metrics and starts a new CPU measurement.
- If Systats cannot read the startup data volume, SSD shows `--` and retries at the next scheduled check.
- VoiceOver announces invalid readings as unavailable, matching the menu bar.

## 1.0 (2026-11-01)

- Added a single menu bar item for CPU, memory, and startup disk usage.
- Added Settings to show, hide, and reorder metrics. Systats remembers these choices across launches.
- Paused sampling during sleep and when all metrics are hidden.
