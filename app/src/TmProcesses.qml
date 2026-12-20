import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Processes, as Windows 11 lists them: Apps, Background processes and System
// processes, each app with what it started inside it; over each resource
// column what the whole computer uses, and each figure shaded by how much it is.
Item {
    id: page
    readonly property alias table: table
    // What the menu is about.
    property var target: ({})
    // The row picked, as it is now: looked at again each time the figures change.
    property int tick: 0
    Connections { target: processes; function onSampled() { page.tick++ } }
    readonly property var selected: { page.tick; return table.selectedKey !== "" ? table.selectedRow() : null }
    readonly property bool gpuKnown: processes.gpuKnown

    // How deep a figure is shaded: nothing much is nearly clear.
    function heat(value, full) {
        return full > 0 ? Math.sqrt(Math.max(0, value) / full) : 0
    }
    function percentOf(value) { return Math.max(0, Math.round(value)) + "%" }

    function sortBy(key) {
        if (processes.sortKey === key) {
            processes.sortDescending = !processes.sortDescending
        } else {
            processes.sortKey = key
            // The biggest first, words from A.
            processes.sortDescending = ["cpu", "memory", "disk", "network", "gpu", "pid"].includes(key)
        }
    }
    function showMenu(row, item, x, y) {
        target = row
        menu.popup(item, x, y)
    }
    function takeFocus() { table.takeFocus() }
    Component.onCompleted: takeFocus()
    onVisibleChanged: if (visible) takeFocus()

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        TmPageHeader {
            Layout.fillWidth: true
            title: qsTr("Processes")
            actions: [
                { text: qsTr("Run new task"), icon: TmIcons.run, run: () => win.runNewTask() },
                { text: qsTr("End task"), icon: TmIcons.end, gap: true, enabled: page.selected !== null, run: () => win.endTask(page.selected, false) },
                { text: qsTr("Efficiency mode"), icon: TmIcons.leaf, enabled: page.selected !== null && processes.canSetEfficiency(page.selected.pids),
                  run: () => win.toggleEfficiency(page.selected) },
                { text: qsTr("View"), items: [
                    { text: qsTr("Group by type"), checked: processes.groupByType, run: () => win.setGroupByType(!processes.groupByType) },
                    { text: qsTr("Expand all"), run: () => processes.setAllExpanded(true) },
                    { text: qsTr("Collapse all"), run: () => processes.setAllExpanded(false) }
                ] }
            ]
        }

        TmTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 6
            model: processes.grouped
            name: "processes"
            resourceValues: true
            sortKey: processes.sortKey
            sortDescending: processes.sortDescending
            emptyText: processes.filter !== "" ? qsTr("No processes match.") : qsTr("Nothing to show.")
            iconFor: row => row.type === "group" || row.type === "process" ? TmIcons.forSection(row.section) : ""
            totals: ({
                cpu: page.percentOf(perf.cpuPercent),
                memory: page.percentOf(perf.memoryPercent),
                disk: page.percentOf(perf.diskPercent),
                network: perf.networkPercent >= 0 ? page.percentOf(perf.networkPercent) : "",
                gpu: perf.gpuPercent >= 0 ? page.percentOf(perf.gpuPercent) : ""
            })
            columns: [
                { key: "name", title: qsTr("Name"), fill: 1, least: 220, fixed: true },
                { key: "typeText", title: qsTr("Type"), width: 130, hidden: true },
                { key: "status", title: qsTr("Status"), width: 130 },
                { key: "publisher", title: qsTr("Publisher"), width: 120, hidden: true },
                { key: "pid", title: qsTr("PID"), width: 72, right: true, hidden: true },
                { key: "processName", title: qsTr("Process name"), width: 140, hidden: true },
                { key: "command", title: qsTr("Command line"), width: 280, hidden: true },
                { key: "cpu", text: "cpuText", title: qsTr("CPU"), width: 76, right: true, figure: true, heat: row => page.heat(row.cpu, 50) },
                { key: "memory", text: "memoryText", title: qsTr("Memory"), width: 100, right: true, figure: true,
                  heat: row => page.heat(row.memory, processes.memoryTotal * 0.25) },
                { key: "disk", text: "diskText", title: qsTr("Disk"), width: 86, right: true, figure: true,
                  tip: qsTr("What it read and wrote: Linux tells this for your own processes only."),
                  heat: row => page.heat(row.disk, 100 * 1024 * 1024) },
                { key: "network", text: "networkText", title: qsTr("Network"), width: 90, right: true, figure: true,
                  tip: qsTr("What your processes' TCP connections sent and received. Linux counts no other traffic by process."),
                  heat: row => page.heat(row.network, 12.5 * 1024 * 1024) },
                { key: "gpu", text: "gpuText", title: qsTr("GPU"), width: 70, right: true, figure: true, unavailable: !page.gpuKnown,
                  hidden: !page.gpuKnown, heat: row => page.heat(row.gpu, 50) },
                { key: "gpuEngine", title: qsTr("GPU engine"), width: 130, unavailable: !page.gpuKnown, hidden: !page.gpuKnown }
            ]
            onSortRequested: key => page.sortBy(key)
            onMenuRequested: (row, item, x, y) => page.showMenu(row, item, x, y)
            onActivated: row => { if (row.expandable) processes.toggle(row.key); else if ((row.address || "") !== "") processes.focusWindow(row.address) }
            onToggleRequested: row => processes.toggle(row.key)
            onExpandRequested: (row, open) => processes.setExpanded(row.key, open)
            onDeleteRequested: (row, force) => win.endTask(row, force)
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
        MenuItem {
            text: qsTr("End process tree")
            onTriggered: win.endTree(page.target)
        }
        MenuItem {
            text: qsTr("Efficiency mode")
            checkable: true
            checked: page.target.efficient === true
            enabled: page.target.pids !== undefined && processes.canSetEfficiency(page.target.pids)
            onTriggered: {
                win.toggleEfficiency(page.target)
                checked = Qt.binding(() => page.target.efficient === true)
            }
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
        MenuItem {
            text: qsTr("Search online")
            onTriggered: win.searchOnline(page.target.processName || page.target.name)
        }
        MenuItem {
            text: qsTr("Properties")
            onTriggered: processes.properties(page.target.pid)
        }
    }
}
