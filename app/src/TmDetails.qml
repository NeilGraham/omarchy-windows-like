import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Details: every process on its own line, with its number, whose it is and
// the command it was started with.
Item {
    id: page
    property var target: ({})

    function reveal(pid) {
        table.reveal("d:" + pid)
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
                text: qsTr("Details")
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
                enabled: table.selectedKey !== ""
                onClicked: win.endTask(table.selectedRow(), false)
            }
        }

        TmTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: processes.details
            name: "details"
            sortKey: processes.detailsSortKey
            sortDescending: processes.detailsSortDescending
            columns: [
                { key: "name", title: qsTr("Name"), fill: 3, fixed: true },
                { key: "pid", title: qsTr("PID"), width: 76, right: true },
                { key: "ppid", title: qsTr("Parent PID"), width: 88, right: true, hidden: true },
                { key: "status", title: qsTr("Status"), width: 92 },
                { key: "user", title: qsTr("User name"), width: 96 },
                { key: "cpu", text: "cpuText", title: qsTr("CPU"), width: 64, right: true },
                { key: "memory", text: "memoryText", title: qsTr("Memory"), width: 104, right: true },
                { key: "disk", text: "diskText", title: qsTr("Disk"), width: 96, right: true, hidden: true },
                { key: "threads", title: qsTr("Threads"), width: 72, right: true },
                { key: "command", title: qsTr("Command line"), fill: 4 }
            ]
            onSortRequested: key => {
                if (processes.detailsSortKey === key) {
                    processes.detailsSortDescending = !processes.detailsSortDescending
                } else {
                    processes.detailsSortKey = key
                    processes.detailsSortDescending = ["cpu", "memory", "disk", "threads"].includes(key)
                }
            }
            onDeleteRequested: row => win.endTask(row, false)
            onMenuRequested: (row, item, x, y) => {
                page.target = row
                menu.popup(item, x, y)
            }
        }
    }

    Menu {
        id: menu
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
            text: qsTr("Open file location")
            onTriggered: processes.openLocation(page.target.pid)
        }
    }
}
