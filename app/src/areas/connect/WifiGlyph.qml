import QtQuick
import "ConnectIcons.js" as ConnectIcons

// Windows' Wi-Fi fan: a dot and three arcs, lit up to the signal's bars
// (0 to 4) and the rest faint; a small lock on a secured network.
Item {
    id: glyph
    property int bars: 4
    property bool secured: false
    property color color: theme.accent
    property real size: 24
    property real lineWidth: 1.8

    implicitWidth: size
    implicitHeight: size

    readonly property var arcs: [
        "M12 20h.01",
        "M8.5 16.5a5 5 0 0 1 7 0",
        "M5.5 13a9.5 9.5 0 0 1 13 0",
        "M2.5 9.5a14 14 0 0 1 19 0"
    ]

    Repeater {
        model: glyph.arcs
        Icon {
            required property string modelData
            required property int index
            anchors.fill: parent
            size: glyph.size
            path: modelData
            color: glyph.color
            // The dot is drawn thicker so it reads as a dot.
            lineWidth: index === 0 ? glyph.lineWidth * 1.6 : glyph.lineWidth
            opacity: index < glyph.bars ? 1 : 0.25
        }
    }
    Rectangle {
        visible: glyph.secured
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: glyph.size * 0.42
        height: width
        radius: width / 2
        color: theme.card
        Icon {
            anchors.centerIn: parent
            size: parent.width * 0.8
            path: ConnectIcons.lock
            color: glyph.color
            lineWidth: 2.2
        }
    }
}
