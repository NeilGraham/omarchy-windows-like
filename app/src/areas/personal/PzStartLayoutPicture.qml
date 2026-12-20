import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// One of Windows' three Start layouts, drawn in the theme's colors as
// Windows draws them: a screen with Start open, rows of dots for pinned
// apps and dots with a line beside them for recommendations, in the
// proportions of the layout. The radio button under it picks it.
ColumnLayout {
    id: choice
    // "morePins", "default" or "moreRecommendations".
    property string kind: "default"
    property string label: ""
    property bool selected: false
    signal picked()

    readonly property int pinRows: kind === "morePins" ? 4 : kind === "default" ? 3 : 2
    readonly property int recommendationRows: kind === "morePins" ? 1 : kind === "default" ? 2 : 4
    readonly property color accent: theme.accent
    readonly property color fg: theme.foreground

    spacing: 8

    Rectangle {
        id: monitor
        Layout.fillWidth: true
        Layout.preferredHeight: width * 0.6
        radius: Math.min(8, theme.radius + 2)
        color: Qt.darker(theme.window, 1.4)
        border.width: choice.selected ? 2 : 1
        border.color: choice.selected ? choice.accent : Qt.rgba(choice.fg.r, choice.fg.g, choice.fg.b, 0.2)

        Item {
            id: screen
            anchors.fill: parent
            anchors.margins: 6
            clip: true
            // The desktop, a wash of the accent.
            Rectangle {
                anchors.fill: parent
                radius: Math.max(0, monitor.radius - 4)
                color: Qt.tint(theme.window, Qt.rgba(choice.accent.r, choice.accent.g, choice.accent.b, 0.35))
            }
            // The taskbar.
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: parent.height * 0.07
                color: theme.window
                opacity: 0.9
            }
            // Start.
            Rectangle {
                id: panel
                anchors.horizontalCenter: parent.horizontalCenter
                y: parent.height * 0.08
                width: parent.width * 0.44
                height: parent.height * 0.8
                radius: 3
                color: theme.card
                border.color: Qt.rgba(choice.fg.r, choice.fg.g, choice.fg.b, 0.12)

                Column {
                    anchors.fill: parent
                    anchors.margins: panel.width * 0.1
                    spacing: panel.height * 0.045
                    readonly property real dot: panel.width * 0.075
                    Repeater {
                        model: choice.pinRows
                        Row {
                            spacing: (panel.width * 0.8 - parent.dot * 6) / 5
                            Repeater {
                                model: 6
                                Rectangle {
                                    width: panel.width * 0.075
                                    height: width
                                    radius: 1
                                    color: choice.accent
                                }
                            }
                        }
                    }
                    Item { width: 1; height: panel.height * 0.02 }
                    Repeater {
                        model: choice.recommendationRows
                        Row {
                            spacing: panel.width * 0.08
                            Repeater {
                                model: 2
                                Row {
                                    spacing: panel.width * 0.04
                                    Rectangle {
                                        width: panel.width * 0.075
                                        height: width
                                        radius: 1
                                        color: Qt.rgba(choice.fg.r, choice.fg.g, choice.fg.b, 0.55)
                                    }
                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: panel.width * 0.24
                                        height: Math.max(1.5, panel.width * 0.025)
                                        radius: height / 2
                                        color: Qt.rgba(choice.fg.r, choice.fg.g, choice.fg.b, 0.4)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: choice.picked()
        }
    }
    RadioButton {
        text: choice.label
        checked: choice.selected
        onClicked: choice.picked()
    }
}
