import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "ConnectUtil.js" as Util

// Picks a time zone from timedatectl's list, with a search box, as Omarchy's
// own time zone menu does. `chosen(zone)` when one is picked.
Dialog {
    id: dialog
    property var zones: []
    property string current: ""
    signal chosen(string zone)

    function ask(current) {
        dialog.current = current
        search.text = ""
        if (zones.length === 0)
            sys.run(["timedatectl", "list-timezones"], (code, out) => {
                dialog.zones = out.split("\n").filter(z => z.trim() !== "")
            })
        open()
    }

    readonly property var shown: {
        const words = search.text.toLowerCase().replace(/_/g, " ").split(/\s+/).filter(w => w !== "")
        return zones.filter(z => {
            const name = z.toLowerCase().replace(/_/g, " ")
            return words.every(w => name.indexOf(w) >= 0)
        })
    }

    title: qsTr("Time zone")
    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    background: Rectangle {
        color: theme.card
        radius: Math.max(8, theme.radius)
        border.color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
    }
    width: Math.min(520, parent ? parent.width - 32 : 520)
    height: Math.min(560, parent ? parent.height - 32 : 560)
    // Opens on the zone it's in now.
    function showCurrent() {
        zoneList.positionViewAtIndex(Math.max(0, shown.indexOf(current)), ListView.Center)
    }
    onOpened: { search.forceActiveFocus(); showCurrent() }
    onZonesChanged: if (opened) Qt.callLater(showCurrent)

    ColumnLayout {
        anchors.fill: parent
        spacing: 8
        TextField {
            id: search
            Layout.fillWidth: true
            placeholderText: qsTr("Search for a city or region")
            onAccepted: if (dialog.shown.length > 0) { dialog.chosen(dialog.shown[0]); dialog.close() }
        }
        ListView {
            id: zoneList
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: dialog.shown
            ScrollBar.vertical: ScrollBar {}
            delegate: ItemDelegate {
                required property string modelData
                width: ListView.view.width
                highlighted: modelData === dialog.current
                text: Util.zoneCity(modelData) + "  ·  " + modelData.replace(/_/g, " ")
                onClicked: {
                    dialog.chosen(modelData)
                    dialog.close()
                }
            }
        }
    }
    footer: DialogButtonBox {
        Button {
            text: qsTr("Cancel")
            DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
        }
    }
}
