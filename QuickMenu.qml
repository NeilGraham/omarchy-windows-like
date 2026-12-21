pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "QuickMenu.js" as Quick

// Windows' Win + X menu, over Start (Taskbar.qml): a right-click on Start, or
// Super + X. The underlined letters pick a line, as do the arrows and Enter;
// Shut down or sign out opens beside it (U, then U, shuts down).
KeyboardPanel {
  id: root

  // The taskbar part it belongs to does what isn't a command.
  property var host: null
  readonly property bool settingsApp: {
    var revision = DesktopEntries.applications.values
    return !!DesktopEntries.byId("windows-like-settings")
  }
  readonly property var rows: Quick.rows(settingsApp)
  property int current: -1
  property int subOf: -1
  property int subCurrent: -1
  readonly property var subRows: subOf >= 0 && rows[subOf] ? rows[subOf].rows : []

  contentWidth: root.fittedContentWidth(Style.space(280))
  contentHeight: root.fittedContentHeight(column.implicitHeight)
  focusTarget: keys

  onOpenChanged: if (open) {
    current = -1
    subOf = -1
  }

  function choose(row) {
    if (!row || row.separator)
      return
    if (row.rows) {
      root.openSub(root.rows.indexOf(row))
      return
    }
    root.close()
    var command = Quick.command(row.id, root.settingsApp)
    if (command)
      Quickshell.execDetached(command)
    else if (root.host)
      root.host.quickChosen(row.id)
  }
  function openSub(index) {
    root.current = index
    root.subOf = index
    root.subCurrent = 0
  }

  component Line: Item {
    id: line
    required property var modelData
    required property int index
    property bool lit: false
    signal entered()
    width: parent ? parent.width : 0
    height: modelData.separator ? Style.space(9) : (Style.spacing.popupRowHeight || 32)
    Rectangle {
      visible: !!line.modelData.separator
      anchors.verticalCenter: parent.verticalCenter
      x: Style.spacing.rowPaddingX || 10
      width: parent.width - 2 * x
      height: 1
      color: Commons.Color.popups.border
      opacity: 0.45
    }
    Rectangle {
      visible: !line.modelData.separator
      anchors.fill: parent
      radius: Style.cornerRadius
      color: line.lit ? Style.hoverFill : "transparent"
    }
    Text {
      anchors.verticalCenter: parent.verticalCenter
      x: Style.spacing.rowPaddingX || 10
      textFormat: Text.StyledText
      text: line.modelData.separator ? "" : Quick.underlined(line.modelData)
      color: Commons.Color.popups.text
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.body
    }
    Text {
      visible: !!line.modelData.rows
      anchors.verticalCenter: parent.verticalCenter
      anchors.right: parent.right
      anchors.rightMargin: Style.spacing.rowPaddingX || 10
      text: "›"
      color: Commons.Color.popups.text
      font.pixelSize: Style.font.body
    }
    MouseArea {
      anchors.fill: parent
      enabled: !line.modelData.separator
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: line.entered()
      onClicked: root.choose(line.modelData)
    }
  }

  Item {
    id: keys
    anchors.fill: parent
    focus: true
    Keys.onPressed: function(event) {
      var inSub = root.subOf >= 0
      var list = inSub ? root.subRows : root.rows
      event.accepted = true
      if (event.key === Qt.Key_Escape || event.key === Qt.Key_Left) {
        if (inSub)
          root.subOf = -1
        else if (event.key === Qt.Key_Escape)
          root.close()
      } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
        var at = Quick.step(list, inSub ? root.subCurrent : root.current, event.key === Qt.Key_Down ? 1 : -1)
        if (inSub)
          root.subCurrent = at
        else
          root.current = at
      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Right) {
        var row = list[inSub ? root.subCurrent : root.current]
        if (event.key !== Qt.Key_Right || (row && row.rows))
          root.choose(row)
      } else {
        var found = event.text === "" ? -1 : Quick.withKey(list, event.text)
        if (found >= 0)
          root.choose(list[found])
        else
          event.accepted = false
      }
    }

    Column {
      id: column
      width: parent.width
      Repeater {
        model: root.rows
        delegate: Line {
          lit: root.current === index
          onEntered: {
            root.current = index
            if (modelData.rows)
              root.openSub(index)
            else
              root.subOf = -1
          }
        }
      }
    }

    // Beside the card, its last line level with the one it opens from; on the
    // other side where there is no room.
    Rectangle {
      id: sub
      readonly property Item from: root.subOf >= 0 ? column.children[root.subOf] : null
      readonly property real edge: root.padding + 2
      visible: root.subOf >= 0
      width: Style.space(180)
      height: subColumn.implicitHeight + 2 * root.padding
      x: root.cardOrigin.x + root.contentWidth + width > root.screenW ? -edge - width : parent.width + edge
      y: from ? from.y + from.height + root.padding - height : 0
      radius: Style.cornerRadius
      color: Commons.Color.popups.background
      border.color: Commons.Color.popups.border
      border.width: 1
      Column {
        id: subColumn
        x: root.padding
        y: root.padding
        width: parent.width - 2 * root.padding
        Repeater {
          model: root.subRows
          delegate: Line {
            lit: root.subCurrent === index
            onEntered: root.subCurrent = index
          }
        }
      }
    }
  }
}
