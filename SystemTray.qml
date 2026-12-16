pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Services.SystemTray
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "TaskbarModel.js" as Model
import "BarWidgets.js" as Widgets

// Windows' notification area, first on the right of the taskbar: ^ opens a
// flyout with the background apps' icons (the system tray) that aren't on the
// taskbar; those that are sit beside it (taskbar.trayPinned). Drag an icon
// from the flyout onto the taskbar to put it there, where it is dropped; drag
// one along the taskbar to move it, or up off the taskbar to put it back in
// the flyout, or onto ^, which does the same. ^ is there with nothing in the
// flyout too, so there is always somewhere to put an icon back.
//
// Rest on an icon for its name. Click, middle-click, right-click and scroll
// do what the app asks, as in Omarchy's tray, whose menus are used here: it
// is loaded unchanged and kept out of sight, as it handles every kind of tray
// menu (D-Bus menus, submenus, and apps that draw their own).
//
// It also gives Omarchy's bar widgets that show nothing when the pointer
// rests on them a label, as Windows' do: "Volume: 45%", "Wi-Fi: Home".
Item {
  id: root

  property var host: null      // the taskbar widget (a BarWidget)
  property var bar: null
  property var settings: null  // the taskbar's Settings
  property var entry: ({})     // this part's bar entry; `pinned`: Omarchy's tray's
  property int barSize: 44

  readonly property int cell: Style.bar.iconSlot
  // Apps' tray icons are drawn edge to edge, so they look larger than the
  // bar's glyphs at the same size: a little smaller here.
  readonly property int iconSize: Math.max(12, Math.round(Style.bar.iconSize * 0.85))
  // In the flyout, a little larger than on the bar, as on Windows, in cells
  // just big enough to point at.
  readonly property int flyoutIconSize: iconSize + 2
  readonly property int flyoutCell: flyoutIconSize + 14
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  implicitWidth: row.implicitWidth
  implicitHeight: barSize

  // ---------- The icons ----------

  readonly property var items: {
    var values = SystemTray.items.values
    var layout = root.bar && root.bar.layoutConfig ? root.bar.layoutConfig : null
    var out = []
    for (var i = 0; i < values.length; i++) {
      var item = values[i]
      if (!item || item.status === Status.Passive || Model.trayOwnedByOmarchy(item, layout))
        continue
      out.push(item)
    }
    return out
  }

  function idOf(item) {
    return String(item && item.id || "")
  }

  // The icons on the taskbar; until any is moved, those Omarchy's tray had
  // pinned (the bar entry carries them over).
  readonly property var savedPins: {
    var saved = root.settings ? root.settings.get("taskbar.trayPinned", null) : null
    if (Array.isArray(saved))
      return saved
    return root.entry && Array.isArray(root.entry.pinned) ? root.entry.pinned : []
  }
  readonly property var split: Model.traySplit(root.items.map(root.idOf), root.savedPins)

  function itemsFor(ids) {
    var used = []
    var out = []
    for (var i = 0; i < ids.length; i++) {
      for (var j = 0; j < root.items.length; j++) {
        if (used.indexOf(j) === -1 && root.idOf(root.items[j]) === ids[i]) {
          used.push(j)
          out.push(root.items[j])
          break
        }
      }
    }
    return out
  }

  readonly property var pinnedItems: root.itemsFor(root.split.pinned)
  readonly property var hiddenItems: root.itemsFor(root.split.hidden)

  // What the icons show: held still while one is dragged, so an app
  // changing its icon doesn't rebuild them (and lose the drag) under the
  // pointer.
  property var shownPinned: []
  property var shownHidden: []
  function showCurrent() {
    if (root.dragId !== "")
      return
    root.shownPinned = root.pinnedItems
    root.shownHidden = root.hiddenItems
  }
  onPinnedItemsChanged: root.showCurrent()
  onHiddenItemsChanged: root.showCurrent()
  readonly property bool hasHidden: root.shownHidden.length > 0

  function savePins(list) {
    if (root.settings)
      root.settings.set("taskbar.trayPinned", list)
  }

  function label(item) {
    return String(item && (item.tooltipTitle || item.title || item.id) || "")
  }

  // ---------- Dragging icons between the flyout and the taskbar ----------

  property string dragId: ""
  property string dragFrom: ""     // "bar" or "flyout"
  property int dragFromIndex: -1   // its place on the taskbar, dragged from there
  property int dropIndex: -1       // where on the taskbar it would go; -1: off it
  property point dragOffset: Qt.point(0, 0)
  // Where the others make room for it: the last place it was over on the
  // taskbar, so they hold still while it is taken off it.
  property int roomIndex: -1
  // Let go of now, it would go back to the flyout: ^ lights up.
  readonly property bool dropHides: root.dragFrom === "bar" && root.dropIndex < 0

  // Where on the taskbar a drop at `x` (the bar's own x, which is the
  // screen's for a bar along the top or bottom) goes: before the first pinned
  // icon whose middle is past it. Worked out from where the icons rest, not
  // where they have stepped aside to.
  function dropIndexAt(x) {
    var origin = row.mapToItem(row.QsWindow.contentItem, 0, 0).x + chevron.width
    var n = 0
    for (var i = 0; i < root.shownPinned.length; i++) {
      if (root.dragFrom === "bar" && i === root.dragFromIndex)
        continue
      if (origin + i * root.cell + root.cell / 2 < x)
        n++
    }
    return n
  }

  // Whether `x` (as dropIndexAt) is over this part of the taskbar, give or
  // take an icon's width: drops elsewhere on the taskbar don't count.
  function overTray(x) {
    var left = row.mapToItem(row.QsWindow.contentItem, 0, 0).x
    return x >= left - root.cell && x <= left + row.width + root.cell
  }

  // Whether `x` (as dropIndexAt) is over ^.
  function overChevron(x) {
    var left = chevron.mapToItem(chevron.QsWindow.contentItem, 0, 0).x
    return x >= left && x < left + chevron.width
  }

  // How far pinned icon `i` steps aside while another along the taskbar is
  // dragged. One from the flyout gets a line where it would go instead, so
  // the taskbar keeps its size, and the flyout its place, under the pointer.
  function shiftFor(i) {
    if (root.dragId === "" || root.dragFrom !== "bar")
      return 0
    var from = root.dragFromIndex
    var to = root.roomIndex
    if (i === from)
      return 0
    if (from < to && i > from && i <= to)
      return -root.cell
    if (to < from && i >= to && i < from)
      return root.cell
    return 0
  }

  // Where the pointer let go of the last icon, until it moves (NaN: it has).
  // The icons close up after a drop, so one can pass under the pointer and
  // take itself for pointed at: none does before the pointer moves.
  property real pointerX: 0
  property real restX: NaN
  function pointedAt(area) {
    if (!area.containsMouse)
      return false
    if (Math.abs(area.mapToItem(area.QsWindow.contentItem, area.mouseX, 0).x - root.restX) < 1)
      return false
    root.restX = NaN
    return true
  }

  function beginDrag(button) {
    if (root.bar)
      root.bar.hideTooltip(button)
    root.hoverLabel = ""
    root.dragId = button.itemId
    root.dragFrom = button.inBar ? "bar" : "flyout"
    root.dragFromIndex = button.inBar ? button.index : -1
    root.dropIndex = button.inBar ? button.index : -1
    root.roomIndex = root.dropIndex
  }

  // `p`: the pointer in the window the drag started in.
  function moveDrag(button, p, dx, dy) {
    root.dragOffset = Qt.point(dx, dy)
    root.pointerX = p.x
    var position = root.bar ? root.bar.position : "bottom"
    if (button.inBar) {
      // Off the taskbar, up into the screen (or down, for a bar at the top):
      // back to the flyout, once it is let go of.
      var windowHeight = button.QsWindow.window ? button.QsWindow.window.height : root.barSize
      var off = position === "top" ? p.y > windowHeight + root.barSize * 0.4 : p.y < -root.barSize * 0.4
      if (off) {
        root.dropIndex = -1
      } else if (root.overChevron(p.x)) {
        // Onto ^ does the same.
        root.dropIndex = -1
        root.roomIndex = 0
      } else {
        root.dropIndex = root.dropIndexAt(p.x)
        root.roomIndex = root.dropIndex
      }
      return
    }
    // (From the flyout.)
    // From the flyout, whose window covers the screen: over the bar's strip?
    var panel = button.panel
    var overBar = !!panel && (position === "top" ? p.y <= panel._barStripSize : p.y >= panel.screenH - panel._barStripSize)
    root.dropIndex = overBar && root.overTray(p.x) ? root.dropIndexAt(p.x) : -1
  }

  function endDrag(commit) {
    var id = root.dragId
    var from = root.dragFrom
    var fromIndex = root.dragFromIndex
    var to = root.dropIndex
    root.dragId = ""
    root.dragFrom = ""
    root.dragFromIndex = -1
    root.dropIndex = -1
    root.roomIndex = -1
    root.dragOffset = Qt.point(0, 0)
    root.restX = root.pointerX
    Qt.callLater(root.showCurrent)
    if (!commit || id === "")
      return
    if (from === "bar" && to < 0) {
      root.savePins(Model.unpinTray(root.savedPins, id))
      return
    }
    // Dropped on the taskbar from the flyout: the flyout closes, so the
    // icon can be used where it now is.
    if (from === "flyout" && to >= 0)
      root.flyoutOpen = false
    if (to >= 0 && (from === "flyout" || to !== fromIndex))
      root.savePins(Model.pinTrayAt(root.savedPins, root.split.pinned, id, to))
  }

  // ---------- Menus (Omarchy's tray, out of sight) ----------

  Loader {
    id: omarchyTray
    source: "file://" + Quickshell.shellDir + "/plugins/bar/widgets/Tray.qml"
    width: 0
    height: 0
    onLoaded: {
      item.bar = root.bar
      item.visible = false
    }
  }
  onBarChanged: if (omarchyTray.item) omarchyTray.item.bar = root.bar

  // A menu from the flyout hangs from ^ instead: the flyout closes as it
  // opens.
  function openMenu(button, mouse) {
    var tray = omarchyTray.item
    if (!tray || typeof tray.openTrayMenu !== "function")
      return
    var anchor = button
    var at = mouse
    if (!button.inBar) {
      root.flyoutOpen = false
      anchor = chevron
      at = { x: anchor.width / 2, y: 0 }
    }
    tray.openTrayMenu(button.modelData, anchor, at)
  }

  // ---------- The taskbar's part ----------

  Row {
    id: row
    anchors.verticalCenter: parent.verticalCenter
    spacing: 0

    // ^: the icons not on the taskbar. Always there (see the top).
    Item {
      id: chevron
      // Omarchy's bar shows a label only for an item that says it is hovered.
      readonly property bool tooltipHovered: chevronMouse.hot && !root.flyoutOpen
      width: root.cell
      height: root.barSize

      Rectangle {
        anchors.centerIn: parent
        width: root.cell
        height: root.cell
        radius: Math.max(Style.cornerRadius, 4)
        color: root.dropHides ? Style.selectedAccentFill : chevronMouse.pressed ? Style.pressedFill : (chevronMouse.hot || root.flyoutOpen ? Style.hoverFill : "transparent")
      }

      // ^, drawn: a font's chevron is thin at this size.
      Canvas {
        id: chevronMark
        anchors.centerIn: parent
        width: Math.round(root.iconSize * 0.7)
        height: Math.round(width * 0.55)
        readonly property color ink: root.foreground
        readonly property real stroke: Math.max(1.6, root.iconSize / 8)
        onInkChanged: requestPaint()
        onWidthChanged: requestPaint()
        onPaint: {
          var ctx = getContext("2d")
          ctx.reset()
          ctx.strokeStyle = ink
          ctx.lineWidth = stroke
          ctx.lineCap = "round"
          ctx.lineJoin = "round"
          var s = stroke / 2
          ctx.beginPath()
          ctx.moveTo(s, height - s)
          ctx.lineTo(width / 2, s)
          ctx.lineTo(width - s, height - s)
          ctx.stroke()
        }
      }

      MouseArea {
        id: chevronMouse
        property bool hot: false
        onPositionChanged: hot = root.pointedAt(chevronMouse)
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          if (root.bar)
            root.bar.hideTooltip(chevron)
          root.flyoutOpen = !root.flyoutOpen
        }
        onContainsMouseChanged: hot = root.pointedAt(chevronMouse)
        onHotChanged: {
          if (!root.bar)
            return
          if (hot && !root.flyoutOpen)
            Qt.callLater(root.bar.showTooltip, chevron, "Show hidden icons")
          else
            root.bar.hideTooltip(chevron)
        }
      }
    }

    Repeater {
      model: root.shownPinned
      TrayButton {
        inBar: true
      }
    }
  }

  // Where an icon dragged from the flyout would go.
  Rectangle {
    visible: root.dragFrom === "flyout" && root.dropIndex >= 0
    x: row.x + chevron.width + root.dropIndex * root.cell - width / 2
    anchors.verticalCenter: parent.verticalCenter
    width: 2
    height: Math.round(root.cell * 0.7)
    radius: 1
    color: Commons.Color.accent
  }

  // ---------- The flyout ----------

  property bool flyoutOpen: false
  property string hoverLabel: ""
  onHasHiddenChanged: if (!root.hasHidden && root.dragFrom !== "bar") root.flyoutOpen = false
  onFlyoutOpenChanged: if (!root.flyoutOpen) {
    root.hoverLabel = ""
    root.hoverButton = null
  }

  // One row, as Windows 11 lays them out, wrapping after five.
  readonly property int columns: Math.max(1, Math.min(5, root.shownHidden.length))
  property Item hoverButton: null

  QtObject {
    id: flyoutOwner
    function close() {
      root.flyoutOpen = false
    }
  }

  Loader {
    active: root.flyoutOpen || item !== null
    sourceComponent: KeyboardPanel {
      id: flyout
      anchorItem: chevron
      bar: root.bar
      owner: flyoutOwner
      open: root.flyoutOpen
      focusTarget: flyoutKeys
      // Just the icons, edge to edge (or the note, while empty), with a
      // narrow margin, as Windows' flyout holds its icons.
      padding: Style.space(4)
      contentWidth: flyout.fittedContentWidth(root.shownHidden.length > 0 ? flyoutGrid.implicitWidth : emptyNote.implicitWidth + Style.space(16))
      contentHeight: flyout.fittedContentHeight(flyoutColumn.implicitHeight)

      PanelKeyCatcher {
        id: flyoutKeys
        anchors.fill: parent
        onCloseRequested: root.flyoutOpen = false
      }

      Column {
        id: flyoutColumn
        width: parent.width

        Grid {
          id: flyoutGrid
          anchors.horizontalCenter: parent.horizontalCenter
          columns: root.columns

          Repeater {
            model: root.shownHidden
            TrayButton {
              inBar: false
              panel: flyout
            }
          }
        }

        // Empty: every icon is on the taskbar.
        Text {
          id: emptyNote
          visible: root.shownHidden.length === 0
          width: parent.width
          height: root.cell
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          textFormat: Text.PlainText
          text: root.shownPinned.length > 0 ? "Drag a taskbar icon onto ^ to hide it here" : "No background apps"
          color: Commons.Color.popups.text
          opacity: 0.7
          font.family: Style.font.menuFamily
          font.pixelSize: Style.font.caption
        }

      }

      // The name of the icon the pointer rests on, above it, past the top of
      // the flyout as the taskbar's labels sit above the taskbar.
      Rectangle {
        id: flyoutTip
        visible: root.hoverLabel !== "" && root.hoverButton !== null && root.dragId === ""
        readonly property point at: root.hoverButton ? root.hoverButton.mapToItem(flyoutColumn, root.hoverButton.width / 2, 0) : Qt.point(0, 0)
        x: Math.round(at.x - width / 2)
        y: -height - flyout.padding - Style.space(8)
        z: 20
        width: tipText.implicitWidth + Style.space(16)
        height: tipText.implicitHeight + Style.space(10)
        radius: Math.max(Style.cornerRadius, 4)
        color: Commons.Color.tooltip.background
        border.color: Commons.Color.tooltip.border
        border.width: 1
        Text {
          id: tipText
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: root.hoverLabel
          color: Commons.Color.tooltip.text
          font.family: Style.font.menuFamily
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }

  // ---------- An icon, on the taskbar or in the flyout ----------

  component TrayButton: Item {
    id: button
    required property var modelData
    required property int index
    property bool inBar: true
    property var panel: null   // the flyout (for where the taskbar is)
    readonly property string itemId: root.idOf(modelData)
    readonly property bool held: root.dragId !== "" && root.dragId === itemId && (root.dragFrom === "bar") === inBar
    // Omarchy's bar shows a label only for an item that says it is hovered.
    readonly property bool tooltipHovered: inBar && mouse.hot && root.dragId === ""

    width: inBar ? root.cell : root.flyoutCell
    height: inBar ? root.barSize : root.flyoutCell
    z: held ? 10 : 0

    // Held, it goes with the pointer: from the flyout, over the taskbar too
    // (the flyout's window covers the screen, above the bar).
    transform: Translate {
      x: button.held ? root.dragOffset.x : (button.inBar ? root.shiftFor(button.index) : 0)
      // On the taskbar it stays in sight: the bar's window ends at its edge.
      y: !button.held ? 0 : (button.inBar ? Math.max(-root.barSize * 0.25, Math.min(root.barSize * 0.25, root.dragOffset.y)) : root.dragOffset.y)
      Behavior on x {
        enabled: !button.held && root.dragId !== ""
        NumberAnimation {
          duration: Style.duration(120)
          easing.type: Easing.OutCubic
        }
      }
    }

    Rectangle {
      anchors.centerIn: parent
      width: button.inBar ? root.cell : root.flyoutCell
      height: width
      radius: Math.max(Style.cornerRadius, 4)
      color: button.held ? Style.hoverFill : (mouse.pressed ? Style.pressedFill : (mouse.hot && root.dragId === "" ? Style.hoverFill : "transparent"))
    }

    TrayGlyph {
      anchors.centerIn: parent
      width: button.inBar ? root.iconSize : root.flyoutIconSize
      height: width
      icon: button.modelData.icon
    }

    MouseArea {
      id: mouse
      property point pressAt: Qt.point(0, 0)
      property bool suppressClick: false
      property bool hot: false
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
      cursorShape: button.held ? Qt.ClosedHandCursor : Qt.PointingHandCursor
      preventStealing: button.held

      function inWindow(m) {
        return mapToItem(button.QsWindow.contentItem, m.x, m.y)
      }

      onPressed: function(m) {
        suppressClick = false
        pressAt = inWindow(m)
        if (m.button === Qt.RightButton) {
          if (root.bar)
            root.bar.hideTooltip(button)
          root.openMenu(button, m)
        }
      }
      onPositionChanged: function(m) {
        if (!(m.buttons & Qt.LeftButton)) {
          hot = root.pointedAt(mouse)
          return
        }
        var p = inWindow(m)
        var dx = p.x - pressAt.x
        var dy = p.y - pressAt.y
        if (!button.held) {
          if (root.dragId !== "" || Math.abs(dx) + Math.abs(dy) < Style.space(8))
            return
          root.beginDrag(button)
        }
        root.moveDrag(button, p, dx, dy)
      }
      // Settled after the click is swallowed: a new order rebuilds the icons.
      onReleased: if (button.held) {
        suppressClick = true
        Qt.callLater(root.endDrag, true)
      }
      onCanceled: if (button.held) root.endDrag(false)
      onClicked: function(m) {
        if (suppressClick || m.button === Qt.RightButton) {
          suppressClick = false
          return
        }
        if (m.button === Qt.MiddleButton)
          button.modelData.secondaryActivate()
        else if (button.modelData.onlyMenu)
          root.openMenu(button, m)
        else
          button.modelData.activate()
      }
      // Wine's apps want a double-click's second click as an activate too.
      onDoubleClicked: function(m) {
        if (m.button === Qt.LeftButton && !button.modelData.onlyMenu && String(button.modelData.id || "").indexOf("wine-") === 0)
          button.modelData.activate()
      }
      onWheel: function(wheel) {
        button.modelData.scroll(wheel.angleDelta.y, false)
      }
      onContainsMouseChanged: hot = root.pointedAt(mouse)
      onHotChanged: {
        if (root.dragId !== "")
          return
        if (!button.inBar) {
          if (hot) {
            root.hoverButton = button
            root.hoverLabel = root.label(button.modelData)
          } else if (root.hoverButton === button) {
            root.hoverButton = null
            root.hoverLabel = ""
          }
          return
        }
        if (!root.bar)
          return
        if (hot)
          Qt.callLater(root.bar.showTooltip, button, root.label(button.modelData))
        else
          root.bar.hideTooltip(button)
      }
    }
  }

  // A tray icon; symbolic ones are painted in the bar's color, as Omarchy's
  // tray does, so they show on any theme.
  component TrayGlyph: Item {
    id: glyph
    required property var icon
    readonly property bool symbolic: String(icon || "").split("?")[0].slice(-9) === "-symbolic"

    Image {
      id: glyphImage
      anchors.fill: parent
      fillMode: Image.PreserveAspectFit
      sourceSize.width: Math.round(Math.min(width, height) * Screen.devicePixelRatio)
      sourceSize.height: Math.round(Math.min(width, height) * Screen.devicePixelRatio)
      source: String(glyph.icon || "")
      visible: !glyph.symbolic
      layer.enabled: glyph.symbolic
    }

    Rectangle {
      anchors.fill: glyphImage
      color: root.foreground
      visible: glyph.symbolic
      layer.enabled: glyph.symbolic
      layer.effect: MultiEffect {
        maskEnabled: true
        maskSource: glyphImage
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1.0
      }
    }
  }

  // ---------- Labels for Omarchy's bar widgets ----------

  // The widgets whose bar button shows nothing on hover get one
  // (BarWidgets.js). Only the text their button already shows on hover is set.
  property var labelled: []

  function labelWidgets() {
    var live = root.labelled.filter(function(target) {
      return !!target
    })
    var widgets = Widgets.find(root.QsWindow.contentItem, Widgets.hasLabel)
    for (var i = 0; i < widgets.length; i++) {
      var target = Widgets.findButton(widgets[i].widget)
      if (!target || live.indexOf(target) !== -1)
        continue
      live.push(target)
      root.bindLabel(target, widgets[i].name, widgets[i].widget)
    }
    root.labelled = live
  }

  function bindLabel(target, name, widget) {
    target.tooltipText = Qt.binding(function() {
      return Widgets.label(name, widget, Commons.I18n.t)
    })
  }

  // The bar builds its widgets as it lays itself out, and again when the
  // layout changes: look for new ones now and then.
  Timer {
    id: labelTimer
    interval: 4000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: root.labelWidgets()
  }

  Component.onCompleted: root.showCurrent()
}
