import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// A small tile at the right of a PageHero: an icon, a title, and a line or
// two under it ("Properties · Public network, 5 GHz"). Clickable when it
// leads somewhere.
ItemDelegate {
    id: tile
    property string iconPath
    property string iconDuo: ""
    property string title
    property string subtitle
    property bool clickable: false

    hoverEnabled: clickable
    focusPolicy: clickable ? Qt.StrongFocus : Qt.NoFocus
    padding: 8
    background: Rectangle {
        radius: Math.min(6, theme.radius)
        color: tile.clickable && tile.hovered ? Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.05) : "transparent"
    }
    contentItem: RowLayout {
        spacing: 10
        Icon {
            Layout.alignment: Qt.AlignTop
            path: tile.iconPath
            duo: tile.iconDuo
            color: theme.accent
            size: 22
        }
        ColumnLayout {
            spacing: 0
            Label { text: tile.title; font.weight: Font.DemiBold }
            Label {
                visible: tile.subtitle !== ""
                text: tile.subtitle
                opacity: 0.65
                font.pixelSize: 12
                Layout.maximumWidth: 200
                wrapMode: Text.WordWrap
            }
        }
    }
}
