import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// Setting up Windows: what shows while the first Windows program waits for
// the runtime and Proton to download and the Windows system to be made. A
// line on what is happening, a bar that keeps moving, and nothing to do: it
// closes by itself when Windows is ready. A failure stays, with its log.
// Closing the window stops nothing.
ApplicationWindow {
    id: win
    width: 460
    height: column.implicitHeight + 56
    minimumWidth: 360
    minimumHeight: column.implicitHeight + 56
    maximumHeight: minimumHeight
    visible: true
    title: qsTr("Setting up Windows")
    color: theme.window

    Material.theme: theme.dark ? Material.Dark : Material.Light
    Material.accent: theme.accent
    Material.background: theme.card
    Material.foreground: theme.foreground
    Material.roundedScale: theme.radius

    Connections {
        target: setup
        function onFinishedChanged() { if (setup.finished) win.close() }
    }
    Component.onCompleted: if (setup.finished) Qt.callLater(win.close)

    Shortcut { sequence: "Esc"; onActivated: win.close() }

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true

        ColumnLayout {
            id: column
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: 28
            spacing: 14

            RowLayout {
                Layout.fillWidth: true
                spacing: 14
                Icon {
                    path: setup.failed ? Icons.info : Icons.compatibility
                    color: setup.failed ? theme.danger : theme.accent
                    size: 28
                }
                Label {
                    Layout.fillWidth: true
                    text: setup.failed ? qsTr("Windows couldn't be set up") : win.title
                    font.pixelSize: 20
                    font.bold: true
                    wrapMode: Text.WordWrap
                }
            }
            Label {
                Layout.fillWidth: true
                text: setup.text !== "" ? setup.text : qsTr("Getting ready…")
                wrapMode: Text.WordWrap
            }
            Label {
                Layout.fillWidth: true
                visible: setup.detail !== ""
                text: setup.detail
                font.pixelSize: 12
                opacity: 0.65
                wrapMode: Text.WrapAnywhere
            }
            ProgressBar {
                Layout.fillWidth: true
                visible: !setup.failed
                indeterminate: true
                Accessible.name: win.title
            }
            Label {
                Layout.fillWidth: true
                visible: !setup.failed
                text: qsTr("This happens once. You can close this window; it carries on.")
                font.pixelSize: 12
                opacity: 0.65
                wrapMode: Text.WordWrap
            }
            RowLayout {
                Layout.fillWidth: true
                visible: setup.failed
                spacing: 8
                Item { Layout.fillWidth: true }
                Button {
                    visible: setup.log !== ""
                    text: qsTr("Open log")
                    highlighted: true
                    Material.roundedScale: theme.radius
                    onClicked: setup.openLog()
                }
                Button {
                    text: qsTr("Close")
                    flat: true
                    Material.roundedScale: theme.radius
                    onClicked: win.close()
                }
            }
        }
    }
}
