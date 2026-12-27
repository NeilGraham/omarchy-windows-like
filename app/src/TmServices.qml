import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Services: systemd's, the system's and your own, with Start, Stop and
// Restart. Asked for when the page is shown and every few seconds after.
Item {
    id: page
    property var target: ({})
    property int tick: 0
    readonly property var selected: { page.tick; return table.selectedKey !== "" ? table.selectedRow() : null }

    Timer {
        interval: 5000
        repeat: true
        triggeredOnStart: true
        running: page.visible && processes.interval > 0
        onTriggered: {
            services.refresh()
            page.tick++
        }
    }
    function act(row, verb) {
        if (row)
            services.act(row.unit, row.scope, verb)
    }
    function takeFocus() { table.takeFocus() }
    onVisibleChanged: if (visible) takeFocus()

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        TmPageHeader {
            Layout.fillWidth: true
            title: qsTr("Services")
            actions: [
                { text: qsTr("Run new task"), icon: TmIcons.run, run: () => win.runNewTask() },
                { text: qsTr("Start"), icon: TmIcons.start, gap: true, enabled: page.selected !== null && page.selected.running !== true,
                  run: () => page.act(page.selected, "start") },
                { text: qsTr("Stop"), icon: TmIcons.stop, enabled: page.selected !== null && page.selected.running === true,
                  run: () => page.act(page.selected, "stop") },
                { text: qsTr("Restart"), icon: TmIcons.restart, enabled: page.selected !== null, run: () => page.act(page.selected, "restart") }
            ]
        }

        TmTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 6
            icons: false
            model: services.model
            name: "services"
            sortKey: services.sortKey
            sortDescending: services.sortDescending
            emptyText: qsTr("No services match.")
            onSelectedKeyChanged: page.tick++
            columns: [
                { key: "name", title: qsTr("Name"), fill: 2, least: 200, fixed: true },
                { key: "description", title: qsTr("Description"), fill: 3, least: 200 },
                { key: "status", title: qsTr("Status"), width: 100 },
                { key: "group", title: qsTr("Group"), width: 100 }
            ]
            onSortRequested: key => {
                if (services.sortKey === key) {
                    services.sortDescending = !services.sortDescending
                } else {
                    services.sortKey = key
                    services.sortDescending = false
                }
            }
            onMenuRequested: (row, item, x, y) => {
                page.target = row
                menu.openAt(item, x, y)
            }
        }
    }

    FeMenu {
        id: menu
        plain: true
        FeMenuItem {
            allowed: page.target.running !== true
            text: qsTr("Start")
            onTriggered: page.act(page.target, "start")
        }
        FeMenuItem {
            allowed: page.target.running === true
            text: qsTr("Stop")
            onTriggered: page.act(page.target, "stop")
        }
        FeMenuItem {
            text: qsTr("Restart")
            onTriggered: page.act(page.target, "restart")
        }
        MenuSeparator {}
        FeMenuItem {
            text: qsTr("Search online")
            onTriggered: win.searchOnline(page.target.name)
        }
    }
}
