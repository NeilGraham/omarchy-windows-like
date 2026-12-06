import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Processes, as Windows 11 lists them: Apps, Background processes and System
// processes, each app with what it started inside it; above each column what
// the whole computer uses, and each figure shaded by how much it is.
Item {
    id: page
    property string selectedKey: ""
    readonly property var model: processes.grouped
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent
    // What the menu is about.
    property var target: ({})

    // The columns: dragged wider or narrower by the line at a heading's end,
    // ticked on and off from a right-click on the headings (TmColumns).
    readonly property var columnList: [
        { key: "name", title: qsTr("Name"), width: 160, fixed: true },
        { key: "status", title: qsTr("Status"), width: 110 },
        { key: "cpu", title: qsTr("CPU"), width: 92, right: true },
        { key: "memory", title: qsTr("Memory"), width: 116, right: true },
        { key: "disk", title: qsTr("Disk"), width: 100, right: true }
    ]
    readonly property TmColumns columnState: TmColumns {
        name: "processes"
        columns: page.columnList
        available: page.width - 12
    }
    function columnWidth(index) {
        const column = columnList[index]
        return columnState.isShown(column) ? columnState.widthOf(column) : 0
    }
    // Status makes way in a narrow window, unless it was asked for.
    readonly property int statusWidth: width >= 820 || columnState.shown.status === true || columnState.widths.status !== undefined ? columnWidth(1) : 0
    readonly property int cpuWidth: columnWidth(2)
    readonly property int memoryWidth: columnWidth(3)
    readonly property int diskWidth: columnWidth(4)
    // The name takes what the others leave, until it is given a width.
    readonly property int nameWidth: columnState.widths.name !== undefined ? columnState.widths.name
        : Math.max(160, width - statusWidth - cpuWidth - memoryWidth - diskWidth - 12)

    TmColumnMenu {
        id: columnMenu
        columns: page.columnState
    }

    function selectedRow() {
        const i = model.indexOf(selectedKey)
        return i >= 0 ? model.get(i) : null
    }

    function sortBy(key) {
        if (processes.sortKey === key) {
            processes.sortDescending = !processes.sortDescending
        } else {
            processes.sortKey = key
            // The biggest first, names from A.
            processes.sortDescending = key !== "name" && key !== "status"
        }
    }

    // The next row that can be selected, past the headings.
    function step(by) {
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

    // The keys go to the list from the start, and whenever the page is shown.
    function takeFocus() {
        list.forceActiveFocus()
    }
    Component.onCompleted: takeFocus()
    onVisibleChanged: if (visible) takeFocus()

    function showMenu(row, item, x, y) {
        target = row
        menu.popup(item, x, y)
    }

    // How deep a figure is shaded: nothing much is nearly clear.
    function heat(value, full) {
        return 0.05 + 0.5 * Math.min(1, Math.sqrt(Math.max(0, value) / full))
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            Layout.bottomMargin: 6
            spacing: 4
            Label {
                Layout.fillWidth: true
                text: qsTr("Processes")
                font.pixelSize: 20
                font.bold: true
                elide: Text.ElideRight
            }
            TmCommand {
                text: qsTr("Run new task")
                iconPath: TmIcons.run
                onClicked: win.runNewTask()
            }
            TmCommand {
                text: qsTr("End task")
                iconPath: TmIcons.end
                enabled: page.selectedKey !== ""
                onClicked: win.endTask(page.selectedRow(), false)
            }
        }

        // The headings: what the whole computer uses, over each column's name.
        Row {
            Layout.fillWidth: true
            height: 54
            clip: true
            Repeater {
                // The list itself never changes while a line is dragged: a
                // heading rebuilt under the pointer would drop the drag.
                model: page.columnList
                ItemDelegate {
                    id: heading
                    required property var modelData
                    readonly property string total: modelData.key === "cpu" ? Math.round(perf.cpuPercent) + "%"
                        : modelData.key === "memory" ? Math.round(perf.memoryPercent) + "%"
                        : modelData.key === "disk" ? Math.round(perf.diskPercent) + "%" : ""
                    readonly property bool figure: total !== ""
                    visible: width > 0
                    width: modelData.key === "name" ? page.nameWidth : modelData.key === "status" ? page.statusWidth
                        : modelData.key === "cpu" ? page.cpuWidth : modelData.key === "memory" ? page.memoryWidth : page.diskWidth
                    height: 54
                    padding: 0
                    verticalPadding: 0
                    focusPolicy: Qt.NoFocus
                    Accessible.name: modelData.title
                    onClicked: page.sortBy(modelData.key)
                    TapHandler {
                        acceptedButtons: Qt.RightButton
                        onTapped: columnMenu.popup()
                    }
                    MouseArea {
                        // TmColumnHandle, from the width the heading has now
                        // (the name's is worked out here).
                        id: grip
                        property real startX: 0
                        property real startWidth: 0
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.right: parent.right
                        width: 9
                        z: 2
                        hoverEnabled: true
                        preventStealing: true
                        cursorShape: Qt.SplitHCursor
                        onPressed: mouse => {
                            startX = mapToGlobal(mouse.x, 0).x
                            startWidth = heading.width
                        }
                        onPositionChanged: mouse => {
                            if (!pressed)
                                return
                            const moved = mapToGlobal(mouse.x, 0).x - startX
                            page.columnState.resize(heading.modelData.key, startWidth + (Qt.application.layoutDirection === Qt.RightToLeft ? -moved : moved))
                        }
                        onDoubleClicked: page.columnState.resetWidth(heading.modelData.key)
                        Rectangle {
                            anchors.right: parent.right
                            width: grip.containsMouse || grip.pressed ? 2 : 0
                            height: parent.height
                            color: theme.accent
                        }
                    }
                    contentItem: Item {
                        Icon {
                            visible: processes.sortKey === heading.modelData.key
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 1
                            size: 10
                            path: processes.sortDescending ? TmIcons.down : TmIcons.up
                            color: page.tint
                            opacity: 0.7
                        }
                        Label {
                            visible: heading.figure
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            y: 9
                            text: heading.total
                            font.pixelSize: 18
                        }
                        Label {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.leftMargin: 12
                            anchors.rightMargin: 10
                            anchors.bottomMargin: 6
                            horizontalAlignment: heading.figure ? Text.AlignRight : Text.AlignLeft
                            text: heading.modelData.title
                            font.pixelSize: 12
                            opacity: 0.8
                            elide: Text.ElideRight
                        }
                        Rectangle {
                            anchors.right: parent.right
                            width: 1
                            height: parent.height
                            color: Qt.rgba(page.tint.r, page.tint.g, page.tint.b, 0.08)
                        }
                    }
                }
            }
        }
        Rectangle {
            Layout.fillWidth: true
            height: 1
            color: Qt.rgba(page.tint.r, page.tint.g, page.tint.b, 0.12)
        }

        ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            focus: true
            activeFocusOnTab: true
            boundsBehavior: Flickable.StopAtBounds
            model: page.model
            ScrollBar.vertical: ScrollBar {}

            Keys.onUpPressed: page.step(-1)
            Keys.onDownPressed: page.step(1)
            Keys.onPressed: event => {
                const row = page.selectedRow()
                if (event.key === Qt.Key_PageDown)
                    page.step(Math.max(1, Math.floor(height / 32) - 1))
                else if (event.key === Qt.Key_PageUp)
                    page.step(-Math.max(1, Math.floor(height / 32) - 1))
                else if (event.key === Qt.Key_Home)
                    page.step(-model.count)
                else if (event.key === Qt.Key_End)
                    page.step(model.count)
                else if (!row)
                    return
                else if (event.key === Qt.Key_Right && row.expandable)
                    processes.setExpanded(row.key, true)
                else if (event.key === Qt.Key_Left && row.expandable)
                    processes.setExpanded(row.key, false)
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                    processes.toggle(row.key)
                else if (event.key === Qt.Key_Delete)
                    win.endTask(row, (event.modifiers & Qt.ShiftModifier) !== 0)
                else if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
                    const item = list.itemAtIndex(page.model.indexOf(page.selectedKey))
                    if (item)
                        page.showMenu(row, item, 60, item.height)
                } else
                    return
                event.accepted = true
            }

            delegate: Item {
                id: line
                required property var row
                readonly property bool heading: row.type === "section"
                readonly property bool selected: page.selectedKey === row.key
                readonly property int indent: row.type === "process" ? 24 : 0
                width: list.width
                height: heading ? 42 : 32

                Label {
                    visible: line.heading
                    x: 12
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    text: line.heading ? qsTr("%1 (%2)").arg(line.row.name).arg(line.row.count) : ""
                    font.pixelSize: 14
                    font.bold: true
                }

                Rectangle {
                    visible: !line.heading
                    anchors.fill: parent
                    color: line.selected ? Qt.rgba(page.accent.r, page.accent.g, page.accent.b, list.activeFocus ? 0.26 : 0.16)
                         : hover.hovered ? Qt.rgba(page.tint.r, page.tint.g, page.tint.b, 0.05) : "transparent"
                }
                HoverHandler { id: hover }
                TapHandler {
                    enabled: !line.heading
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onTapped: (point, button) => {
                        list.forceActiveFocus()
                        page.selectedKey = line.row.key
                        if (button === Qt.RightButton)
                            page.showMenu(line.row, line, point.position.x, point.position.y)
                    }
                    onDoubleTapped: if (line.row.expandable) processes.toggle(line.row.key)
                }

                Row {
                    visible: !line.heading
                    anchors.fill: parent
                    clip: true

                    Item {
                        width: page.nameWidth
                        height: parent.height
                        // Open or close a group.
                        Item {
                            x: 4 + line.indent
                            width: 24
                            height: parent.height
                            visible: line.row.expandable === true
                            Icon {
                                anchors.centerIn: parent
                                size: 12
                                path: line.row.expanded ? TmIcons.chevronDown : TmIcons.chevronRight
                                color: page.tint
                                opacity: 0.8
                            }
                            TapHandler { onTapped: processes.toggle(line.row.key) }
                        }
                        Image {
                            id: appIcon
                            x: 30 + line.indent
                            anchors.verticalCenter: parent.verticalCenter
                            width: 18
                            height: 18
                            sourceSize: Qt.size(36, 36)
                            source: line.row.icon ? "image://icon/" + line.row.icon : ""
                            visible: status === Image.Ready
                        }
                        Icon {
                            x: 30 + line.indent
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !appIcon.visible && !line.heading
                            size: 16
                            path: TmIcons.forSection(line.row.section)
                            color: theme.accent
                            opacity: line.row.type === "process" ? 0.6 : 1
                        }
                        Label {
                            x: 58 + line.indent
                            width: parent.width - x - 8
                            anchors.verticalCenter: parent.verticalCenter
                            text: line.heading ? "" : line.row.count > 1 ? qsTr("%1 (%2)").arg(line.row.name).arg(line.row.count) : line.row.name
                            font.pixelSize: 13
                            elide: Text.ElideRight
                        }
                    }
                    Label {
                        visible: page.statusWidth > 0
                        width: page.statusWidth
                        height: parent.height
                        leftPadding: 12
                        verticalAlignment: Text.AlignVCenter
                        text: line.row.suspended ? line.row.status : ""
                        font.pixelSize: 13
                        opacity: 0.8
                        elide: Text.ElideRight
                    }
                    Repeater {
                        model: line.heading ? [] : [
                            { width: page.cpuWidth, text: line.row.cpuText, heat: page.heat(line.row.cpu, 25) },
                            { width: page.memoryWidth, text: line.row.memoryText, heat: page.heat(line.row.memory, 4 * 1024 * 1024 * 1024) },
                            { width: page.diskWidth, text: line.row.diskText, heat: page.heat(line.row.disk, 50 * 1024 * 1024) }
                        ]
                        Rectangle {
                            required property var modelData
                            visible: modelData.width > 0
                            width: modelData.width
                            height: line.height
                            color: Qt.rgba(page.accent.r, page.accent.g, page.accent.b, modelData.heat)
                            border.width: 1
                            border.color: theme.window
                            Label {
                                anchors.fill: parent
                                anchors.rightMargin: 10
                                verticalAlignment: Text.AlignVCenter
                                horizontalAlignment: Text.AlignRight
                                text: parent.modelData.text
                                font.pixelSize: 13
                            }
                        }
                    }
                }
            }

            Label {
                anchors.centerIn: parent
                visible: list.count === 0
                text: processes.filter !== "" ? qsTr("No processes match.") : qsTr("Nothing to show.")
                opacity: 0.6
            }
        }
    }

    Menu {
        id: menu
        MenuItem {
            visible: page.target.expandable === true
            height: visible ? implicitHeight : 0
            text: page.target.expanded ? qsTr("Collapse") : qsTr("Expand")
            onTriggered: processes.toggle(page.target.key)
        }
        MenuItem {
            visible: (page.target.address || "") !== ""
            height: visible ? implicitHeight : 0
            text: qsTr("Switch to")
            onTriggered: processes.focusWindow(page.target.address)
        }
        MenuItem {
            text: qsTr("End task")
            onTriggered: win.endTask(page.target, false)
        }
        MenuItem {
            text: qsTr("End task now")
            onTriggered: win.endTask(page.target, true)
        }
        MenuSeparator {}
        MenuItem {
            text: qsTr("Go to details")
            onTriggered: win.showDetails(page.target.pid)
        }
        MenuItem {
            text: qsTr("Open file location")
            onTriggered: processes.openLocation(page.target.pid)
        }
    }
}
