# Changelog

All notable changes to this project are documented here.

## [1.0.1] - 2026-10-05

Fix: bar text and icons vanished on bright or warm wallpapers.

- Stop taking the transparent-bar foreground from `omarchy-bar-text-color`. That script samples the wallpaper, but these islands paint an opaque fill, so on a bright wallpaper it returned the island's own background colour: text rendered at about 1.06:1 contrast and the pills looked empty.
- Added a `sampleWallpaperForText` property, default `false`, which keeps the theme's `Color.bar.text` (about 5.7:1 against the island fill). Set it to `true` to restore wallpaper sampling if the islands are ever made genuinely transparent.

## [1.0.0] - 2026-09-04

Initial release.

- Three floating rounded islands (left, center, right) on a transparent strip
- All layout spacing as literal pixel constants in a single `PIXEL CONSTANTS` block
- Top-anchored islands with `bottomOverlap` compensation for Hyprland's `gaps_out`
- Right island trims the tray's collapsed drawer extent (no dead blank strip)
- Smooth 600ms `Easing.OutCubic` width animation when the tray drawer expands
- Optional `barScreens` filter for single-monitor setups
- Stock widget layout, clicks, panels, drag-to-move, and transparency toggle preserved
