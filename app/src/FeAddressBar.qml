import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// The address bar: where you are as a trail of places, each a click away,
// with an arrow after each listing the folders in it. A click on its empty
// part (or Ctrl + L, Alt + D) turns it into the path to type into; the arrow
// at its end lists the places visited, and the last button refreshes.
Rectangle {
    id: bar
    // [{label, target, icon}]
    property var crumbs: []
    // What editing starts with: the folder's path.
    property string editText: ""
    property var visited: []
    property bool editing: false
    readonly property bool menuOpen: folderMenu.visible || visitedMenu.visible
    readonly property color tint: Material.foreground

    signal go(string target)
    signal typed(string text)
    signal refresh()
    // A right-click: on a folder of the trail, or for where you are ("").
    signal menuAsked(string target, real x, real y)

    // Dropped on (FeDrops): any folder of the trail.
    property string dropLight: ""
    function dropTargetAt(x, y) {
        const p = trail.mapFromItem(bar, x, y)
        const crumb = editing ? null : trail.itemAt(p.x + trail.contentX, p.y)
        if (!crumb)
            return null
        const to = crumb.modelData.target
        return { path: to.startsWith("/") ? to : "", light: to, open: to }
    }

    implicitHeight: 34
    radius: Math.min(6, theme.radius)
    color: theme.card
    border.width: 1
    border.color: field.activeFocus ? theme.accent : Qt.rgba(tint.r, tint.g, tint.b, 0.14)

    function edit() {
        editing = true
        field.text = editText
        field.forceActiveFocus()
        field.selectAll()
    }

    FeMenu {
        id: folderMenu
        property var entries: []
        Instantiator {
            model: folderMenu.entries
            delegate: MenuItem {
                required property var modelData
                text: modelData.name
                onTriggered: bar.go(modelData.path)
            }
            onObjectAdded: (index, object) => folderMenu.insertItem(index, object)
            onObjectRemoved: (index, object) => folderMenu.removeItem(object)
        }
    }

    FeMenu {
        id: visitedMenu
        Instantiator {
            model: bar.visited
            delegate: MenuItem {
                required property var modelData
                text: modelData.label
                onTriggered: bar.go(modelData.target)
            }
            onObjectAdded: (index, object) => visitedMenu.insertItem(index, object)
            onObjectRemoved: (index, object) => visitedMenu.removeItem(object)
        }
    }

    // Folders in a place, for the arrow after it; drives for This PC.
    function listIn(target) {
        if (target === "thispc")
            return drives.drives.filter(d => d.mounted).map(d => ({ name: d.title, path: d.path }))
                .concat(drives.network.map(d => ({ name: d.title, path: d.path })))
        if (target === "home")
            return explorer.pinned.map(p => ({ name: explorer.nameOf(p), path: p }))
        return explorer.subfolders(target, folder.showHidden).slice(0, 300)
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 8
        anchors.rightMargin: 2
        spacing: 0
        visible: !bar.editing

        Icon {
            Layout.rightMargin: 2
            path: bar.crumbs.length > 0 ? bar.crumbs[0].icon || FeIcons.home : FeIcons.home
            size: 16
            color: theme.accent
        }

        ListView {
            id: trail
            Layout.fillWidth: true
            Layout.fillHeight: true
            orientation: ListView.Horizontal
            interactive: false
            clip: true
            model: bar.crumbs
            // The end of the trail shows when it is longer than the bar.
            onCountChanged: Qt.callLater(() => trail.positionViewAtEnd())
            onWidthChanged: Qt.callLater(() => trail.positionViewAtEnd())
            delegate: Row {
                id: crumb
                required property var modelData
                required property int index
                height: trail.height
                ToolButton {
                    height: parent.height
                    leftPadding: 6
                    rightPadding: 6
                    focusPolicy: Qt.NoFocus
                    onClicked: bar.go(crumb.modelData.target)
                    contentItem: Label {
                        text: crumb.modelData.label
                        font.pixelSize: 13
                        verticalAlignment: Text.AlignVCenter
                    }
                    background: Rectangle {
                        radius: 4
                        color: bar.dropLight !== "" && bar.dropLight === crumb.modelData.target ? Qt.alpha(theme.accent, 0.4)
                             : parent.hovered ? Qt.rgba(bar.tint.r, bar.tint.g, bar.tint.b, 0.08) : "transparent"
                    }
                }
                ToolButton {
                    width: 24
                    height: parent.height
                    padding: 0
                    focusPolicy: Qt.NoFocus
                    onClicked: {
                        folderMenu.entries = bar.listIn(bar.crumbs[crumb.index].target)
                        folderMenu.openAt(this, 0, height)
                    }
                    contentItem: Item {
                        Icon {
                            anchors.centerIn: parent
                            path: FeIcons.chevronRight
                            size: 12
                            color: bar.tint
                            mirrorable: true
                        }
                    }
                    background: Rectangle {
                        radius: 4
                        color: parent.hovered ? Qt.rgba(bar.tint.r, bar.tint.g, bar.tint.b, 0.08) : "transparent"
                    }
                }
            }
            // The empty part of the bar starts typing.
            MouseArea {
                parent: trail
                anchors.fill: parent
                z: -1
                onClicked: bar.edit()
            }
            MouseArea {
                parent: trail
                anchors.fill: parent
                z: 1
                acceptedButtons: Qt.RightButton
                onClicked: mouse => {
                    const crumb = trail.itemAt(mouse.x + trail.contentX, mouse.y)
                    const at = mapToItem(bar, mouse.x, mouse.y)
                    bar.menuAsked(crumb ? crumb.modelData.target : "", at.x, at.y)
                }
            }
            footer: Item { width: 40; height: trail.height }
        }

        ToolButton {
            Layout.preferredWidth: 30
            Layout.fillHeight: true
            padding: 0
            focusPolicy: Qt.NoFocus
            enabled: bar.visited.length > 0
            Accessible.name: qsTr("Previous locations")
            onClicked: visitedMenu.openAt(this, width - visitedMenu.width, height)
            contentItem: Item {
                Icon { anchors.centerIn: parent; path: FeIcons.chevronDown; size: 14; color: bar.tint }
            }
            background: Rectangle { radius: 4; color: parent.hovered ? Qt.rgba(bar.tint.r, bar.tint.g, bar.tint.b, 0.08) : "transparent" }
        }
        ToolButton {
            Layout.preferredWidth: 30
            Layout.fillHeight: true
            padding: 0
            focusPolicy: Qt.NoFocus
            Accessible.name: qsTr("Refresh")
            ToolTip.visible: hovered
            ToolTip.delay: 600
            ToolTip.text: qsTr("Refresh (F5)")
            onClicked: bar.refresh()
            contentItem: Item {
                Icon { anchors.centerIn: parent; path: FeIcons.refresh; size: 15; color: bar.tint }
            }
            background: Rectangle { radius: 4; color: parent.hovered ? Qt.rgba(bar.tint.r, bar.tint.g, bar.tint.b, 0.08) : "transparent" }
        }
    }

    TextField {
        id: field
        anchors.fill: parent
        anchors.margins: 1
        visible: bar.editing
        font.pixelSize: 13
        leftPadding: 10
        topPadding: 0
        bottomPadding: 0
        selectByMouse: true
        background: Item {}
        Accessible.name: qsTr("Address")
        Keys.onReturnPressed: { bar.editing = false; bar.typed(text) }
        Keys.onEnterPressed: { bar.editing = false; bar.typed(text) }
        Keys.onEscapePressed: { bar.editing = false }
        onActiveFocusChanged: if (!activeFocus) bar.editing = false
    }
}
