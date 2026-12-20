import QtQuick
import QtQuick.Controls
import QtQuick.Effects

// A person's picture in a circle, or their initials on the accent when
// there is no picture (~/.face), as Windows draws an account.
Item {
    id: avatar
    property string source: ""
    property string name: ""
    property real size: 48

    readonly property color accent: theme.accent

    implicitWidth: size
    implicitHeight: size

    readonly property string initials: {
        const words = name.trim().split(/\s+/).filter(w => w !== "")
        if (words.length === 0)
            return "?"
        return (words[0][0] + (words.length > 1 ? words[words.length - 1][0] : "")).toUpperCase()
    }

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: Qt.rgba(avatar.accent.r, avatar.accent.g, avatar.accent.b, 0.25)
        border.color: Qt.rgba(avatar.accent.r, avatar.accent.g, avatar.accent.b, 0.6)
        visible: picture.status !== Image.Ready
        Label {
            anchors.centerIn: parent
            text: avatar.initials
            color: theme.accent
            font.pixelSize: avatar.size * 0.36
            font.weight: Font.DemiBold
        }
    }

    Image {
        id: picture
        anchors.fill: parent
        source: avatar.source
        sourceSize: Qt.size(avatar.size * 2, avatar.size * 2)
        fillMode: Image.PreserveAspectCrop
        visible: false
        asynchronous: true
    }
    Rectangle {
        id: mask
        anchors.fill: parent
        radius: width / 2
        visible: false
        layer.enabled: true
    }
    MultiEffect {
        anchors.fill: parent
        source: picture
        visible: picture.status === Image.Ready
        maskEnabled: true
        maskSource: mask
    }
}
