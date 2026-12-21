import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import qs.Commons
import qs.Commons as Commons

// The shell's right-click menu, drawn as File Explorer's and the desktop's are
// (app/src/FeMenu.qml): a card a shade lighter than what is under it, with an
// outline and a soft shadow, a line icon for each line, as wide as its widest.
// While it is open it lies over the whole window it is in (a panel's, which
// covers the screen), so it isn't kept inside the panel's card; a click
// anywhere else puts it away and does nothing more. Only while it is open: a
// window made anew with it still in there crashes the shell.
//
// show(rows, item, x, y) opens it there; rows are { id, text, icon (a line
// icon's path), hint } or { separator: true }. chosen(row) is the answer.
Item {
  id: menu

  // Whether the panel is open: it goes with it.
  property bool panelOpen: true
  onPanelOpenChanged: if (!panelOpen) close()
  property Item home: null
  property var rows: []
  property int current: -1
  readonly property bool open: rows.length > 0
  signal chosen(var row)

  readonly property color ink: Commons.Color.popups.text
  readonly property int lineHeight: 36
  property point at: Qt.point(0, 0)

  anchors.fill: parent
  visible: open
  z: 1000

  function show(list, item, x, y) {
    var window = item.QsWindow.contentItem
    if (!window)
      return
    if (!open)
      home = parent
    parent = window
    at = item.mapToItem(window, x, y)
    current = -1
    rows = list
  }
  function close() {
    if (!open)
      return
    rows = []
    parent = home
  }
  function choose(row) {
    if (!row || row.separator)
      return
    close()
    chosen(row)
  }
  function step(by) {
    var i = current
    for (var n = 0; n < rows.length; ++n) {
      i = (i + by + rows.length) % rows.length
      if (!rows[i].separator) {
        current = i
        return
      }
    }
  }
  // The keys of the window it is in: true when it took this one.
  function key(event) {
    if (!open)
      return false
    if (event.key === Qt.Key_Escape)
      close()
    else if (event.key === Qt.Key_Down)
      step(1)
    else if (event.key === Qt.Key_Up)
      step(-1)
    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
      choose(rows[current])
    return true
  }

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
    hoverEnabled: true
    onPressed: menu.close()
    onWheel: menu.close()
  }

  Rectangle {
    id: card
    x: Math.max(4, Math.min(menu.at.x, menu.width - width - 4))
    // Up from the pointer where there is no room below it.
    y: menu.at.y + height + 4 <= menu.height ? menu.at.y : Math.max(4, menu.at.y - height)
    width: column.width + 8
    height: column.height + 8
    radius: Math.max(6, Math.min(10, Style.cornerRadius + 2))
    color: Qt.tint(Commons.Color.popups.background, Qt.rgba(menu.ink.r, menu.ink.g, menu.ink.b, 0.05))
    border.width: 1
    border.color: Qt.rgba(menu.ink.r, menu.ink.g, menu.ink.b, 0.2)
    layer.enabled: true
    layer.effect: MultiEffect {
      shadowEnabled: true
      shadowColor: "#000000"
      shadowOpacity: 0.5
      shadowBlur: 0.7
      shadowVerticalOffset: 3
    }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }

    Column {
      id: column
      x: 4
      y: 4
      width: {
        var widest = 160
        for (var i = 0; i < lines.count; ++i) {
          var line = lines.itemAt(i)
          if (line)
            widest = Math.max(widest, line.wanted)
        }
        return Math.ceil(widest)
      }
      Repeater {
        id: lines
        model: menu.rows
        Item {
          id: line
          required property var modelData
          required property int index
          readonly property bool separator: modelData.separator === true
          readonly property real wanted: separator ? 0 : 42 + words.implicitWidth + 16
          width: column.width
          height: separator ? 17 : menu.lineHeight
          Rectangle {
            visible: line.separator
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: 1
            color: Qt.rgba(menu.ink.r, menu.ink.g, menu.ink.b, 0.14)
          }
          Rectangle {
            visible: !line.separator
            x: 0
            width: parent.width
            height: parent.height
            radius: Math.min(4, Style.cornerRadius)
            color: Qt.rgba(menu.ink.r, menu.ink.g, menu.ink.b, area.pressed ? 0.12 : menu.current === line.index ? 0.08 : 0)
          }
          Shape {
            visible: !line.separator
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            width: 17
            height: 17
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeColor: Commons.Color.accent
              strokeWidth: 1.6
              fillColor: "transparent"
              capStyle: ShapePath.RoundCap
              joinStyle: ShapePath.RoundJoin
              scale: Qt.size(17 / 24, 17 / 24)
              PathSvg { path: line.modelData.icon || "" }
            }
          }
          Text {
            id: words
            visible: !line.separator
            x: 42
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: line.modelData.text || ""
            color: menu.ink
            font.family: Qt.application.font.family
            font.pixelSize: 14
          }
          MouseArea {
            id: area
            anchors.fill: parent
            enabled: !line.separator
            hoverEnabled: true
            onEntered: menu.current = line.index
            onExited: if (menu.current === line.index) menu.current = -1
            onClicked: menu.choose(line.modelData)
          }
        }
      }
    }
  }
}
