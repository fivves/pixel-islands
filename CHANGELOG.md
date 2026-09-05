# Changelog

All notable changes to this project are documented here.

## [1.0.0] - 2026-09-04

Initial release.

- Three floating rounded islands (left, center, right) on a transparent strip
- All layout spacing as literal pixel constants in a single `PIXEL CONSTANTS` block
- Top-anchored islands with `bottomOverlap` compensation for Hyprland's `gaps_out`
- Right island trims the tray's collapsed drawer extent (no dead blank strip)
- Smooth 600ms `Easing.OutCubic` width animation when the tray drawer expands
- Optional `barScreens` filter for single-monitor setups
- Stock widget layout, clicks, panels, drag-to-move, and transparency toggle preserved
