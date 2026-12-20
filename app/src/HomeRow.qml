import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// A row of a Home card: a line above it, an icon, a name (and a line under
// it), and at the end whatever the row holds (a switch, a button) and a
// chevron when it leads to a page. Not found by search: what it leads to is.
ItemDelegate {
    id: row
    property string iconPath: ""
    property string iconDuo: ""
    property string title
    property string subtitle: ""
    property bool chevron: true
    property bool clickable: true
    property bool divider: true
    default property alias trailing: trailingRow.data
    readonly property color ink: theme.foreground

    Layout.fillWidth: true
    implicitHeight: Math.max(subtitle !== "" ? 60 : 52, implicitContentHeight + topPadding + bottomPadding)
    leftPadding: 20
    rightPadding: 16
    hoverEnabled: clickable
    focusPolicy: clickable ? Qt.StrongFocus : Qt.NoFocus
    Accessible.name: title

    background: Rectangle {
        color: row.clickable && row.down ? Qt.rgba(row.ink.r, row.ink.g, row.ink.b, 0.03)
             : row.clickable && row.hovered ? Qt.rgba(row.ink.r, row.ink.g, row.ink.b, 0.05) : "transparent"
        border.width: row.visualFocus ? 2 : 0
        border.color: theme.accent
        Rectangle {
            visible: row.divider
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 1
            color: Qt.rgba(row.ink.r, row.ink.g, row.ink.b, 0.07)
        }
    }

    contentItem: RowLayout {
        spacing: 16
        Icon {
            visible: row.iconPath !== ""
            path: row.iconPath
            duo: row.iconDuo
            color: theme.accent
            size: 20
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 1
            Label {
                Layout.fillWidth: true
                text: row.title
                font.pixelSize: 14
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                visible: row.subtitle !== ""
                text: row.subtitle
                font.pixelSize: 12
                opacity: 0.65
                elide: Text.ElideRight
            }
        }
        RowLayout {
            id: trailingRow
            spacing: 12
        }
        Icon {
            visible: row.chevron && row.clickable
            path: Icons.chevron
            color: Material.foreground
            opacity: 0.7
            size: 16
            mirrorable: true
        }
    }
}
