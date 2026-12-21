import QtQuick

// The Recycle Bin, empty or with paper in it, as Windows draws it but in the
// theme's colors: a tall bin, wider at the top, with the recycling symbol on
// it.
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
        path: "M5.6 6.2L5 3.1l3.3.4L10.2.9l3.2 1.6 3.2-1.2.9 2.5 1.9.6-1 1.8z M8.3 3.5l1.7 2.6 M13.4 2.5l-.5 3.4 M17.5 3.8L15.6 6"
        color: root.ink
        fill: Qt.tint(theme.card, Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.55))
        lineWidth: 1
    }
    // The bin, and its rim.
    Icon {
        anchors.centerIn: parent
        size: root.size
        path: "M4.3 5.8L6 21.6a1.5 1.5 0 0 0 1.5 1.4h9a1.5 1.5 0 0 0 1.5-1.4L19.7 5.8z M3.3 5.8h17.4"
        color: root.accent
        fill: Qt.tint(theme.card, Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.34))
        lineWidth: 1.5
    }
    // The recycling symbol (public domain), 8.6 across.
    Icon {
        anchors.centerIn: parent
        size: root.size
        path: "M 12.21 16.56 l 0.97 -1.74 0.00 0.64 2.04 -0.00 c 0.36 -0.04 0.68 -0.19 0.91 -0.47 -0.74 1.51 -0.95 2.58 -2.48 2.58 h -0.47 l -0.00 0.71 z m -2.33 1.02 C 8.79 17.25 8.28 15.90 7.78 14.96 c 0.23 0.21 0.66 0.51 0.90 0.51 0.48 0.00 0.95 0.00 1.43 0.00 h 1.44 l -0.00 2.11 -0.00 0.01 z M 7.70 14.41 8.40 12.99 7.72 12.61 h 2.04 l 0.98 1.79 -0.67 -0.40 c -0.21 0.45 -0.43 0.90 -0.64 1.36 -0.25 -0.00 -0.49 -0.01 -0.74 -0.01 C 8.21 15.23 7.87 14.85 7.70 14.41 Z M 14.50 15.33 13.60 13.68 15.42 12.58 16.30 14.34 c 0.03 0.42 -0.65 1.01 -1.08 1.00 z M 9.18 11.46 10.11 10.06 C 11.01 9.73 11.53 10.45 11.86 10.91 L 10.99 12.59 Z M 12.70 12.21 C 12.51 11.76 12.26 11.26 11.95 10.82 11.67 10.43 11.33 10.09 11.08 9.94 L 13.43 9.93 c 0.42 0.04 0.63 0.28 0.85 0.62 l 0.34 0.59 0.52 -0.33 -0.98 1.75 -2.12 0.00 z"
        color: "transparent"
        fill: root.accent
        lineWidth: 0
    }
}
