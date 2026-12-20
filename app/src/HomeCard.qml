import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// One of Home's cards, as Windows 11 has them: a heading and a line under
// it, then rows (HomeRow) with a line between each, or anything else.
Rectangle {
    id: card
    property string title
    property string subtitle: ""
    property string iconPath: ""
    property string iconDuo: ""
    default property alias content: rows.data
    readonly property color ink: theme.foreground

    Layout.fillWidth: true
    implicitHeight: column.implicitHeight
    radius: Math.max(6, theme.radius)
    color: theme.card
    border.color: Qt.rgba(ink.r, ink.g, ink.b, 0.07)
    clip: true

    ColumnLayout {
        id: column
        width: parent.width
        spacing: 0

        ColumnLayout {
            Layout.fillWidth: true
            Layout.margins: 20
            Layout.bottomMargin: rows.children.length > 0 ? 14 : 20
            spacing: 4
            Icon {
                visible: card.iconPath !== ""
                Layout.bottomMargin: 6
                path: card.iconPath
                duo: card.iconDuo
                color: theme.accent
                size: 28
            }
            Label {
                Layout.fillWidth: true
                text: card.title
                font.pixelSize: 20
                font.weight: Font.DemiBold
                wrapMode: Text.WordWrap
            }
            Label {
                Layout.fillWidth: true
                visible: card.subtitle !== ""
                text: card.subtitle
                opacity: 0.65
                wrapMode: Text.WordWrap
            }
        }
        ColumnLayout {
            id: rows
            Layout.fillWidth: true
            spacing: 0
        }
    }
}
