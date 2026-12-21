import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "FeIcons.js" as FeIcons

// The tabs along the top of File Explorer, as Windows 11 has them: each with
// its folder's icon and name and a ×, and + after the last. The one in front
// is one piece with the window under it. They get narrower as there are more,
// then scroll (the wheel, or the arrows at the ends). Drag one along the strip
// to move it; middle-click closes; right-click for the rest. With the keyboard
// here (Tab to it), ← and → go through them and the Menu key opens the menu.
Item {
    id: strip
    // FeTabs
    property var tabs
    readonly property alias menuOpen: menu.visible
    // Down to the folder, from the keyboard.
    signal leave()

    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent
    readonly property real narrowest: 100
    readonly property real widest: 220
    readonly property real room: width - 8 - plus.width - 12
    readonly property bool crowded: tabs.count * narrowest > room
    readonly property real tabWidth: crowded ? narrowest : Math.min(widest, Math.floor(room / Math.max(1, tabs.count)))

    implicitHeight: 40
    activeFocusOnTab: true
    Accessible.role: Accessible.PageTabList
    Accessible.name: qsTr("Tabs")

    function showCurrent() {
        if (strip.tabs.current >= 0 && strip.tabs.current < view.count)
            view.positionViewAtIndex(strip.tabs.current, ListView.Contain)
    }
    function scroll(by) {
        view.contentX = Math.max(view.originX, Math.min(view.contentX + by, view.originX + Math.max(0, view.contentWidth - view.width)))
    }
    function openMenu(index, x, y) {
        menu.index = index
        menu.openAt(strip, x, y)
    }

    onTabWidthChanged: Qt.callLater(showCurrent)
    onWidthChanged: Qt.callLater(showCurrent)
    Connections {
        target: strip.tabs
        function onCurrentChanged() { Qt.callLater(strip.showCurrent) }
        function onCountChanged() { Qt.callLater(strip.showCurrent) }
    }

    Keys.onPressed: event => {
        const n = strip.tabs.count, forward = strip.LayoutMirroring.enabled ? Qt.Key_Left : Qt.Key_Right
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            if (event.modifiers & Qt.AltModifier)
                return
            strip.tabs.step(event.key === forward ? 1 : -1)
            break
        case Qt.Key_Home: strip.tabs.activate(0); break
        case Qt.Key_End: strip.tabs.activate(n - 1); break
        case Qt.Key_Down:
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Space:
            event.accepted = true
            strip.leave()
            return
        case Qt.Key_F10:
            if (!(event.modifiers & Qt.ShiftModifier))
                return
            // falls through
        case Qt.Key_Menu: {
            const cell = view.itemAtIndex(strip.tabs.current)
            const at = cell ? cell.mapToItem(strip, 20, cell.height - 6) : Qt.point(20, strip.height)
            strip.openMenu(strip.tabs.current, at.x, at.y)
            event.accepted = true
            return
        }
        default: return
        }
        // Another tab in front has the keys go to its folder: not from here.
        strip.forceActiveFocus()
        event.accepted = true
    }

    // A shade under the window, for the tab in front to stand out from.
    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(strip.tint.r, strip.tint.g, strip.tint.b, theme.dark ? 0.07 : 0.09)
    }

    Row {
        id: row
        anchors.left: parent.left
        anchors.leftMargin: 8
        height: parent.height

        component Arrow: FeButton {
            visible: strip.crowded
            width: 26
            implicitWidth: 26
            height: 30
            y: 5
            focusPolicy: Qt.NoFocus
            autoRepeat: true
        }

        Arrow {
            id: before
            iconPath: "M14 7l-5 5 5 5"
            mirrorIcon: true
            tip: qsTr("Scroll tabs back")
            enabled: view.LayoutMirroring.enabled ? !view.atXEnd : !view.atXBeginning
            onClicked: strip.scroll(view.LayoutMirroring.enabled ? strip.narrowest : -strip.narrowest)
        }

        ListView {
            id: view
            width: strip.crowded ? Math.max(strip.narrowest, strip.room - 2 * before.width) : strip.tabs.count * strip.tabWidth
            height: parent.height
            orientation: ListView.Horizontal
            interactive: false
            clip: true
            currentIndex: -1
            // All of them stay made: a tab dragged is never let go of.
            cacheBuffer: 100000
            model: strip.tabs.model
            moveDisplaced: Transition { NumberAnimation { property: "x"; duration: 120; easing.type: Easing.OutCubic } }

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                orientation: Qt.Vertical
                onWheel: event => strip.scroll(-(event.angleDelta.y || event.angleDelta.x) / 120 * strip.narrowest)
            }

            delegate: Item {
                id: cell
                required property int index
                required property int tabId
                required property string location
                readonly property bool front: index === strip.tabs.current
                readonly property string name: strip.tabs.nameFor(location)
                property bool dragging: false
                // Where the pointer took hold of it, and where it is in the strip.
                property real grabX: 0
                property real pointerX: 0
                width: strip.tabWidth
                height: view.height
                z: dragging ? 3 : front ? 2 : 1
                Accessible.role: Accessible.PageTab
                Accessible.name: name
                Accessible.selected: front
                Accessible.onPressAction: strip.tabs.activate(index)

                // Its place among the others follows the pointer.
                function follow() {
                    const left = pointerX - grabX + view.contentX
                    const slot = view.LayoutMirroring.enabled ? Math.round(-left / width) - 1 : Math.round((left - view.originX) / width)
                    strip.tabs.move(index, Math.max(0, Math.min(strip.tabs.count - 1, slot)))
                }
                // Held at an end of a strip that scrolls, it scrolls on.
                Timer {
                    interval: 30
                    repeat: true
                    running: cell.dragging && strip.crowded && (cell.pointerX < 24 || cell.pointerX > view.width - 24)
                    onTriggered: { strip.scroll(cell.pointerX < 24 ? -8 : 8); cell.follow() }
                }

                HoverHandler { id: over }

                Rectangle {
                    id: tab
                    x: cell.dragging ? Math.max(0, Math.min(cell.pointerX - cell.grabX, view.width - width)) - (cell.x - view.contentX) : 0
                    y: 6
                    width: cell.width
                    height: cell.height - y
                    topLeftRadius: Math.min(8, theme.radius)
                    topRightRadius: topLeftRadius
                    color: cell.front ? theme.window
                         : over.hovered ? Qt.rgba(strip.tint.r, strip.tint.g, strip.tint.b, 0.07) : "transparent"
                    Behavior on x { enabled: !cell.dragging; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                    // With the keyboard on the strip.
                    Rectangle {
                        visible: cell.front && strip.activeFocus
                        anchors.fill: parent
                        anchors.margins: 2
                        radius: Math.min(6, theme.radius)
                        color: "transparent"
                        border.width: 1
                        border.color: strip.accent
                    }
                    // Between two tabs behind.
                    Rectangle {
                        visible: !cell.front && cell.index + 1 !== strip.tabs.current
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 16
                        color: Qt.rgba(strip.tint.r, strip.tint.g, strip.tint.b, 0.18)
                    }

                    MouseArea {
                        id: hand
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                        onPressed: mouse => {
                            if (mouse.button !== Qt.LeftButton)
                                return
                            cell.grabX = mouse.x
                            strip.tabs.activate(cell.index)
                        }
                        onPositionChanged: mouse => {
                            if (!(pressedButtons & Qt.LeftButton))
                                return
                            const x = mapToItem(view, mouse.x, 0).x
                            if (!cell.dragging && (strip.tabs.count < 2 || Math.abs(mouse.x - cell.grabX) < 8))
                                return
                            cell.pointerX = x
                            cell.dragging = true
                            cell.follow()
                        }
                        onReleased: cell.dragging = false
                        onCanceled: cell.dragging = false
                        onClicked: mouse => {
                            if (mouse.button === Qt.MiddleButton) {
                                strip.tabs.close(cell.index)
                            } else if (mouse.button === Qt.RightButton) {
                                const at = mapToItem(strip, mouse.x, mouse.y)
                                strip.openMenu(cell.index, at.x, at.y)
                            }
                        }
                    }

                    Item {
                        id: picture
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 16
                        readonly property bool place: cell.location === "home" || cell.location === "thispc" || cell.location === "recycle-bin"
                        Icon {
                            visible: picture.place
                            anchors.centerIn: parent
                            size: 16
                            path: cell.location === "thispc" ? FeIcons.pc : cell.location === "recycle-bin" ? FeIcons.trash : FeIcons.home
                            color: theme.accent
                        }
                        FeFileIcon {
                            visible: !picture.place
                            anchors.centerIn: parent
                            size: 16
                            kind: "folder"
                            path: picture.place ? "" : cell.location
                        }
                    }
                    Label {
                        anchors.left: picture.right
                        anchors.leftMargin: 8
                        anchors.right: cross.left
                        anchors.rightMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        text: cell.name
                        elide: Text.ElideRight
                        font.pixelSize: 12
                        opacity: cell.front ? 1 : 0.8
                    }
                    ToolButton {
                        id: cross
                        anchors.right: parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: 24
                        height: 24
                        padding: 0
                        hoverEnabled: true
                        focusPolicy: Qt.NoFocus
                        Accessible.name: qsTr("Close tab")
                        onClicked: strip.tabs.close(cell.index)
                        background: Rectangle {
                            radius: Math.min(4, theme.radius)
                            color: Qt.rgba(strip.tint.r, strip.tint.g, strip.tint.b, cross.down ? 0.16 : cross.hovered ? 0.1 : 0)
                        }
                        contentItem: Item { Icon { anchors.centerIn: parent; path: FeIcons.close; size: 10; color: strip.tint } }
                    }
                }

                // Under the tab: over it, it would take the pointer from it.
                ToolTip {
                    visible: text !== "" && over.hovered && !cell.dragging && !hand.pressed && !strip.menuOpen
                    delay: 800
                    y: cell.height + 2
                    text: cross.hovered ? qsTr("Close tab (Ctrl+W)")
                        : picture.place ? "" : cell.location
                }
            }
        }

        Arrow {
            iconPath: FeIcons.chevronRight
            mirrorIcon: true
            tip: qsTr("Scroll tabs forward")
            enabled: view.LayoutMirroring.enabled ? !view.atXBeginning : !view.atXEnd
            onClicked: strip.scroll(view.LayoutMirroring.enabled ? -strip.narrowest : strip.narrowest)
        }

        FeButton {
            id: plus
            y: 5
            width: 34
            implicitWidth: 34
            height: 30
            iconPath: FeIcons.plus
            tip: qsTr("New tab (Ctrl+T)")
            onClicked: strip.tabs.open("home")
        }
    }

    FeMenu {
        id: menu
        property int index: 0
        width: 260 + 2 * shade
        FeMenuItem { text: qsTr("Close tab"); iconPath: FeIcons.close; hint: "Ctrl+W"; onTriggered: strip.tabs.close(menu.index) }
        FeMenuItem { text: qsTr("Close other tabs"); allowed: strip.tabs.count > 1; onTriggered: strip.tabs.closeOthers(menu.index) }
        FeMenuItem { text: qsTr("Close tabs to the right"); allowed: menu.index < strip.tabs.count - 1; onTriggered: strip.tabs.closeRight(menu.index) }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Duplicate tab"); iconPath: FeIcons.copy; onTriggered: strip.tabs.duplicate(menu.index) }
        FeMenuItem { text: qsTr("Move to new window"); iconPath: FeIcons.newWindow; allowed: strip.tabs.count > 1; onTriggered: strip.tabs.moveToNewWindow(menu.index) }
    }
}
