import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// A small picture of this PC's screen, as Windows shows it at the top of
// System and Personalization: a display drawn in the theme's colors with
// the current background in it (Omarchy's, ~/.local/state/omarchy/current/
// background), and a window or two over it when `windows` is on.
// Call reload() when the background may have changed.
Item {
    id: desk
    property bool windows: true
    property bool stand: true
    property string source: "file://" + sys.home + "/.local/state/omarchy/current/background"
    property int revision: 0
    function reload() { revision++ }

    readonly property color accent: theme.accent
    readonly property color fg: theme.foreground

    implicitWidth: 160
    implicitHeight: 110

    Rectangle {
        id: screenFrame
        width: parent.width
        height: desk.stand ? parent.height * 0.82 : parent.height
        radius: Math.min(8, theme.radius + 2)
        color: Qt.darker(theme.window, 1.3)
        border.color: Qt.rgba(desk.fg.r, desk.fg.g, desk.fg.b, 0.25)
        border.width: 1

        Item {
            id: glass
            anchors.fill: parent
            anchors.margins: 4
            clip: true
            Rectangle {
                anchors.fill: parent
                color: theme.window
                radius: Math.max(0, screenFrame.radius - 3)
            }
            Image {
                id: background
                anchors.fill: parent
                source: desk.source + "?" + desk.revision
                sourceSize.width: 480
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: false
            }
            // A taskbar, and a window in the theme, so it reads as a desktop.
            Rectangle {
                visible: desk.windows
                x: parent.width * 0.28
                y: parent.height * 0.2
                width: parent.width * 0.48
                height: parent.height * 0.5
                radius: Math.min(4, theme.radius)
                color: theme.card
                opacity: 0.94
                border.color: desk.accent
                border.width: 1
                Rectangle { x: 6; y: 6; width: parent.width * 0.4; height: 3; radius: 1.5; color: desk.fg; opacity: 0.6 }
                Rectangle { x: 6; y: 13; width: parent.width * 0.6; height: 3; radius: 1.5; color: desk.fg; opacity: 0.35 }
                Rectangle { anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: 6; width: parent.width * 0.22; height: 6; radius: 3; color: desk.accent }
            }
            Rectangle {
                visible: desk.windows
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.max(5, parent.height * 0.1)
                color: theme.window
                opacity: 0.92
                Row {
                    anchors.centerIn: parent
                    spacing: 3
                    Repeater {
                        model: 4
                        Rectangle {
                            required property int index
                            width: Math.max(3, glass.height * 0.06)
                            height: width
                            radius: 1
                            color: index === 0 ? desk.accent : desk.fg
                            opacity: index === 0 ? 1 : 0.5
                        }
                    }
                }
            }
        }
    }
    // The stand
    Rectangle {
        visible: desk.stand
        anchors.horizontalCenter: parent.horizontalCenter
        y: screenFrame.height
        width: parent.width * 0.08
        height: parent.height - screenFrame.height - 3
        color: Qt.rgba(desk.fg.r, desk.fg.g, desk.fg.b, 0.25)
    }
    Rectangle {
        visible: desk.stand
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        width: parent.width * 0.32
        height: 3
        radius: 1.5
        color: Qt.rgba(desk.fg.r, desk.fg.g, desk.fg.b, 0.35)
    }
}
