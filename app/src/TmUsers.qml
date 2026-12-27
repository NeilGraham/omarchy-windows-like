import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Users, as Windows lists them: each person with an account who has anything
// running, what all of it uses, and opened, their processes.
Item {
    id: page
    property var target: ({})
    property int tick: 0
    Connections { target: processes; function onSampled() { page.tick++ } }
    readonly property var selected: { page.tick; return table.selectedKey !== "" ? table.selectedRow() : null }

    function heat(value, full) { return full > 0 ? Math.sqrt(Math.max(0, value) / full) : 0 }
    function percentOf(value) { return Math.max(0, Math.round(value)) + "%" }
    function takeFocus() { table.takeFocus() }
    onVisibleChanged: if (visible) takeFocus()

    function sortBy(key) {
        if (processes.usersSortKey === key) {
            processes.usersSortDescending = !processes.usersSortDescending
        } else {
            processes.usersSortKey = key
            processes.usersSortDescending = ["cpu", "memory", "disk", "network"].includes(key)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        TmPageHeader {
            Layout.fillWidth: true
            title: qsTr("Users")
            actions: [
                { text: qsTr("Run new task"), icon: TmIcons.run, run: () => win.runNewTask() },
                { text: qsTr("Sign out"), icon: TmIcons.signOut, gap: true,
                  enabled: page.selected !== null && page.selected.type === "group" && page.selected.own === true,
                  run: () => win.signOut() },
                { text: qsTr("End task"), icon: TmIcons.end,
                  enabled: page.selected !== null && page.selected.type === "process", run: () => win.endTask(page.selected, false) }
            ]
            more: [
                { text: qsTr("Manage user accounts"), run: () => win.openSettings("accounts") }
            ]
        }

        TmTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 6
            model: processes.users
            name: "users"
            sortKey: processes.usersSortKey
            sortDescending: processes.usersSortDescending
            iconFor: row => row.type === "group" ? TmIcons.user : TmIcons.background
            totals: ({
                cpu: page.percentOf(perf.cpuPercent),
                memory: page.percentOf(perf.memoryPercent),
                disk: page.percentOf(perf.diskPercent),
                network: perf.networkPercent >= 0 ? page.percentOf(perf.networkPercent) : ""
            })
            columns: [
                { key: "name", title: qsTr("User"), fill: 1, least: 220, fixed: true },
                { key: "status", title: qsTr("Status"), width: 120 },
                { key: "pid", title: qsTr("PID"), width: 72, right: true, hidden: true },
                { key: "cpu", text: "cpuText", title: qsTr("CPU"), width: 76, right: true, figure: true, heat: row => page.heat(row.cpu, 50) },
                { key: "memory", text: "memoryText", title: qsTr("Memory"), width: 100, right: true, figure: true,
                  heat: row => page.heat(row.memory, processes.memoryTotal * 0.25) },
                { key: "disk", text: "diskText", title: qsTr("Disk"), width: 86, right: true, figure: true,
                  heat: row => page.heat(row.disk, 100 * 1024 * 1024) },
                { key: "network", text: "networkText", title: qsTr("Network"), width: 90, right: true, figure: true,
                  tip: qsTr("What your processes' TCP connections sent and received. Linux counts no other traffic by process."),
                  heat: row => page.heat(row.network, 12.5 * 1024 * 1024) }
            ]
            onSortRequested: key => page.sortBy(key)
            onMenuRequested: (row, item, x, y) => {
                page.target = row
                (row.type === "group" ? userMenu : processMenu).openAt(item, x, y)
            }
            onActivated: row => { if (row.expandable) processes.toggle(row.key) }
            onToggleRequested: row => processes.toggle(row.key)
            onExpandRequested: (row, open) => processes.setExpanded(row.key, open)
            onDeleteRequested: (row, force) => { if (row.type === "process") win.endTask(row, force) }
        }
    }

    FeMenu {
        id: userMenu
        plain: true
        FeMenuItem {
            text: page.target.expanded ? qsTr("Collapse") : qsTr("Expand")
            onTriggered: processes.toggle(page.target.key)
        }
        FeMenuItem {
            text: qsTr("Sign out")
            allowed: page.target.own === true
            onTriggered: win.signOut()
        }
        MenuSeparator {}
        FeMenuItem {
            text: qsTr("Manage user accounts")
            onTriggered: win.openSettings("accounts")
        }
    }
    FeMenu {
        id: processMenu
        plain: true
        FeMenuItem {
            text: qsTr("End task")
            onTriggered: win.endTask(page.target, false)
        }
        FeMenuItem {
            text: qsTr("End task now")
            onTriggered: win.endTask(page.target, true)
        }
        MenuSeparator {}
        FeMenuItem {
            text: qsTr("Go to details")
            onTriggered: win.showDetails(page.target.pid)
        }
        FeMenuItem {
            text: qsTr("Open file location")
            onTriggered: processes.openLocation(page.target.pid)
        }
    }
}
