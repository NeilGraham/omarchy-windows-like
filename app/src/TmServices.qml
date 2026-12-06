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

    Timer {
        interval: 5000
        repeat: true
        triggeredOnStart: true
        running: page.visible
        onTriggered: services.refresh()
    }

    function act(row, verb) {
        if (row)
            services.act(row.unit, row.scope, verb)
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
                text: qsTr("Services")
                font.pixelSize: 20
                font.bold: true
                elide: Text.ElideRight
            }
            TmCommand {
                text: qsTr("Start")
                iconPath: TmIcons.start
                enabled: table.selectedKey !== ""
                onClicked: page.act(table.selectedRow(), "start")
            }
            TmCommand {
                text: qsTr("Stop")
                iconPath: TmIcons.stop
                enabled: table.selectedKey !== ""
                onClicked: page.act(table.selectedRow(), "stop")
            }
            TmCommand {
                text: qsTr("Restart")
                iconPath: TmIcons.restart
                enabled: table.selectedKey !== ""
                onClicked: page.act(table.selectedRow(), "restart")
            }
        }

        TmTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: services.model
            name: "services"
            sortKey: services.sortKey
            sortDescending: services.sortDescending
            columns: [
                { key: "name", title: qsTr("Name"), fill: 2, fixed: true },
                { key: "description", title: qsTr("Description"), fill: 3 },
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
                menu.popup(item, x, y)
            }
        }
    }

    Menu {
        id: menu
        MenuItem {
            enabled: page.target.running !== true
            text: qsTr("Start")
            onTriggered: page.act(page.target, "start")
        }
        MenuItem {
            enabled: page.target.running === true
            text: qsTr("Stop")
            onTriggered: page.act(page.target, "stop")
        }
        MenuItem {
            text: qsTr("Restart")
            onTriggered: page.act(page.target, "restart")
        }
    }
}
