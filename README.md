# Pixel Islands

[![Omarchy](https://img.shields.io/badge/Omarchy-Quattro-111111)](https://omarchy.org)
[![License: MIT](https://img.shields.io/github/license/fivves/pixel-islands)](LICENSE)
[![kind: bar](https://img.shields.io/badge/kind-bar-5b5b5b)](https://omarchy.org/manual/shell-plugins)

[Changelog](CHANGELOG.md)

An [Omarchy](https://omarchy.org) bar replacement (`kind: "bar"`): the stock
bar, rendered as **three rounded floating islands** (left, center, right) on a
transparent strip. Widget layout, clicks, panels, drag-to-move, and the
transparency toggle are unchanged from stock.

![Pixel Islands](preview.png)

The bar surface is fully transparent. Each of the three islands is a rounded
pill that wraps its section's widgets with fixed pixel padding. Islands are
inset from the screen edges by a plain pixel value, so they line up with
Hyprland's window gaps instead of hugging the bezel.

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
| `barScreens` | `[]` | Screens that show the bar. Empty = all. e.g. `["DP-1"]` for one monitor |

### Matching the vertical rhythm

A top bar sits above Hyprland's `gaps_out`, so the space you see below the
islands is the panel's bottom padding *plus* the window gap. To make the top
and bottom gaps visually equal at value N, set `reservedTop: N` and
`bottomOverlap: gaps_out - N` (with `gaps_out = 10`, that's `bottomOverlap: 4`
for a 6px top gap). Islands are top-anchored, so `reservedBottom` should stay
`0` unless you want extra dead strip below them.

Plugin id: `io.github.fivves.pixel-islands`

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

Top-position bars only. Vertical (left/right docked) bars are not restyled —
the stock vertical bar still renders if you drag the bar to a screen edge.

Known limitation: on multi-monitor setups, the right island's tray-drawer
width math sums slots across bars. The `barScreens` filter avoids it, but if
you run the same layout on several screens, right-island width may double-count.
Single-screen (or filtered) use is exact.

## License

[MIT](LICENSE). The bar engine is adapted from Omarchy's first-party
`omarchy.bar` (copyright David Heinemeier Hansson). The three-island layout
and pixel-constant spacing on top of that copy is this plugin (copyright 2026
Eddie Lucitt). Both stay under the same MIT license.
