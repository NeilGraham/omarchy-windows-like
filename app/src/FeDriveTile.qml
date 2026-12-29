import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// A drive in This PC, as Windows 11 draws it: its icon, its name, a bar of
// the space used (red once it is 90 % full) and "X free of Y".
ItemDelegate {
    id: tile
    required property var entry
    property bool chosen: false
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent
    readonly property color barColor: entry.nearlyFull ? theme.danger : theme.accent

    signal activated()
    signal middleClicked()
    signal menuRequested(real x, real y)
    signal propertiesRequested()

    width: 320
    height: 78
    padding: 10
    focusPolicy: Qt.StrongFocus
    Accessible.name: entry.title

    onDoubleClicked: activated()
    Keys.onPressed: event => {
        const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
        if (enter && (event.modifiers & Qt.AltModifier))
            propertiesRequested()
        else if (enter)
            activated()
        else if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier)))
            menuRequested(width / 2, height / 2)
        else
            return
        event.accepted = true
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.RightButton | Qt.MiddleButton
        onClicked: mouse => {
            if (mouse.button === Qt.MiddleButton) {
                tile.middleClicked()
                return
            }
            tile.forceActiveFocus()
            tile.menuRequested(mouse.x, mouse.y)
        }
    }

    background: Rectangle {
        radius: Math.min(6, theme.radius)
        color: tile.chosen || tile.activeFocus ? Qt.rgba(tile.accent.r, tile.accent.g, tile.accent.b, 0.18)
             : tile.hovered ? Qt.rgba(tile.tint.r, tile.tint.g, tile.tint.b, 0.06)
             : "transparent"
        border.width: tile.activeFocus ? 1 : 0
        border.color: theme.accent
    }

    contentItem: RowLayout {
        spacing: 12
        FeFileIcon {
            Layout.alignment: Qt.AlignVCenter
            drive: tile.entry
            isDir: false
            size: 44
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 4
            Label {
                Layout.fillWidth: true
                text: tile.entry.title
                font.pixelSize: 14
                elide: Text.ElideRight
            }
            Rectangle {
                Layout.fillWidth: true
                visible: tile.entry.hasUsage === true
                implicitHeight: 12
                radius: 2
                color: Qt.rgba(tile.tint.r, tile.tint.g, tile.tint.b, 0.12)
                border.width: 1
                border.color: Qt.rgba(tile.tint.r, tile.tint.g, tile.tint.b, 0.18)
                Rectangle {
                    x: 1
                    y: 1
                    radius: 1
                    height: parent.height - 2
                    width: (parent.width - 2) * (tile.entry.usedFraction || 0)
                    color: tile.barColor
                }
            }
            Label {
                Layout.fillWidth: true
                visible: text !== ""
                text: tile.entry.about ? tile.entry.about
                    : tile.entry.locked ? qsTr("Locked · %1").arg(tile.entry.sizeText)
                    : tile.entry.hasUsage ? qsTr("%1 free of %2").arg(tile.entry.freeText).arg(tile.entry.sizeText)
                    : !tile.entry.mounted ? qsTr("Not mounted · %1").arg(tile.entry.sizeText)
                    // The Windows system: what it takes up on the disk it's on.
                    : tile.entry.kind === "windows" ? tile.entry.sizeText
                    : tile.entry.kind === "phone" ? qsTr("Portable device")
                    : qsTr("Network share")
                font.pixelSize: 12
                opacity: 0.65
                elide: Text.ElideRight
            }
        }
    }
}
