import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// A list with headings, as Task Manager's Details and Services: click a
// heading to sort by it (again for the other way), a row to select it, and
// right-click (or the Menu key) for what can be done with it.
//
// columns: [{ key, title, width | fill, right, text, hidden, fixed }], where
// `text` names the row's value to show when it isn't the one sorted by
// ("cpuText"). The columns can be dragged wider or narrower, and a right-click
// on the headings ticks which ones show (TmColumns); `name` is what the table
// is remembered by.
FocusScope {
    id: table
    property var model
    property var columns: []
    property string name: ""
    property string sortKey: ""
    property bool sortDescending: false
    property string selectedKey: ""
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent

    signal sortRequested(string key)
    signal menuRequested(var row, Item item, real x, real y)
    signal activated(var row)
    signal deleteRequested(var row)

    function selectedRow() {
        const i = model.indexOf(selectedKey)
        return i >= 0 ? model.get(i) : null
    }

    function step(by) {
        if (model.count === 0)
            return
        const at = model.indexOf(selectedKey)
        const next = Math.max(0, Math.min(model.count - 1, at < 0 ? 0 : at + by))
        selectedKey = model.get(next).key
        list.positionViewAtIndex(next, ListView.Contain)
    }

    function takeFocus() {
        list.forceActiveFocus()
    }
    onVisibleChanged: if (visible) takeFocus()

    function reveal(key) {
        selectedKey = key
        const i = model.indexOf(key)
        if (i >= 0)
            list.positionViewAtIndex(i, ListView.Center)
        list.forceActiveFocus()
    }

    readonly property TmColumns columnState: TmColumns {
        name: table.name
        columns: table.columns
        available: table.width - 12
    }

    function widthOf(column) {
        return columnState.widthOf(column)
    }

    TmColumnMenu {
        id: columnMenu
        columns: table.columnState
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Row {
            Layout.fillWidth: true
            height: 34
            clip: true
            Repeater {
                model: table.columnState.visible
                ItemDelegate {
                    id: heading
                    required property var modelData
                    width: table.widthOf(modelData)
                    height: 34
                    padding: 0
                    verticalPadding: 0
                    focusPolicy: Qt.NoFocus
                    Accessible.name: modelData.title
                    onClicked: table.sortRequested(modelData.key)
                    TapHandler {
                        acceptedButtons: Qt.RightButton
                        onTapped: columnMenu.popup()
                    }
                    TmColumnHandle {
                        columns: table.columnState
                        column: heading.modelData
                    }
                    contentItem: Item {
                        Label {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: Text.AlignVCenter
                            horizontalAlignment: heading.modelData.right ? Text.AlignRight : Text.AlignLeft
                            text: heading.modelData.title
                            font.pixelSize: 12
                            opacity: 0.8
                            elide: Text.ElideRight
                        }
                        Icon {
                            visible: table.sortKey === heading.modelData.key
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 0
                            size: 10
                            path: table.sortDescending ? TmIcons.down : TmIcons.up
                            color: table.tint
                            opacity: 0.7
                        }
                        Rectangle {
                            anchors.right: parent.right
                            width: 1
                            height: parent.height
                            color: Qt.rgba(table.tint.r, table.tint.g, table.tint.b, 0.08)
                        }
                    }
                }
            }
        }
        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Qt.rgba(table.tint.r, table.tint.g, table.tint.b, 0.12)
        }

        ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            focus: true
            activeFocusOnTab: true
            boundsBehavior: Flickable.StopAtBounds
            model: table.model
            reuseItems: true
            ScrollBar.vertical: ScrollBar {}

            Keys.onUpPressed: table.step(-1)
            Keys.onDownPressed: table.step(1)
            Keys.onPressed: event => {
                const row = table.selectedRow()
                if (event.key === Qt.Key_PageDown)
                    table.step(Math.max(1, Math.floor(height / 28) - 1))
                else if (event.key === Qt.Key_PageUp)
                    table.step(-Math.max(1, Math.floor(height / 28) - 1))
                else if (event.key === Qt.Key_Home)
                    table.step(-model.count)
                else if (event.key === Qt.Key_End)
                    table.step(model.count)
                else if (event.key === Qt.Key_Delete && row)
                    table.deleteRequested(row)
                else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && row)
                    table.activated(row)
                else if ((event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) && row) {
                    const item = list.itemAtIndex(table.model.indexOf(table.selectedKey))
                    if (item)
                        table.menuRequested(row, item, 40, item.height)
                } else
                    return
                event.accepted = true
            }

            delegate: Rectangle {
                id: line
                required property var row
                readonly property bool selected: table.selectedKey === row.key
                width: list.width
                height: 28
                color: selected ? Qt.rgba(table.accent.r, table.accent.g, table.accent.b, list.activeFocus ? 0.26 : 0.16)
                     : hover.hovered ? Qt.rgba(table.tint.r, table.tint.g, table.tint.b, 0.05) : "transparent"
                HoverHandler { id: hover }
                TapHandler {
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onTapped: (point, button) => {
                        list.forceActiveFocus()
                        table.selectedKey = line.row.key
                        if (button === Qt.RightButton)
                            table.menuRequested(line.row, line, point.position.x, point.position.y)
                    }
                    onDoubleTapped: table.activated(line.row)
                }
                Row {
                    anchors.fill: parent
                    clip: true
                    Repeater {
                        model: table.columnState.visible
                        Label {
                            required property var modelData
                            width: table.widthOf(modelData)
                            height: 28
                            leftPadding: 10
                            rightPadding: 10
                            verticalAlignment: Text.AlignVCenter
                            horizontalAlignment: modelData.right ? Text.AlignRight : Text.AlignLeft
                            text: String(line.row[modelData.text || modelData.key] ?? "")
                            font.pixelSize: 13
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            Label {
                anchors.centerIn: parent
                visible: list.count === 0
                text: qsTr("Nothing to show.")
                opacity: 0.6
            }
        }
    }
}
