import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "TmIcons.js" as TmIcons

// A command above a page, as in Windows 11's Task Manager: an icon and what
// it does, flat until the pointer is on it; a drop-down (View) has ⌄.
ToolButton {
    id: command
    property string iconPath: ""
    property bool dropDown: false
    readonly property color tint: Material.foreground

    implicitHeight: 36
    leftPadding: 10
    rightPadding: 12
    focusPolicy: Qt.TabFocus
    opacity: enabled ? 1 : 0.4
    Accessible.name: text

    background: Rectangle {
        radius: Math.min(6, theme.radius)
        color: Qt.rgba(command.tint.r, command.tint.g, command.tint.b, command.down ? 0.1 : command.hovered ? 0.06 : 0)
        border.width: command.visualFocus ? 2 : 0
        border.color: theme.accent
    }
    contentItem: RowLayout {
        spacing: 8
        Icon {
            visible: command.iconPath !== ""
            path: command.iconPath
            color: theme.accent
            size: 16
        }
        Label {
            text: command.text
            font.pixelSize: 13
        }
        Icon {
            visible: command.dropDown
            path: TmIcons.chevronDown
            color: command.tint
            size: 10
        }
    }
}
