# Pixel Islands

[![Omarchy](https://img.shields.io/badge/Omarchy-Quattro-111111)](https://omarchy.org)
[![License: MIT](https://img.shields.io/github/license/fivves/pixel-islands)](LICENSE)
[![kind: bar](https://img.shields.io/badge/kind-bar-5b5b5b)](https://omarchy.org/manual/shell-plugins)

[Changelog](CHANGELOG.md)

An [Omarchy](https://omarchy.org) bar replacement (`kind: "bar"`): the stock
bar, rendered as **rounded floating islands** on a transparent strip. Widget
layout, clicks, panels, drag-to-move, and the transparency toggle are unchanged
from stock, and third-party bar widgets keep working.

![Pixel Islands](preview.png)

The bar surface is fully transparent. Each island is a rounded pill that wraps
its widgets with fixed pixel padding. Islands are inset from the screen edges by
a plain pixel value, so they line up with Hyprland's window gaps instead of
hugging the bezel.

## Islands

| Island | What lives there |
|---|---|
| **Left** | The `left` section, minus any widget that has been pinned out |
| **Own island** | A standalone pill for widgets you want on their own (now playing by default) |
| **Centre** | `centerBegin`, `center` and `centerEnd`, pinned to the true screen midpoint |
| **Right inner** | Everything in `right` except the status cluster |
| **Right** | Battery / weather / clock, with the tray's animated drawer |
| **Tray** | The `tray` section, rendered at the end of the right pill |

## Drag and drop

- Drop a widget on another island and it lands there: on a widget it inserts
  beside it, on bare island space it appends to that island.
- Drop a widget on the **own-island pill** to pin it there; drag it back out to
  release it. Pinned ids live in
  `~/.local/state/pixel-islands/own-island.json`.
- Empty islands never collapse: they keep a `64px` footprint and grow to
  `120px` while a drag is in flight, so there is always something to aim at.
- The island under the pointer tints while you drag.

## Why plain pixels?

Stock Omarchy spacing goes through `Style.space(N)`, which scales with the
configured font size (base-size 14 makes `space(5)` render as 6px). If you
tune spacing to look right at one font size and then change fonts, the whole
bar reflows underneath you.

Pixel Islands puts every layout value in one **PIXEL CONSTANTS** block at the
top of `Bar.qml` as literal integers. Change a number, restart the shell, done.
No font math, no surprises. Think CSS padding, but in QML.

## Pixel constants

Open `Bar.qml` and look for the `PIXEL CONSTANTS` block near the top of the
root item. These are the knobs:

| Constant | Default | What it controls |
|---|---|---|
| `screenEdgeGap` | `10` | Gap from screen edge to the nearest island |
| `islandPadX` | `8` | Inner horizontal padding inside each island |
| `islandPadY` | `2` | Inner vertical padding inside each island |
| `islandSpacing` | `12` | Minimum gap between adjacent islands |
| `cornerRadius` | `14` | Island corner rounding |
| `islandOpacity` | `0.92` | Island fill opacity (0..1) |
| `reservedTop` | `6` | Visible gap above the islands (from screen top) |
| `reservedBottom` | `0` | Extra panel space below islands (0 = panel ends at island bottom) |
| `bottomOverlap` | `4` | Pixels of Hyprland's `gaps_out` to reclaim so the bottom gap lands at `gaps_out - bottomOverlap` |
| `emptyIslandWidth` | `64` | Footprint an island keeps when it has no widgets (keeps it droppable) |
| `dragTargetMinWidth` | `120` | Width an empty island takes while a widget is being dragged |

### Matching the vertical rhythm

A top bar sits above Hyprland's `gaps_out`, so the space you see below the
islands is the panel's bottom padding *plus* the window gap. To make the top
and bottom gaps visually equal at value N, set `reservedTop: N` and
`bottomOverlap: gaps_out - N` (with `gaps_out = 10`, that's `bottomOverlap: 4`
for a 6px top gap). Islands are top-anchored, so `reservedBottom` should stay
`0` unless you want extra dead strip below them.

## Third-party widgets

Stock hands every third-party bar widget a `PluginBarApi` whose `shell` can
resolve that plugin's own service. A replacement bar only receives a scoped
shell for itself, so this plugin builds the same per-widget surface and hosts
the plugin's declared `service` entry point. Widgets that read
`bar.shell.serviceFor(moduleId)` (media visualizers and friends) therefore work
here instead of hiding themselves.

## IPC

```bash
qs -p /usr/share/omarchy/shell ipc call pixel-islands status
qs -p /usr/share/omarchy/shell ipc call pixel-islands probe   <widget id>
qs -p /usr/share/omarchy/shell ipc call pixel-islands zones
qs -p /usr/share/omarchy/shell ipc call pixel-islands move    <widget id> <region> <before id>
qs -p /usr/share/omarchy/shell ipc call pixel-islands pin     <widget id>
qs -p /usr/share/omarchy/shell ipc call pixel-islands unpin   <widget id>
```

`status` lists every section's entries with mounted width, the registered drop
zones, the pinned own-island ids and the live drag state. A locked session parks
the bar and reports width `0` for everything, which is expected.

## Install

```bash
omarchy plugin add https://github.com/fivves/pixel-islands.git --enable
```

Or **Setup → Plugins → Add Plugin**, paste the git URL, and enable when asked.

## Switch back

```bash
omarchy bar reset
```

Or **Setup → Plugins → Enable Plugin** and choose **Bar**.

## Uninstall

```bash
omarchy plugin remove io.github.fivves.pixel-islands
```

Or **Setup → Plugins → Remove Plugin** and choose **Pixel Islands**.

This removes the plugin directory and restores the stock bar.

## Compatibility

Top-position bars only. Vertical (left/right docked) bars are not restyled — the
stock vertical bar still renders if you drag the bar to a screen edge.

Requires Omarchy 4.6 or newer: the bar no longer uses `qs.Ui`'s removed
`ScreenMoveRemap`, and hiding parks the surface instead of unmapping it.

## License

[MIT](LICENSE). The bar engine is adapted from Omarchy's first-party
`omarchy.bar` (copyright David Heinemeier Hansson). The island layout, pixel
constant spacing, drop zones and widget hosting on top of that copy is this
plugin (copyright 2026 Eddie Lucitt). Both stay under the same MIT license.
