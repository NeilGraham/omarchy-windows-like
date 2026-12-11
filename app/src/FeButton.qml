import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// A button of File Explorer's command bar and address row: a line icon, a
// label beside it when there is one, and an arrow when it opens a menu.
ToolButton {
    id: button
    property string iconPath: ""
    property string label: ""
    property string tip: label
    property bool dropdown: false
    property bool mirrorIcon: false
    readonly property color tint: Material.foreground

    implicitHeight: 36
    implicitWidth: row.implicitWidth + 20
    focusPolicy: Qt.TabFocus
    Accessible.name: tip !== "" ? tip : label
    hoverEnabled: true
    ToolTip.visible: hovered && tip !== "" && (label === "" || tip !== label)
    ToolTip.delay: 600
    ToolTip.text: tip

    background: Rectangle {
        radius: Math.min(6, theme.radius)
        color: button.down || button.checked ? Qt.rgba(button.tint.r, button.tint.g, button.tint.b, 0.12)
             : button.hovered && button.enabled ? Qt.rgba(button.tint.r, button.tint.g, button.tint.b, 0.07)
             : "transparent"
    }

    contentItem: Item {
        implicitWidth: row.implicitWidth
        implicitHeight: row.implicitHeight
        RowLayout {
            id: row
            anchors.centerIn: parent
            spacing: 6
            opacity: button.enabled ? 1 : 0.38
            Icon {
                visible: button.iconPath !== ""
                path: button.iconPath
                size: 18
                color: button.Material.foreground
                mirrorable: button.mirrorIcon
            }
            Label {
                visible: button.label !== ""
                text: button.label
                font.pixelSize: 13
            }
            Icon {
                visible: button.dropdown
                path: FeIcons.chevronDown
                size: 12
                color: button.Material.foreground
            }
        }
    }
}
