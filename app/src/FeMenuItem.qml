import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// A line of a right-click menu as Windows 11 draws them: an icon (a line
// icon in the theme's accent, or an app's own), what it does, and its
// shortcut at the end. Left out, not greyed, when it doesn't apply.
MenuItem {
    id: line
    property bool shown: true
    property string iconPath: ""
    property string appIcon: ""
    property string hint: ""
    readonly property color ink: Material.foreground
    // Not the theme itself: the lines a menu makes for its submenus are made
    // before "theme" can be read there.
    readonly property color lit: Material.accent
    // A submenu's own icon (FeSubMenu).
    readonly property string pathShown: subMenu && subMenu.iconPath !== undefined ? subMenu.iconPath : iconPath

    readonly property bool present: shown && (!subMenu || subMenu.shown !== false)
    // Greyed (allowed false) or left out (shown false): either way the arrow
    // keys pass it by, which they don't for a line that is only invisible.
    property bool allowed: true
    enabled: present && allowed
    visible: present
    hoverEnabled: true
    height: present ? implicitHeight : 0
    // → opens a line's submenu (← in a right-to-left language), as a click does.
    Keys.onPressed: event => {
        const forward = line.mirrored ? Qt.Key_Left : Qt.Key_Right
        if (line.subMenu && (event.key === forward || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            line.placeSubMenu()
            line.click()
            event.accepted = true
        }
    }
    // In a menu without icons (the full ones), no room for one.
    readonly property bool plain: line.menu !== null && line.menu.plain === true
    leftPadding: plain ? 16 : 12
    rightPadding: subMenu ? 30 : 14

    contentItem: RowLayout {
        spacing: 12
        opacity: line.enabled ? 1 : 0.45
        Item {
            visible: !line.plain
            implicitWidth: 18
            implicitHeight: 18
            Icon {
                anchors.centerIn: parent
                visible: line.appIcon === "" && line.pathShown !== ""
                path: line.pathShown
                color: line.lit
                size: 17
            }
            Image {
                anchors.fill: parent
                visible: line.appIcon !== "" && status === Image.Ready
                source: line.appIcon !== "" ? "image://icon/" + line.appIcon : ""
                sourceSize: Qt.size(36, 36)
            }
            Icon {
                anchors.centerIn: parent
                visible: line.checkable && line.checked && line.pathShown === "" && line.appIcon === ""
                path: "M5 12.5l4.5 4.5L19 7.5"
                color: line.lit
                size: 15
            }
        }
        Label {
            Layout.fillWidth: true
            text: line.text
            font: line.font
            elide: Text.ElideRight
        }
        Label {
            visible: line.hint !== ""
            Layout.leftMargin: 24
            text: line.hint
            font.pixelSize: 12
            opacity: 0.6
        }
    }
    indicator: Item {}
    // Its submenu opens beside it: told while the line is lit, before Qt
    // shows the submenu's window (popups places windows of their own).
    function placeSubMenu() {
        if (line.subMenu && typeof popups !== "undefined" && line.subMenu.popupType === Popup.Window)
            // Its card a little over this menu's, as Windows 11 has it.
            popups.expectBeside(line, line.subMenu.leftInset + 2, line.subMenu.topInset)
    }
    onHighlightedChanged: if (highlighted) placeSubMenu()
    onHoveredChanged: if (hovered) placeSubMenu()
    // The line lit while the pointer or the keys are on it: a rounded
    // rectangle inside the menu, as Windows 11 draws it.
    background: Rectangle {
        implicitWidth: 200
        implicitHeight: 36
        x: 4
        width: parent.width - 8
        radius: line.menu && line.menu.lineRadius !== undefined ? line.menu.lineRadius : 4
        color: Qt.rgba(line.ink.r, line.ink.g, line.ink.b, line.down ? 0.12 : line.highlighted || line.hovered ? 0.08 : 0)
    }
}
