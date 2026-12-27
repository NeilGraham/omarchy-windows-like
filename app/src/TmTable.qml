import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// A Task Manager table, as Windows 11 draws them: headings to sort by (the
// caret over the sorted one), each resource column with the whole computer's
// figure over its name and every cell shaded by how much it is, the lines
// between them running the table's height, and rows that may be headings
// ("Apps (3)") or open to show what is inside them.
//
// Columns are dragged wider or narrower by the line at a heading's end, and
// ticked on and off from a right-click on the headings (TmColumns,
// TmColumnMenu). Wider than the page, it scrolls sideways; it scrolls and
// springs back at its ends as the rest of the app does.
//
// columns: [{ key, title, width | fill (least), right, text (the key shown),
//             hidden, fixed (always there), heat: row => 0..1, figure (the
//             whole computer's over it, from totals),
//             unavailable (greyed in the menu), tip }]
// rows: { key, type: "section" | "group" | "process", name, icon, count,
//         depth, expandable, expanded, efficient, suspended, … }
Item {
    id: table
    property var model
    property string name: ""
    property var columns: []
    property string sortKey: ""
    property bool sortDescending: false
    property string selectedKey: ""
    // The icon for a row without an app's own: a path from TmIcons.
    property var iconFor: row => ""
    // Resource values ▸ in the headings' menu (Processes).
    property bool resourceValues: false
    property string emptyText: qsTr("Nothing to show.")
    // Room for an icon before each name (none on Details and Services).
    property bool icons: true
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent
    readonly property int rowHeight: 30
    // The whole computer's figure over each column that has one: key -> "47%".
    property var totals: ({})
    readonly property bool figures: columns.some(c => c.figure === true)

    signal sortRequested(string key)
    signal menuRequested(var row, Item item, real x, real y)
    signal activated(var row)
    signal deleteRequested(var row, bool force)
    signal toggleRequested(var row)
    signal expandRequested(var row, bool expanded)

    readonly property TmColumns columnState: TmColumns {
        name: table.name
        columns: table.columns
        available: Math.max(0, table.width - 14)
    }
    readonly property var shown: columnState.visible
    function widthOf(column) { return columnState.widthOf(column) }
    readonly property real totalWidth: {
        let w = 0
        for (const c of shown)
            w += widthOf(c)
        return Math.max(w, table.width - 14)
    }

    function selectedRow() {
        const i = model ? model.indexOf(selectedKey) : -1
        return i >= 0 ? model.get(i) : null
    }
    // The next row that can be picked, past headings.
    function step(by) {
        if (!model)
            return
        let at = model.indexOf(selectedKey)
        if (at < 0)
            at = by > 0 ? -1 : model.count
        const direction = by > 0 ? 1 : -1
        let left = Math.abs(by), last = -1
        for (let i = at + direction; i >= 0 && i < model.count && left > 0; i += direction) {
            if (model.get(i).type === "section")
                continue
            last = i
            --left
        }
        if (last < 0)
            return
        selectedKey = model.get(last).key
        list.positionViewAtIndex(last, ListView.Contain)
    }
    function reveal(key) {
        const i = model ? model.indexOf(key) : -1
        if (i < 0)
            return
        selectedKey = key
        list.positionViewAtIndex(i, ListView.Center)
        takeFocus()
    }
    function takeFocus() { list.forceActiveFocus() }

    TmColumnMenu {
        id: headingMenu
        columns: table.columnState
        resourceValues: table.resourceValues
    }

    // The scroll bars, outside what scrolls: the one down the side stays in
    // view however far it is scrolled sideways.
    ScrollBar {
        id: hbar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.bottom: parent.bottom
        policy: sideways.contentWidth > sideways.width ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
    }
    ScrollBar {
        id: vbar
        anchors.top: parent.top
        anchors.topMargin: (table.figures ? 56 : 36) + 1
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.bottomMargin: sideways.anchors.bottomMargin
    }

    Flickable {
        id: sideways
        anchors.fill: parent
        anchors.rightMargin: 14
        anchors.bottomMargin: contentWidth > width ? 12 : 0
        contentWidth: table.totalWidth
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        interactive: contentWidth > width
        clip: true
        ScrollBar.horizontal: hbar

        // Each resource column's shade, and the lines between, the whole height.
        Row {
            y: headings.height + 1
            height: sideways.height - y
            Repeater {
                model: table.shown
                Rectangle {
                    required property var modelData
                    width: table.widthOf(modelData)
                    height: parent.height
                    color: modelData.heat ? Qt.rgba(table.accent.r, table.accent.g, table.accent.b, 0.07) : "transparent"
                    Rectangle {
                        visible: !!parent.modelData.heat || parent.modelData.figure === true
                        anchors.right: parent.right
                        width: 1
                        height: parent.height
                        color: Qt.rgba(table.tint.r, table.tint.g, table.tint.b, 0.16)
                    }
                }
            }
        }

        Column {
            width: table.totalWidth
            height: sideways.height

            // The headings
            Row {
                id: headings
                height: table.figures ? 56 : 36
                Repeater {
                    // The list itself never changes while a line is dragged: a
                    // heading rebuilt under the pointer would drop the drag.
                    model: table.columns
                    ItemDelegate {
                        id: heading
                        required property var modelData
                        readonly property bool shownNow: table.columnState.isShown(modelData)
                        readonly property bool figure: modelData.figure === true
                        visible: shownNow
                        width: shownNow ? table.widthOf(modelData) : 0
                        height: headings.height
                        padding: 0
                        verticalPadding: 0
                        focusPolicy: Qt.NoFocus
                        hoverEnabled: true
                        Accessible.name: modelData.title
                        ToolTip.visible: hovered && (modelData.tip || "") !== ""
                        ToolTip.text: modelData.tip || ""
                        ToolTip.delay: 600
                        onClicked: table.sortRequested(modelData.key)
                        background: Rectangle {
                            color: Qt.rgba(table.tint.r, table.tint.g, table.tint.b, heading.down ? 0.08 : heading.hovered ? 0.05 : 0)
                        }
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: point => headingMenu.openAt(heading, point.position.x, point.position.y)
                        }
                        TmColumnHandle {
                            columns: table.columnState
                            column: heading.modelData
                            startWidthOf: () => heading.width
                        }
                        contentItem: Item {
                            Icon {
                                visible: table.sortKey === heading.modelData.key
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: 2
                                size: 10
                                path: table.sortDescending ? TmIcons.down : TmIcons.up
                                color: table.tint
                                opacity: 0.7
                            }
                            Label {
                                visible: heading.figure
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                y: 9
                                text: table.totals[heading.modelData.key] || ""
                                font.pixelSize: 18
                            }
                            Label {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                anchors.bottomMargin: 7
                                horizontalAlignment: heading.modelData.right ? Text.AlignRight : Text.AlignLeft
                                text: heading.modelData.title
                                font.pixelSize: 12
                                opacity: 0.8
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }
            Rectangle {
                width: parent.width
                height: 1
                color: Qt.rgba(table.tint.r, table.tint.g, table.tint.b, 0.12)
            }

            ListView {
                id: list
                width: parent.width
                height: parent.height - headings.height - 1
                clip: true
                focus: true
                activeFocusOnTab: true
                model: table.model
                reuseItems: true
                boundsMovement: Flickable.FollowBoundsBehavior
                ScrollBar.vertical: vbar

                Keys.onUpPressed: table.step(-1)
                Keys.onDownPressed: table.step(1)
                Keys.onPressed: event => {
                    const row = table.selectedRow()
                    const page = Math.max(1, Math.floor(height / table.rowHeight) - 1)
                    if (event.key === Qt.Key_PageDown)
                        table.step(page)
                    else if (event.key === Qt.Key_PageUp)
                        table.step(-page)
                    else if (event.key === Qt.Key_Home)
                        table.step(-table.model.count)
                    else if (event.key === Qt.Key_End)
                        table.step(table.model.count)
                    else if (!row)
                        return
                    else if (event.key === Qt.Key_Right && row.expandable)
                        table.expandRequested(row, true)
                    else if (event.key === Qt.Key_Left && row.expandable)
                        table.expandRequested(row, false)
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                        table.activated(row)
                    else if (event.key === Qt.Key_Delete)
                        table.deleteRequested(row, (event.modifiers & Qt.ShiftModifier) !== 0)
                    else if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
                        const item = list.itemAtIndex(table.model.indexOf(table.selectedKey))
                        if (item)
                            table.menuRequested(row, item, 60, item.height)
                    } else
                        return
                    event.accepted = true
                }

                delegate: Item {
                    id: line
                    required property var row
                    readonly property bool heading: row.type === "section"
                    readonly property bool selected: table.selectedKey === row.key
                    readonly property int indent: (row.depth || 0) * 22
                    width: table.totalWidth
                    height: heading ? 42 : table.rowHeight

                    Label {
                        visible: line.heading
                        x: 12
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 8
                        text: line.heading ? qsTr("%1 (%2)").arg(line.row.name).arg(line.row.count) : ""
                        font.pixelSize: 16
                    }

                    HoverHandler { id: hover }
                    TapHandler {
                        enabled: !line.heading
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
                        visible: !line.heading
                        anchors.fill: parent
                        Repeater {
                            model: table.shown
                            Item {
                                id: cell
                                required property var modelData
                                required property int index
                                readonly property real heat: modelData.heat ? Math.max(0, Math.min(1, modelData.heat(line.row))) : 0
                                width: table.widthOf(modelData)
                                height: line.height
                                clip: true

                                Rectangle {
                                    anchors.fill: parent
                                    anchors.rightMargin: 1
                                    visible: cell.heat > 0.01
                                    color: Qt.rgba(table.accent.r, table.accent.g, table.accent.b, 0.5 * cell.heat)
                                }
                                // The first column: open or close, the icon, the name.
                                Item {
                                    visible: cell.index === 0
                                    anchors.fill: parent
                                    Item {
                                        x: 4 + line.indent
                                        width: 24
                                        height: parent.height
                                        visible: line.row.expandable === true
                                        Icon {
                                            anchors.centerIn: parent
                                            size: 12
                                            path: line.row.expanded ? TmIcons.chevronDown : TmIcons.chevronRight
                                            color: table.tint
                                            opacity: 0.8
                                            mirrorable: true
                                        }
                                        TapHandler { onTapped: table.toggleRequested(line.row) }
                                    }
                                    Image {
                                        id: appIcon
                                        x: 30 + line.indent
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 18
                                        height: 18
                                        sourceSize: Qt.size(36, 36)
                                        source: cell.index === 0 && line.row.icon ? "image://icon/" + line.row.icon : ""
                                        // An icon the theme names but has nothing for comes back empty.
                                        visible: status === Image.Ready && implicitWidth > 0
                                    }
                                    Icon {
                                        x: 30 + line.indent
                                        anchors.verticalCenter: parent.verticalCenter
                                        readonly property string fallback: cell.index === 0 ? table.iconFor(line.row) : ""
                                        visible: !appIcon.visible && fallback !== ""
                                        size: 16
                                        path: fallback
                                        color: theme.accent
                                    }
                                    Label {
                                        x: (!table.icons ? 10 : appIcon.visible || table.iconFor(line.row) !== "" ? 56 : 30) + line.indent
                                        width: parent.width - x - 8
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: line.row.count > 1 && line.row.type === "group" ? qsTr("%1 (%2)").arg(line.row.name).arg(line.row.count) : (line.row.name || "")
                                        font.pixelSize: 13
                                        opacity: line.row.efficient ? 0.6 : 1
                                        elide: Text.ElideRight
                                    }
                                }
                                RowLayout {
                                    visible: cell.index !== 0
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 6
                                    Label {
                                        Layout.fillWidth: true
                                        horizontalAlignment: cell.modelData.right ? Text.AlignRight : Text.AlignLeft
                                        text: cell.index === 0 ? "" : String(line.row[cell.modelData.text || cell.modelData.key] ?? "")
                                        font.pixelSize: 13
                                        opacity: line.row.efficient ? 0.6 : cell.modelData.key === "status" ? 0.85 : 1
                                        elide: Text.ElideRight
                                    }
                                    // Efficiency mode's leaf and a suspended process's pause, as Windows marks them.
                                    Icon {
                                        visible: cell.modelData.key === "status" && (line.row.efficient === true || line.row.suspended === true)
                                        path: line.row.suspended ? TmIcons.pause : TmIcons.leaf
                                        color: line.row.suspended ? table.tint : (theme.color("green") || theme.accent)
                                        size: 15
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: !line.heading && (line.selected || hover.hovered)
                        anchors.fill: parent
                        color: line.selected ? Qt.rgba(table.accent.r, table.accent.g, table.accent.b, list.activeFocus ? 0.22 : 0.14)
                                             : Qt.rgba(table.tint.r, table.tint.g, table.tint.b, 0.05)
                    }
                }

                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 40
                    visible: list.count === 0
                    text: table.emptyText
                    opacity: 0.6
                }
            }
        }
    }
}
