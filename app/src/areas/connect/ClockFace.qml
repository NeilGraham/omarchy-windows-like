import QtQuick

// A clock face in the theme's colors, its hands at `time`.
Item {
    id: face
    property date time: new Date()
    readonly property color accent: theme.accent
    readonly property color fg: theme.foreground
    implicitWidth: 88
    implicitHeight: 88

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: Qt.rgba(face.accent.r, face.accent.g, face.accent.b, 0.14)
        border.color: face.accent
        border.width: Math.max(2, width * 0.035)
    }
    Repeater {
        model: 12
        Item {
            required property int index
            anchors.fill: parent
            rotation: index * 30
            Rectangle {
                x: (parent.width - width) / 2
                y: parent.height * 0.08
                width: index % 3 === 0 ? 3 : 2
                height: parent.height * (index % 3 === 0 ? 0.1 : 0.06)
                radius: width / 2
                color: face.fg
                opacity: index % 3 === 0 ? 0.8 : 0.4
            }
        }
    }
    // Hour, minute: each a bar from the middle, turned to its place.
    Repeater {
        model: [
            { angle: (face.time.getHours() % 12 + face.time.getMinutes() / 60) * 30, length: 0.26, width: 4, color: face.fg },
            { angle: (face.time.getMinutes() + face.time.getSeconds() / 60) * 6, length: 0.36, width: 3, color: face.accent }
        ]
        Item {
            required property var modelData
            anchors.fill: parent
            rotation: modelData.angle
            Rectangle {
                width: modelData.width
                height: face.height * modelData.length
                radius: width / 2
                x: (face.width - width) / 2
                y: face.height / 2 - height + width / 2
                color: modelData.color
            }
        }
    }
    Rectangle {
        anchors.centerIn: parent
        width: 8
        height: 8
        radius: 4
        color: face.accent
    }
}
