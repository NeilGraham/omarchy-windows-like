import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// One app in a list (Installed apps, Startup, Web apps), as Windows lists
// them: the app's own icon, its name and a line about it, and what goes at
// the end (its size, a switch, the ⋯ menu). Not found by search: the list
// is what's on this computer.
ItemDelegate {
    id: card
    property string appIcon: ""
    property string kind: "app"
    property string title
    property string description: ""
    property bool clickable: false
    default property alias trailing: trailingRow.data
    readonly property color tint: Material.foreground

    Layout.fillWidth: true
    hoverEnabled: clickable
    focusPolicy: clickable ? Qt.StrongFocus : Qt.NoFocus
    topPadding: 10
    bottomPadding: 10
    leftPadding: 16
    rightPadding: 12
    implicitHeight: Math.max(60, implicitContentHeight + topPadding + bottomPadding)

    background: Rectangle {
        radius: theme.radius
        color: card.hovered ? Qt.tint(theme.card, Qt.rgba(card.tint.r, card.tint.g, card.tint.b, 0.05)) : theme.card
        border.width: card.visualFocus ? 2 : 1
        border.color: card.visualFocus ? theme.accent : Qt.rgba(card.tint.r, card.tint.g, card.tint.b, 0.06)
    }

    contentItem: RowLayout {
        spacing: 14
        AppIconImage {
            icon: card.appIcon
            kind: card.kind
            size: 30
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2
            Label {
                Layout.fillWidth: true
                text: card.title
                font.pixelSize: 15
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                visible: card.description !== ""
                text: card.description
                opacity: 0.65
                font.pixelSize: 12
                elide: Text.ElideRight
            }
        }
        RowLayout {
            id: trailingRow
            spacing: 10
        }
    }
}
