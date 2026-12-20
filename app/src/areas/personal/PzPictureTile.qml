import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// A picture to pick, as Windows shows themes and backgrounds: the picture
// with rounded corners, a ring in the accent round the one in use, its name
// under it, and a spinner over it while it is being applied. A theme's tile
// can show a small window in the theme's own colors in its corner, like
// Windows' theme previews.
ItemDelegate {
    id: tile
    property string source: ""
    property string title: ""
    property bool selected: false
    property bool busy: false
    // A clip (a video background): no still to show, a play mark instead.
    property bool video: false
    // A small window in the corner, in the theme's colors ("" for none).
    property string windowColor: ""
    property string windowAccent: ""
    // A color beside the name: a theme's accent.
    property string swatch: ""
    property real aspect: 9 / 16
    property bool showTitle: true

    readonly property color accent: theme.accent
    readonly property color fg: theme.foreground

    padding: 0
    hoverEnabled: true
    implicitWidth: 160
    implicitHeight: frame.height + (showTitle ? 30 : 0)
    Accessible.name: title
    ToolTip.visible: hovered && !showTitle && title !== ""
    ToolTip.text: title
    ToolTip.delay: 500

    background: null
    contentItem: Item {
        Rectangle {
            id: frame
            width: parent.width
            height: Math.round(width * tile.aspect)
            radius: Math.min(8, theme.radius + 4)
            color: Qt.darker(theme.card, 1.15)
            border.width: tile.selected ? 3 : 1
            border.color: tile.selected ? tile.accent
                        : tile.hovered ? Qt.rgba(tile.fg.r, tile.fg.g, tile.fg.b, 0.45)
                        : Qt.rgba(tile.fg.r, tile.fg.g, tile.fg.b, 0.12)

            Item {
                anchors.fill: parent
                anchors.margins: tile.selected ? 4 : 2
                clip: true
                Image {
                    id: picture
                    anchors.fill: parent
                    visible: !tile.video && tile.source !== ""
                    source: visible ? "file://" + tile.source : ""
                    sourceSize.width: 400
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 150 } }
                }
                Icon {
                    anchors.centerIn: parent
                    visible: tile.video || tile.source === "" || picture.status === Image.Error
                    path: tile.video ? PIcons.intro : PIcons.background
                    duo: tile.video ? PIcons.introDuo : PIcons.backgroundDuo
                    color: tile.fg
                    opacity: 0.5
                    size: Math.min(36, parent.height * 0.4)
                }
                // The theme's window, in its colors.
                Rectangle {
                    visible: tile.windowColor !== ""
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.rightMargin: parent.width * 0.08
                    anchors.bottomMargin: parent.height * 0.1
                    width: parent.width * 0.34
                    height: parent.height * 0.42
                    radius: 3
                    color: tile.windowColor !== "" ? tile.windowColor : "transparent"
                    border.color: Qt.rgba(1, 1, 1, 0.15)
                    Rectangle {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: parent.height * 0.18
                        width: parent.width * 0.42
                        height: Math.max(3, parent.height * 0.16)
                        radius: height / 2
                        color: tile.windowAccent !== "" ? tile.windowAccent : "transparent"
                    }
                }
            }
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                visible: tile.busy
                color: Qt.rgba(0, 0, 0, 0.45)
                BusyIndicator {
                    anchors.centerIn: parent
                    running: tile.busy
                    implicitWidth: 36
                    implicitHeight: 36
                }
            }
            // The one in use, ticked in the corner like Windows does.
            Rectangle {
                visible: tile.selected && !tile.busy
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 8
                width: 20
                height: 20
                radius: 10
                color: tile.accent
                Icon {
                    anchors.centerIn: parent
                    path: Icons.check
                    color: theme.accentForeground
                    size: 14
                    lineWidth: 2.2
                }
            }
        }
        RowLayout {
            id: label
            visible: tile.showTitle
            anchors.top: frame.bottom
            anchors.topMargin: 6
            width: parent.width
            spacing: 6
            // The theme's accent, beside its name.
            Rectangle {
                visible: tile.swatch !== ""
                implicitWidth: 10
                implicitHeight: 10
                radius: 5
                color: tile.swatch !== "" ? tile.swatch : "transparent"
                border.color: Qt.rgba(tile.fg.r, tile.fg.g, tile.fg.b, 0.3)
            }
            Label {
                Layout.fillWidth: true
                text: tile.title
                elide: Text.ElideRight
                font.pixelSize: 13
                opacity: tile.selected ? 1 : 0.8
                font.weight: tile.selected ? Font.DemiBold : Font.Normal
            }
        }
    }
}
