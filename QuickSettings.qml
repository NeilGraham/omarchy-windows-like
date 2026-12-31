pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "BarWidgets.js" as Widgets

// Windows 11's quick settings, left of the clock: the network, the volume and
// (with one) the battery, as one button. It opens a flyout with a tile for
// each of Omarchy's widgets on the right of the bar (network, Bluetooth,
// display, agents, Superwhisper...), the brightness and the volume under them,
// and the battery and Settings at the foot. A tile opens that widget's own
// panel; the network's and Bluetooth's have a switch on their left half.
//
// The widgets stay in the bar, as they have the panels, the state and the
// shortcuts (Super + Ctrl + A for Audio...): only their slots are hidden, and
// kept behind this button, so their panels open above it. taskbar.quickSettings
// takes this part off the bar, which shows them again.
Item {
  id: root

  property var host: null      // the taskbar widget (a BarWidget)
  property var bar: null
  property int barSize: 44

  readonly property string pluginId: host ? String(host.moduleName) : ""
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property int cell: Math.round(Style.bar.iconSlot * 0.8)

  implicitWidth: button.visible ? button.width : 0
  implicitHeight: barSize

  // ---------- The widgets behind the button ----------

  // { name, widget, slot } for each, in the bar's order.
  property var gathered: []
  readonly property var names: gathered.map(function(g) { return g.name })
  readonly property var layout: bar && bar.layoutConfig ? bar.layoutConfig : null
  onLayoutChanged: root.lookAgain()

  function widget(name) {
    for (var i = 0; i < root.gathered.length; i++)
      if (root.gathered[i].name === name)
        return root.gathered[i].widget
    return null
  }
  readonly property var network: root.widget("omarchy.network")
  readonly property var audio: root.widget("omarchy.audio")
  readonly property var power: root.widget("omarchy.power")
  readonly property var display: root.widget("omarchy.monitor")
  readonly property bool hasBattery: !!root.power && root.power.batteryPresent === true

  function gather() {
    // Off the bar already, with a look still to come (lookAgain).
    if (!root.host || !root.host.docked)
      return
    var wanted = Widgets.quickNames(root.layout, root.pluginId)
    var found = Widgets.find(root.QsWindow.contentItem, function(name) {
      return wanted.indexOf(name) !== -1
    })
    var next = []
    for (var i = 0; i < wanted.length; i++) {
      for (var j = 0; j < found.length; j++) {
        if (found[j].name !== wanted[i] || !Widgets.canGather(found[j].widget))
          continue
        var slot = Widgets.slotOf(found[j].widget)
        if (slot)
          next.push({ name: wanted[i], widget: found[j].widget, slot: slot })
        break
      }
    }
    var same = next.length === root.gathered.length && next.every(function(g, k) {
      return g.widget === root.gathered[k].widget && g.slot === root.gathered[k].slot
    })
    if (same)
      return
    root.release(next)
    root.gathered = next
    for (var n = 0; n < next.length; n++)
      next[n].slot.visible = false
    root.placeSlots()
  }

  // Shows the widgets again that aren't in `kept`.
  function release(kept) {
    root.gathered.forEach(function(g) {
      var still = kept.some(function(k) { return k.slot === g.slot })
      if (g.slot && !still)
        g.slot.visible = true
    })
  }

  // A hidden slot has no place in the bar's layout, and a panel opens above
  // its widget: they go where this button's middle is.
  readonly property Item ownSlot: host ? host.barSlot : null
  readonly property real ownMiddle: ownSlot ? ownSlot.x + ownSlot.width / 2 : 0
  onOwnMiddleChanged: root.placeSlots()
  function placeSlots() {
    root.gathered.forEach(function(g) {
      if (g.slot && root.ownSlot && g.slot.parent === root.ownSlot.parent)
        g.slot.x = root.ownMiddle
    })
  }

  // The bar builds its widgets as it lays itself out, and again when the
  // layout changes: looked for often at first, then now and then.
  property int looks: 0
  function lookAgain() {
    root.looks = 0
    Qt.callLater(root.gather)
  }
  Timer {
    interval: root.looks < 20 ? 150 : 4000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: {
      root.looks++
      root.gather()
    }
  }

  function openPanel(w) {
    if (!w)
      return
    // Superwhisper's works out where it is on the bar first.
    if (typeof w.openPanel === "function")
      w.openPanel()
    else
      w.open()
  }

  readonly property bool anyOpen: root.flyoutOpen || root.gathered.some(function(g) {
    return !!g.widget && g.widget.opened === true
  })

  // ---------- On the taskbar ----------

  property real wheelRest: 0

  WidgetButton {
    id: button
    bar: root.bar
    anchors.verticalCenter: parent.verticalCenter
    visible: root.gathered.length > 0
    hasVisualContent: true
    labelVisible: false
    fixedWidth: icons.width + Style.space(8)
    fixedHeight: root.barSize
    tooltipText: root.flyoutOpen ? "" : ["omarchy.network", "omarchy.audio", "omarchy.power"].filter(function(name) {
      return name === "omarchy.power" ? root.hasBattery : !!root.widget(name)
    }).map(function(name) {
      return Widgets.label(name, root.widget(name), Commons.I18n.t)
    }).join("\n") || "Quick settings"

    onPressed: function(b) {
      // Right-click mutes, as it does on Omarchy's volume.
      if (b === Qt.RightButton && root.audio)
        root.audio.toggleOutputMute()
      else if (b === Qt.LeftButton)
        root.flyoutOpen = !root.flyoutOpen
    }
    onWheelMoved: function(delta) {
      var w = root.audio
      if (!w || !w.hasOutput)
        return
      var wheel = Util.wheelSteps(root.wheelRest, delta)
      root.wheelRest = wheel.remainder
      if (wheel.steps !== 0)
        w.showVolumeOsd(w.setOutputVolume(w.outputVolume + wheel.steps * 0.05))
    }

    Rectangle {
      anchors.centerIn: parent
      width: parent.width
      height: Style.bar.iconSlot
      radius: Math.max(Style.cornerRadius, 4)
      color: root.anyOpen || button.tooltipHovered ? Style.hoverFill : "transparent"
    }

    Row {
      id: icons
      anchors.centerIn: parent
      scale: button.pressScale

      BarGlyph {
        visible: !!root.network
        text: root.network ? root.network.icon : ""
        color: root.network && root.network.restricted && root.bar ? root.bar.urgent : root.foreground
      }
      BarGlyph {
        visible: !!root.audio
        text: root.audio ? root.audio.outputIcon() : ""
      }
      BarGlyph {
        visible: root.hasBattery
        text: root.hasBattery ? root.power.batteryIcon() : ""
      }
      BarGlyph {
        visible: !root.network && !root.audio && !root.hasBattery
        text: "\u{F062E}"
      }
    }

    // One of the widgets asks for attention (Agents, its usage nearly out).
    Rectangle {
      visible: root.gathered.some(function(g) {
        return g.name !== "omarchy.network" && root.asks(g.widget)
      })
      width: Style.space(6)
      height: width
      radius: width / 2
      x: parent.width - width - Style.space(2)
      y: (parent.height - Style.bar.iconSlot) / 2 + Style.space(2)
      color: root.bar ? root.bar.urgent : Commons.Color.urgent
    }
  }

  function asks(w) {
    var b = Widgets.findButton(w)
    return !!b && b.active === true
  }

  component BarGlyph: Item {
    id: barGlyph
    property string text: ""
    property color color: root.foreground
    width: root.cell
    height: root.barSize
    OpticalGlyph {
      anchors.centerIn: parent
      width: Style.bar.iconCanvas
      height: width
      text: barGlyph.text
      fontFamily: root.fontFamily
      fontSize: Style.bar.iconFont
      paintedSize: Style.bar.iconSize
      color: barGlyph.color
    }
  }

  // ---------- The flyout ----------

  property bool flyoutOpen: false
  onFlyoutOpenChanged: {
    root.cursor = ""
    if (root.flyoutOpen && root.display && typeof root.display.refresh === "function")
      root.display.refresh()
  }

  readonly property int columns: 3
  readonly property var tiles: Widgets.tileNames(root.names).filter(function(name) {
    return Widgets.tile(name, root.widget(name)).shown
  })
  readonly property bool hasBrightness: !!root.display && Number(root.display.currentBrightness) >= 0

  // Where the arrow keys are: a tile's name, "brightness", "volume",
  // "battery" or "settings"; "" until one is pressed.
  property string cursor: ""
  readonly property var stops: root.tiles.concat(root.hasBrightness ? ["brightness"] : [], root.audio ? ["volume"] : [],
                                                 root.hasBattery ? ["battery"] : [], ["settings"])

  function step(by) {
    var at = root.stops.indexOf(root.cursor)
    var n = root.stops.length
    root.cursor = root.stops[at < 0 ? (by < 0 ? n - 1 : 0) : (at + by + n) % n]
  }

  function moveCursor(dx, dy) {
    var at = root.stops.indexOf(root.cursor)
    if (at < 0) {
      root.cursor = root.stops[0]
      return
    }
    if (dx !== 0) {
      if (root.cursor === "volume")
        root.audio.setOutputVolume(root.audio.outputVolume + dx * 0.05)
      else if (root.cursor === "brightness")
        root.setBrightness(root.display.currentBrightness + dx * 5)
      else
        root.cursor = root.stops[Math.max(0, Math.min(root.stops.length - 1, at + dx))]
      return
    }
    var count = root.tiles.length
    if (at >= count) {
      at = Math.max(0, Math.min(root.stops.length - 1, at + dy))
    } else {
      var row = Math.floor(at / root.columns)
      var lastRow = Math.floor((count - 1) / root.columns)
      if (dy > 0)
        at = row < lastRow ? Math.min(count - 1, at + root.columns) : count
      else if (row > 0)
        at -= root.columns
    }
    root.cursor = root.stops[at]
  }

  function activateCursor() {
    if (root.cursor === "settings")
      root.openSettings()
    else if (root.cursor === "volume")
      root.openPanel(root.audio)
    else if (root.cursor === "brightness")
      root.openPanel(root.display)
    else if (root.cursor === "battery")
      root.openPanel(root.power)
    else if (root.cursor !== "")
      root.openPanel(root.widget(root.cursor))
  }

  function setBrightness(percent) {
    if (root.display && root.display.current)
      root.display.previewBrightness(root.display.current.name, percent)
  }

  // Settings, or (a tile right-clicked, as Windows' "Go to Settings") the
  // page of Settings for that tile's widget.
  function openSettings(page) {
    root.flyoutOpen = false
    Quickshell.execDetached(["sh", "-c", "command -v windows-like-settings >/dev/null || exec omarchy-menu toggle setup; [ -n \"$1\" ] && exec uwsm-app -- windows-like-settings --page \"$1\"; exec uwsm-app -- windows-like-settings", "sh", page || ""])
  }

  function settingsPageFor(name) {
    return ({ "omarchy.network": "network", "omarchy.bluetooth": "devices", "omarchy.audio": "system/sound",
              "omarchy.monitor": "display", "omarchy.power": "system/power" })[name] || ""
  }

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
      anchorItem: button
      bar: root.bar
      owner: flyoutOwner
      open: root.flyoutOpen
      focusTarget: keys
      contentWidth: flyout.fittedContentWidth(Style.space(360))
      contentHeight: flyout.fittedContentHeight(column.implicitHeight)

      PanelKeyCatcher {
        id: keys
        anchors.fill: parent
        onMoveRequested: function(dx, dy) { root.moveCursor(dx, dy) }
        onTabRequested: function(direction) { root.step(direction) }
        onActivateRequested: root.activateCursor()
        onCloseRequested: root.flyoutOpen = false

        Column {
          id: column
          width: parent.width
          spacing: Style.space(12)

          Grid {
            id: grid
            visible: root.tiles.length > 0
            width: parent.width
            columns: root.columns
            columnSpacing: Style.space(10)
            rowSpacing: Style.space(12)
            readonly property real tileWidth: Math.floor((width - columnSpacing * (columns - 1)) / columns)

            Repeater {
              model: root.tiles
              Tile {
                width: grid.tileWidth
              }
            }
          }

          PanelSeparator {
            visible: grid.visible && (brightnessRow.visible || volumeRow.visible)
            width: parent.width
          }

          SliderRow {
            id: brightnessRow
            visible: root.hasBrightness
            width: parent.width
            stop: "brightness"
            icon: "\u{F00DF}"
            value: root.hasBrightness ? root.display.currentBrightness / 100 : 0
            onMoved: function(v) { root.setBrightness(Math.round(v * 100)) }
          }

          SliderRow {
            id: volumeRow
            visible: !!root.audio
            width: parent.width
            stop: "volume"
            icon: root.audio ? root.audio.outputIcon() : ""
            iconPresses: true
            value: root.audio ? root.audio.outputVolume : 0
            enabled: !!root.audio
            moreIcon: "\u{F062E}"
            onMoved: function(v) { root.audio.setOutputVolume(v) }
            onIconPressed: root.audio.toggleOutputMute()
            onMorePressed: root.openPanel(root.audio)
          }

          PanelSeparator {
            width: parent.width
          }

          Item {
            width: parent.width
            height: Style.space(30)

            FlyoutButton {
              visible: root.hasBattery
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              stop: "battery"
              icon: root.hasBattery ? root.power.batteryIcon() : ""
              text: root.hasBattery ? Math.round(root.power.batteryFraction * 100) + "%" : ""
              onPressed: root.openPanel(root.power)
            }

            FlyoutButton {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              stop: "settings"
              icon: "\u{F0493}"
              onPressed: root.openSettings()
            }
          }
        }
      }
    }
  }

  // ---------- Pieces of the flyout ----------

  readonly property color ink: Commons.Color.popups.text

  // Dark on a light accent, light on a dark one.
  readonly property color accentInk: {
    var c = Commons.Color.accent
    return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.5 ? "#1a1a1a" : "#ffffff"
  }

  component Glyph: OpticalGlyph {
    width: Style.space(20)
    height: width
    fontFamily: root.fontFamily
    fontSize: Style.space(16)
    paintedSize: Style.space(16)
    color: root.ink
  }

  // >, thin as Windows draws it.
  component Chevron: Glyph {
    text: "\u{F0142}"
    paintedSize: Style.space(9)
  }

  component Tile: Column {
    id: tile
    required property string modelData
    readonly property var source: root.widget(modelData)
    readonly property var about: source ? Widgets.tile(modelData, source) : { text: "", on: false, toggle: "", shown: false }
    readonly property var barButton: Widgets.findButton(source)
    readonly property bool split: about.toggle !== ""
    readonly property color tileInk: about.on ? root.accentInk : root.ink
    readonly property string glyph: modelData === "superwhisper.panel" ? "\u{F036C}" : (barButton ? barButton.text : "")
    spacing: Style.space(6)

    Rectangle {
      id: face
      width: parent.width
      height: Style.space(48)
      radius: Math.max(Style.cornerRadius, 4)
      color: tile.about.on ? Commons.Color.accent : Style.normalFill
      border.width: root.cursor === tile.modelData ? 2 : 1
      border.color: root.cursor === tile.modelData ? root.ink : (tile.about.on ? "transparent" : Style.normalBorderColor)

      // The switch; the whole tile when there is none.
      TileHalf {
        id: mainHalf
        width: tile.split ? Math.round(parent.width / 2) : parent.width
        height: parent.height
        hoverInk: tile.tileInk
        onSecondary: root.openSettings(root.settingsPageFor(tile.modelData))
        onPressed: {
          if (tile.split)
            tile.source[tile.about.toggle]()
          else
            root.openPanel(tile.source)
        }

        Row {
          anchors.centerIn: parent
          spacing: Style.space(6)
          Glyph {
            visible: tile.glyph !== ""
            text: tile.glyph
            color: tile.tileInk
          }
          // A widget that draws its own icon rather than naming a glyph.
          Loader {
            visible: active
            active: tile.glyph === "" && !!tile.barButton && !!tile.barButton.iconComponent
            width: Style.space(20)
            height: width
            sourceComponent: active ? tile.barButton.iconComponent : null
          }
          Chevron {
            visible: !tile.split
            color: tile.tileInk
            width: Style.space(10)
            height: Style.space(20)
          }
        }
      }

      Rectangle {
        visible: tile.split
        x: mainHalf.width
        width: 1
        height: parent.height
        color: tile.tileInk
        opacity: 0.2
      }

      TileHalf {
        visible: tile.split
        x: mainHalf.width + 1
        width: parent.width - x
        height: parent.height
        hoverInk: tile.tileInk
        onPressed: root.openPanel(tile.source)
        onSecondary: root.openSettings(root.settingsPageFor(tile.modelData))
        Chevron {
          anchors.centerIn: parent
          color: tile.tileInk
        }
      }

      Rectangle {
        visible: root.asks(tile.source)
        width: Style.space(7)
        height: width
        radius: width / 2
        x: parent.width - width - Style.space(5)
        y: Style.space(5)
        color: Commons.Color.urgent
      }
    }

    Text {
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      textFormat: Text.PlainText
      text: tile.about.text
      elide: Text.ElideRight
      color: root.ink
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.bodySmall
    }
  }

  component TileHalf: Item {
    id: half
    property color hoverInk: root.ink
    signal pressed()
    // Right-clicked: Settings on this tile's page.
    signal secondary()

    Rectangle {
      anchors.fill: parent
      radius: Math.max(Style.cornerRadius, 4)
      color: half.hoverInk
      opacity: halfMouse.pressed ? 0.16 : (halfMouse.containsMouse ? 0.08 : 0)
    }
    MouseArea {
      id: halfMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      onClicked: mouse => mouse.button === Qt.RightButton ? half.secondary() : half.pressed()
    }
  }

  component FlyoutButton: Item {
    id: flat
    property string icon: ""
    property string text: ""
    property string stop: ""
    signal pressed()
    implicitWidth: flatRow.implicitWidth + Style.space(12)
    implicitHeight: Style.space(30)

    Rectangle {
      anchors.fill: parent
      radius: Math.max(Style.cornerRadius, 4)
      color: flatMouse.pressed ? Style.pressedFill : (flatMouse.containsMouse ? Style.hoverFill : "transparent")
      border.width: flat.stop !== "" && root.cursor === flat.stop ? 2 : 0
      border.color: root.ink
    }
    Row {
      id: flatRow
      anchors.centerIn: parent
      spacing: Style.space(6)
      Glyph {
        text: flat.icon
      }
      Text {
        visible: text !== ""
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: flat.text
        color: root.ink
        font.family: Style.font.menuFamily
        font.pixelSize: Style.font.bodySmall
      }
    }
    MouseArea {
      id: flatMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: flat.pressed()
    }
  }

  // An icon, a slider, and (the volume's) a button for its panel.
  component SliderRow: Item {
    id: sliderRow
    property string stop: ""
    property string icon: ""
    property bool iconPresses: false
    property string moreIcon: ""
    property real value: 0
    signal moved(real value)
    signal iconPressed()
    signal morePressed()
    implicitHeight: Style.space(32)

    FlyoutButton {
      id: sliderIcon
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      enabled: sliderRow.iconPresses
      icon: sliderRow.icon
      onPressed: sliderRow.iconPressed()
    }
    PanelSlider {
      anchors.left: sliderIcon.right
      anchors.right: more.left
      anchors.leftMargin: Style.space(6)
      anchors.rightMargin: Style.space(6)
      anchors.verticalCenter: parent.verticalCenter
      bar: root.bar
      fillColor: Commons.Color.accent
      knobColor: Commons.Color.accent
      value: sliderRow.value
      onMoved: function(v) { sliderRow.moved(v) }
      onRightClicked: if (sliderRow.iconPresses) sliderRow.iconPressed()
    }
    // Room for the button on both sliders, so they end alike.
    Item {
      id: more
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: moreButton.implicitWidth
      height: moreButton.implicitHeight
      FlyoutButton {
        id: moreButton
        visible: sliderRow.moreIcon !== ""
        icon: sliderRow.moreIcon
        text: "\u203A"
        onPressed: sliderRow.morePressed()
      }
    }
    Rectangle {
      anchors.fill: parent
      visible: root.cursor === sliderRow.stop
      color: "transparent"
      radius: Math.max(Style.cornerRadius, 4)
      border.width: 2
      border.color: root.ink
    }
  }
}
