import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// Startup apps, as Windows 11 lists them: what starts when you sign in, who
// publishes it and whether it is enabled; Enable and Disable change it where
// it is written (Hyprland's autostart, the autostart folder). Your systemd
// services are listed, but are changed on Services.
Item {
    id: page
    property var target: ({})
    property int tick: 0
    Connections { target: startup.model; function onDataChanged() { page.tick++ } function onCountChanged() { page.tick++ } }
    readonly property var selected: { page.tick; return table.selectedKey !== "" ? table.selectedRow() : null }

    function takeFocus() { table.takeFocus() }
    onVisibleChanged: if (visible) { startup.refresh(); takeFocus() }
    function set(row, on) {
        if (row && row.canToggle && !startup.setEnabled(row.key, on))
            win.showError(qsTr("%1 couldn't be changed: its file changed or can't be written.").arg(row.name))
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        TmPageHeader {
            Layout.fillWidth: true
            title: qsTr("Startup apps")
            actions: [
                { text: qsTr("Run new task"), icon: TmIcons.run, run: () => win.runNewTask() },
                { text: qsTr("Enable"), icon: TmIcons.enable, gap: true,
                  enabled: page.selected !== null && page.selected.canToggle === true && page.selected.enabled !== true,
                  run: () => page.set(page.selected, true) },
                { text: qsTr("Disable"), icon: TmIcons.disable,
                  enabled: page.selected !== null && page.selected.canToggle === true && page.selected.enabled === true,
                  run: () => page.set(page.selected, false) },
                { text: qsTr("Properties"), icon: TmIcons.properties, enabled: page.selected !== null,
                  run: () => startup.properties(page.selected.key) }
            ]
            more: [
                { text: qsTr("Open file location"), enabled: page.selected !== null, run: () => startup.openLocation(page.selected.key) },
                { text: qsTr("Startup apps in Settings"), run: () => win.openSettings("apps/startup") }
            ]
        }

        // Last BIOS time, under the commands at the end, as Windows has it.
        Label {
            Layout.alignment: Qt.AlignRight
            Layout.rightMargin: 24
            Layout.topMargin: 10
            Layout.bottomMargin: 6
            visible: startup.biosSeconds >= 0
            text: qsTr("Last BIOS time:  %1 seconds").arg(Number(startup.biosSeconds).toLocaleString(Qt.locale(), "f", 1))
            font.pixelSize: 13
            opacity: 0.85
        }

        TmTable {
            id: table
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 6
            model: startup.model
            name: "startup"
            sortKey: startup.sortKey
            sortDescending: startup.sortDescending
            emptyText: qsTr("Nothing starts when you sign in.")
            iconFor: row => TmIcons.app
            onSelectedKeyChanged: page.tick++
            columns: [
                { key: "name", title: qsTr("Name"), fill: 1, least: 220, fixed: true },
                { key: "publisher", title: qsTr("Publisher"), width: 130 },
                { key: "status", title: qsTr("Status"), width: 100 },
                { key: "startupType", title: qsTr("Startup type"), width: 150 },
                { key: "runningNow", title: qsTr("Running now"), width: 110, hidden: true },
                { key: "description", title: qsTr("Description"), width: 220, hidden: true },
                { key: "command", title: qsTr("Command line"), width: 300, hidden: true }
            ]
            onSortRequested: key => {
                if (startup.sortKey === key) {
                    startup.sortDescending = !startup.sortDescending
                } else {
                    startup.sortKey = key
                    startup.sortDescending = false
                }
            }
            onActivated: row => startup.properties(row.key)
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
            text: page.target.enabled ? qsTr("Disable") : qsTr("Enable")
            allowed: page.target.canToggle === true
            onTriggered: page.set(page.target, !page.target.enabled)
        }
        MenuSeparator {}
        FeMenuItem {
            text: qsTr("Open file location")
            onTriggered: startup.openLocation(page.target.key)
        }
        FeMenuItem {
            text: qsTr("Search online")
            onTriggered: win.searchOnline(page.target.name)
        }
        FeMenuItem {
            text: qsTr("Properties")
            onTriggered: startup.properties(page.target.key)
        }
    }
}
