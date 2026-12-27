import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Details: every process on its own line, with its number, whose it is, its
// priority and the command it was started with.
Item {
    id: page
    property var target: ({})
    property int tick: 0
    Connections { target: processes; function onSampled() { page.tick++ } }
    readonly property var selected: { page.tick; return table.selectedKey !== "" ? table.selectedRow() : null }
    readonly property bool gpuKnown: processes.gpuKnown

    function reveal(pid) {
        table.reveal("d:" + pid)
    }
    function takeFocus() { table.takeFocus() }
    onVisibleChanged: if (visible) takeFocus()

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        TmPageHeader {
            Layout.fillWidth: true
            title: qsTr("Details")
            actions: [
                { text: qsTr("Run new task"), icon: TmIcons.run, run: () => win.runNewTask() },
                { text: qsTr("End task"), icon: TmIcons.end, gap: true, enabled: page.selected !== null, run: () => win.endTask(page.selected, false) },
                { text: qsTr("Efficiency mode"), icon: TmIcons.leaf, enabled: page.selected !== null && processes.canSetEfficiency(page.selected.pids),
                  run: () => win.toggleEfficiency(page.selected) },
                { text: qsTr("Properties"), icon: TmIcons.properties, enabled: page.selected !== null && (page.selected.path || "") !== "",
                  run: () => processes.properties(page.selected.pid) }
            ]
        }

        TmTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 6
            icons: false
            model: processes.details
            name: "details"
            sortKey: processes.detailsSortKey
            sortDescending: processes.detailsSortDescending
            emptyText: processes.filter !== "" ? qsTr("No processes match.") : qsTr("Nothing to show.")
            columns: [
                { key: "name", title: qsTr("Name"), width: 200, fixed: true },
                { key: "pid", title: qsTr("PID"), width: 72, right: true },
                { key: "status", title: qsTr("Status"), width: 110 },
                { key: "user", title: qsTr("User name"), width: 100 },
                { key: "cpu", text: "cpuText", title: qsTr("CPU"), width: 64, right: true },
                { key: "memory", text: "memoryText", title: qsTr("Memory"), width: 100, right: true },
                { key: "description", title: qsTr("Description"), fill: 1, least: 180 },
                { key: "ppid", title: qsTr("Parent PID"), width: 88, right: true, hidden: true },
                { key: "nice", text: "priority", title: qsTr("Base priority"), width: 110, hidden: true },
                { key: "threads", title: qsTr("Threads"), width: 72, right: true, hidden: true },
                { key: "disk", text: "diskText", title: qsTr("Disk"), width: 90, right: true, hidden: true },
                { key: "network", text: "networkText", title: qsTr("Network"), width: 90, right: true, hidden: true },
                { key: "gpu", text: "gpuText", title: qsTr("GPU"), width: 64, right: true, hidden: true, unavailable: !page.gpuKnown },
                { key: "gpuEngine", title: qsTr("GPU engine"), width: 130, hidden: true, unavailable: !page.gpuKnown },
                { key: "gpuMemory", text: "gpuMemoryText", title: qsTr("Dedicated GPU memory"), width: 130, right: true, hidden: true, unavailable: !page.gpuKnown },
                { key: "publisher", title: qsTr("Publisher"), width: 110, hidden: true },
                { key: "package", title: qsTr("Package"), width: 130, hidden: true },
                { key: "path", title: qsTr("Image path name"), width: 260, hidden: true },
                { key: "command", title: qsTr("Command line"), width: 320, hidden: true }
            ]
            onSortRequested: key => {
                if (processes.detailsSortKey === key) {
                    processes.detailsSortDescending = !processes.detailsSortDescending
                } else {
                    processes.detailsSortKey = key
                    processes.detailsSortDescending = ["cpu", "memory", "disk", "network", "gpu", "gpuMemory", "threads"].includes(key)
                }
            }
            onDeleteRequested: (row, force) => win.endTask(row, force)
            onActivated: row => processes.properties(row.pid)
            onMenuRequested: (row, item, x, y) => {
                page.target = row
                menu.openAt(item, x, y)
            }
        }
    }

    FeMenu {
        id: menu
        FeMenuItem {
            text: qsTr("End task")
            onTriggered: win.endTask(page.target, false)
        }
        FeMenuItem {
            text: qsTr("End task now")
            onTriggered: win.endTask(page.target, true)
        }
        FeMenuItem {
            text: qsTr("End process tree")
            onTriggered: win.endTree(page.target)
        }
        MenuSeparator {}
        FeSubMenu {
            id: priorityMenu
            title: qsTr("Set priority")
            Instantiator {
                model: [
                    { nice: -10, text: qsTr("High") },
                    { nice: -5, text: qsTr("Above normal") },
                    { nice: 0, text: qsTr("Normal") },
                    { nice: 5, text: qsTr("Below normal") },
                    { nice: 19, text: qsTr("Low") }
                ]
                FeMenuItem {
                    required property var modelData
                    text: modelData.text
                    checkable: true
                    checked: page.target.priority === modelData.text
                    onTriggered: win.setPriority(page.target, modelData.nice)
                }
                onObjectAdded: (index, object) => priorityMenu.insertItem(index, object)
                onObjectRemoved: (index, object) => priorityMenu.removeItem(object)
            }
        }
        FeMenuItem {
            text: qsTr("Efficiency mode")
            checkable: true
            checked: page.target.efficient === true
            allowed: page.target.pids !== undefined && processes.canSetEfficiency(page.target.pids)
            onTriggered: {
                win.toggleEfficiency(page.target)
                checked = Qt.binding(() => page.target.efficient === true)
            }
        }
        MenuSeparator {}
        FeMenuItem {
            text: qsTr("Open file location")
            onTriggered: processes.openLocation(page.target.pid)
        }
        FeMenuItem {
            text: qsTr("Search online")
            onTriggered: win.searchOnline(page.target.processName || page.target.name)
        }
        FeMenuItem {
            text: qsTr("Properties")
            onTriggered: processes.properties(page.target.pid)
        }
    }
}
