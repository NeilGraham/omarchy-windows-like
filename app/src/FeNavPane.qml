import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// The navigation pane down the left: Home, the folders pinned to Quick
// access, This PC with its drives under it, Network when there is any, and
// the Recycle Bin.
ListView {
    id: nav
    property string location: ""
    property bool pcOpen: true
    property bool networkOpen: true
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent

    signal go(string target)
    signal openDrive(var drive)
    // A middle click: in a tab behind this one.
    signal openedInTab(string target)
    // item: {type, path?, drive?}
    signal menuRequested(var item, real x, real y)

    // Dropped on (FeDrops): a pinned folder or a drive; resting on Home or
    // This PC only goes there.
    property string dropLight: ""
    function dropTargetAt(x, y) {
        const row = itemAt(x + contentX, y + contentY)
        const m = row ? row.modelData : null
        if (!m || !m.target)
            return null
        if (m.type === "bin")
            return { path: "", bin: true, light: m.target, open: "" }
        return { path: m.type === "pin" || m.type === "drive" ? m.target : "", light: m.target, open: m.target }
    }

    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar {}
    keyNavigationEnabled: false
    focus: false

    model: {
        const rows = [{ type: "home", label: qsTr("Home"), target: "home" }, { type: "separator" }]
        for (const path of explorer.pinned)
            rows.push({ type: "pin", label: explorer.nameOf(path), target: path, path: path })
        if (explorer.pinned.length > 0)
            rows.push({ type: "separator" })
        rows.push({ type: "pc", label: qsTr("This PC"), target: "thispc", expandable: true, open: nav.pcOpen })
        if (nav.pcOpen)
            for (const drive of drives.drives)
                rows.push({ type: "drive", label: drive.title, target: drive.mounted ? drive.path : "", drive: drive, depth: 1 })
        if (drives.network.length > 0) {
            rows.push({ type: "network", label: qsTr("Network"), target: "", expandable: true, open: nav.networkOpen })
            if (nav.networkOpen)
                for (const share of drives.network)
                    rows.push({ type: "drive", label: share.title, target: share.path, drive: share, depth: 1 })
        }
        // Not in a file dialog: nothing there can be opened.
        if (typeof recycleBin !== "undefined" && recycleBin)
            rows.push({ type: "bin", label: qsTr("Recycle Bin"), target: "recycle-bin" })
        return rows
    }

    delegate: Item {
        id: row
        required property var modelData
        readonly property bool separator: modelData.type === "separator"
        readonly property bool current: !separator && modelData.target !== "" && modelData.target === nav.location
        width: nav.width
        height: separator ? 13 : 32

        Rectangle {
            visible: row.separator
            anchors.verticalCenter: parent.verticalCenter
            x: 12
            width: parent.width - 24
            height: 1
            color: Qt.rgba(nav.tint.r, nav.tint.g, nav.tint.b, 0.1)
        }

        ItemDelegate {
            id: button
            visible: !row.separator
            anchors.fill: parent
            anchors.leftMargin: 4
            anchors.rightMargin: 4
            padding: 0
            focusPolicy: Qt.NoFocus
            Accessible.name: row.modelData.label || ""
            onClicked: {
                const m = row.modelData
                if (m.type === "drive" && (!m.drive.mounted || m.target === ""))
                    nav.openDrive(m.drive)
                else if (m.target !== "")
                    nav.go(m.target)
                else if (m.type === "network")
                    nav.networkOpen = !nav.networkOpen
            }
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton | Qt.MiddleButton
                onClicked: mouse => {
                    if (mouse.button === Qt.MiddleButton) {
                        if ((row.modelData.target || "") !== "")
                            nav.openedInTab(row.modelData.target)
                        return
                    }
                    const at = mapToItem(nav, mouse.x, mouse.y)
                    nav.menuRequested(row.modelData, at.x, at.y)
                }
            }
            background: Rectangle {
                radius: Math.min(4, theme.radius)
                color: nav.dropLight !== "" && nav.dropLight === row.modelData.target ? Qt.rgba(nav.accent.r, nav.accent.g, nav.accent.b, 0.4)
                     : row.current ? Qt.rgba(nav.accent.r, nav.accent.g, nav.accent.b, 0.2)
                     : button.hovered ? Qt.rgba(nav.tint.r, nav.tint.g, nav.tint.b, 0.07) : "transparent"
                // Windows 11's mark beside where you are.
                Rectangle {
                    visible: row.current
                    width: 3
                    height: 16
                    radius: 1.5
                    anchors.verticalCenter: parent.verticalCenter
                    x: 0
                    color: theme.accent
                }
            }
            contentItem: RowLayout {
                spacing: 6
                Item {
                    Layout.preferredWidth: 20 + (row.modelData.depth || 0) * 14
                    Layout.fillHeight: true
                    ToolButton {
                        visible: row.modelData.expandable === true
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22
                        height: 22
                        padding: 0
                        focusPolicy: Qt.NoFocus
                        onClicked: {
                            if (row.modelData.type === "pc")
                                nav.pcOpen = !nav.pcOpen
                            else
                                nav.networkOpen = !nav.networkOpen
                        }
                        contentItem: Item {
                            Icon {
                                anchors.centerIn: parent
                                path: row.modelData.open ? FeIcons.chevronDown : FeIcons.chevronRight
                                size: 12
                                color: nav.tint
                                mirrorable: true
                            }
                        }
                    }
                }
                Item {
                    implicitWidth: 18
                    implicitHeight: 18
                    Icon {
                        visible: row.modelData.type === "home" || row.modelData.type === "pc" || row.modelData.type === "network"
                        anchors.centerIn: parent
                        size: 18
                        path: row.modelData.type === "home" ? FeIcons.home : row.modelData.type === "pc" ? FeIcons.pc
                            : "M4 3h16a1 1 0 0 1 1 1v7a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z M17 7.5h.01 M12 12v5 M4 20h16 M12 17v3"
                        color: theme.accent
                    }
                    FeBinIcon {
                        visible: row.modelData.type === "bin"
                        anchors.centerIn: parent
                        size: 18
                        full: visible && recycleBin.full
                    }
                    FeFileIcon {
                        visible: row.modelData.type === "pin" || row.modelData.type === "drive"
                        anchors.centerIn: parent
                        size: 18
                        kind: row.modelData.type === "pin" ? "folder" : "other"
                        drive: row.modelData.type === "drive" ? row.modelData.drive : null
                        isDir: row.modelData.type === "pin"
                        path: row.modelData.path || ""
                    }
                }
                Label {
                    Layout.fillWidth: true
                    text: row.modelData.label || ""
                    elide: Text.ElideRight
                    font.pixelSize: 13
                }
                Icon {
                    visible: row.modelData.type === "pin"
                    Layout.rightMargin: 8
                    path: FeIcons.pin
                    size: 13
                    color: nav.tint
                    opacity: 0.45
                }
            }
        }
    }
}
