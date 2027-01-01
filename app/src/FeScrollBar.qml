import QtQuick
import QtQuick.Controls

// The scroll bar of a folder: there whenever there is more than fits, beside
// the files rather than over them, and wide enough to take hold of.
ScrollBar {
    id: bar
    required property Flickable view
    readonly property bool upright: orientation === Qt.Vertical
    readonly property bool over: hovered || pressed
    policy: ScrollBar.AlwaysOn
    visible: view.visible && size < 0.999
    z: 11
    // A folder of thousands still has one to take hold of.
    minimumSize: Math.min(0.5, 36 / Math.max(1, upright ? height : width))
    padding: 3
    implicitWidth: 14
    implicitHeight: 14
    hoverEnabled: true
    contentItem: Item {
        Rectangle {
            // (From the middle out.)
            anchors.centerIn: parent
            width: bar.upright ? (bar.over ? 8 : 5) : parent.width
            height: bar.upright ? parent.height : (bar.over ? 8 : 5)
            radius: Math.min(width, height) / 2
            color: Qt.alpha(theme.foreground, bar.pressed ? 0.65 : bar.hovered ? 0.52 : 0.35)
            Behavior on width { enabled: bar.upright; NumberAnimation { duration: 90 } }
            Behavior on height { enabled: !bar.upright; NumberAnimation { duration: 90 } }
        }
    }
    background: Rectangle {
        radius: Math.min(width, height) / 2
        color: Qt.alpha(theme.foreground, bar.over ? 0.07 : 0)
    }
}
