import QtQuick

// The Recycle Bin, empty or with paper in it, as Windows draws it but in the
// theme's colors: a bin filled in the accent as folders are, with the
// recycling arrows on it.
Item {
    id: root
    property bool full: false
    property real size: 24
    readonly property color accent: theme.accent
    readonly property color ink: theme.foreground

    implicitWidth: size
    implicitHeight: size

    // The paper, behind the rim.
    Icon {
        anchors.centerIn: parent
        visible: root.full
        size: root.size
        path: "M6 7.2L5.4 4l3.2.7L10.6 2l3 1.9 3-1.1.6 2.6 1.6.4-.6 1.8z M8.6 4.7l1.6 2.3 M13.6 3.9l-.6 3.1 M17.2 5.4L15.4 7"
        color: root.ink
        fill: Qt.tint(theme.card, Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.55))
        lineWidth: 1.1
    }
    Icon {
        anchors.centerIn: parent
        size: root.size
        path: "M3.6 7.2h16.8 M5 7.4L6.5 20.3a1.4 1.4 0 0 0 1.4 1.2h8.2a1.4 1.4 0 0 0 1.4-1.2L19 7.4"
        color: theme.accent
        fill: Qt.tint(theme.card, Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.36))
    }
    Icon {
        anchors.centerIn: parent
        size: root.size
        path: "M8.9 14a3.2 3.2 0 0 1 5.6-1.7 M15.1 14.8a3.2 3.2 0 0 1-5.6 1.7 M14.8 10.4v2.1h-2.1 M9.2 18.4v-2.1h2.1"
        color: theme.accent
        lineWidth: 1.2
    }
}
