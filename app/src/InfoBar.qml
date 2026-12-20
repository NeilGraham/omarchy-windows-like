import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// Windows' InfoBar inside a page: a message with its severity ("info",
// "success", "warning" or "error"), a bold title, and buttons at the end.
Rectangle {
    id: bar
    property string severity: "info"
    property string title: ""
    property string text: ""
    property bool closable: false
    default property alias actions: actionRow.data
    signal closed()

    readonly property color tone: severity === "error" ? theme.danger
                                : severity === "warning" ? (theme.color("yellow") || "#e5b800")
                                : severity === "success" ? (theme.color("green") || "#3fb950")
                                : theme.accent

    Layout.fillWidth: true
    implicitHeight: Math.max(row.implicitHeight + 24, 48)
    radius: theme.radius
    color: Qt.tint(theme.card, Qt.rgba(tone.r, tone.g, tone.b, 0.14))
    border.color: Qt.rgba(tone.r, tone.g, tone.b, 0.5)

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 10
        spacing: 12
        Icon {
            path: bar.severity === "success" ? Icons.check : bar.severity === "info" ? Icons.info : Icons.warning
            color: bar.tone
            size: 18
        }
        Label {
            Layout.fillWidth: true
            textFormat: Text.StyledText
            text: (bar.title !== "" ? "<b>" + bar.title + "</b>  " : "") + bar.text
            wrapMode: Text.WordWrap
        }
        RowLayout {
            id: actionRow
            spacing: 8
        }
        ToolButton {
            visible: bar.closable
            implicitWidth: 32
            implicitHeight: 32
            Accessible.name: qsTr("Dismiss")
            onClicked: bar.closed()
            contentItem: Item {
                Icon { anchors.centerIn: parent; path: Icons.close; color: Material.foreground; size: 14 }
            }
        }
    }
}
