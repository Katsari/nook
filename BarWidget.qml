import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "LayoutModel.js" as Layout

// Hosts other bar widgets behind a chevron, in a strip that opens off the bar.
//
// The strip spans the bar's own screen edge and is as thick as the bar plus
// itself, because Ui/KeyboardPanel positions a widget's panel from the anchor's
// offset within its own window and that window's thickness. A smaller window
// puts every hosted widget's panel against the screen edge.
//
// Widgets in here must also be listed in shell.json's `plugins[]`, or
// PluginRegistry.isEnabled never builds them. absorb() and eject() maintain it.
BarWidget {
  id: root
  moduleName: "io.github.katsari.nook"

  // Read `settings` directly, not through the base class's setting(): the host
  // assigns it after construction, and a binding that reaches it through a helper
  // call never re-evaluates when that lands.
  readonly property var itemsSetting: settings ? settings.items : null
  readonly property var entries: Layout.normalizeEntries(itemsSetting, moduleName)
  readonly property string trigger: settings && settings.trigger ? String(settings.trigger) : "hover"
  readonly property int animationDuration: settings && settings.duration !== undefined
    ? Math.max(0, Number(settings.duration)) : 180

  // Keep Omarchy's scoped `bar` facade untouched; hold the adopted host bar in
  // `adoptedBar` for Nook's own registry, slot, and drag state.
  readonly property bool rawBarIsFacade: bar !== null && bar !== undefined
    && !("barWidgetRegistry" in bar)
  property var adoptedBar: null
  readonly property var resolvedBar: !rawBarIsFacade ? bar : adoptedBar
  readonly property bool facadeBar: rawBarIsFacade && adoptedBar === null

  function findHostBar(item) {
    if (!item) return null
    // typeof first: `in` throws on a truthy non-object `bar` property.
    if ("bar" in item && item.bar && typeof item.bar === "object"
        && "barWidgetRegistry" in item.bar) return item.bar
    var kids = item.children
    for (var i = 0; i < kids.length; i++) {
      var found = findHostBar(kids[i])
      if (found) return found
    }
    return null
  }

  function adoptHostBar() {
    if (!facadeBar) return
    var found = findHostBar(barWindow ? barWindow.contentItem : null)
    if (found) adoptedBar = found
  }

  onBarChanged: {
    adoptAttempts = 0
    Qt.callLater(adoptHostBar)
  }

  // Covers siblings that load later; bounded so an all-facade bar is not
  // scanned forever.
  property int adoptAttempts: 0
  Timer {
    interval: 250
    repeat: true
    running: root.facadeBar && root.adoptAttempts < 40
    onTriggered: {
      root.adoptAttempts += 1
      root.adoptHostBar()
    }
  }

  readonly property var widgetRegistry: resolvedBar && resolvedBar.barWidgetRegistry ? resolvedBar.barWidgetRegistry.widgets : ({})
  readonly property var pluginRegistry: resolvedBar && resolvedBar.shell ? resolvedBar.shell.pluginRegistry : null

  readonly property var missingIds: {
    var registry = root.pluginRegistry
    var plugins = []
    for (var i = 0; i < root.entries.length; i++) {
      if (!root.customTypeOf(root.entries[i])) plugins.push(root.entries[i])
    }
    return Layout.missingIds(plugins, registry ? registry.installedPlugins : null,
      root.widgetRegistry, root.moduleName, registry ? registry.scanning : false)
  }

  readonly property var shellConfig: resolvedBar && resolvedBar.shell ? resolvedBar.shell.shellConfig : null

  // A transparent bar picks barForeground to contrast with the wallpaper, not
  // with this card, so the card stays on the theme and hosted widgets are
  // repainted to match it.
  readonly property color cardBackground: (resolvedBar || bar) ? (resolvedBar || bar).background : Commons.Color.background
  readonly property color hostedForeground: resolvedBar && resolvedBar.themeForeground !== undefined
    ? resolvedBar.themeForeground : Commons.Color.foreground

  // The bar owns the rules for what counts as a custom module, so ask it.
  function customTypeOf(entry) {
    if (!resolvedBar || typeof resolvedBar.customModuleType !== "function") return ""
    return String(resolvedBar.customModuleType(entry) || "")
  }

  function customSourceOf(entry) {
    if (!resolvedBar || typeof resolvedBar.customModuleSource !== "function") return ""
    return String(resolvedBar.customModuleSource(entry) || "")
  }

  // A plugin that also ships a service reads plugins[] itself.
  function widgetOnly(id) {
    var installed = root.pluginRegistry ? root.pluginRegistry.installedPlugins : null
    var manifest = installed ? installed[id] : null
    var kinds = manifest ? manifest.kinds : null
    if (!kinds || kinds.length !== 1) return false
    return String(kinds[0]) === "bar-widget"
  }

  readonly property var strandedIds: {
    var config = root.shellConfig
    var plugins = null
    try { plugins = JSON.parse(JSON.stringify(config ? config.plugins : null)) } catch (e) { return [] }
    var hosted = []
    for (var i = 0; i < root.entries.length; i++) {
      if (root.widgetOnly(root.entries[i].id)) hosted.push(root.entries[i].id)
    }
    return Layout.strandedIds(plugins, hosted)
  }

  readonly property var ownSlot: {
    var slots = resolvedBar && resolvedBar.moduleSlots ? resolvedBar.moduleSlots : []
    for (var i = 0; i < slots.length; i++) {
      if (slots[i] && slots[i].activeItem === root) return slots[i]
    }
    return null
  }
  readonly property string region: ownSlot ? String(ownSlot.region || "") : ""
  readonly property bool reversed: region === "right"
  readonly property string barPosition: bar ? String(bar.position || "top") : "top"

  readonly property var barWindow: root.QsWindow.window
  readonly property real screenAlong: {
    var screen = barWindow ? barWindow.screen : null
    if (!screen) return 0
    return vertical ? screen.height : screen.width
  }


  property bool pointerInside: false
  property bool latched: false
  // A panel anchors to the widget that opened it, so hold the strip open or the
  // panel loses its anchor.
  property int openChildCount: 0

  readonly property bool pointerOnDrawer: pointerInside || cardHover.hovered
  readonly property bool hoverHeld: trigger === "hover" && !hoverSuppressed && pointerOnDrawer
  // The pointer is over neither while crossing from chevron to strip.
  property bool hoverGrace: false

  // Without this the hover under a closing click reopens it immediately.
  property bool hoverSuppressed: false

  onPointerOnDrawerChanged: if (!pointerOnDrawer) hoverSuppressed = false

  onHoverHeldChanged: {
    if (hoverHeld) {
      hoverGrace = true
      hoverGraceTimer.stop()
    } else {
      hoverGraceTimer.restart()
    }
  }

  Timer {
    id: hoverGraceTimer
    interval: 220
    onTriggered: root.hoverGrace = false
  }

  readonly property bool expanded: latched || openChildCount > 0 || dropHovered
    || draggingChild || hoverHeld || hoverGrace

  property real revealProgress: expanded && entries.length > 0 ? 1 : 0
  Behavior on revealProgress {
    NumberAnimation { duration: Style.duration(root.animationDuration); easing.type: Easing.OutCubic }
  }
  readonly property bool revealed: revealProgress > 0.99

  implicitWidth: chevron.implicitWidth
  implicitHeight: chevron.implicitHeight

  function noteChildOpen(wasOpen, isOpen) {
    if (wasOpen === isOpen) return
    openChildCount = Math.max(0, openChildCount + (isOpen ? 1 : -1))
  }

  // Bar.findPanelWidget only routes `omarchy-shell shell summon/hide/toggle` to a
  // widget that reports all three, so without `opened` those are silent no-ops.
  readonly property bool opened: expanded

  function open() { latched = true }
  function close() { latched = false }
  function toggle() { latched = !latched }

  IpcHandler {
    target: "io.github.katsari.nook"

    // One bar surface per monitor, so state changes go to every instance. Config
    // writes do not: shell.json is shared and one write is the whole change.
    function open(): void { root.broadcast("open") }
    function close(): void { root.broadcast("close") }
    function toggle(): void { root.broadcast("toggle") }
    function absorb(id: string): void { root.absorb(id, -1) }
    function eject(id: string): void { root.eject(id) }
    function reorder(from: string, to: string): void { root.reorder(Number(from), Number(to)) }

    function status(): string {
      return JSON.stringify({
        trigger: root.trigger,
        hoverHeld: root.hoverHeld,
        latched: root.latched,
        expanded: root.expanded,
        pointerOnDrawer: root.pointerOnDrawer,
        hoverSuppressed: root.hoverSuppressed,
        openChildren: root.openChildCount,
        items: root.entries.length,
        overflowing: root.overflowing
      })
    }
  }


  readonly property real stripThickness: barSize + cardPadding * 2
  readonly property real cardPadding: Style.space(4)
  readonly property real cardMargin: Style.gapsOut

  readonly property real contentExtent: vertical ? itemsFlow.implicitHeight : itemsFlow.implicitWidth
  readonly property real cardExtent: Math.max(chevronExtent,
    Math.min(contentExtent + cardPadding * 2, Math.max(0, screenAlong - cardMargin * 2)))
  readonly property real chevronExtent: vertical ? chevron.implicitHeight : chevron.implicitWidth
  readonly property real stripExtent: cardExtent - cardPadding * 2

  readonly property real maxScroll: Math.max(0, contentExtent - stripExtent)
  readonly property bool overflowing: maxScroll > 0.5
  property real scrollOffset: 0

  onMaxScrollChanged: scrollOffset = Math.max(0, Math.min(scrollOffset, maxScroll))
  onExpandedChanged: if (!expanded) scrollOffset = 0

  function scrollBy(amount) {
    if (!overflowing) return
    scrollOffset = Math.max(0, Math.min(scrollOffset + amount, maxScroll))
  }

  TransformWatcher {
    id: chevronWatcher
    a: root.barWindow ? root.barWindow.contentItem : null
    b: chevron
  }

  // The bar window spans its edge from the corner, so a position in its content
  // space is already a screen position along that axis, which is the space the
  // strip uses too. That is why one number addresses both windows.
  readonly property real chevronAlong: {
    chevronWatcher.transform          // reactive dependency
    if (!chevron || !barWindow) return 0
    var point = chevron.mapToItem(barWindow.contentItem, 0, 0)
    return vertical ? point.y : point.x
  }

  readonly property real cardAlong: {
    var wanted = reversed ? chevronAlong + chevronExtent - cardExtent : chevronAlong
    var limit = Math.max(cardMargin, screenAlong - cardExtent - cardMargin)
    return Math.round(Math.max(cardMargin, Math.min(wanted, limit)))
  }


  ListModel { id: entriesModel }

  // Diff-sync into a ListModel so reordering, absorbing, or ejecting moves/adds/removes
  // only the affected delegate instead of destroying and reloading every hosted widget.
  function syncEntriesModel() {
    var next = entries
    for (var i = entriesModel.count - 1; i >= 0; i--) {
      var id = entriesModel.get(i).entryId
      var keep = false
      for (var j = 0; j < next.length; j++) {
        if (next[j].id === id) { keep = true; break }
      }
      if (!keep) entriesModel.remove(i, 1)
    }
    for (var k = 0; k < next.length; k++) {
      var item = next[k]
      var json = JSON.stringify(item)
      var found = -1
      for (var m = k; m < entriesModel.count; m++) {
        if (entriesModel.get(m).entryId === item.id) { found = m; break }
      }
      if (found === -1) {
        entriesModel.insert(k, { entryId: item.id, entryJson: json })
      } else {
        if (found !== k) entriesModel.move(found, k, 1)
        if (entriesModel.get(k).entryJson !== json)
          entriesModel.setProperty(k, "entryJson", json)
      }
    }
    while (entriesModel.count > next.length)
      entriesModel.remove(entriesModel.count - 1, 1)
    if (cells.length > next.length) cells = cells.slice(0, next.length)
  }

  property var cells: []

  onEntriesChanged: syncEntriesModel()
  Component.onCompleted: {
    syncEntriesModel()
    if (missingIds.length > 0 || strandedIds.length > 0) reconcileTimer.restart()
  }

  function setCell(index, cell) {
    var next = cells.slice()
    while (next.length <= index) next.push(null)
    next[index] = cell
    cells = next
  }

  function clearCell(cell) {
    var next = cells.slice()
    for (var i = 0; i < next.length; i++) {
      if (next[i] === cell) next[i] = null
    }
    cells = next
  }

  function cellOffset(pos) {
    var offset = 0
    for (var i = 0; i < pos && i < cells.length; i++) {
      var c = cells[i]
      if (c) offset += vertical ? c.height : c.width
    }
    return offset
  }

  // `along` is a screen position on the bar axis, valid in either window.
  function insertionIndexAt(along) {
    for (var i = 0; i < cells.length; i++) {
      var cell = cells[i]
      if (!cell || cell.width <= 0 || cell.height <= 0) continue
      var point = cell.mapToItem(null, 0, 0)
      var start = vertical ? point.y : point.x
      var middle = start + (vertical ? cell.height : cell.width) / 2
      if (along < middle) return i
    }
    return entries.length
  }

  // Use midpoint insertion everywhere except when it would land on a no-op
  // beside `from`: once the pointer enters an immediate neighbor, move past it.
  function reorderTargetAt(along, from) {
    var target = insertionIndexAt(along)
    if (target !== from && target !== from + 1) return target
    for (var i = 0; i < cells.length; i++) {
      var cell = cells[i]
      if (!cell || cell.width <= 0 || cell.height <= 0) continue
      var point = cell.mapToItem(null, 0, 0)
      var start = vertical ? point.y : point.x
      var end = start + (vertical ? cell.height : cell.width)
      if (along >= start && along < end) {
        if (i === from - 1) return i
        if (i === from + 1) return i + 1
      }
    }
    return -1
  }

  // Bar.qml commits its own reorder and knows nothing about drawers, so a drop
  // here would only park the entry beside the chevron.

  readonly property bool dragActive: resolvedBar && "barDragSource" in resolvedBar
    && resolvedBar.barDragSource !== null
    && resolvedBar.barDragSource !== ownSlot && !draggingChild
  // Without this both monitors' drawers would light up.
  readonly property bool dragInThisWindow: dragActive && !!resolvedBar.barDragWindow
    && barWindow === resolvedBar.barDragWindow
  readonly property point dragPoint: dragInThisWindow
    ? root.mapFromItem(null, resolvedBar.barDragSceneX, resolvedBar.barDragSceneY) : Qt.point(-1, -1)
  readonly property bool dropOnChevron: dragInThisWindow
    && dragPoint.x >= 0 && dragPoint.x <= width
    && dragPoint.y >= 0 && dragPoint.y <= height
  readonly property bool dropOnCard: dragInThisWindow && revealProgress > 0.01
    && withinCard(resolvedBar.barDragSceneX, resolvedBar.barDragSceneY)
  readonly property bool dropHovered: dropOnChevron || dropOnCard

  // Across the bar axis, anything past the bar's thickness is over the strip.
  function withinCard(sceneX, sceneY) {
    if (!barWindow) return false
    var along = vertical ? sceneY : sceneX
    var across = vertical ? sceneX : sceneY
    var barThickness = vertical ? barWindow.width : barWindow.height
    var pastBar = barPosition === "top" || barPosition === "left"
      ? across > barThickness
      : across < 0
    return pastBar && along >= cardAlong && along <= cardAlong + cardExtent
  }

  property string armedId: ""
  property int armedIndex: -1

  onDropHoveredChanged: {
    if (!resolvedBar) return
    if (dropHovered) {
      armedId = dragSourceId()
      if ("barDragRemoveArmed" in resolvedBar && resolvedBar.barDragRemoveArmed)
        resolvedBar.barDragRemoveArmed = false
    } else if (resolvedBar.barDragSource) {
      armedId = ""                                // pointer left again, still dragging
      armedIndex = -1
      caretIndex = -1
    }
  }

  // Over the card the pointer has left the bar window, so `barDragTarget` never
  // changes and the handler watching it never fires.
  onDragPointChanged: {
    if (!dropOnCard || !resolvedBar) return
    armedIndex = insertionIndexAt(vertical ? resolvedBar.barDragSceneY : resolvedBar.barDragSceneX)
    caretIndex = armedIndex
  }

  function dragSourceId() {
    var source = resolvedBar ? resolvedBar.barDragSource : null
    var id = source ? String(source.moduleName || "") : ""
    // Never swallow this drawer, or a second drawer that shares its id.
    if (!id || id === moduleName) return ""
    return id
  }

  Connections {
    target: root.resolvedBar && "barDragSource" in root.resolvedBar ? root.resolvedBar : null
    ignoreUnknownSignals: true

    // Dragging onto the open card moves past the bar's remove threshold; disarm
    // it while over the drawer so release absorbs instead of removing.
    function onBarDragRemoveArmedChanged() {
      if (root.dropHovered && root.resolvedBar && root.resolvedBar.barDragRemoveArmed)
        root.resolvedBar.barDragRemoveArmed = false
    }

    // Null the bar's target so its release is a no-op. ModuleSlot.onReleased reads
    // it into a local before clearBarDrag(), and the bar's write is synchronous:
    // it reassigns layoutConfig, rebuilding every widget on every monitor, this one
    // included. Watches the target rather than the pointer because Bar.qml sets
    // barDragSceneX first and the target a few lines later.
    function onBarDragTargetChanged() {
      if (!root.dropHovered || !root.resolvedBar || root.resolvedBar.barDragTarget === null) return
      root.armedIndex = root.dropOnCard
        ? root.insertionIndexAt(root.vertical ? root.resolvedBar.barDragSceneY : root.resolvedBar.barDragSceneX)
        : -1
      root.caretIndex = root.armedIndex
      root.resolvedBar.barDragTarget = null    // re-enters, and returns at the null check
    }

    // Release and cancel look identical here, so an abandoned drag lands.
    function onBarDragSourceChanged() {
      if (!root.resolvedBar || root.resolvedBar.barDragSource) return
      var id = root.armedId
      var index = root.armedIndex
      root.armedId = ""
      root.armedIndex = -1
      root.caretIndex = -1
      if (id) {
        root.hoverGrace = true
        hoverGraceTimer.restart()
        root.absorb(id, index)
      }
    }
  }


  property int draggingIndex: -1
  property int caretIndex: -1
  property bool draggingOutside: false

  readonly property bool draggingChild: draggingIndex >= 0

  function beginChildDrag(cell) {
    if (!cell) return
    draggingIndex = cell.index
    caretIndex = -1
    draggingOutside = false
  }

  // The card's edge is flush against the bar, so testing the card's rectangle
  // turned a reorder that drifted a pixel up into an eject. Ejecting means
  // putting the widget back on the bar, so only a deliberate move onto the bar
  // counts. Overshooting the ends is still a reorder: insertionIndexAt clamps.
  // Style.space scales independently of barSize and can outgrow a slim bar,
  // leaving no eject band.
  readonly property real ejectMargin: Math.min(Style.space(10), barSize / 2)

  function draggedOntoBar(scenePoint) {
    var across = vertical ? scenePoint.x : scenePoint.y
    var start = vertical ? cardArea.x : cardArea.y
    var end = start + (vertical ? cardArea.width : cardArea.height)
    return barPosition === "top" || barPosition === "left"
      ? across < start - ejectMargin
      : across > end + ejectMargin
  }

  function updateChildDrag(scenePoint) {
    draggingOutside = draggedOntoBar(scenePoint)
    caretIndex = draggingOutside ? -1
      : reorderTargetAt(vertical ? scenePoint.y : scenePoint.x, draggingIndex)
  }

  function endChildDrag() {
    var from = draggingIndex
    var caret = caretIndex
    var outside = draggingOutside
    var entry = from >= 0 && from < entries.length ? entries[from] : null

    cancelChildDrag()
    if (!entry) return

    if (outside) {
      eject(entry.id)
    } else if (caret >= 0) {
      hoverGrace = true
      hoverGraceTimer.restart()
      reorder(from, caret)
    }
  }

  function cancelChildDrag() {
    draggingIndex = -1
    caretIndex = -1
    draggingOutside = false
  }


  function mutate(change) {
    var host = resolvedBar && resolvedBar.shell ? resolvedBar.shell : null
    if (!host || typeof host.mutateShellConfig !== "function") return
    host.mutateShellConfig(function(config) {
      if (!Util.isPlainObject(config.bar) || !Util.isPlainObject(config.bar.layout)) return
      change(config)
    })
  }


  // -1 appends.
  function absorb(id, index) {
    var plugin = !root.customTypeOf(root.entryOnBar(id))
    mutate(function(config) { Layout.absorb(config, root.moduleName, id, index, plugin) })
  }

  function entryOnBar(id) {
    var layout = resolvedBar && resolvedBar.layoutConfig ? resolvedBar.layoutConfig : null
    if (!layout) return null
    var sections = ["left", "centerBegin", "center", "centerEnd", "right", "tray"]
    for (var s = 0; s < sections.length; s++) {
      var list = layout[sections[s]]
      if (!list) continue
      for (var i = 0; i < list.length; i++) {
        if (Layout.entryIdOf(list[i]) === id) return list[i]
      }
    }
    return null
  }

  function eject(id) {
    mutate(function(config) { Layout.eject(config, root.moduleName, id, root.widgetOnly(id)) })
  }

  function reorder(from, to) {
    mutate(function(config) { Layout.reorder(config, root.moduleName, from, to) })
  }

  // Both jobs in one write: config refreshes only after a write.
  function reconcile(gone, stranded) {
    mutate(function(config) { Layout.reconcile(config, root.moduleName, gone, stranded) })
  }

  readonly property bool configWriter: {
    var peers = resolvedBar && typeof resolvedBar.moduleWidgets === "function" ? resolvedBar.moduleWidgets(moduleName) : []
    return peers.length === 0 || peers[0] === root
  }

  // A reload rebuilds the registries in steps. Wait before pruning.
  readonly property int settleDelay: 1500
  property real missingSince: 0

  onMissingIdsChanged: {
    missingSince = missingIds.length === 0 ? 0 : (missingSince || Date.now())
    reconcileTimer.restart()
  }
  onStrandedIdsChanged: if (strandedIds.length > 0) reconcileTimer.restart()

  Timer {
    id: reconcileTimer
    interval: 250
    onTriggered: {
      if (!root.configWriter) return
      var waiting = root.missingSince > 0
      var ripe = waiting && Date.now() - root.missingSince >= root.settleDelay
      var gone = ripe ? root.missingIds : []
      if (gone.length > 0 || root.strandedIds.length > 0)
        root.reconcile(gone, root.strandedIds)
      if (waiting && !ripe) restart()
    }
  }


  HoverHandler {
    id: drawerHover
    onHoveredChanged: root.pointerInside = hovered
  }

  // Bar.moduleClickTargetAt maps clicks into every registered target's geometry,
  // across windows, and takes the last registered. Re-registering the chevron
  // after the strip's widgets keeps it first in that scan.
  function claimChevronClicks() {
    if (!bar || typeof bar.unregisterClickTarget !== "function") return
    bar.unregisterClickTarget(chevron)
    bar.registerClickTarget(chevron)
  }

  onCellsChanged: Qt.callLater(claimChevronClicks)
  onRevealedChanged: if (revealed) Qt.callLater(claimChevronClicks)

  WidgetButton {
    id: chevron
    anchors.fill: parent
    bar: root.bar
    text: {
      var away = root.barPosition === "top" ? ""
        : root.barPosition === "bottom" ? ""
        : root.barPosition === "left" ? "" : ""
      var back = root.barPosition === "top" ? ""
        : root.barPosition === "bottom" ? ""
        : root.barPosition === "left" ? "" : ""
      return root.expanded ? back : away
    }
    active: root.dropHovered || root.expanded
    activeColor: Commons.Color.accent          // `active` defaults to bar.urgent, kept for urgency
    tooltipText: root.entries.length === 0
      ? "Nook (empty)"
      : "Nook (" + root.entries.length + ")"
    // Tests `latched`, not `expanded`: hovering already makes it expanded, so
    // branching on that meant a click could only ever close it.
    onPressed: function(button) {
      if (button === Qt.RightButton) return
      if (root.latched) {
        root.latched = false
        root.hoverSuppressed = true
        root.hoverGrace = false
        hoverGraceTimer.stop()
      } else {
        root.latched = true
      }
    }
  }


  PanelWindow {
    id: strip

    screen: root.barWindow ? root.barWindow.screen : null
    visible: root.revealProgress > 0.001 && root.entries.length > 0
    color: "transparent"
    surfaceFormat.opaque: false
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "nook"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
      top: root.barPosition === "top" || root.vertical
      bottom: root.barPosition === "bottom" || root.vertical
      left: root.barPosition === "left" || !root.vertical
      right: root.barPosition === "right" || !root.vertical
    }

    implicitWidth: root.vertical ? root.barSize + root.stripThickness : 0
    implicitHeight: root.vertical ? 0 : root.barSize + root.stripThickness

    // Only the card takes input, or the stretch over the bar would swallow its
    // clicks. Spelled out rather than `Region { item: cardArea }`: the item form
    // snapshots geometry, and the card moves after the window exists.
    // Except while dragging: motion stops at the input region's edge, hiding the
    // move onto the bar that means eject.
    mask: Region {
      x: root.draggingChild ? 0 : Math.round(cardArea.x)
      y: root.draggingChild ? 0 : Math.round(cardArea.y)
      width: root.draggingChild ? strip.width : Math.ceil(cardArea.width)
      height: root.draggingChild ? strip.height : Math.ceil(cardArea.height)
    }

    Item {
      id: cardArea

      readonly property real acrossOffset: root.barPosition === "top" || root.barPosition === "left"
        ? root.barSize : 0

      x: root.vertical ? acrossOffset : root.cardAlong
      y: root.vertical ? root.cardAlong : acrossOffset
      width: root.vertical ? root.stripThickness : root.cardExtent
      height: root.vertical ? root.cardExtent : root.stripThickness

      readonly property real hiddenShift: root.barPosition === "top" || root.barPosition === "left"
        ? -root.stripThickness : root.stripThickness
      transform: Translate {
        x: root.vertical ? cardArea.hiddenShift * (1 - root.revealProgress) : 0
        y: root.vertical ? 0 : cardArea.hiddenShift * (1 - root.revealProgress)
      }
      opacity: root.revealProgress

      HoverHandler { id: cardHover }

      // WidgetButton forwards onWheel to the widget under the pointer and several use
      // it, so the edge-scroll below carries the cases the wheel cannot.
      WheelHandler {
        enabled: root.overflowing
        target: null
        onWheel: function(event) {
          root.scrollBy(-event.angleDelta.y / 3)
          event.accepted = true
        }
      }

      // -1 scrolls back toward the first widget, +1 on toward the last.
      readonly property int edgeDirection: {
        if (!root.overflowing || !cardHover.hovered) return 0
        var position = root.vertical ? cardHover.point.position.y : cardHover.point.position.x
        var extent = root.vertical ? height : width
        if (extent <= 0) return 0
        var margin = Math.max(Style.space(12), extent * 0.18)
        if (position < margin) return -1
        if (position > extent - margin) return 1
        return 0
      }

      Timer {
        running: cardArea.edgeDirection !== 0
        repeat: true
        interval: 16
        onTriggered: root.scrollBy(cardArea.edgeDirection * Style.space(3))
      }

      BorderSurface {
        anchors.fill: parent
        color: root.cardBackground
        borderSpec: Border.localOrSurfaceSpec("popups", "border", Commons.Color.popups.border,
          Commons.Color.popups.border, Math.max(1, Style.space(2)))
        radius: Style.cornerRadius
      }

      Item {
        id: cardClip
        anchors.fill: parent
        anchors.margins: root.cardPadding
        clip: true

        Item {
          id: itemsFlow
          x: root.vertical ? 0 : -root.scrollOffset
          y: root.vertical ? -root.scrollOffset : 0
          implicitWidth: root.vertical ? root.barSize : root.cellOffset(root.entries.length)
          implicitHeight: root.vertical ? root.cellOffset(root.entries.length) : root.barSize
          width: implicitWidth
          height: implicitHeight

          Repeater {
            model: entriesModel
            DrawerItem {
              required property string entryJson
              required property int index
              entry: JSON.parse(entryJson)
              position: index
            }
          }
        }

        Rectangle {
          id: caretBar
          property int lastIndex: 0
          readonly property int displayIndex: root.caretIndex >= 0 ? root.caretIndex : lastIndex
          Connections {
            target: root
            function onCaretIndexChanged() {
              if (root.caretIndex >= 0) caretBar.lastIndex = root.caretIndex
            }
          }

          visible: opacity > 0
          opacity: root.caretIndex >= 0 && root.entries.length > 0 ? 0.9 : 0
          color: Commons.Color.accent
          radius: Math.min(width, height) / 2
          width: root.vertical ? cardClip.width : Style.spacing.xs
          height: root.vertical ? Style.spacing.xs : cardClip.height
          x: root.vertical ? 0 : Math.round(root.cellOffset(displayIndex) - root.scrollOffset - width / 2)
          y: root.vertical ? Math.round(root.cellOffset(displayIndex) - root.scrollOffset - height / 2) : 0

          Behavior on x { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }
          Behavior on y { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }
          Behavior on opacity { NumberAnimation { duration: Style.duration(90) } }
        }

        Repeater {
          model: 2

          Rectangle {
            required property int index
            readonly property bool leading: index === 0
            readonly property bool moreThisWay: leading
              ? root.scrollOffset > 0.5
              : root.scrollOffset < root.maxScroll - 0.5
            readonly property real thickness: Style.space(14)
            readonly property color cardBackground: root.cardBackground

            visible: opacity > 0
            opacity: root.overflowing && moreThisWay ? 1 : 0
            z: 40

            width: root.vertical ? parent.width : thickness
            height: root.vertical ? thickness : parent.height
            x: root.vertical ? 0 : (leading ? 0 : parent.width - thickness)
            y: root.vertical ? (leading ? 0 : parent.height - thickness) : 0

            gradient: Gradient {
              orientation: root.vertical ? Gradient.Vertical : Gradient.Horizontal
              GradientStop { position: 0; color: leading ? cardBackground : "transparent" }
              GradientStop { position: 1; color: leading ? "transparent" : cardBackground }
            }

            Behavior on opacity { NumberAnimation { duration: Style.duration(120) } }
          }
        }
      }
    }
  }

  component DrawerItem: Item {
    id: cell

    // Captured: during teardown `root` is gone before these destruction handlers run.
    readonly property var owner: root
    readonly property var host: root.resolvedBar || root.bar
    readonly property string ownerId: cell.custom ? "bar-entry:" + cell.childId : cell.childId
    readonly property bool childFirstParty: !cell.custom && !!cell.registeredWidget
      && !!cell.registeredWidget.metadata && cell.registeredWidget.metadata.firstParty === true
    readonly property var childBar: cell.childFirstParty ? cell.host : childBarApi

    PluginBarApi {
      id: childBarApi
      pluginId: cell.ownerId
      moduleName: cell.childId
      onPluginIdChanged: if (pluginId !== cell.ownerId) pluginId = cell.ownerId
      _showTooltip: function(target, text) { if (cell.host && cell.host.showTooltip) cell.host.showTooltip(target, text) }
      _hideTooltip: function(target) { if (cell.host && cell.host.hideTooltip) cell.host.hideTooltip(target) }
      _registerClickTarget: function(target) {
        if (!cell.host) return
        if (typeof cell.host.registerPluginClickTarget === "function")
          cell.host.registerPluginClickTarget(cell.ownerId, target)
        else if (typeof cell.host.registerClickTarget === "function")
          cell.host.registerClickTarget(target)
      }
      _unregisterClickTarget: function(target) {
        if (!cell.host) return
        if (typeof cell.host.unregisterPluginClickTarget === "function")
          cell.host.unregisterPluginClickTarget(cell.ownerId, target)
        else if (typeof cell.host.unregisterClickTarget === "function")
          cell.host.unregisterClickTarget(target)
      }
      _requestPopout: function(owner) {
        if (!cell.host) return
        if (typeof cell.host.requestPluginPopout === "function")
          cell.host.requestPluginPopout(cell.ownerId, owner)
        else if (typeof cell.host.requestPopout === "function")
          cell.host.requestPopout(owner)
      }
      _releasePopout: function(owner) {
        if (!cell.host) return
        if (typeof cell.host.releasePluginPopout === "function")
          cell.host.releasePluginPopout(cell.ownerId, owner)
        else if (typeof cell.host.releasePopout === "function")
          cell.host.releasePopout(owner)
      }
      _switchPanelFrom: function(owner, direction) {
        return cell.host && typeof cell.host.switchPanelFrom === "function"
          ? cell.host.switchPanelFrom(owner, direction) : false
      }
      _notePopoutCard: function(card) { if (cell.host && cell.host.notePopoutCard) cell.host.notePopoutCard(card) }
      _popoutCardFor: function(owner) {
        return cell.host && typeof cell.host.popoutCardFor === "function"
          ? cell.host.popoutCardFor(owner) : null
      }
      _targetBelongsToWindow: function(target, window) {
        return cell.host && typeof cell.host.targetBelongsToWindow === "function"
          ? cell.host.targetBelongsToWindow(target, window) : false
      }
      _moduleWidgets: function(requestedId) {
        return String(requestedId || "") === String(cell.childId || "")
          && cell.host && typeof cell.host.moduleWidgets === "function"
          ? cell.host.moduleWidgets(cell.childId) : []
      }
      _run: function(command) { if (cell.host && cell.host.run) cell.host.run(command) }
    }

    function syncChildBarApiObjects() {
      var b = cell.host
      if (!b || cell.childFirstParty) return
      var id = cell.ownerId
      if (typeof b.pluginOwnsBarObject === "function") {
        childBarApi.activePopout = b.pluginOwnsBarObject(id, b.activePopout)
          ? b.activePopout : (b.activePopout ? childBarApi.foreignPopoutMarker : null)
      }
      if (typeof b.pluginClickTargets === "function")
        childBarApi.clickTargets = b.pluginClickTargets(id)
      if (typeof b.publicLayoutConfig === "function")
        childBarApi.layoutConfig = b.publicLayoutConfig()
    }

    function syncChildBarApi() {
      var b = cell.host
      if (!b || cell.childFirstParty) return
      var sh = b.shell || null
      if (!cell.custom && sh && typeof sh.pluginShellForId === "function") {
        childBarApi.shell = sh.pluginShellForId(cell.childId)
      } else if (sh && typeof sh.pluginShellForBarEntry === "function") {
        childBarApi.shell = sh.pluginShellForBarEntry(cell.ownerId, cell.childId)
      } else {
        childBarApi.shell = null
      }
      if (typeof b.bindPluginBarApi === "function") {
        b.bindPluginBarApi(childBarApi)
      } else {
        childBarApi.foreground = Qt.binding(function() { return b.foreground })
        childBarApi.barForeground = Qt.binding(function() { return b.barForeground })
        childBarApi.background = Qt.binding(function() { return b.background })
        childBarApi.urgent = Qt.binding(function() { return b.urgent })
        childBarApi.fontFamily = Qt.binding(function() { return b.fontFamily })
        childBarApi.position = Qt.binding(function() { return b.position })
        childBarApi.vertical = Qt.binding(function() { return b.vertical })
        childBarApi.barSize = Qt.binding(function() { return b.barSize })
        childBarApi.foregroundAnimationEnabled = Qt.binding(function() { return b.foregroundAnimationEnabled })
      }
      cell.syncChildBarApiObjects()
    }

    Connections {
      target: !cell.childFirstParty && cell.host ? cell.host : null
      ignoreUnknownSignals: true
      function onActivePopoutChanged() { cell.syncChildBarApiObjects() }
      function onClickTargetsChanged() { cell.syncChildBarApiObjects() }
      function onLayoutConfigChanged() { cell.syncChildBarApiObjects() }
    }

    required property var entry
    required property int position
    readonly property int index: position

    // The Repeater hands entries over as QVariant maps, whose keys a plain for-in
    // does not enumerate. A JSON round-trip makes them ordinary objects again.
    readonly property var plainEntry: entry ? JSON.parse(JSON.stringify(entry)) : ({})
    readonly property string childId: String(plainEntry.id || "")
    readonly property var childSettings: {
      var copy = ({})
      for (var key in plainEntry) {
        if (key !== "id") copy[key] = plainEntry[key]
      }
      return copy
    }
    // "command" for an `exec` entry, "qml" for a `source` one, "" for a plugin.
    readonly property string customType: root.customTypeOf(cell.entry)
    readonly property bool custom: customType !== ""

    // Reading `widgetRegistry` is what makes this re-evaluate when a plugin is
    // enabled, disabled, or reloaded from disk.
    readonly property var registeredWidget: {
      if (cell.custom) return null
      var widgets = root.widgetRegistry
      return widgets && Object.prototype.hasOwnProperty.call(widgets, cell.childId)
        ? widgets[cell.childId] : null
    }
    readonly property var childComponent: {
      if (cell.customType === "command") return commandModule
      if (cell.customType === "qml") return null
      return cell.registeredWidget ? cell.registeredWidget.component : null
    }
    // Omarchy 4.6+ only compiles bar widgets placed directly in bar.layout.*,
    // leaving enabled hosted plugins registered with component === null.
    // Fall back to loading the plugin's barWidget entry point by URL.
    readonly property string pluginSourceUrl: {
      if (!cell.registeredWidget || cell.childComponent !== null) return ""
      var registry = root.pluginRegistry
      if (!registry || typeof registry.entryPointUrl !== "function") return ""
      var manifest = registry.installedPlugins
        && Object.prototype.hasOwnProperty.call(registry.installedPlugins, cell.childId)
        ? registry.installedPlugins[cell.childId] : null
      return manifest ? String(registry.entryPointUrl(manifest, "barWidget") || "") : ""
    }
    readonly property string loaderSource: cell.customType === "qml"
      ? root.customSourceOf(cell.entry) : cell.pluginSourceUrl
    readonly property bool useSourceLoader: cell.loaderSource !== ""
    readonly property var childItem: cell.useSourceLoader ? qmlLoader.item : childLoader.item
    readonly property bool dragSource: root.draggingIndex === cell.index

    // Uninstalled: take up no room while the removal is written out.
    readonly property bool uninstalled: !cell.custom && root.missingIds.indexOf(cell.childId) !== -1

    implicitWidth: uninstalled ? 0
      : (childItem ? (root.vertical ? root.barSize : childItem.implicitWidth) : Style.bar.iconSlot)
    implicitHeight: uninstalled ? 0
      : (childItem ? childItem.implicitHeight : Style.bar.iconSlot)
    width: implicitWidth
    height: implicitHeight
    x: root.vertical ? Math.round((root.barSize - width) / 2) : root.cellOffset(position)
    y: root.vertical ? root.cellOffset(position) : Math.round((root.barSize - height) / 2)

    Component.onCompleted: {
      cell.syncChildBarApi()
      root.setCell(position, cell)
    }
    onPositionChanged: root.setCell(position, cell)

    // QML hands back an error object, not null, for a parent that is already gone,
    // so a plain truth test is not enough to know the call is safe.
    Component.onDestruction: {
      if (owner && typeof owner.clearCell === "function") owner.clearCell(cell)
      if (childOpen && owner && typeof owner.noteChildOpen === "function") owner.noteChildOpen(true, false)
      // A cell destroyed mid-drag never reports the drag ending.
      if (owner && typeof owner.cancelChildDrag === "function" && owner.draggingIndex === cell.index)
        owner.cancelChildDrag()
    }

    function inject() {
      var target = childItem
      if (!target) return
      if ("bar" in target) target.bar = cell.childBar
      if ("entry" in target) target.entry = cell.plainEntry
      if ("moduleName" in target) target.moduleName = cell.childId
      if ("settings" in target) target.settings = cell.childSettings
    }

    // Ui/WidgetButton and the icons it loads take their colour from
    // bar.barForeground. Rebind that to the colour the card is painted
    // against, and only where it is still the bar's colour, so a widget that
    // chose its own is left alone. Qt.binding, not a value, so it still
    // follows the theme. A readonly property cannot be rebound and keeps the
    // bar's colour.
    function paintForTheCard(item) {
      var b = root.resolvedBar
      if (!item || !b) return
      // Only when the bar has moved off the theme colour. Rebinding replaces
      // the widget's own binding, so leave every widget alone when there is
      // nothing to correct.
      if (Qt.colorEqual(b.barForeground, root.hostedForeground)) return
      if ("foreground" in item) {
        try {
          if (Qt.colorEqual(item.foreground, b.barForeground))
            item.foreground = Qt.binding(function() { return root.hostedForeground })
        } catch (e) {
        }
      }
      var kids = item.children
      for (var i = 0; i < kids.length; i++) cell.paintForTheCard(kids[i])
    }

    onChildSettingsChanged: inject()
    onHostChanged: { syncChildBarApi(); inject() }
    onChildFirstPartyChanged: { syncChildBarApi(); inject() }
    onChildIdChanged: { syncChildBarApi(); inject() }

    property bool childOpen: childItem && childItem.opened === true
    onChildOpenChanged: root.noteChildOpen(!childOpen, childOpen)

    Loader {
      id: qmlLoader
      anchors.fill: parent
      active: cell.useSourceLoader
      source: cell.loaderSource
      onVisibleChanged: if (visible) Qt.callLater(function() { cell.paintForTheCard(cell.childItem) })
      visible: root.revealProgress > 0.01
      opacity: cell.dragSource ? (root.draggingOutside ? 0.12 : 0.3) : 1.0
      onLoaded: {
        cell.inject()
        Qt.callLater(cell.inject)
        Qt.callLater(function() { cell.paintForTheCard(cell.childItem) })
      }

      Behavior on opacity { NumberAnimation { duration: Style.duration(90) } }
    }

    Loader {
      id: childLoader
      anchors.fill: parent
      active: !cell.useSourceLoader
      sourceComponent: cell.childComponent
      // An icon loaded from a Component does not exist until the strip is
      // drawn, so catch it on the way in as well.
      onVisibleChanged: if (visible) Qt.callLater(function() { cell.paintForTheCard(cell.childItem) })

      // Every WidgetButton here registers in `bar.clickTargets`, which
      // Bar.moduleClickTargetAt scans across windows with no idea the strip is shut.
      // It skips targets whose `visible` is false.
      visible: root.revealProgress > 0.01
      opacity: cell.dragSource ? (root.draggingOutside ? 0.12 : 0.3) : 1.0
      onLoaded: {
        cell.inject()
        Qt.callLater(cell.inject)
        Qt.callLater(function() { cell.paintForTheCard(cell.childItem) })
      }

      Behavior on opacity { NumberAnimation { duration: Style.duration(90) } }
    }

    // Marks a child whose plugin is disabled.
    Text {
      anchors.centerIn: parent
      textFormat: Text.PlainText
      visible: root.resolvedBar !== null && !cell.custom && cell.childComponent === null
        && !cell.useSourceLoader && !cell.uninstalled && root.revealProgress > 0.01
      text: ""
      font.family: cell.host ? cell.host.fontFamily : Style.font.family
      font.pixelSize: Style.font.body
      color: cell.host ? cell.host.barForeground : Commons.Color.foreground
      opacity: 0.4
    }

    // Lets the host's id-to-widget lookups find a child that owns no layout entry.
    // Parented to root (in the bar window) so slotWindow() resolves this monitor's
    // screen even while the drawer strip is hidden.
    Item {
      id: proxySlot
      parent: root
      visible: false
      width: 0
      height: 0

      readonly property var entry: cell.entry
      readonly property string region: root.region
      readonly property string moduleName: cell.childId
      readonly property var moduleSettings: cell.childSettings
      readonly property string customType: cell.customType
      readonly property bool qmlCustom: cell.customType === "qml"
      readonly property bool commandCustom: cell.customType === "command"
      readonly property bool registered: true
      readonly property var registryComponent: cell.childComponent
      readonly property var activeItem: cell.childItem
      readonly property bool hovered: false
      readonly property bool dragSource: cell.dragSource
      readonly property bool panelOpen: cell.childOpen
      readonly property real panelIndicatorExtent: 0

      property var registeredWith: null

      function attach() {
        var next = cell.host
        if (next === registeredWith) return
        detach()
        registeredWith = next
        if (registeredWith && registeredWith.registerModuleSlot) registeredWith.registerModuleSlot(proxySlot)
      }

      function detach() {
        if (registeredWith && registeredWith.unregisterModuleSlot) registeredWith.unregisterModuleSlot(proxySlot)
        registeredWith = null
      }

      Component.onCompleted: attach()
      Component.onDestruction: detach()

      Connections {
        target: cell
        function onHostChanged() { proxySlot.attach() }
      }
    }

    // The host draws its dot per bar slot, so these draw their own.
    Rectangle {
      readonly property int inset: Style.space(2)
      readonly property bool alongBar: !root.vertical

      visible: opacity > 0
      opacity: cell.childOpen && !cell.dragSource ? 0.9 : 0
      color: Commons.Color.accent
      radius: Math.min(width, height) / 2
      width: alongBar ? Math.max(Style.space(10), Math.round(cell.width * 0.55)) : Style.space(2)
      height: alongBar ? Style.space(2) : Math.max(Style.space(10), Math.round(cell.height * 0.55))
      x: alongBar
        ? Math.round((parent.width - width) / 2)
        : (root.barPosition === "left" ? inset : parent.width - width - inset)
      y: alongBar
        ? (root.barPosition === "bottom" ? parent.height - height - inset : inset)
        : Math.round((parent.height - height) / 2)
      z: 50

      Behavior on opacity {
        NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
      }
    }

    // The bar's own exec module is private to Bar.qml, so a drawer that hosts
    // one has to carry its own. Same settings, same waybar-style JSON output.
    Component {
      id: commandModule

      WidgetButton {
        id: command

        property var entry: null
        readonly property var moduleSettings: Util.isPlainObject(entry) ? entry : ({})
        property string outputText: ""
        property string outputTooltip: ""
        property bool outputActive: false

        function setting(name, fallback) {
          var value = moduleSettings[name]
          return value === undefined || value === null ? fallback : value
        }

        function update(raw) {
          var data = Util.parseModuleJson(raw)
          var klass = data.class || data.alt || ""
          outputText = data.text || String(raw || "").trim()
          outputTooltip = data.tooltip || String(setting("tooltip", ""))
          outputActive = klass === "active" || (Array.isArray(klass) && klass.indexOf("active") !== -1)
        }

        text: outputText || String(setting("text", ""))
        tooltipText: outputTooltip || String(setting("tooltip", ""))
        active: outputActive
        keepSpace: setting("keepSpace", false) === true
        horizontalMargin: Number(setting("horizontalMargin", 7.5))
        verticalPadding: Number(setting("verticalPadding", 6))
        fontSize: Number(setting("fontSize", 12))

        onPressed: function(button) {
          var script = button === Qt.RightButton ? String(setting("onRightClick", ""))
            : button === Qt.MiddleButton ? String(setting("onMiddleClick", ""))
            : String(setting("onClick", ""))
          if (script) Util.execDetached(script)
        }

        Process {
          id: commandProcess
          command: ["bash", "-lc", String(command.setting("exec", ""))]
          stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: command.update(text)
          }
        }

        Timer {
          interval: Math.max(1, Number(command.setting("interval", 5))) * 1000
          running: String(command.setting("exec", "")) !== ""
          repeat: true
          triggeredOnStart: true
          onTriggered: if (!commandProcess.running) commandProcess.running = true
        }
      }
    }

    // A handler, not a MouseArea: a MouseArea over the cell takes the press before
    // the widget does. DragHandler only claims the gesture past the threshold.
    DragHandler {
      id: cellDrag

      target: null
      acceptedButtons: Qt.LeftButton
      dragThreshold: Style.space(4)
      grabPermissions: PointerHandler.CanTakeOverFromAnything

      onActiveChanged: {
        if (active) root.beginChildDrag(cell)
        else root.endChildDrag()
      }

      onCentroidChanged: if (active) root.updateChildDrag(centroid.scenePosition)
    }
  }
}
