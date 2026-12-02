# Changelog

All notable changes to this project are documented here.

## [1.1.1] - 2026-12-02

Fix: the battery widget could not be moved off the far-right pill.

- `rightPillWidgetIds` was a hardcoded `["omarchy.power", "omarchy.weather",
  "omarchy.clock"]`, and BOTH right-section pills registered their drop zone as
  the same region. Moving one of those widgets only reordered `right`, pill
  membership never changed, and it snapped back to the far-right pill.
- Far-right membership now lives in
  `~/.local/state/pixel-islands/right-pill.json`, the same pattern as the
  own-island pill. The far-right pill is its own drop zone (`rightPill`):
  dropping a widget on it claims it, dropping it anywhere else releases it.
- Dropping beside a widget keeps that widget's pill instead of ejecting the
  dragged one, so reordering inside a pill still works.
- A pinned widget is claimed exclusively: the centre bands and the
  right-inner/right pills filter claimed ids so nothing renders twice.
- IPC: `pin <id> <pill>` now takes `own` or `rightPill`, `unpin` releases both,
  `status` reports both lists, and `resolve <x> <y> <id>` returns the drop
  target at a scene point so hit-testing can be checked without a pointer.

## [1.1.0] - 2026-12-02

Everything below the 1.0.1 line, in one release: the bar is now section-complete,
drag-and-drop actually lands where you aim, and third-party plugin widgets work
exactly as they do on the stock bar.

### Third-party widgets

- Bar widgets now receive the same `PluginBarApi` surface the built-in bar hands
  them (colours, font, bar size, position, tooltip/popout helpers), so a plugin
  cannot tell which bar is rendering it.
- The bar hosts a widget plugin's declared `service` entry point and answers
  `bar.shell.serviceFor(moduleId)` from it. A replacement bar only receives a
  scoped shell for itself, which refuses every other plugin id, so service-backed
  widgets (media visualizers and the like) previously read "nothing playing"
  forever and hid themselves by their own rules. Symptom was a slot with
  `width: 0, itemVisible: false` and a clean log.

### Drag and drop

- Every island is a drop target, detected by scene coordinates, not just by
  mounted widgets. Dropping on bare island space appends to that island;
  dropping on a widget inserts beside it; the island under the pointer tints.
- Empty islands keep a `64px` footprint instead of collapsing to zero, and grow
  to `120px` while a drag is in flight, so an empty pill stays aimable.
- The centre pill resolves drops to `centerBegin` / `center` / `centerEnd`.
- The standalone pill is pinnable: drop any widget on it to pin, drag it out to
  release. Membership lives in `~/.local/state/pixel-islands/own-island.json`
  because shell.json entries are rebuilt from `{ id } + settings` on every
  settings push, which would drop an inline flag.

### Sections

- `tray` is a real stock section and was being dropped silently. Those widgets
  now render at the end of the right pill, and they can be dragged back out
  again (their slots report `right`, so the move previously reported no change).
- `centerBegin` and `centerEnd` are rendered inside the centre pill, before and
  after `center`, which is where the stock settings UI files the clock by
  default.
- The live-settings delta covers all six regions, so an edit that touches only
  `tray` (or `centerBegin`/`centerEnd`) rebuilds the bar instead of being
  swallowed.

### Removed

- `sampleWallpaperForText` (the 1.0.1 contrast switch) is gone. Sampling the
  wallpaper was the wrong fix for opaque islands: the sampler returns the
  island's own fill on bright wallpapers, and the actual defect is the native
  double-click transparency toggle not suiting opaque pills. The bar always uses
  the theme's bar text colour now. If you relied on the switch, pin
  `transparentForeground = themeForeground` yourself.
- `barScreens` (the per-screen filter). The bar follows `Quickshell.screens`
  again; the right-island width bug it worked around is fixed at the source.

### Fixes

- Omarchy 4.6 compatibility: `qs.Ui`'s removed `ScreenMoveRemap` no longer kills
  the bar; hiding parks the surface instead of unmapping it.
- Centre island is anchored through a full-bar wrapper, so `centerIn` resolves
  to the true screen midpoint rather than the midpoint of the free gap between
  islands.
- Right island takes its width from its own `Row` (single bar surface), so a
  multi-monitor layout no longer double-counts slots into a blank strip.
- Right island tracks the tray's animated drawer frame-for-frame (no second
  width animation lagging the icons).
- `barId` in the IPC status payload is read from the installed manifest, so the
  same file works under `local.*` and `io.github.*` ids.

### IPC

- `qs -p /usr/share/omarchy/shell ipc call pixel-islands status | probe <id> |
  zones | move <id> <region> <before> | pin <id> | unpin <id>` for diagnostics
  and scripted placement.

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
