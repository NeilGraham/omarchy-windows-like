import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Effects

// File Explorer's menus, as Windows 11 draws them: a window of their own, so
// a menu reaches past the edges of a small window rather than scrolling in
// it; a card a shade lighter than what is under it, with an outline and a
// soft shadow, so it stands apart from the folder it is over.
Menu {
    id: menu
    // Room around the card for its shadow (the popup's own window is that much bigger).
    readonly property int shade: 12
    property bool plain: false
    readonly property color ink: theme.foreground
    // Read as the menu opens: a submenu is made before "theme" can be.
    property real lineRadius: 4
    onAboutToShow: lineRadius = Math.min(4, theme.radius)

    // Opens with the card's corner at (x, y) of item, as a right-click
    // menu opens under the pointer: what popup(item, x, y) gets wrong for a
    // menu in a window of its own.
    function openAt(item, x, y) {
        const px = x === undefined ? 0 : x, py = y === undefined ? (item ? item.height : 0) : y
        const at = item ? item.mapToItem(menu.parent, px, py) : Qt.point(0, 0)
        // Where the card's corner goes, in the window: for Wayland (popups).
        const inWindow = item ? item.mapToItem(null, px, py) : Qt.point(0, 0)
        if (typeof popups !== "undefined" && popupType === Popup.Window)
            popups.expect(inWindow.x - leftInset, inWindow.y - topInset)
        menu.x = at.x - leftInset
        menu.y = at.y - topInset
        menu.open()
        settle.restart()
    }
    // Opens with no line lit: as its window appears Hyprland has the pointer
    // somewhere else in it for a moment, and the line there stayed lit.
    property Timer settle: Timer {
        interval: 80
        onTriggered: menu.currentIndex = -1
    }

    // Opens there in place of a menu this was chosen from (Show more
    // options), once that has gone: Hyprland has the menus open together
    // close together, so one opened while it is going would go with it.
    function openAfter(other, item, x, y) {
        function open() {
            other.closed.disconnect(open)
            instead.at = () => openAt(item, x, y)
            instead.restart()
        }
        other.closed.connect(open)
    }
    // (Its window goes a moment after it says it is closed.)
    property Timer instead: Timer {
        property var at: null
        interval: 50
        onTriggered: at()
    }

    popupType: Popup.Window
    // Lines for its submenus look like the rest, and open them beside themselves.
    delegate: FeMenuItem {}
    topInset: shade - 4
    leftInset: shade
    rightInset: shade
    bottomInset: shade + 4
    topPadding: shade
    bottomPadding: shade + 8
    leftPadding: shade + 4
    rightPadding: shade + 4

    background: Rectangle {
        implicitWidth: 200
        radius: Math.max(6, Math.min(10, theme.radius + 2))
        color: Qt.tint(theme.card, Qt.rgba(menu.ink.r, menu.ink.g, menu.ink.b, 0.05))
        border.width: 1
        border.color: Qt.rgba(menu.ink.r, menu.ink.g, menu.ink.b, 0.2)
        layer.enabled: true
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: "#000000"
            shadowOpacity: theme.dark ? 0.55 : 0.28
            shadowBlur: 0.7
            shadowVerticalOffset: 3
        }
    }
}
