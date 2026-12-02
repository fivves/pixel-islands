import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Ui
import "BarModel.js" as BarModel

Item {
  id: root

  // The omarchy-shell host injects omarchyPath from OMARCHY_PATH.
  // NOTE: plain (non-required) properties — the plugin-bar loader injects these
  // AFTER the component is created (configureBar on onLoaded), which cannot
  // satisfy QML `required` properties.
  property string omarchyPath
  // Injected by the host shell so bar slots can resolve enabled widgets.
  property var barWidgetRegistry
  // Injected by the host shell every time shell.json is reloaded. Holds the
  // `bar:` subtree: position, centerAnchor, layout. The host owns file IO;
  // the bar just renders whatever it's handed. The bar font follows the
  // OS-level fontconfig monospace binding — it is not stored in shell.json.
  property var barConfig
  // Injected by the host shell. Used for shell-wide actions such as opening
  // settings and persisting inline widget state.
  property var shell: null
  // Manifest for the active bar option. Present for custom bars and useful for
  // diagnostics; the built-in bar does not otherwise need it.
  property var manifest: null
  // Mirrors the on-disk `bar-off` flag so the user can hide the bar without
  // killing the entire shell. Hidden panels stay mapped but park off-screen
  // without an exclusion zone; updated by the FileView watcher further down.
  property bool barHidden: false
  property string home: Quickshell.env("HOME")
  property string stateHome: home + "/.local/state"
  property string omarchyConfigDir: home + "/.config/omarchy"
  property var fallbackBarConfig: ({
    position: "top",
    transparent: false,
    centerAnchor: "omarchy.clock",
    layout: { left: [], center: [], right: [] }
  })
  property var layoutConfig: fallbackBarConfig.layout
  property string centerAnchor: ""
  property bool requestedTransparent: false
  property bool useTransparentForeground: false
  property bool transparent: false
  property bool centerSectionHovered: false
  // One bar surface exists per monitor and each reports into this count, so a
  // pointer crossing from one monitor's bar to another's stays counted however
  // the enter and leave interleave. A single shared bool would be left false by
  // whichever event landed last.
  property int barHoverCount: 0
  // True while the pointer is over any bar, widgets included.
  readonly property bool barHovered: barHoverCount > 0
  property bool centerSectionRevealHeld: false
  property bool centerHoverRevealSuppressed: false
  property int barConfigSerial: 0
  property string position: "top"
  // Resolves through fontconfig at paint time (Style.font.family defaults
  // to "monospace"), so changing the system font (via `omarchy-font-set`)
  // updates the bar without a reload.
  property string fontFamily: Style.font.family
  // Bound to the central Color singleton so the bar tracks shell.toml's
  // [bar] section. Property names kept for the rest of this file's bindings.
  property color themeForeground: Color.bar.text
  property color themeContrastForeground: Color.background
  property color transparentForeground: Color.bar.text
  property color foreground: themeForeground
  property color barForeground: useTransparentForeground ? transparentForeground : themeForeground
  property bool foregroundAnimationEnabled: true
  property color background: Color.bar.background
  property color urgent: Color.bar.active

  Behavior on barForeground { enabled: root.foregroundAnimationEnabled; ColorAnimation { duration: 420; easing.type: Easing.InOutCubic } }
  Behavior on background { ColorAnimation { duration: 420; easing.type: Easing.InOutCubic } }
  Behavior on urgent { ColorAnimation { duration: 420; easing.type: Easing.InOutCubic } }
  property var tooltipTarget: null
  property var pendingTooltipTarget: null
  property string tooltipText: ""
  property string pendingTooltipText: ""
  property bool tooltipShown: false
  property int tooltipRequest: 0
  property var activePopout: null
  property var barDragSource: null
  property var barDragTarget: null
  property var barDragTargetGeometry: null
  property bool barDragAfter: false
  property var barDragWindow: null
  property var barDragScreen: null
  property url barDragImageUrl: ""
  property real barDragSceneX: 0
  property real barDragSceneY: 0
  property real barDragScreenX: 0
  property real barDragScreenY: 0
  property real barDragOffsetX: 0
  property real barDragOffsetY: 0

  // ── drop zones ────────────────────────────────────────────────────────
  // Every island registers itself here so a drag can land on it even when it
  // is empty. Before this, moduleDropAtScene only weighed MOUNTED widgets, so
  // an empty island (or a region whose only widget was hidden) had nothing to
  // aim at: a widget could not be dragged back into an empty centre, and a
  // drop near an island silently fell to whatever slot happened to be nearest.
  property var barDropZones: []
  // Region the pointer is over while dragging, in scene coordinates. Drives
  // the island tint.
  property string barDragHoverRegion: ""
  // True while the pointer is over the own-island pill: dropping there pins the
  // widget into that pill instead of appending it to a region.
  // Which pinned pill the pointer is over while dragging: "" | "own" | "rightPill".
  property string barDragPinTo: ""
  // An island with no content keeps a footprint instead of collapsing to zero,
  // so it is always a visible, aimable drop target; a drag in flight grows it
  // further so it is easy to hit.
  readonly property int emptyIslandWidth: 64
  readonly property int dragTargetMinWidth: 120
  property bool barMoveActive: false
  property string barMoveCandidate: ""
  property var barMoveWindow: null
  property var barMoveScreen: null
  property var clickTargets: []
  property var moduleSlots: []

  function registerClickTarget(target) {
    if (!target || clickTargets.indexOf(target) !== -1) return
    var next = clickTargets.slice()
    next.push(target)
    clickTargets = next
  }

  function unregisterClickTarget(target) {
    var next = clickTargets.filter(function(item) { return item !== target })
    clickTargets = next
  }

  function registerModuleSlot(slot) {
    if (!slot || moduleSlots.indexOf(slot) !== -1) return
    var next = moduleSlots.slice()
    next.push(slot)
    moduleSlots = next
  }

  function unregisterModuleSlot(slot) {
    var next = moduleSlots.filter(function(item) { return item !== slot })
    moduleSlots = next
  }

  function debugBarGeometry() {
    var out = []
    for (var i = 0; i < moduleSlots.length; i++) {
      var slot = moduleSlots[i]
      if (!slot || !slot.activeItem) continue
      var point = { x: slot.x, y: slot.y }
      try {
        point = slot.mapToItem(null, 0, 0)
      } catch (e) {
      }
      out.push({
        id: slot.moduleName,
        section: slot.region,
        x: Math.round(point.x),
        y: Math.round(point.y),
        width: Math.round(slot.width),
        height: Math.round(slot.height),
        visible: slot.visible === true && slot.width > 0 && slot.height > 0,
        itemVisible: slot.activeItem.visible === true,
        itemWidth: Math.round(slot.activeItem.implicitWidth || 0),
        itemHeight: Math.round(slot.activeItem.implicitHeight || 0)
      })
    }
    return out
  }

  function targetWindow(target) {
    return target && target.QsWindow ? target.QsWindow.window : null
  }

  function targetBelongsToWindow(target, window) {
    return !!target && !!window && targetWindow(target) === window
  }

  function slotWindow(slot) {
    if (!slot) return null
    return targetWindow(slot.activeItem) || targetWindow(slot)
  }

  function sameWindow(left, right) {
    if (!left || !right) return false
    if (left === right) return true
    return !!left.screen && !!right.screen && !!left.screen.name && !!right.screen.name && left.screen.name === right.screen.name
  }

  function targetTooltipHovered(target) {
    return !!target && target.visible !== false && target.opacity !== 0 && target.tooltipHovered === true
  }

  function clearTooltip() {
    tooltipTimer.stop()
    pendingTooltipTarget = null
    pendingTooltipText = ""
    tooltipTarget = null
    tooltipText = ""
    tooltipShown = false
  }

  function clearBarDrag() {
    barDragSource = null
    barDragWindow = null
    barDragScreen = null
    barDragImageUrl = ""
    barDragTarget = null
    barDragTargetGeometry = null
    barDragHoverRegion = ""
    barDragPinTo = ""
    barDragAfter = false
    barDragSceneX = 0
    barDragSceneY = 0
    barDragScreenX = 0
    barDragScreenY = 0
    barDragOffsetX = 0
    barDragOffsetY = 0
  }

  function windowScreenPoint(scenePoint, window) {
    var x = scenePoint ? scenePoint.x : 0
    var y = scenePoint ? scenePoint.y : 0
    if (!window || !window.screen) return { x: x, y: y }

    if (root.position === "bottom")
      y += Math.max(0, window.screen.height - window.height)
    else if (root.position === "right")
      x += Math.max(0, window.screen.width - window.width)

    return { x: x, y: y }
  }

  function barDragScreenPoint(scenePoint) {
    return windowScreenPoint(scenePoint, barDragWindow)
  }

  // ── drop zones ────────────────────────────────────────────────────────
  function registerDropZone(region, item) {
    if (!region || !item) return
    var next = []
    for (var i = 0; i < barDropZones.length; i++)
      if (barDropZones[i] && barDropZones[i].item !== item) next.push(barDropZones[i])
    next.push({ region: String(region), item: item })
    barDropZones = next
  }

  function unregisterDropZone(item) {
    var next = []
    var changed = false
    for (var i = 0; i < barDropZones.length; i++) {
      if (barDropZones[i] && barDropZones[i].item === item) { changed = true; continue }
      next.push(barDropZones[i])
    }
    if (changed) barDropZones = next
  }

  // Which registered island the pointer is over, in scene coordinates. The
  // smallest hit wins, so a zone nested in a larger one stays reachable.
  function dropZoneAtScene(scenePoint, sourceSlot) {
    var sourceWindow = slotWindow(sourceSlot) || barDragWindow
    var best = null
    for (var i = 0; i < barDropZones.length; i++) {
      var zone = barDropZones[i]
      var item = zone ? zone.item : null
      if (!item || !item.visible || item.width <= 0 || item.height <= 0) continue
      var zoneWindow = targetWindow(item)
      if (sourceWindow && zoneWindow && !sameWindow(zoneWindow, sourceWindow)) continue
      var point = { x: 0, y: 0 }
      try {
        point = item.mapToItem(null, 0, 0)
      } catch (e) {
        continue
      }
      if (scenePoint.x < point.x || scenePoint.x > point.x + item.width) continue
      if (scenePoint.y < point.y || scenePoint.y > point.y + item.height) continue
      var area = item.width * item.height
      if (!best || area < best.area) best = { region: zone.region, item: item, area: area }
    }
    return best
  }

  function regionHasVisibleSlot(region, sourceSlot) {
    var entries = layoutEntries(region)
    for (var i = 0; i < entries.length; i++)
      if (visibleModuleSlot(region, entryId(entries[i]), sourceSlot)) return true
    return false
  }

  // centerBegin / center / centerEnd all render inside the one centre pill, so
  // a drop there has to pick a band. Exactly one populated band keeps the drop
  // in that band (a widget dragged out of centerEnd goes back to centerEnd);
  // otherwise it lands in the middle.
  function centerDropRegion(sourceSlot) {
    var occupied = []
    var regions = ["centerBegin", "center", "centerEnd"]
    for (var i = 0; i < regions.length; i++)
      if (regionHasVisibleSlot(regions[i], sourceSlot)) occupied.push(regions[i])
    return occupied.length === 1 ? occupied[0] : "center"
  }

  // Islands that host the same pill (the three centre bands) count as one for
  // "am I hovering a widget in the island under the pointer".
  function sameIslandRegion(left, right) {
    function band(region) {
      return region === "centerBegin" || region === "center" || region === "centerEnd"
        ? "center" : region
    }
    return band(String(left || "")) === band(String(right || ""))
  }

  // Where the "append to this region" caret goes: after the region's last
  // visible widget, or at the island's inner edge when the region is empty.
  function zoneMarkerRect(region, sourceSlot) {
    var entries = layoutEntries(region)
    for (var i = entries.length - 1; i >= 0; i--) {
      var last = visibleModuleSlot(region, entryId(entries[i]), sourceSlot)
      if (last) return dropMarkerRect(last, region !== "right")
    }
    for (var j = 0; j < barDropZones.length; j++) {
      var zone = barDropZones[j]
      if (!zone || zone.region !== region || !zone.item || zone.item.width <= 0) continue
      var point = { x: 0, y: 0 }
      try {
        point = barDragScreenPoint(zone.item.mapToItem(null, 0, 0))
      } catch (e) {
        continue
      }
      var thickness = Style.spacing.xs
      if (vertical) {
        return {
          x: point.x,
          y: point.y + zone.item.height / 2 - thickness / 2,
          width: zone.item.width,
          height: thickness
        }
      }
      var inner = region === "right" ? point.x : point.x + zone.item.width
      return {
        x: inner - thickness / 2,
        y: point.y,
        width: thickness,
        height: zone.item.height
      }
    }
    return null
  }

  // Island width: content plus padding, widened to a usable target while a
  // drag is in flight so an empty pill can still be dropped on.
  function islandWidth(contentWidth) {
    if (contentWidth > 0) return contentWidth + islandPadX * 2
    return barDragSource !== null ? dragTargetMinWidth : emptyIslandWidth
  }

  function dropRegionHighlighted(region) {
    if (barDragSource === null) return false
    if (region === "center")
      return barDragHoverRegion === "center" || barDragHoverRegion === "centerBegin"
        || barDragHoverRegion === "centerEnd"
    return barDragHoverRegion === region
  }

  function dropMarkerRect(slot, after) {
    if (!slot) return null

    try {
      var slotPoint = slot.mapToItem(null, 0, 0)
      var screenPoint = barDragScreenPoint(slotPoint)
      var thickness = Style.spacing.xs
      if (vertical) {
        return {
          x: screenPoint.x,
          y: screenPoint.y + (after ? slot.height : 0) - thickness / 2,
          width: slot.width,
          height: thickness
        }
      }

      return {
        x: screenPoint.x + (after ? slot.width : 0) - thickness / 2,
        y: screenPoint.y,
        width: thickness,
        height: slot.height
      }
    } catch (e) {
      return null
    }
  }

  // Split the screen along its diagonals (in normalized space, so widescreens
  // don't bias toward left/right): whichever triangle holds the cursor names
  // the candidate edge.
  function nearestScreenEdge(point, screen) {
    var nx = screen.width > 0 ? Util.clamp(point.x / screen.width, 0, 1) : 0.5
    var ny = screen.height > 0 ? Util.clamp(point.y / screen.height, 0, 1) : 0.5

    var edge = "top"
    var best = ny
    if (1 - ny < best) { edge = "bottom"; best = 1 - ny }
    if (nx < best) { edge = "left"; best = nx }
    if (1 - nx < best) { edge = "right"; best = 1 - nx }
    return edge
  }

  function beginBarMove(window) {
    barMoveWindow = window
    barMoveScreen = window ? window.screen : null
    barMoveCandidate = position
    barMoveActive = true
  }

  function updateBarMove(screenPoint) {
    if (!barMoveActive || !barMoveScreen) return
    barMoveCandidate = nearestScreenEdge(screenPoint, barMoveScreen)
  }

  function clearBarMove() {
    barMoveActive = false
    barMoveCandidate = ""
    barMoveWindow = null
    barMoveScreen = null
  }

  function finishBarMove() {
    var edge = barMoveCandidate
    if (!barMoveActive || !edge || edge === position) {
      clearBarMove()
      return
    }

    clearBarMove()
    setBarPosition(edge)
  }

  function setBarPosition(value) {
    var next = normalizePosition(value)
    if (root.shell && typeof root.shell.mutateShellConfig === "function") {
      root.shell.mutateShellConfig(function(config) {
        if (!Util.isPlainObject(config.bar)) config.bar = {}
        config.bar.position = next
      })
    } else {
      root.position = next
    }
  }

  function captureBarDragGhost(slot) {
    var item = slot && slot.activeItem ? slot.activeItem : null
    barDragImageUrl = ""
    if (!item || typeof item.grabToImage !== "function") return

    var grabWidth = Math.max(1, Math.ceil(item.width || item.implicitWidth || slot.width || 1))
    var grabHeight = Math.max(1, Math.ceil(item.height || item.implicitHeight || slot.height || 1))
    item.grabToImage(function(result) {
      if (root.barDragSource !== slot || !result || !result.url) return
      root.barDragImageUrl = result.url
    }, Qt.size(grabWidth, grabHeight))
  }

  function requestPopout(owner) {
    if (activePopout === owner) return
    if (activePopout) {
      if ("closeForPopoutSwitch" in activePopout) activePopout.closeForPopoutSwitch()
      else if ("close" in activePopout) activePopout.close()
    }
    activePopout = owner
  }

  function releasePopout(owner) {
    if (activePopout === owner) activePopout = null
  }

  readonly property bool vertical: position === "left" || position === "right"
  readonly property int barSize: vertical ? Style.bar.sizeVertical : Style.bar.sizeHorizontal

  // ────────────────────────────────────────────────────────────────────────
  // PIXEL CONSTANTS — the whole point of this bar. Plain integer pixels.
  // Edit these, not Style.space(). Everything in the layout below derives
  // from this block, so these are the only numbers you ever need to touch.
  // ────────────────────────────────────────────────────────────────────────
  readonly property int screenEdgeGap: 10     // gap from screen edge to the nearest island (matches Hyprland gaps_out)
  readonly property int islandPadX: 8         // inner horizontal padding inside each island
  readonly property int islandPadY: 2         // inner vertical padding inside each island
  readonly property int islandSpacing: 12     // minimum gap between adjacent islands
  readonly property int cornerRadius: 14      // island corner rounding
  readonly property real islandOpacity: 0.92  // island fill opacity (0..1)
  readonly property int reservedTop: 6        // VISUAL gap above islands: island top sits this far below screen top
  readonly property int reservedBottom: 0     // extra panel space below islands (0 = panel ends at island bottom)
  readonly property int bottomOverlap: 4      // px of Hyprland's gaps_out (10) to reclaim so bottom visual gap = 10 - 4 = 6
  // ── own-island membership ────────────────────────────────────────────
  // Widgets listed here render in the pill right of the left island instead of
  // sharing it, matched by id. The entry STAYS in whatever shell.json section
  // files it under (an invented region name is stripped by the stock
  // normalizer, and PluginRegistry would not count the widget as "in the bar"),
  // so the split happens at render time.
  //
  // Editable at runtime: drop a widget on the pill to pin it, drag it out to
  // release it. Membership lives in the plugin's own state file because
  // shell.json entries are rebuilt from {id} + settings on every widget
  // settings push, which would drop an inline flag.
  readonly property var defaultOwnIslandWidgetIds: ["omarchy.media"]
  property var ownIslandWidgetIds: defaultOwnIslandWidgetIds
  property string ownIslandStatePath: stateHome + "/pixel-islands/own-island.json"

  function setOwnIslandIds(ids) {
    ownIslandWidgetIds = Array.isArray(ids) ? ids.slice() : []
    ownIslandStore.setText(JSON.stringify({ ids: ownIslandWidgetIds }, null, 2) + "\n")
  }

  function addOwnIslandWidget(id) {
    var wanted = String(id || "")
    if (!wanted || ownIslandWidgetIds.indexOf(wanted) >= 0) return false
    var next = ownIslandWidgetIds.slice()
    next.push(wanted)
    setOwnIslandIds(next)
    return true
  }

  function removeOwnIslandWidget(id) {
    var wanted = String(id || "")
    var index = ownIslandWidgetIds.indexOf(wanted)
    if (index < 0) return false
    var next = ownIslandWidgetIds.slice()
    next.splice(index, 1)
    setOwnIslandIds(next)
    return true
  }

  function absorbOwnIslandState(raw) {
    var body = String(raw || "")
    if (!body) return
    var parsed = null
    try {
      parsed = JSON.parse(body)
    } catch (e) {
      return
    }
    if (!parsed || !Array.isArray(parsed.ids)) return
    var next = []
    for (var i = 0; i < parsed.ids.length; i++) next.push(String(parsed.ids[i]))
    ownIslandWidgetIds = next
  }

  // The far-right pill keeps ONLY these (battery, weather, clock). Every other
  // entry filed under the `right` section renders in a second pill immediately
  // to its left, so anything dropped into `right` later joins that icon pill
  // instead of stretching the clock pill.
  // Far-right pill membership. Same idea as the own-island pill: drop a widget
  // on the far-right pill to pin it, drop it anywhere else to release it, so the
  // split is expressible with the pointer instead of a hardcoded id list.
  readonly property var defaultRightPillWidgetIds: ["omarchy.power", "omarchy.weather", "omarchy.clock"]
  property var rightPillWidgetIds: defaultRightPillWidgetIds
  property string rightPillStatePath: stateHome + "/pixel-islands/right-pill.json"

  function setRightPillIds(ids) {
    rightPillWidgetIds = Array.isArray(ids) ? ids.slice() : []
    rightPillStore.setText(JSON.stringify({ ids: rightPillWidgetIds }, null, 2) + "\n")
  }

  function addRightPillWidget(id) {
    var wanted = String(id || "")
    if (!wanted || rightPillWidgetIds.indexOf(wanted) >= 0) return false
    var next = rightPillWidgetIds.slice()
    next.push(wanted)
    setRightPillIds(next)
    return true
  }

  function removeRightPillWidget(id) {
    var wanted = String(id || "")
    var index = rightPillWidgetIds.indexOf(wanted)
    if (index < 0) return false
    var next = rightPillWidgetIds.slice()
    next.splice(index, 1)
    setRightPillIds(next)
    return true
  }

  function absorbRightPillState(raw) {
    var body = String(raw || "")
    if (!body) return
    var parsed = null
    try {
      parsed = JSON.parse(body)
    } catch (e) {
      return
    }
    if (!parsed || !Array.isArray(parsed.ids)) return
    var next = []
    for (var i = 0; i < parsed.ids.length; i++) next.push(String(parsed.ids[i]))
    rightPillWidgetIds = next
  }

  // Derived — do not edit directly. Panel reserves top gap + island (+ any
  // extra bottom). A negative bottom margin overlaps Hyprland's gaps_out so
  // the bottom visual gap lands at gaps_out - bottomOverlap.
  readonly property int islandContentHeight: Math.max(leftModulesHeight, centerModulesHeight, rightModulesHeight)
  readonly property int islandHeight: islandContentHeight + islandPadY * 2
  readonly property int panelHeight: reservedTop + islandHeight + reservedBottom

  // Measured content heights per region (fed from the module slot registry).
  readonly property int leftModulesHeight: maxRegionContentHeight("left")
  readonly property int centerModulesHeight: maxRegionContentHeight("center")
  readonly property int rightModulesHeight: maxRegionContentHeight("right")

  // Sum of VISIBLE content widths in the right region of ONE bar surface. The
  // right island no longer sizes itself from this (see rightIsland): it takes
  // its width from its own Row, because moduleSlots holds a slot per bar
  // surface and summing them counted every widget once per monitor.
  readonly property int rightVisibleContentWidth: rightRegionVisibleWidth()

  function regionSlots(region) {
    var out = []
    for (var i = 0; i < moduleSlots.length; i++) {
      var s = moduleSlots[i]
      if (s && s.region === region && s.activeItem && s.activeItem.visible === true) out.push(s)
    }
    return out
  }

  function maxRegionContentHeight(region) {
    var slots = regionSlots(region)
    var max = 0
    for (var i = 0; i < slots.length; i++) {
      var h = slots[i].height || slots[i].implicitHeight || 0
      if (h > max) max = h
    }
    return Math.max(1, Math.ceil(max))
  }

  function rightRegionVisibleWidth() {
    var slots = regionSlots("right")
    var total = 0
    for (var i = 0; i < slots.length; i++) {
      var s = slots[i]
      // Omarchy 4.5+ tray animates its own drawer: implicitWidth already
      // includes revealExtent, so there is no statically reserved space to
      // trim. Use the slot width as-is and let the tray drive the animation.
      total += s.width || s.implicitWidth || 0
    }
    return Math.max(1, Math.ceil(total))
  }

  function normalizePosition(value) {
    return BarModel.normalizePosition(value)
  }

  // Apply tray-pinning on top of the shared layout normalization so the
  // bar host and scriptable config helpers can't drift on entry shape.
  function normalizeLayout(layout) {
    var normalized = Util.normalizeLayout(Util.isPlainObject(layout) ? layout : fallbackBarConfig.layout)
    return {
      left:        pinTrayToInner(normalized.left, "left"),
      centerBegin: normalized.centerBegin || [],
      center:      pinTrayToInner(normalized.center, "center"),
      centerEnd:   normalized.centerEnd || [],
      right:       pinTrayToInner(normalized.right, "right"),
      // Kept so a widget the settings UI files under Tray is not dropped; it
      // renders at the end of the right section (see layoutEntries).
      tray:        normalized.tray || []
    }
  }

  // The tray drawer reveals inward (away from the bar edge). Place it at the
  // section's inner edge: start of the right section, end of the left/center
  // sections. The drawer's reserved space then sits next to the bar center,
  // not stranded mid-section.
  function pinTrayToInner(entries, section) {
    return BarModel.pinTrayToInner(entries, section)
  }

  function applyBarConfig() {
    var config = Util.isPlainObject(barConfig) ? barConfig : fallbackBarConfig

    position = normalizePosition(config.position)
    setRequestedTransparency(config.transparent === true)
    centerAnchor = Util.canonicalWidgetId(config.centerAnchor || "")

    // layoutEntries feeds plain JS arrays to the module Repeaters, and QML
    // cannot diff those: reassigning layoutConfig rebuilds every widget on
    // every monitor. When a shell.json write only changed inline widget
    // settings, patch the live layout and running widgets in place instead.
    var next = normalizeLayout(config.layout)
    var delta = BarModel.inlineSettingsDelta(layoutConfig, next)
    if (delta) {
      applySettingsDelta(delta)
      return
    }
    layoutConfig = next
    barConfigSerial++
  }

  function applySettingsDelta(delta) {
    for (var i = 0; i < delta.length; i++) {
      var change = delta[i]
      layoutConfig[change.region][change.index] = change.entry
      var settings = entrySettings(change.entry)
      for (var s = 0; s < moduleSlots.length; s++) {
        var slot = moduleSlots[s]
        if (!slot || slot.region !== change.region || slot.moduleName !== entryId(change.entry)) continue
        var item = slot.activeItem
        if (item && "settings" in item) item.settings = settings
      }
    }
  }

  onBarConfigChanged: applyBarConfig()

  function layoutEntries(region) {
    var serial = barConfigSerial
    var entries = layoutConfig ? layoutConfig[region] : null
    var list = Array.isArray(entries) ? entries : []
    // `tray` is a real stock bar section. This bar has no tray pill, and
    // dropping its entries silently made them invisible, so they render at the
    // end of the right section instead. shell.json keeps them where they are.
    if (region === "right" && layoutConfig && Array.isArray(layoutConfig.tray)
        && layoutConfig.tray.length > 0)
      return list.concat(layoutConfig.tray)
    return list
  }

  // ── own-island helpers ────────────────────────────────────────────────
  // Is this entry one of the widgets that gets a pill of its own?
  function isOwnIslandWidget(entry) {
    var id = entryId(entry)
    for (var i = 0; i < ownIslandWidgetIds.length; i++)
      if (ownIslandWidgetIds[i] === id) return true
    return false
  }

  // A region's entries minus the ones carved out into their own island.
  function layoutEntriesWithoutOwnIsland(region) {
    var entries = layoutEntries(region)
    var out = []
    for (var i = 0; i < entries.length; i++)
      if (!isOwnIslandWidget(entries[i])) out.push(entries[i])
    return out
  }

  // The section the own-island pill belongs to, for the drag highlight.
  function ownIslandDropRegion() {
    var entries = ownIslandEntries()
    return entries.length > 0 ? regionOfEntry(entries[0]) : "left"
  }

  // Own-island entries in bar order.
  function ownIslandEntries() {
    var sections = ["left", "centerBegin", "center", "centerEnd", "right"]
    var out = []
    for (var s = 0; s < sections.length; s++) {
      var entries = layoutEntries(sections[s])
      for (var i = 0; i < entries.length; i++)
        if (isOwnIslandWidget(entries[i])) out.push(entries[i])
    }
    return out
  }

  // The section an own-island entry came from, so its slot keeps reporting the
  // real region: inline settings deltas and the panel tab order both look
  // slots up by region + module name.
  function regionOfEntry(entry) {
    var sections = ["left", "centerBegin", "center", "centerEnd", "right"]
    var id = entryId(entry)
    for (var s = 0; s < sections.length; s++) {
      var entries = layoutEntries(sections[s])
      for (var i = 0; i < entries.length; i++)
        if (entryId(entries[i]) === id) return sections[s]
    }
    return "left"
  }

  // ── right-pill split helpers ──────────────────────────────────────────
  function isRightPillWidget(entry) {
    var id = entryId(entry)
    for (var i = 0; i < rightPillWidgetIds.length; i++)
      if (rightPillWidgetIds[i] === id) return true
    return false
  }

  // Which pinned pill an entry belongs to ("" = an ordinary section).
  function pillOf(id) {
    var key = String(id || "")
    if (!key) return ""
    if (isOwnIslandWidget({ id: key })) return "own"
    if (isRightPillWidget({ id: key })) return "rightPill"
    return ""
  }

  // Entries that stay on the far-right pill.
  function rightPillEntries() {
    var entries = layoutEntries("right")
    var out = []
    for (var i = 0; i < entries.length; i++)
      if (isRightPillWidget(entries[i]) && !isOwnIslandWidget(entries[i])) out.push(entries[i])
    return out
  }

  // Everything else in `right`: the status icons plus the tray.
  function rightInnerEntries() {
    var entries = layoutEntries("right")
    var out = []
    for (var i = 0; i < entries.length; i++)
      if (!isRightPillWidget(entries[i]) && !isOwnIslandWidget(entries[i])) out.push(entries[i])
    return out
  }

  // A region's entries minus the ones a pill has claimed. Use this instead of
  // layoutEntries() anywhere that renders, or a pinned widget paints twice.
  function sectionEntries(region) {
    var entries = layoutEntries(region)
    var out = []
    for (var i = 0; i < entries.length; i++)
      if (!isOwnIslandWidget(entries[i])) out.push(entries[i])
    return out
  }

  // Tab order for the panels in one bar region. Scoped to a single bar surface
  // so tabbing walks the bar the open panel belongs to instead of hopping the
  // panel to another monitor's copy of the same widget.
  function panelNavigationSlots(region, window) {
    var entries = layoutEntries(region)
    var slots = []
    for (var i = 0; i < entries.length; i++) {
      var id = entryId(entries[i])
      for (var j = 0; j < moduleSlots.length; j++) {
        var slot = moduleSlots[j]
        if (!slot || slot.region !== region || slot.moduleName !== id) continue
        if (window && !sameWindow(slotWindow(slot), window)) continue
        var item = slot.activeItem
        if (!item || item.visible !== true || slot.visible !== true || slot.width <= 0 || slot.height <= 0) continue
        if (typeof item.open !== "function" || typeof item.close !== "function" || item.opened === undefined) continue
        slots.push(slot)
        break
      }
    }
    return slots
  }

  // The Nth panel in a bar region, counted the way the bar reads: layout order,
  // and only the panels actually on screen. A widget with no panel (the tray)
  // and one that is hiding itself are passed over, so the number lands on the
  // Nth panel icon the user can see rather than the Nth layout entry.
  // One-based, because it exists for hotkeys; anything else lands on no slot.
  //
  // Counting any bar surface is enough: every monitor lays its bar out from the
  // one layout, and summoning the id routes through pickPanelSlot, which opens
  // the focused monitor's copy whichever surface was counted.
  function panelWidgetIdAt(region, index) {
    var slots = panelNavigationSlots(String(region || ""), null)
    var slot = slots[Math.round(Number(index)) - 1]
    return slot ? String(slot.moduleName || "") : ""
  }

  function switchPanelFrom(owner, direction) {
    if (!owner) return false

    var currentSlot = null
    for (var i = 0; i < moduleSlots.length; i++) {
      var slot = moduleSlots[i]
      if (slot && slot.activeItem === owner) {
        currentSlot = slot
        break
      }
    }
    if (!currentSlot) return false

    var slots = panelNavigationSlots(currentSlot.region, slotWindow(currentSlot))
    if (slots.length < 2) return false

    var currentIndex = -1
    for (var j = 0; j < slots.length; j++) {
      if (slots[j] === currentSlot) {
        currentIndex = j
        break
      }
    }
    if (currentIndex < 0) return false

    var step = direction < 0 ? -1 : 1
    var nextSlot = slots[(currentIndex + step + slots.length) % slots.length]
    if (!nextSlot || !nextSlot.activeItem || nextSlot.activeItem === owner) return false

    nextSlot.activeItem.open()
    return true
  }

  // Every live instance of a widget id. A bar surface is built per monitor, so
  // a widget that appears once in the layout is still live once per screen.
  function moduleWidgets(pluginId) {
    var id = String(pluginId || "")
    var items = []
    if (!id) return items
    for (var i = 0; i < moduleSlots.length; i++) {
      var slot = moduleSlots[i]
      if (!slot || !slot.activeItem || slot.moduleName !== id) continue
      items.push(slot.activeItem)
    }
    return items
  }

  function slotScreenName(slot) {
    var window = slotWindow(slot)
    return window && window.screen ? String(window.screen.name || "") : ""
  }

  // The output Hyprland has focused, which is where a keyboard-summoned panel
  // belongs. Empty until Hyprland reports one, which leaves panel routing on
  // its per-monitor fallback rather than guessing at an output.
  function focusedScreenName() {
    var monitor = Hyprland.focusedMonitor
    return monitor ? String(monitor.name || "") : ""
  }

  // Resolve the live bar-widget instance for a plugin id (e.g. "omarchy.bluetooth").
  // Only widgets that expose popup open/close methods count; plain indicators
  // (clock, workspaces, tray) return null. Used by shell.summon/toggle so
  // panel hotkeys route through the bar instead of a per-target IPC handler
  // that only reaches whichever per-monitor instance claimed the target.
  function findPanelWidget(pluginId) {
    var id = String(pluginId || "")
    if (!id) return null
    var candidates = []
    for (var i = 0; i < moduleSlots.length; i++) {
      var slot = moduleSlots[i]
      if (!slot || !slot.activeItem) continue
      if (slot.moduleName !== id) continue
      var item = slot.activeItem
      if (typeof item.open !== "function" || typeof item.close !== "function" || item.opened === undefined) continue
      candidates.push({ slot: slot, screenName: slotScreenName(slot), opened: item.opened === true })
    }
    // One copy per monitor, plus a zero-size placeholder for anchored center
    // modules. See BarModel.pickPanelSlot for which one a hotkey acts on.
    var chosen = BarModel.pickPanelSlot(candidates, focusedScreenName())
    return chosen ? chosen.activeItem : null
  }

  function summonBarWidget(pluginId) {
    var item = findPanelWidget(pluginId)
    if (!item || typeof item.open !== "function") return false
    item.open()
    return true
  }

  function hideBarWidget(pluginId) {
    var item = findPanelWidget(pluginId)
    if (!item || typeof item.close !== "function") return false
    item.close()
    return true
  }

  function isBarWidgetOpen(pluginId) {
    var item = findPanelWidget(pluginId)
    return !!item && item.opened === true
  }

  function entrySettings(entry) {
    return BarModel.entrySettings(entry)
  }

  function entryId(entry) {
    return BarModel.entryId(entry)
  }

  function moduleString(entry, key, fallback) {
    return BarModel.moduleString(entry, key, fallback)
  }

  function entryIndex(entries, name) {
    return BarModel.entryIndex(entries, name)
  }

  function entriesBefore(entries, name) {
    return BarModel.entriesBefore(entries, name)
  }

  function entriesAfter(entries, name) {
    return BarModel.entriesAfter(entries, name)
  }

  function canonicalWidgetId(name) {
    return Util.canonicalWidgetId(name)
  }

  // Registry metadata for a bar widget ({ displayName, sourceDir, firstParty,
  // schema, ... }). Null for qml/command modules and unknown ids.
  function widgetMetadata(name) {
    var widgets = barWidgetRegistry ? barWidgetRegistry.widgets : null
    if (!widgets) return null
    var entry = widgets[canonicalWidgetId(name)]
    return entry && entry.metadata ? entry.metadata : null
  }

  // First-party widgets get this bar itself as `bar` (they read barForeground,
  // fontFamily, barSize, ...). Third-party ones get the stock PluginBarApi.
  function isFirstPartyWidget(name) {
    var id = String(name || "")
    var meta = widgetMetadata(id)
    if (meta && meta.firstParty !== undefined) return meta.firstParty === true
    return id.indexOf("omarchy.") === 0
  }

  function expandPath(path) {
    return BarModel.expandPath(path, home)
  }

  function customModuleSafeName(name) {
    return BarModel.customModuleSafeName(name)
  }

  function customModuleType(entry) {
    return BarModel.customModuleType(entry)
  }

  function customModuleSource(entry) {
    var source = BarModel.customModulePath(entry, home, omarchyConfigDir)
    return source ? Util.fileUrl(source) : ""
  }

  // Own-island state: created on first run, read once, written on every change.
  Process {
    id: ownIslandMkdir
    command: ["mkdir", "-p", root.stateHome + "/pixel-islands"]
    onExited: {
      ownIslandStore.reload()
      rightPillStore.reload()
    }
  }

  FileView {
    id: ownIslandStore
    path: root.ownIslandStatePath
    watchChanges: false
    printErrors: false
    onLoaded: root.absorbOwnIslandState(text())
    onLoadFailed: function(error) { if (!ownIslandMkdir.running) ownIslandMkdir.running = true }
  }

  FileView {
    id: rightPillStore
    path: root.rightPillStatePath
    watchChanges: false
    printErrors: false
    onLoaded: root.absorbRightPillState(text())
    onLoadFailed: function(error) { if (!ownIslandMkdir.running) ownIslandMkdir.running = true }
  }

  Component.onCompleted: {
    applyBarConfig()
    ownIslandMkdir.running = true
  }

  // Revealing the indicators widens their section, which can slide a neighbour
  // under a stationary pointer. Collapsing on that un-hover would move it back
  // out and re-open the peek, so hold until the pointer leaves the bar.
  function setCenterSectionHovered(hovered) {
    centerSectionHovered = hovered
    if (hovered) {
      centerSectionRevealTimer.stop()
      centerSectionRevealHeld = true
    } else {
      centerSectionRevealTimer.restart()
    }
  }

  function setBarHovered(hovered) {
    barHoverCount = Math.max(0, barHoverCount + (hovered ? 1 : -1))
    if (barHoverCount === 0) centerSectionRevealTimer.restart()
  }

  Timer {
    id: centerSectionRevealTimer
    interval: 120
    // Collapse only. Opening the peek is the center section's own gesture, done
    // in setCenterSectionHovered, so a timer left pending by a pointer that dipped
    // off the bar and came back cannot reveal indicators it never pointed at.
    onTriggered: if (!root.centerSectionHovered && !root.barHovered) root.centerSectionRevealHeld = false
  }

  function run(command) {
    if (!command) return

    Util.execDetached(command)
  }

  function toggleTransparency() {
    var nextTransparent = !(root.requestedTransparent === true)
    if (root.shell && typeof root.shell.mutateShellConfig === "function") {
      root.shell.mutateShellConfig(function(config) {
        if (!Util.isPlainObject(config.bar)) config.bar = {}
        config.bar.transparent = nextTransparent
      })
    } else {
      root.setRequestedTransparency(nextTransparent)
    }
  }

  function rawLayoutSection(config, region) {
    if (!Util.isPlainObject(config.bar)) config.bar = {}
    if (!Util.isPlainObject(config.bar.layout)) config.bar.layout = {}
    if (!Array.isArray(config.bar.layout[region])) config.bar.layout[region] = []

    return config.bar.layout[region]
  }

  function rawEntryIndex(entries, name) {
    for (var i = 0; i < entries.length; i++) {
      if (root.entryId(entries[i]) === name) return i
    }

    return -1
  }

  function moveModuleInConfig(config, fromRegion, fromName, toRegion, beforeName) {
    var fromEntries = rawLayoutSection(config, fromRegion)
    var toEntries = rawLayoutSection(config, toRegion)
    var fromIndex = rawEntryIndex(fromEntries, fromName)
    if (fromIndex < 0 && fromRegion === "right" && toRegion !== "tray") {
      // A `tray` entry renders inside the right section (layoutEntries folds it
      // in), so a drag out of one arrives labelled "right". Find it in tray
      // instead, or the move silently reports no change and the widget is
      // stuck in a section it cannot leave.
      fromEntries = rawLayoutSection(config, "tray")
      fromIndex = rawEntryIndex(fromEntries, fromName)
      if (fromIndex >= 0) fromRegion = "tray"
    }
    if (fromIndex < 0) return false

    var toIndex = beforeName ? rawEntryIndex(toEntries, beforeName) : toEntries.length
    if (toIndex < 0) toIndex = toEntries.length

    if (fromRegion === toRegion && fromIndex === toIndex) return false

    var movedEntry = fromEntries[fromIndex]
    fromEntries.splice(fromIndex, 1)

    if (fromRegion === toRegion && fromIndex < toIndex) toIndex -= 1
    if (toIndex < 0) toIndex = 0
    if (toIndex > toEntries.length) toIndex = toEntries.length
    if (fromRegion === toRegion && fromIndex === toIndex) {
      fromEntries.splice(fromIndex, 0, movedEntry)
      return false
    }

    toEntries.splice(toIndex, 0, movedEntry)
    return true
  }

  function dropBarModule(source, toRegion, beforeName, pinTo) {
    if (!source || !source.region || !source.moduleName || !toRegion) return false
    if (source.region === toRegion && source.moduleName === beforeName) return false
    if (!root.shell || typeof root.shell.mutateShellConfig !== "function") return false

    var changed = false
    root.shell.mutateShellConfig(function(config) {
      changed = moveModuleInConfig(config, source.region, source.moduleName, toRegion, beforeName)
    })

    // A drop ON a pinned pill claims the widget for it even when the entry does
    // not have to move (it may already sit in that section); a drop anywhere
    // else releases it from both pills, so a pill never traps a widget.
    var pin = String(pinTo || "")
    var membership = false
    if (pin === "own") {
      membership = addOwnIslandWidget(source.moduleName)
      membership = removeRightPillWidget(source.moduleName) || membership
    } else if (pin === "rightPill") {
      membership = addRightPillWidget(source.moduleName)
      membership = removeOwnIslandWidget(source.moduleName) || membership
    } else {
      membership = removeOwnIslandWidget(source.moduleName)
      membership = removeRightPillWidget(source.moduleName) || membership
    }
    return changed || membership
  }

  function moduleDropAtScene(scenePoint, sourceSlot) {
    var sourceWindow = root.slotWindow(sourceSlot) || root.barDragWindow
    if (sourceWindow && sourceWindow.contentItem) {
      var barPoint = sourceWindow.contentItem.mapFromItem(null, scenePoint.x, scenePoint.y)
      if (barPoint.x < 0 || barPoint.x > sourceWindow.contentItem.width ||
          barPoint.y < 0 || barPoint.y > sourceWindow.contentItem.height)
        return null
    }

    var candidates = []
    for (var i = 0; i < moduleSlots.length; i++) {
      var slot = moduleSlots[i]
      if (!slot || slot === sourceSlot || !slot.visible || slot.width <= 0 || slot.height <= 0) continue
      if (sourceWindow && !root.sameWindow(root.slotWindow(slot), sourceWindow)) continue

      var slotPoint = { x: slot.x, y: slot.y }
      try {
        slotPoint = slot.mapToItem(null, 0, 0)
      } catch (e) {
      }

      candidates.push({
        slot: slot,
        x: slotPoint.x,
        y: slotPoint.y,
        width: slot.width,
        height: slot.height
      })
    }

    var nearest = BarModel.nearestDropTarget(candidates, scenePoint, root.vertical)
    var zone = dropZoneAtScene(scenePoint, sourceSlot)

    // Over a pinned pill: claim the widget for it, whatever sits nearest, UNLESS
    // the nearest widget already lives in that pill (then it is a reorder inside
    // the pill and the normal insert path below handles it).
    if (zone && (zone.region === "own" || zone.region === "rightPill")) {
      var pill = zone.region
      var hovered = nearest && nearest.slot ? { id: nearest.slot.moduleName } : null
      var insidePill = hovered && (pill === "own" ? isOwnIslandWidget(hovered) : isRightPillWidget(hovered))
      if (insidePill && nearest && nearest.slot)
        return { slot: nearest.slot, after: nearest.after, region: nearest.slot.region, pin: pill }
      return {
        slot: null,
        after: true,
        region: pill === "own" ? ownIslandDropRegion() : "right",
        pin: pill
      }
    }

    var zoneRegion = zone ? (zone.region === "center" ? centerDropRegion(sourceSlot) : zone.region) : ""

    // Hovering a widget inside the island under the pointer: insert right next
    // to it, exactly as before.
    if (nearest && nearest.slot && (!zoneRegion || sameIslandRegion(nearest.slot.region, zoneRegion)))
      return {
        slot: nearest.slot,
        after: nearest.after,
        region: nearest.slot.region,
        pin: pillOf(nearest.slot.moduleName)
      }

    // Hovering bare island space (or an empty island): append to that region.
    if (zoneRegion) return { slot: null, after: true, region: zoneRegion }

    return nearest ? { slot: nearest.slot, after: nearest.after, region: nearest.slot.region } : null
  }

  function visibleModuleSlot(region, name, sourceSlot) {
    var sourceWindow = root.slotWindow(sourceSlot) || root.barDragWindow
    for (var i = 0; i < moduleSlots.length; i++) {
      var slot = moduleSlots[i]
      if (!slot || slot === sourceSlot || slot.region !== region || slot.moduleName !== name ||
          !slot.visible || slot.width <= 0 || slot.height <= 0) continue
      if (sourceWindow && !root.sameWindow(root.slotWindow(slot), sourceWindow)) continue
      return slot
    }

    return null
  }

  function nextVisibleModuleName(region, afterName, sourceSlot) {
    var entries = layoutEntries(region)
    var found = false
    for (var i = 0; i < entries.length; i++) {
      var name = entryId(entries[i])
      if (!found) {
        found = name === afterName
        continue
      }

      if (visibleModuleSlot(region, name, sourceSlot)) return name
    }

    return ""
  }

  function dropBarModuleAtTarget(sourceSlot, targetSlot, afterTarget, pinTo) {
    if (!sourceSlot || !targetSlot) return false

    var beforeName = afterTarget ? nextVisibleModuleName(targetSlot.region, targetSlot.moduleName, sourceSlot) : targetSlot.moduleName
    return dropBarModule(sourceSlot, targetSlot.region, beforeName, pinTo)
  }

  function moduleTargetClickable(target) {
    return target
      && target.visible !== false
      && target.opacity !== 0
      && target.interactive !== false
      && target.pressable !== false
      && target.concealed !== true
      && typeof target.triggerPress === "function"
  }

  function moduleClickTargetAt(slot, localX, localY) {
    for (var i = clickTargets.length - 1; i >= 0; i--) {
      var target = clickTargets[i]
      if (!moduleTargetClickable(target)) continue

      var targetPoint = { x: localX, y: localY }
      try {
        targetPoint = slot.mapToItem(target, localX, localY)
      } catch (e) {
        continue
      }

      if (targetPoint.x >= 0 && targetPoint.x <= target.width &&
          targetPoint.y >= 0 && targetPoint.y <= target.height) {
        return target
      }
    }

    if (moduleTargetClickable(slot.activeItem)) return slot.activeItem
    return null
  }

  function pressModuleClickTarget(slot, button, localX, localY) {
    var target = moduleClickTargetAt(slot, localX, localY)
    if (!target) return false

    target.triggerPress(button)
    return true
  }

  function colorHex(colorValue) {
    var c = colorValue
    if (typeof c === "string") c = Qt.color(c)
    function hexChannel(value) {
      var s = Math.round(Util.clamp(value, 0, 1) * 255).toString(16)
      return s.length < 2 ? "0" + s : s
    }
    return "#" + hexChannel(c.r) + hexChannel(c.g) + hexChannel(c.b)
  }

  function setRequestedTransparency(value) {
    var nextTransparent = value === true
    requestedTransparent = nextTransparent
    if (!nextTransparent) {
      foregroundAnimationEnabled = false
      useTransparentForeground = false
      transparent = false
      transparentForeground = themeForeground
      restoreForegroundAnimation()
      return
    }
    scheduleTransparentForegroundRefresh()
  }

  function restoreForegroundAnimation() {
    Qt.callLater(function() {
      Qt.callLater(function() { root.foregroundAnimationEnabled = true })
    })
  }

  function scheduleTransparentForegroundRefresh() {
    if (!requestedTransparent) {
      transparentForeground = themeForeground
      return
    }
    transparentForegroundTimer.restart()
  }

  function refreshTransparentForeground() {
    if (!requestedTransparent || transparentForegroundProc.running) return

    transparentForegroundProc.command = [
      "omarchy-bar-text-color",
      root.position,
      String(root.barSize),
      colorHex(root.themeForeground),
      colorHex(root.themeContrastForeground)
    ]
    transparentForegroundProc.running = true
  }

  onRequestedTransparentChanged: scheduleTransparentForegroundRefresh()
  onPositionChanged: scheduleTransparentForegroundRefresh()
  onThemeForegroundChanged: scheduleTransparentForegroundRefresh()
  onThemeContrastForegroundChanged: scheduleTransparentForegroundRefresh()

  Timer {
    id: transparentForegroundTimer
    interval: 120
    repeat: false
    onTriggered: root.refreshTransparentForeground()
  }

  Process {
    id: transparentForegroundProc
    stdout: SplitParser {
      onRead: function(line) {
        var value = String(line || "").trim()
        if (!/^#[0-9A-Fa-f]{6}$/.test(value)) return

        root.foregroundAnimationEnabled = false
        root.transparentForeground = value
        if (root.requestedTransparent) {
          root.useTransparentForeground = true
          root.transparent = true
        }
        root.restoreForegroundAnimation()
      }
    }
  }

  FileView {
    path: root.stateHome + "/omarchy/current"
    watchChanges: true
    printErrors: false
    onFileChanged: root.scheduleTransparentForegroundRefresh()
  }

  function runProcess(process) {
    if (!process.running)
      process.running = true
  }

  function showTooltip(target, text) {
    clearTooltip()

    if (!targetTooltipHovered(target) || !text) {
      tooltipRequest += 1
      return
    }

    var request = tooltipRequest + 1
    tooltipRequest = request
    pendingTooltipTarget = target
    pendingTooltipText = text

    Qt.callLater(function() {
      if (request !== tooltipRequest) return
      if (!targetTooltipHovered(pendingTooltipTarget)) {
        clearTooltip()
        return
      }
      tooltipTarget = pendingTooltipTarget
      tooltipText = pendingTooltipText
      pendingTooltipTarget = null
      pendingTooltipText = ""
      tooltipTimer.restart()
    })
  }

  function hideTooltip(target) {
    if (tooltipTarget !== target && pendingTooltipTarget !== target) return

    tooltipRequest += 1
    clearTooltip()
  }

  Timer {
    id: tooltipTimer
    interval: 400
    onTriggered: {
      if (root.targetTooltipHovered(root.tooltipTarget)) root.tooltipShown = true
      else root.clearTooltip()
    }
  }

  Timer {
    interval: 100
    running: root.tooltipShown
    repeat: true
    onTriggered: if (!root.targetTooltipHovered(root.tooltipTarget)) root.hideTooltip(root.tooltipTarget)
  }

  // Presence of the `bar-off` flag = bar hidden. Watching the parent toggles
  // directory because FileView can't observe a file that doesn't exist yet,
  // and the flag is created/removed by `omarchy-toggle-bar`.
  Process {
    id: barHiddenProbe
    running: true
    command: ["bash", "-c", "[[ -f $HOME/.local/state/omarchy/toggles/bar-off ]] && echo yes || echo no"]
    stdout: SplitParser { onRead: function(line) { root.barHidden = String(line).trim() === "yes" } }
  }
  FileView {
    path: root.home + "/.local/state/omarchy/toggles"
    watchChanges: true
    printErrors: false
    onFileChanged: barHiddenProbe.running = true
  }

  // The directory watch can permanently stop delivering events after flag
  // changes land in quick succession, stranding the bar off screen until the
  // shell restarts. `omarchy-toggle-bar` nudges this after flipping the flag
  // so the probe re-reads it even when the watch has gone quiet.
  IpcHandler {
    target: "omarchy.bar"

    // Start rather than restart: a probe already in flight was launched by the
    // directory watch after the flag flipped, so its answer is current, and
    // killing it here can swallow the result entirely.
    function syncHidden(): void {
      barHiddenProbe.running = true
    }
  }

  Variants {
    model: Quickshell.screens

    delegate: Component {
      BarPanel {
        required property var modelData

        screen: modelData
      }
    }
  }

  Variants {
    model: Quickshell.screens

    delegate: Component {
      DragGhostPanel {
        required property var modelData

        screen: modelData
        ghostScreen: modelData
      }
    }
  }

  Variants {
    model: Quickshell.screens

    delegate: Component {
      BarMoveGhostPanel {
        required property var modelData

        screen: modelData
        ghostScreen: modelData
      }
    }
  }

  component BarPanel: PanelWindow {
    id: barWindow

    // Omarchy 4.6 removed qs.Ui's ScreenMoveRemap (the park-on-hide guard), so hiding
    // is a margin change with the surface kept mapped, and nothing remaps it now.
    // Hiding parks the bar just past its screen edge instead of unmapping it.
    // Unmapping frees the layer surface and the whole scene graph, so every
    // reveal has to rebuild them — new surface, re-shaped glyphs, re-uploaded
    // textures — which measures ~150ms against ~20ms to tear down. Parking
    // keeps the surface alive, so showing is only a margin change.
    visible: true
    exclusionMode: root.barHidden ? ExclusionMode.Ignore : ExclusionMode.Auto


    margins {
      top: root.barHidden && root.position === "top" ? -root.panelHeight : 0
      bottom: (root.barHidden && root.position === "bottom") ? -root.panelHeight : (root.position === "top" && !root.barHidden ? -root.bottomOverlap : 0)
      left: root.barHidden && root.position === "left" ? -root.panelHeight : 0
      right: root.barHidden && root.position === "right" ? -root.panelHeight : 0
    }

    anchors {
      top: root.position === "top" || root.vertical
      bottom: root.position === "bottom" || root.vertical
      left: root.position === "left" || !root.vertical
      right: root.position === "right" || !root.vertical
    }

    implicitWidth: root.vertical ? root.barSize : 0
    implicitHeight: root.vertical ? 0 : root.panelHeight
    // Always transparent — the islands carry the fill.
    color: "transparent"
    surfaceFormat.opaque: false
    WlrLayershell.namespace: "omarchy-bar"
    WlrLayershell.layer: WlrLayer.Top

    Loader {
      anchors.fill: parent
      sourceComponent: root.vertical ? verticalBar : horizontalBar

      // A child of the loader, not a sibling of the sections: an ancestor stays
      // hovered while the pointer is over a widget, where a sibling would lose
      // hover to the section the pointer entered.
      HoverHandler {
        onHoveredChanged: root.setBarHovered(hovered)
        // Unplugging a monitor destroys its bar without a leave event, which
        // would strand this surface's tally and hold the peek open for good.
        Component.onDestruction: if (hovered) root.setBarHovered(false)
      }
    }

    PopupWindow {
      id: tooltipWindow

      visible: root.tooltipShown && root.tooltipTarget !== null && root.tooltipText !== "" && root.targetBelongsToWindow(root.tooltipTarget, barWindow)
      color: "transparent"
      implicitWidth: Math.ceil(tooltipBubble.implicitWidth)
      implicitHeight: Math.ceil(tooltipBubble.implicitHeight)

      anchor {
        id: tooltipAnchor
        window: barWindow
        adjustment: PopupAdjustment.Slide
        edges: Edges.Top | Edges.Left
        gravity: Edges.Bottom | Edges.Right
        rect.width: 1
        rect.height: 1

        onAnchoring: {
          var target = root.tooltipTarget
          if (!root.targetBelongsToWindow(target, barWindow)) return

          var popupWidth = tooltipWindow.implicitWidth
          var popupHeight = tooltipWindow.implicitHeight
          var localX = target.width / 2 - popupWidth / 2
          var localY = target.height + 6

          if (root.position === "bottom") {
            localY = -popupHeight - 6
          } else if (root.position === "left") {
            localX = target.width + 6
            localY = target.height / 2 - popupHeight / 2
          } else if (root.position === "right") {
            localX = -popupWidth - 6
            localY = target.height / 2 - popupHeight / 2
          }

          var point = barWindow.contentItem.mapFromItem(target, localX, localY)
          tooltipAnchor.rect.x = Math.round(point.x)
          tooltipAnchor.rect.y = Math.round(point.y)
        }
      }

      BorderSurface {
        id: tooltipBubble
        implicitWidth: tooltipLabel.implicitWidth + 20
        implicitHeight: tooltipLabel.implicitHeight + 14
        color: Color.tooltip.background
        borderSpec: Border.surfaceSpec("tooltip", "border", Color.tooltip.border, 1)
        radius: Style.cornerRadius

        Text {
          id: tooltipLabel
          textFormat: Text.PlainText
          anchors.centerIn: parent
          text: root.tooltipText
          color: Color.tooltip.text
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
        }
      }
    }

    Component {
      id: horizontalBar

      // Floating 3-island layout. The panel surface is fully transparent;
      // each island is a rounded Rectangle that wraps its module row with
      // fixed pixel padding (islandPadX / islandPadY from the constants).
      Item {
        anchors.fill: parent

        // Full-width transparent gesture + hover layer behind the islands so
        // stock behaviors work on empty bar space: drag-to-move the bar,
        // double-click to toggle transparency, hover to peek the indicators.
        CenterGestureArea {
          anchors.fill: parent
        }
        // HoverHandler is not an Item, so wrap it in a fill Item to cover the bar.
        Item {
          anchors.fill: parent
          HoverHandler {
            onHoveredChanged: root.setCenterSectionHovered(hovered)
          }
        }

        // ── LEFT ISLAND ──────────────────────────────────────────────
        Rectangle {
          id: leftIsland
          anchors.left: parent.left
          anchors.leftMargin: root.screenEdgeGap
          anchors.top: parent.top
          anchors.topMargin: root.reservedTop
          height: root.islandHeight
          width: root.islandWidth(leftModulesRow.implicitWidth)
          color: root.dropRegionHighlighted("left")
            ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.24)
            : root.background

          Component.onCompleted: root.registerDropZone("left", leftIsland)
          Component.onDestruction: root.unregisterDropZone(leftIsland)
          radius: Math.min(root.cornerRadius, height / 2)
          opacity: root.islandOpacity
          clip: false

          Row {
            id: leftModulesRow
            anchors.left: parent.left
            anchors.leftMargin: root.islandPadX
            anchors.verticalCenter: parent.verticalCenter
            spacing: 0

            Repeater {
              model: root.layoutEntriesWithoutOwnIsland("left")

              ModuleSlot {
                required property var modelData
                entry: modelData
                region: "left"
              }
            }
          }
        }

        // ── OWN-ISLAND PILL (now playing / media) ────────────────────
        // Renders the widgets listed in ownIslandWidgetIds in their own pill
        // right after the left island, so now playing stops riding at the end
        // of the workspace pill. Sits islandSpacing from the left island; the
        // centre island is screen-centred, so nothing downstream shifts.
        //
        // The island is NEVER hidden via `visible`: hiding a bar surface's
        // parent flips the child widget's own visible to false and it paints
        // nothing even after the parent comes back. Width collapses to 0
        // instead, which shows nothing and keeps the widget alive.
        Rectangle {
          id: ownIsland
          anchors.left: leftIsland.right
          anchors.leftMargin: root.islandSpacing
          anchors.top: parent.top
          anchors.topMargin: root.reservedTop
          height: root.islandHeight
          width: root.islandWidth(ownModulesRow.implicitWidth)
          color: root.barDragHoverRegion === "own" || root.dropRegionHighlighted(root.ownIslandDropRegion())
            ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.24)
            : root.background
          radius: Math.min(root.cornerRadius, height / 2)
          opacity: root.islandOpacity
          clip: true

          // A new track changes the label width: animate the pill instead of
          // snapping it, and let the reveal clip while it grows.
          Behavior on width {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
          }

          Component.onCompleted: root.registerDropZone("own", ownIsland)
          Component.onDestruction: root.unregisterDropZone(ownIsland)

          Row {
            id: ownModulesRow
            anchors.left: parent.left
            anchors.leftMargin: root.islandPadX
            anchors.verticalCenter: parent.verticalCenter
            spacing: 0

            Repeater {
              model: root.ownIslandEntries()

              ModuleSlot {
                required property var modelData
                entry: modelData
                region: root.regionOfEntry(modelData)
              }
            }
          }
        }

        // ── CENTER ISLAND (content-sized, pinned to the ABSOLUTE screen centre) ──
        Item {
          id: centerWrapper
          // Full-bar wrapper (NOT the gap between the islands):
          // centerIsland's anchors.centerIn then resolves to the screen
          // midpoint, so the widget never drifts with island widths.
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.topMargin: root.reservedTop
          height: root.islandHeight

          Rectangle {
            id: centerIsland
            anchors.centerIn: parent
            height: root.islandHeight
            width: root.islandWidth(centerModulesRow.implicitWidth)
            color: root.dropRegionHighlighted("center")
              ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.24)
              : root.background

            Component.onCompleted: root.registerDropZone("center", centerIsland)
            Component.onDestruction: root.unregisterDropZone(centerIsland)
            radius: Math.min(root.cornerRadius, height / 2)
            opacity: root.islandOpacity
            clip: false

            Row {
              id: centerModulesRow
              anchors.centerIn: parent
              spacing: 0

              // Stock omarchy hangs centerBegin and centerEnd off the two edges
              // of the center box, and the settings UI files the clock under
              // centerEnd. Render all three here so those entries exist at all.
              Repeater {
                model: root.sectionEntries("centerBegin")

                ModuleSlot {
                  required property var modelData
                  entry: modelData
                  region: "centerBegin"
                }
              }

              Repeater {
                model: root.sectionEntries("center")

                ModuleSlot {
                  required property var modelData
                  entry: modelData
                  region: "center"
                }
              }

              Repeater {
                model: root.sectionEntries("centerEnd")

                ModuleSlot {
                  required property var modelData
                  entry: modelData
                  region: "centerEnd"
                }
              }
            }
          }
        }

        // ── RIGHT-INNER PILL (tray + status icons) ───────────────────
        // Everything in the `right` section that is not in rightPillWidgetIds,
        // in the same order shell.json lists it. Anchored to the right pill's
        // left edge so the two read as a pair, islandSpacing apart.
        //
        // Never hide an island with `visible`: hiding a bar surface's parent
        // flips the child widget's own visible to false and it paints nothing.
        // A zero width shows nothing and keeps the widgets alive.
        //
        // The tray keeps its place at the START of this row, exactly as it sits
        // at the start of the right section today, so its drawer still reveals
        // inward and this pill's width still tracks the reveal frame for frame.
        Rectangle {
          id: rightInnerIsland
          anchors.right: rightIsland.left
          anchors.rightMargin: root.islandSpacing
          anchors.top: parent.top
          anchors.topMargin: root.reservedTop
          height: root.islandHeight
          width: root.islandWidth(rightInnerModulesRow.implicitWidth)
          color: root.dropRegionHighlighted("right")
            ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.24)
            : root.background

          Component.onCompleted: root.registerDropZone("right", rightInnerIsland)
          Component.onDestruction: root.unregisterDropZone(rightInnerIsland)
          radius: Math.min(root.cornerRadius, height / 2)
          opacity: root.islandOpacity
          clip: false

          Row {
            id: rightInnerModulesRow
            anchors.right: parent.right
            anchors.rightMargin: root.islandPadX
            anchors.verticalCenter: parent.verticalCenter
            spacing: 0

            Repeater {
              model: root.rightInnerEntries()

              ModuleSlot {
                required property var modelData
                entry: modelData
                region: root.regionOfEntry(modelData)
              }
            }
          }
        }

        // ── RIGHT ISLAND ─────────────────────────────────────────────
        Rectangle {
          id: rightIsland
          anchors.right: parent.right
          anchors.rightMargin: root.screenEdgeGap
          anchors.top: parent.top
          anchors.topMargin: root.reservedTop
          height: root.islandHeight
          // Width follows the tray's own animated reveal; a second animation
          // here would make the background lag the icons.
          // Per-surface row width (same pattern as the left/centre islands).
          // root.moduleSlots holds every bar surface's slots, so summing them
          // counted each widget once per monitor and left a dead blank strip
          // on multi-display setups. A Row's implicitWidth is local to this
          // surface and still tracks the tray's animated reveal per frame.
          width: rightModulesRow.implicitWidth + root.islandPadX * 2
          color: root.barDragHoverRegion === "rightPill"
            ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.24)
            : root.background

          Component.onCompleted: root.registerDropZone("rightPill", rightIsland)
          Component.onDestruction: root.unregisterDropZone(rightIsland)
          radius: Math.min(root.cornerRadius, height / 2)
          opacity: root.islandOpacity
          clip: false

          Row {
            id: rightModulesRow
            anchors.right: parent.right
            anchors.rightMargin: root.islandPadX
            anchors.verticalCenter: parent.verticalCenter
            spacing: 0

            Repeater {
              model: root.rightPillEntries()

              ModuleSlot {
                required property var modelData
                entry: modelData
                region: "right"
              }
            }
          }
        }
      }
    }

    Component {
      id: verticalBar

      Item {
        anchors.fill: parent

        CenterModules { anchors.fill: parent }

        LeftModules {
          anchors.top: parent.top
          anchors.topMargin: Style.space(8)
          anchors.horizontalCenter: parent.horizontalCenter
        }

        RightModules {
          anchors.bottom: parent.bottom
          anchors.bottomMargin: Style.space(8)
          anchors.horizontalCenter: parent.horizontalCenter
        }
      }
    }
  }

  Component { id: emptyModuleComponent; Item { implicitWidth: 0; implicitHeight: 0; visible: false } }

  component DragGhostPanel: PanelWindow {
    id: ghostWindow

    required property var ghostScreen
    readonly property bool screenMatches: root.barDragScreen === ghostScreen ||
      (root.barDragScreen && ghostScreen && root.barDragScreen.name && ghostScreen.name && root.barDragScreen.name === ghostScreen.name)
    readonly property bool active: root.barDragSource && root.barDragScreen && screenMatches
    readonly property var sourceItem: root.barDragSource ? root.barDragSource.activeItem : null
    readonly property int ghostPadding: Style.space(1)
    readonly property int ghostWidth: sourceItem ? Math.max(1, Math.ceil(sourceItem.width)) : 1
    readonly property int ghostHeight: sourceItem ? Math.max(1, Math.ceil(sourceItem.height)) : 1

    visible: active && sourceItem !== null
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-bar-drag-ghost"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }

    // Visual-only drag feedback. Keep the input region empty so the ghost can
    // sit under the cursor without stealing the MouseArea's active pointer grab.
    mask: Region {}

    Item {
      visible: ghostWindow.visible
      x: Math.round(root.barDragScreenX - root.barDragOffsetX - ghostWindow.ghostPadding)
      y: Math.round(root.barDragScreenY - root.barDragOffsetY - ghostWindow.ghostPadding)
      width: ghostWindow.ghostWidth + ghostWindow.ghostPadding * 2
      height: ghostWindow.ghostHeight + ghostWindow.ghostPadding * 2

      BorderSurface {
        anchors.fill: parent
        color: root.transparent ? "transparent" : root.background
        borderSpec: Border.flat(root.barForeground, 1)
        radius: Math.min(Style.cornerRadius, height / 2)
        opacity: root.transparent ? 0.45 : 0.94
      }

      Image {
        anchors.fill: parent
        anchors.margins: ghostWindow.ghostPadding
        source: root.barDragImageUrl
        fillMode: Image.Stretch
        smooth: true
        opacity: 0.84
      }
    }

    Rectangle {
      readonly property var targetRect: root.barDragTargetGeometry

      visible: ghostWindow.active && targetRect !== null
      x: targetRect ? Math.round(targetRect.x) : 0
      y: targetRect ? Math.round(targetRect.y) : 0
      width: targetRect ? targetRect.width : 0
      height: targetRect ? targetRect.height : 0
      color: Color.accent
      radius: Math.min(width, height) / 2
    }
  }

  component BarMoveGhostPanel: PanelWindow {
    id: moveGhostWindow

    required property var ghostScreen
    readonly property bool screenMatches: root.barMoveScreen === ghostScreen ||
      (root.barMoveScreen && ghostScreen && root.barMoveScreen.name && ghostScreen.name && root.barMoveScreen.name === ghostScreen.name)
    visible: root.barMoveActive && screenMatches
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-bar-move-ghost"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }

    // Visual-only preview of the candidate edge. Keep the input region empty
    // so the overlay never steals the gesture area's active pointer grab.
    mask: Region {}

    // One fixed-geometry slab per edge, crossfaded on candidate changes.
    // Resizing a single slab between edges repaints mid-transition and
    // flickers; fading between static ones does not.
    Repeater {
      model: ["top", "bottom", "left", "right"]

      BorderSurface {
        id: edgeSlab

        required property string modelData
        readonly property bool edgeVertical: modelData === "left" || modelData === "right"
        readonly property int edgeSize: edgeVertical ? Style.bar.sizeVertical : Style.bar.sizeHorizontal

        x: modelData === "right" ? parent.width - edgeSize : 0
        y: modelData === "bottom" ? parent.height - edgeSize : 0
        width: edgeVertical ? edgeSize : parent.width
        height: edgeVertical ? parent.height : edgeSize
        color: root.transparent ? "transparent" : root.background
        borderSpec: Border.flat(root.barForeground, 1)
        visible: opacity > 0
        opacity: root.barMoveCandidate === modelData ? (root.transparent ? 0.45 : 0.7) : 0

        Behavior on opacity {
          NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
        }
      }
    }
  }

  function findCenterAnchorEntry() {
    var entries = root.layoutEntries("center")
    var idx = root.entryIndex(entries, root.centerAnchor)
    return idx === -1 ? null : entries[idx]
  }

  component LeftModules: ModuleList {
    entries: root.layoutEntries("left")
    region: "left"
  }

  component RightModules: ModuleList {
    entries: root.layoutEntries("right")
    region: "right"
  }

  component CenterModules: Item {
    id: centerRoot

    property var entries: root.layoutEntries("center")
    readonly property bool hasAnchor: root.entryIndex(entries, root.centerAnchor) !== -1
    readonly property var anchorEntry: root.findCenterAnchorEntry()

    Loader {
      anchors.fill: parent
      sourceComponent: root.vertical ? verticalCenterModules : horizontalCenterModules
    }

    Component {
      id: horizontalCenterModules

      Item {
        anchors.fill: parent

        CenterGestureArea { anchors.fill: parent }

        HoverHandler {
          onHoveredChanged: root.setCenterSectionHovered(hovered)
        }

        ModuleList {
          visible: !centerRoot.hasAnchor
          entries: centerRoot.entries
          region: "center"
          anchors.centerIn: parent
        }

        ModuleList {
          visible: centerRoot.hasAnchor
          entries: root.entriesBefore(centerRoot.entries, root.centerAnchor)
          region: "center"
          anchors.right: centerAnchorModule.left
          anchors.verticalCenter: centerAnchorModule.verticalCenter
        }

        ModuleSlot {
          id: centerAnchorModule
          visible: centerRoot.hasAnchor
          entry: centerRoot.anchorEntry
          region: "center"
          anchors.centerIn: parent
        }

        ModuleList {
          visible: centerRoot.hasAnchor
          entries: root.entriesAfter(centerRoot.entries, root.centerAnchor)
          region: "center"
          anchors.left: centerAnchorModule.right
          anchors.verticalCenter: centerAnchorModule.verticalCenter
        }
      }
    }

    Component {
      id: verticalCenterModules

      Item {
        anchors.fill: parent

        CenterGestureArea { anchors.fill: parent }

        HoverHandler {
          onHoveredChanged: root.setCenterSectionHovered(hovered)
        }

        ModuleList {
          visible: !centerRoot.hasAnchor
          entries: centerRoot.entries
          region: "center"
          anchors.centerIn: parent
        }

        ModuleList {
          visible: centerRoot.hasAnchor
          entries: root.entriesBefore(centerRoot.entries, root.centerAnchor)
          region: "center"
          anchors.bottom: centerAnchorModule.top
          anchors.horizontalCenter: centerAnchorModule.horizontalCenter
        }

        ModuleSlot {
          id: centerAnchorModule
          visible: centerRoot.hasAnchor
          entry: centerRoot.anchorEntry
          region: "center"
          anchors.centerIn: parent
        }

        ModuleList {
          visible: centerRoot.hasAnchor
          entries: root.entriesAfter(centerRoot.entries, root.centerAnchor)
          region: "center"
          anchors.top: centerAnchorModule.bottom
          anchors.horizontalCenter: centerAnchorModule.horizontalCenter
        }
      }
    }
  }

  component CenterGestureArea: MouseArea {
    id: gestureArea

    property bool dragging: false
    property bool suppressClick: false
    property real pressedX: 0
    property real pressedY: 0
    readonly property real dragThreshold: Style.space(4)

    acceptedButtons: Qt.LeftButton
    cursorShape: dragging ? Qt.ClosedHandCursor : Qt.ArrowCursor
    pressAndHoldInterval: 200

    function startDrag(x, y) {
      if (dragging) return
      dragging = true
      root.beginBarMove(root.targetWindow(gestureArea))
      var scenePoint = gestureArea.mapToItem(null, x, y)
      root.updateBarMove(root.windowScreenPoint(scenePoint, root.barMoveWindow))
    }

    onPressed: function(mouse) {
      dragging = false
      suppressClick = false
      pressedX = mouse.x
      pressedY = mouse.y
    }

    onPressAndHold: function(mouse) {
      // A widget above us propagates its composed press-and-hold down here without
      // ever handing over the grab, so we'd get no release or cancel to end the move.
      if (!gestureArea.pressed) return
      startDrag(mouse.x, mouse.y)
    }

    onPositionChanged: function(mouse) {
      if (!(mouse.buttons & Qt.LeftButton)) return

      if (!dragging) {
        var distance = Math.abs(mouse.x - pressedX) + Math.abs(mouse.y - pressedY)
        if (distance < dragThreshold) return
        startDrag(mouse.x, mouse.y)
        return
      }

      var scenePoint = gestureArea.mapToItem(null, mouse.x, mouse.y)
      root.updateBarMove(root.windowScreenPoint(scenePoint, root.barMoveWindow))
    }

    onReleased: function(mouse) {
      if (!dragging) return
      dragging = false
      suppressClick = true
      root.finishBarMove()
      mouse.accepted = true
    }

    onCanceled: {
      dragging = false
      suppressClick = false
      root.clearBarMove()
    }

    onClicked: function(mouse) {
      if (suppressClick) {
        suppressClick = false
        mouse.accepted = true
      }
    }

    onDoubleClicked: function(mouse) {
      if (suppressClick) {
        suppressClick = false
        return
      }
      if (mouse.button === Qt.LeftButton) {
        root.toggleTransparency()
        mouse.accepted = true
      }
    }
  }

  component ModuleList: Loader {
    id: moduleListRoot

    property var entries: []
    property string region: ""

    visible: entries.length > 0
    // A hidden list must not build its modules. The center section declares
    // both an anchored and an unanchored arrangement and shows whichever
    // fits, so leaving the other one loaded mounts every center module
    // twice — two IPC handlers registered for the same target, two clocks
    // ticking, two of every timer and fetch behind them.
    active: visible && entries.length > 0
    sourceComponent: root.vertical ? verticalModuleList : horizontalModuleList
    width: item ? item.implicitWidth : 0
    height: item ? item.implicitHeight : 0

    Component {
      id: horizontalModuleList

      Row {
        spacing: 0

        Repeater {
          model: moduleListRoot.entries

          ModuleSlot {
            required property var modelData
            entry: modelData
            region: moduleListRoot.region
          }
        }
      }
    }

    Component {
      id: verticalModuleList

      Column {
        spacing: 0

        Repeater {
          model: moduleListRoot.entries

          ModuleSlot {
            required property var modelData
            entry: modelData
            region: moduleListRoot.region
          }
        }
      }
    }
  }

  component ModuleSlot: Item {
    id: slot

    required property var entry
    property string region: ""
    readonly property string moduleName: root.entryId(entry)
    readonly property var moduleSettings: root.entrySettings(entry)
    readonly property string customType: root.customModuleType(entry)
    // Re-evaluate when the registry mutates (Component reference changes,
    // plugin enabled/disabled, etc.). Reading the `widgets` property creates
    // the binding dependency — the wrapped function call alone wouldn't.
    readonly property var registryComponent: {
      var w = root.barWidgetRegistry.widgets
      if (customType) return null
      var registryName = root.canonicalWidgetId(moduleName)
      return w[registryName] ? w[registryName].component : null
    }
    readonly property bool qmlCustom: customType === "qml"
    readonly property bool commandCustom: customType === "command"
    readonly property bool registered: registryComponent !== null
    readonly property var widgetMeta: root.widgetMetadata(moduleName)
    readonly property string pluginSourceDir: widgetMeta && widgetMeta.sourceDir
      ? String(widgetMeta.sourceDir).replace(/\/+$/, "") : ""
    // A plugin widget (not a qml/command module, not first-party) is served by
    // this bar instead of omarchy.bar, so it gets a per-widget api below.
    readonly property bool hostedPlugin: registered && !root.isFirstPartyWidget(moduleName)
    readonly property var activeItem: {
      if (registered) return registryLoader.item
      if (qmlCustom) return qmlLoader.item
      return componentLoader.item
    }
    readonly property bool hovered: moduleHover.hovered
    readonly property bool dragSource: root.barDragSource === slot
    readonly property bool panelOpen: root.activePopout === slot.activeItem
    // Modules bigger than the mark they want (a text label in a padded slot,
    // a multi-line stack on a vertical bar) can say how long the open-panel
    // dot should be along the bar, so it tracks what the module paints
    // instead of a fraction of whatever slot it happens to fill.
    readonly property real panelIndicatorExtent: {
      var key = root.vertical ? "openPanelIndicatorHeight" : "openPanelIndicatorWidth"
      var hint = activeItem && key in activeItem ? activeItem[key] : undefined
      if (hint !== undefined && hint !== null && hint > 0) return Math.round(hint)
      return Math.max(Style.space(10), Math.round((root.vertical ? slot.height : slot.width) * 0.55))
    }
    implicitWidth: activeItem && activeItem.visible ? (root.vertical ? root.barSize : activeItem.implicitWidth) : 0
    implicitHeight: activeItem && activeItem.visible ? activeItem.implicitHeight : 0
    width: implicitWidth
    height: implicitHeight
    z: modulePointer.dragging ? 100 : 0

    Component.onCompleted: root.registerModuleSlot(slot)
    Component.onDestruction: {
      if (root.barDragSource === slot) root.clearBarDrag()
      root.unregisterModuleSlot(slot)
    }

    HoverHandler { id: moduleHover }

    BorderSurface {
      visible: slot.dragSource
      anchors.fill: parent
      anchors.margins: Style.space(1)
      color: root.transparent ? "transparent" : root.background
      borderSpec: Border.flat(root.barForeground, 1)
      radius: Math.min(Style.cornerRadius, height / 2)
      opacity: root.transparent ? 0.22 : 0.32
    }

    Loader {
      id: componentLoader
      active: !slot.qmlCustom && !slot.registered
      sourceComponent: slot.commandCustom ? customCommandModuleComponent : emptyModuleComponent
      anchors.fill: parent
      opacity: slot.dragSource ? 0.22 : 1.0
      onLoaded: {
        slot.injectProps()
        Qt.callLater(slot.injectProps)
      }
    }

    Loader {
      id: registryLoader
      active: slot.registered
      sourceComponent: slot.registered ? slot.registryComponent : null
      anchors.fill: parent
      opacity: slot.dragSource ? 0.22 : 1.0
      onLoaded: {
        slot.injectProps()
        Qt.callLater(slot.injectProps)
      }
    }

    Loader {
      id: qmlLoader
      active: slot.qmlCustom
      source: slot.qmlCustom ? root.customModuleSource(slot.entry) : ""
      anchors.fill: parent
      opacity: slot.dragSource ? 0.22 : 1.0
      onLoaded: {
        slot.injectProps()
        Qt.callLater(slot.injectProps)
      }
    }

    Rectangle {
      id: openPanelIndicator

      readonly property int inset: Style.space(2)

      visible: opacity > 0
      opacity: slot.panelOpen && !slot.dragSource ? 0.9 : 0
      color: Color.accent
      radius: Math.min(width, height) / 2
      width: root.vertical ? Style.space(2) : slot.panelIndicatorExtent
      height: root.vertical ? slot.panelIndicatorExtent : Style.space(2)
      // The mark sits on the module's inner edge — the one facing the
      // desktop — so it underlines a top bar, overlines a bottom one, and
      // points inward from a left or right one. It reads as pointing at the
      // panel that opens on that side.
      x: root.vertical
        ? (root.position === "left" ? parent.width - width - inset : inset)
        : Math.round((parent.width - width) / 2)
      y: root.vertical
        ? Math.round((parent.height - height) / 2)
        : (root.position === "top" ? parent.height - height - inset : inset)
      z: 50

      Behavior on opacity {
        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
      }
    }

    MouseArea {
      id: modulePointer

      property bool dragging: false
      property bool suppressClick: false
      property real pressedX: 0
      property real pressedY: 0
      readonly property bool canReorder: root.shell && typeof root.shell.mutateShellConfig === "function"
      readonly property real dragThreshold: Style.space(4)

      anchors.fill: parent
      acceptedButtons: Qt.LeftButton
      enabled: slot.visible && slot.width > 0 && slot.height > 0
      propagateComposedEvents: true
      cursorShape: root.moduleClickTargetAt(slot, mouseX, mouseY) ? Qt.PointingHandCursor : Qt.ArrowCursor
      // Do not assign drag.target here: ModuleSlot is owned by Row/Column
      // positioners, and mutating slot.x/slot.y can leave stale offsets that
      // make neighboring modules overlap after a small aborted drag.

      onPressed: function(mouse) {
        dragging = false
        suppressClick = false
        pressedX = mouse.x
        pressedY = mouse.y
        root.clearBarDrag()
      }

      onPositionChanged: function(mouse) {
        if (!canReorder || !(mouse.buttons & Qt.LeftButton)) return

        var distance = Math.abs(mouse.x - pressedX) + Math.abs(mouse.y - pressedY)
        if (distance >= dragThreshold) {
          if (!dragging) {
            root.barDragWindow = root.targetWindow(slot.activeItem) || root.targetWindow(slot)
            root.barDragScreen = root.barDragWindow ? root.barDragWindow.screen : null
            root.barDragOffsetX = pressedX
            root.barDragOffsetY = pressedY
            root.captureBarDragGhost(slot)
            root.barDragSource = slot
          }
          dragging = true
          root.hideTooltip(slot.activeItem)
        }

        if (dragging) {
          var scenePoint = slot.mapToItem(null, mouse.x, mouse.y)
          var screenPoint = root.barDragScreenPoint(scenePoint)
          root.barDragSceneX = scenePoint.x
          root.barDragSceneY = scenePoint.y
          root.barDragScreenX = screenPoint.x
          root.barDragScreenY = screenPoint.y

          var drop = root.moduleDropAtScene(scenePoint, slot)
          root.barDragTarget = drop ? drop.slot : null
          root.barDragAfter = drop ? drop.after : false
          root.barDragPinTo = drop && drop.pin ? String(drop.pin) : ""
          root.barDragHoverRegion = root.barDragPinTo !== ""
            ? root.barDragPinTo
            : (drop && drop.region ? drop.region : "")
          root.barDragTargetGeometry = drop
            ? (drop.slot
              ? root.dropMarkerRect(drop.slot, drop.after)
              : root.zoneMarkerRect(root.barDragPinTo !== "" ? root.barDragPinTo : drop.region, slot))
            : null
        }
      }

      onReleased: function(mouse) {
        var wasDragging = dragging
        var targetSlot = root.barDragTarget
        var targetRegion = root.barDragHoverRegion
        var targetPin = root.barDragPinTo
        var afterTarget = root.barDragAfter

        if (wasDragging) suppressClick = true

        dragging = false
        root.clearBarDrag()

        if (wasDragging && targetSlot) {
          root.dropBarModuleAtTarget(slot, targetSlot, afterTarget, targetPin)
          mouse.accepted = true
        } else if (wasDragging && targetRegion) {
          // Dropped on bare island space, or on a pinned pill, which claims the
          // widget instead of just appending it.
          var dropRegion = targetRegion === "own"
            ? root.ownIslandDropRegion()
            : (targetRegion === "rightPill" ? "right" : targetRegion)
          root.dropBarModule(slot, dropRegion, "", targetPin)
          mouse.accepted = true
        } else if (!wasDragging) {
          mouse.accepted = false
        }
      }

      onCanceled: {
        dragging = false
        suppressClick = false
        root.clearBarDrag()
      }

      onClicked: function(mouse) {
        if (suppressClick) {
          suppressClick = false
          mouse.accepted = true
          return
        }

        if (!root.pressModuleClickTarget(slot, mouse.button, mouse.x, mouse.y)) mouse.accepted = false
      }
    }

    // ── plugin hosting ────────────────────────────────────────────────
    // A replacement bar only receives a scoped shell for ITSELF, so
    // `bar.shell.serviceFor(<widget id>)` answered null for every third-party
    // widget: service-backed widgets (media visualizers and friends) read
    // "nothing playing" forever and then hid themselves by their own rules.
    // Host the plugin's own service here and hand the widget a facade that can
    // resolve it, which is what the stock bar's PluginBarApi does.
    // QML ids are document-scoped and are NOT readable as `slot.someId` from
    // the bar, so each slot exposes what it hosts as real properties.
    readonly property var entryShellApi: entryShellFacade
    readonly property var widgetBarApi: barApi
    readonly property var serviceHostLoader: widgetServiceHostLoader

    EntryShellFacade {
      id: entryShellFacade
      pluginId: slot.moduleName
      hostShell: root.shell
      serviceHost: widgetServiceHostLoader.item
    }

    // Only instantiated for a third-party widget whose plugin lives on disk,
    // so first-party slots carry no extra file watchers.
    Loader {
      id: widgetServiceHostLoader
      active: slot.hostedPlugin && slot.pluginSourceDir !== ""
      sourceComponent: pluginServiceHostComponent
      onLoaded: {
        item.pluginId = slot.moduleName
        item.sourceDir = slot.pluginSourceDir
        item.shellFacade = entryShellFacade
      }
    }
    // Same surface the built-in bar hands a third-party widget, so a plugin
    // cannot tell which bar is rendering it.
    PluginBarApi {
      id: barApi
      pluginId: slot.moduleName
      moduleName: slot.moduleName
      shell: entryShellFacade
      foreground: root.foreground
      barForeground: root.barForeground
      background: root.background
      fontFamily: root.fontFamily
      position: root.position
      vertical: root.vertical
      barHidden: root.barHidden
      barSize: root.barSize
      transparent: root.transparent
      foregroundAnimationEnabled: root.foregroundAnimationEnabled
      layoutConfig: root.layoutConfig
      activePopout: root.activePopout
      sessionLocked: root.shell ? root.shell.sessionLocked === true : false
      _showTooltip: function(target, text) { root.showTooltip(target, text) }
      _hideTooltip: function(target) { root.hideTooltip(target) }
      _run: function(command) { root.run(command) }
    }

    onActiveItemChanged: Qt.callLater(injectProps)
    onModuleSettingsChanged: injectProps()

    function injectProps() {
      var target = activeItem
      if (!target) return
      if ("bar" in target) target.bar = slot.hostedPlugin ? barApi : root
      if ("moduleName" in target) target.moduleName = moduleName
      if ("settings" in target) target.settings = moduleSettings
    }

    Component {
      id: customCommandModuleComponent
      CustomCommandModule { entry: slot.entry }
    }
  }

  // ── IPC: status / doctor ─────────────────────────────────────────────
  // `qs -p /usr/share/omarchy/shell ipc call pixel-islands status`
  // Answers: which regions rendered, each entry's mounted width/visibility,
  // registered drop zones, and the live drag state. This is how a widget that
  // "doesn't show up" gets explained without guessing.
  IpcHandler {
    target: "pixel-islands"

    function status(): string {
      var regions = ["left", "centerBegin", "center", "centerEnd", "right", "tray"]
      var layout = {}
      var mounted = []
      for (var r = 0; r < regions.length; r++) {
        // Raw shell.json arrays: layoutEntries() folds `tray` into `right` for
        // rendering, and this report must show every entry exactly once.
        var entries = root.layoutConfig && Array.isArray(root.layoutConfig[regions[r]])
          ? root.layoutConfig[regions[r]] : []
        layout[regions[r]] = []
        for (var i = 0; i < entries.length; i++) {
          var id = root.entryId(entries[i])
          layout[regions[r]].push(id)
          var slot = null
          for (var m = 0; m < root.moduleSlots.length; m++) {
            var candidate = root.moduleSlots[m]
            if (candidate && candidate.moduleName === id && candidate.visible
                && candidate.width > 0) { slot = candidate; break }
          }
          mounted.push({
            id: id,
            region: regions[r],
            mounted: slot !== null,
            width: slot ? Math.round(slot.width) : 0
          })
        }
      }
      var zones = []
      for (var z = 0; z < root.barDropZones.length; z++)
        if (root.barDropZones[z]) zones.push(root.barDropZones[z].region)
      return JSON.stringify({
        barId: root.manifest && root.manifest.id ? String(root.manifest.id) : "",
        position: root.position,
        layout: layout,
        slots: mounted,
        dropZones: zones,
        ownIsland: root.ownIslandWidgetIds,
        rightPill: root.rightPillWidgetIds,
        // A locked session parks every bar surface, so slots read 0/visible
        // false even though the widgets are healthy. Say so instead of letting
        // the reader blame the bar.
        locked: root.shell ? root.shell.sessionLocked === true : false,
        dragging: root.barDragSource !== null,
        hoverRegion: root.barDragHoverRegion
      })
    }

    // Deep probe for one widget id: what the widget actually received, and
    // whether the service host loaded its service. Answers "installed but
    // invisible" without guessing.
    function probe(id: string): string {
      var wanted = String(id || "")
      for (var i = 0; i < root.moduleSlots.length; i++) {
        var slot = root.moduleSlots[i]
        if (!slot || slot.moduleName !== wanted) continue
        var item = slot.activeItem
        var api = item && "bar" in item ? item.bar : null
        return JSON.stringify({
          id: wanted,
          region: slot.region,
          registered: slot.registered,
          hostedPlugin: slot.hostedPlugin,
          firstParty: root.isFirstPartyWidget(wanted),
          sourceDir: slot.pluginSourceDir,
          metaFirstParty: slot.widgetMeta ? slot.widgetMeta.firstParty : null,
          metaSourceDir: slot.widgetMeta ? slot.widgetMeta.sourceDir : null,
          barIsApi: api !== null && api !== root,
          shellPresent: api ? (api.shell !== null && api.shell !== undefined) : null,
          serviceHostLoaded: slot.serviceHostLoader ? slot.serviceHostLoader.item !== null : null,
          serviceEntry: slot.serviceHostLoader && slot.serviceHostLoader.item
            ? slot.serviceHostLoader.item.serviceEntry : "",
          hasServiceProp: item ? ("service" in item) : false,
          serviceNull: item && "service" in item ? item.service === null : null,
          itemVisible: item ? item.visible : null,
          implicitWidth: item ? Math.round(item.implicitWidth) : null
        })
      }
      return JSON.stringify({ error: "no mounted slot", id: wanted })
    }

    // Pin a widget into its own pill, or release it back into its section.
    // Same drop path as the pointer; used by the placer script and for testing.
    function pin(id: string, pill: string): string {
      var target = String(pill || "") === "rightPill" ? "rightPill" : "own"
      for (var i = 0; i < root.moduleSlots.length; i++) {
        var slot = root.moduleSlots[i]
        if (!slot || slot.moduleName !== String(id)) continue
        var region = target === "own" ? root.ownIslandDropRegion() : "right"
        return root.dropBarModule(slot, region, "", target) ? "ok" : "no change"
      }
      return "not mounted"
    }

    function unpin(id: string): string {
      var releasedOwn = root.removeOwnIslandWidget(String(id))
      var releasedRight = root.removeRightPillWidget(String(id))
      return releasedOwn || releasedRight ? "ok" : "not pinned"
    }

    // Scriptable placement: move a widget into a region exactly the way a
    // drag-drop does (append when `before` is empty). Same mutate path as the
    // pointer, so scripting it exercises the real code.
    function move(id: string, region: string, before: string): string {
      for (var i = 0; i < root.moduleSlots.length; i++) {
        var slot = root.moduleSlots[i]
        if (!slot || slot.moduleName !== String(id)) continue
        return root.dropBarModule(slot, String(region), String(before || ""))
          ? "ok" : "no change"
      }
      return "not mounted"
    }

    // Run the real drop resolution at a scene point, as if `source` were
    // being dragged there. Lets a script verify hit-testing with no pointer.
    function resolve(x: string, y: string, source: string): string {
      var src = null
      for (var i = 0; i < root.moduleSlots.length; i++) {
        var slot = root.moduleSlots[i]
        if (slot && slot.moduleName === String(source)) { src = slot; break }
      }
      if (!src) return JSON.stringify({ error: "no mounted slot for " + String(source) })
      var drop = root.moduleDropAtScene({ x: Number(x), y: Number(y) }, src)
      if (!drop) return JSON.stringify({ drop: null })
      return JSON.stringify({
        slot: drop.slot ? drop.slot.moduleName : null,
        after: drop.after === true,
        region: drop.region || "",
        pin: drop.pin || ""
      })
    }

    function zones(): string {
      var out = []
      for (var z = 0; z < root.barDropZones.length; z++) {
        var zone = root.barDropZones[z]
        if (!zone || !zone.item) continue
        out.push({
          region: zone.region,
          width: Math.round(zone.item.width),
          visible: zone.item.visible
        })
      }
      return JSON.stringify(out)
    }
  }

  // ── third-party widget hosting ──────────────────────────────────────
  //
  // The stock bar hands every third-party bar widget a PluginBarApi whose
  // `shell` is a facade for THAT plugin, which is how a widget resolves its
  // own service (`bar.shell.serviceFor(moduleName)`). A replacement bar only
  // gets a scoped shell for itself, and that one refuses every other id, so
  // service-backed widgets always read null. These two components rebuild the
  // missing half: a facade whose serviceFor answers from a service instance
  // this bar hosts, loaded from the plugin's own manifest.
  // Factory for the per-widget service host (a Loader instantiates it only
  // where a plugin widget is actually mounted).
  Component {
    id: pluginServiceHostComponent

    PluginServiceHost { }
  }

  component EntryShellFacade: QtObject {
    id: facade

    property string pluginId: ""
    property var hostShell: null
    property var serviceHost: null

    property var appLibrary: null
    property var bar: null
    property var barConfig: hostShell ? hostShell.barConfig : ({})
    property var idleConfig: ({})
    property bool sessionLocked: hostShell ? hostShell.sessionLocked === true : false

    function serviceFor(id) {
      var wanted = String(id || "")
      var hosted = serviceHost ? serviceHost.serviceFor(wanted) : null
      if (hosted) return hosted
      return hostShell && typeof hostShell.serviceFor === "function" ? hostShell.serviceFor(wanted) : null
    }

    function firstPartyServiceFor(id) {
      return hostShell && typeof hostShell.firstPartyServiceFor === "function"
        ? hostShell.firstPartyServiceFor(String(id || "")) : null
    }

    function pluginShellForBarEntry(ownerId, moduleName) {
      return hostShell && typeof hostShell.pluginShellForBarEntry === "function"
        ? hostShell.pluginShellForBarEntry(String(ownerId || ""), String(moduleName || "")) : null
    }

    function summon(id, payloadJson) {
      return hostShell && typeof hostShell.summon === "function"
        ? hostShell.summon(String(id || ""), String(payloadJson || "")) : false
    }

    function hide(id) {
      return hostShell && typeof hostShell.hide === "function" ? hostShell.hide(String(id || "")) : false
    }

    function toggle(id, payloadJson) {
      return hostShell && typeof hostShell.toggle === "function"
        ? hostShell.toggle(String(id || ""), String(payloadJson || "")) : false
    }

    function isPluginOpen(id) {
      return hostShell && typeof hostShell.isPluginOpen === "function"
        ? hostShell.isPluginOpen(String(id || "")) : false
    }

    function updateEntryInline(id, settings) {
      return hostShell && typeof hostShell.updateEntryInline === "function"
        ? hostShell.updateEntryInline(String(id || ""), settings) : false
    }

    function mutateShellConfig(mutator) {
      return hostShell && typeof hostShell.mutateShellConfig === "function"
        ? hostShell.mutateShellConfig(mutator) : false
    }
  }

  // Loads the `service` entry point a hosted widget's plugin declares. The
  // shell keeps its own instance for the plugin, but a replacement bar cannot
  // reach it through the scoped api, so this is the copy the widget talks to.
  // Only plugins with a non-empty sourceDir that declare a service are loaded.
  component PluginServiceHost: Item {
    id: serviceHostRoot

    property string pluginId: ""
    property string sourceDir: ""
    property var shellFacade: null

    property var manifestData: ({})
    property string serviceEntry: ""
    readonly property var serviceItem: serviceLoader.item

    visible: false
    enabled: false
    width: 0
    height: 0

    function serviceFor(id) {
      var wanted = String(id || "")
      if (!wanted || !serviceItem) return null
      if (wanted === pluginId) return serviceItem
      if (manifestData && String(manifestData.id || "") === wanted) return serviceItem
      return null
    }

    function publicManifest() {
      var base = manifestData || {}
      return {
        id: String(base.id || pluginId),
        name: String(base.name || pluginId),
        version: String(base.version || ""),
        kinds: base.kinds || [],
        entryPoints: base.entryPoints || {},
        __sourceDir: sourceDir
      }
    }

    function applyManifest(raw) {
      var body = String(raw || "")
      if (!body) return
      var parsed = null
      try {
        parsed = JSON.parse(body)
      } catch (e) {
        return
      }
      if (!parsed || String(parsed.id || "") !== pluginId) return
      var entry = parsed.entryPoints && parsed.entryPoints.service
        ? String(parsed.entryPoints.service) : ""
      if (!entry) return
      manifestData = parsed
      serviceEntry = "file://" + sourceDir + "/" + entry
    }

    FileView {
      id: manifestView
      path: serviceHostRoot.sourceDir ? serviceHostRoot.sourceDir + "/manifest.json" : ""
      watchChanges: true
      printErrors: false
      onLoaded: serviceHostRoot.applyManifest(text())
      onTextChanged: serviceHostRoot.applyManifest(text())
    }

    Loader {
      id: serviceLoader
      active: serviceHostRoot.serviceEntry !== ""
      source: serviceHostRoot.serviceEntry
      asynchronous: false
      onLoaded: {
        if (!item) return
        if ("omarchyPath" in item) item.omarchyPath = root.omarchyPath
        if ("shell" in item) item.shell = serviceHostRoot.shellFacade
        if ("manifest" in item) item.manifest = serviceHostRoot.publicManifest()
      }
    }
  }

  component CustomCommandModule: WidgetButton {
    id: customRoot

    required property var entry
    readonly property string moduleName: root.entryId(entry)
    readonly property var settings: root.entrySettings(entry)
    property string outputText: ""
    property string outputTooltip: ""
    property bool outputActive: false

    function setting(name, fallback) {
      var value = settings ? settings[name] : undefined
      return value === undefined || value === null ? fallback : value
    }

    function update(raw) {
      var data = Util.parseModuleJson(raw)
      var klass = data.class || data.alt || ""

      outputText = data.text || String(raw || "").trim()
      outputTooltip = data.tooltip || String(setting("tooltip", ""))
      outputActive = klass === "active" || (Array.isArray(klass) && klass.indexOf("active") !== -1)
    }

    bar: root
    text: outputText || String(setting("text", ""))
    tooltipText: outputTooltip || String(setting("tooltip", ""))
    active: outputActive
    keepSpace: setting("keepSpace", false) === true
    horizontalMargin: Number(setting("horizontalMargin", 7.5))
    verticalPadding: Number(setting("verticalPadding", 6))
    fontSize: Number(setting("fontSize", 12))

    onPressed: function(button) {
      var command = ""
      if (button === Qt.RightButton)
        command = String(setting("onRightClick", ""))
      else if (button === Qt.MiddleButton)
        command = String(setting("onMiddleClick", ""))
      else
        command = String(setting("onClick", ""))

      if (command) root.run(command)
    }

    Process {
      id: customProc
      command: ["bash", "-lc", String(customRoot.setting("exec", ""))]
      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: customRoot.update(text)
      }
    }

    Timer {
      interval: Math.max(1, Number(customRoot.setting("interval", 5))) * 1000
      running: String(customRoot.setting("exec", "")) !== ""
      repeat: true
      triggeredOnStart: true
      onTriggered: root.runProcess(customProc)
    }
  }
}
