import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons

// One Bluetooth device as a tile at the top of Bluetooth & devices, as
// Windows 11 shows them: its picture, name and state, a button to connect or
// disconnect, and "…" for more. With `adding`, the "Add device" tile instead.
ItemDelegate {
    id: tile
    property var device: ({})
    property bool adding: false
    property bool busy: false
    signal connectClicked()
    signal disconnectClicked()
    signal removeClicked()

    readonly property var art: ConnectIcons.forDevice(device.icon)
    readonly property color tint: Material.foreground

    implicitWidth: 200
    implicitHeight: 206
    hoverEnabled: adding
    focusPolicy: adding ? Qt.StrongFocus : Qt.NoFocus
    padding: 12

    background: Rectangle {
        radius: theme.radius
        color: tile.adding && tile.hovered ? Qt.tint(theme.card, Qt.rgba(tile.tint.r, tile.tint.g, tile.tint.b, 0.05)) : theme.card
        border.width: tile.visualFocus ? 2 : 1
        border.color: tile.visualFocus ? theme.accent : Qt.rgba(tile.tint.r, tile.tint.g, tile.tint.b, 0.06)
    }

    contentItem: Item {
        ToolButton {
            visible: !tile.adding
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: -6
            implicitWidth: 32
            implicitHeight: 32
            Accessible.name: qsTr("More options")
            onClicked: menu.openAt(this, 0, height)
            contentItem: Item {
                Icon { anchors.centerIn: parent; path: Icons.more; color: Material.foreground; size: 18; lineWidth: 2.4 }
            }
            FeMenu {
                id: menu
                plain: true
                FeMenuItem {
                    text: tile.device.connected ? qsTr("Disconnect") : qsTr("Connect")
                    allowed: !tile.busy
                    onTriggered: tile.device.connected ? tile.disconnectClicked() : tile.connectClicked()
                }
                FeMenuItem {
                    text: qsTr("Remove device")
                    allowed: !tile.busy
                    onTriggered: tile.removeClicked()
                }
            }
        }

        ColumnLayout {
            anchors.fill: parent
            spacing: 4

            Item { Layout.fillHeight: true }
            Icon {
                Layout.alignment: Qt.AlignHCenter
                Layout.bottomMargin: 10
                path: tile.adding ? Icons.plus : tile.art.path
                duo: tile.adding ? "" : tile.art.duo
                color: tile.adding ? Material.foreground : theme.accent
                size: tile.adding ? 44 : 52
                lineWidth: tile.adding ? 1.4 : 1.5
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: tile.adding ? qsTr("Add device") : (tile.device.label || tile.device.name || tile.device.address || "")
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                visible: !tile.adding
                horizontalAlignment: Text.AlignHCenter
                text: {
                    const state = tile.busy ? qsTr("Working on it…")
                                : tile.device.connected ? qsTr("Connected") : qsTr("Not connected")
                    return tile.device.battery !== null && tile.device.battery !== undefined
                         ? qsTr("%1 · %2%").arg(state).arg(tile.device.battery) : state
                }
                opacity: 0.7
                font.pixelSize: 13
                elide: Text.ElideRight
            }
            Button {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 6
                visible: !tile.adding
                enabled: !tile.busy
                text: tile.device.connected ? qsTr("Disconnect") : qsTr("Connect")
                flat: false
                Material.roundedScale: theme.radius
                onClicked: tile.device.connected ? tile.disconnectClicked() : tile.connectClicked()
            }
            Item { Layout.fillHeight: true; visible: tile.adding }
        }
    }
}
