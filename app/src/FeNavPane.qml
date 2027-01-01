import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// The navigation pane down the left: Home, the folders pinned to Quick
// access, This PC with its drives under it, Network when there is any, and
// the Recycle Bin. Drives open to their folders, and those to theirs, with
// the arrow before them (or a double click), as deep as they go.
ListView {
    id: nav
    property string location: ""
    property bool pcOpen: true
    property bool networkOpen: true
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent

    // ---------- The tree ----------

    // folderTree (C++), which a file dialog of another program has not.
    readonly property var tree: typeof folderTree !== "undefined" ? folderTree : null
    property bool showHidden: false
    // Which folders are open, and what each has: { path: true }, { path: [{name, path, folders}] }.
    property var openFolders: ({})
    property var inside: ({})
    // A drive that isn't connected or mounted yet, to be opened when it is.
    property string openWhenThere: ""
    // The network drive being connected, by its place, and whether the window
    // goes there once it is: its row says so at once.
    property string connecting: ""
    property bool going: false
    // Kept for next time (not a network drive's, which would have to be connected).
    signal openChanged(var paths)

    function isOpen(path) { return path !== "" && openFolders[path] === true }
    function setOpen(path, open) {
        if (!tree || path === "" || isOpen(path) === open)
            return
        const next = Object.assign({}, openFolders)
        if (open) {
            next[path] = true
            tree.open(path, showHidden)
        } else {
            delete next[path]
            tree.close(path)
        }
        openFolders = next
        openChanged(Object.keys(next).filter(p => !explorer.isRemote(p)))
    }
    function toggle(m) {
        if (m.type === "pc")
            pcOpen = !pcOpen
        else if (m.type === "network")
            networkOpen = !networkOpen
        else if (m.type === "drive" && (!m.drive.mounted || m.root === "")) {
            openWhenThere = m.drive.id
            openDrive(m.drive)
        } else {
            setOpen(m.root, !isOpen(m.root))
        }
    }
    Connections {
        target: drives
        function onChanged() {
            if (nav.openWhenThere === "")
                return
            const d = drives.drives.concat(drives.network).find(d => d.id === nav.openWhenThere && d.mounted)
            if (d) {
                nav.openWhenThere = ""
                nav.setOpen(d.root || d.path, true)
            }
        }
    }
    onShowHiddenChanged: Object.keys(openFolders).forEach(path => tree.open(path, showHidden))
    Connections {
        target: nav.tree
        function onListed(path, folders, there) {
            const next = Object.assign({}, nav.inside)
            if (there) {
                next[path] = folders
            } else {
                delete next[path]
                nav.setOpen(path, false)
            }
            nav.inside = next
        }
    }
    // What was made or deleted on a server shows when it is asked again.
    function lookAgain(path) { if (tree && path !== "" && explorer.isRemote(path)) tree.again(path) }
    // A drive's rows, then its folders' where they are open.
    function addFolders(rows, path, depth) {
        if (!isOpen(path))
            return
        for (const f of inside[path] || []) {
            rows.push({ type: "folder", label: f.name, target: f.path, path: f.path, root: f.path, depth: depth, expandable: f.folders, open: isOpen(f.path) })
            if (depth < 40)
                addFolders(rows, f.path, depth + 1)
        }
    }
    function addDrive(rows, drive) {
        const root = drive.mounted ? drive.root || drive.path : ""
        rows.push({ type: "drive", label: drive.title, target: drive.mounted ? drive.path : "", drive: drive, depth: 1, root: root,
                    expandable: tree !== null && !(inside[root] !== undefined && inside[root].length === 0), open: isOpen(root) })
        addFolders(rows, root, 2)
    }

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
        return { path: m.type === "pin" || m.type === "drive" || m.type === "folder" ? m.target : "", light: m.target, open: m.target }
    }

    clip: true
    boundsBehavior: Flickable.StopAtBounds
    interactive: false
    ScrollBar.vertical: FeScrollBar { view: nav }
    FeWheel { view: nav }
    keyNavigationEnabled: false
    focus: false

    // (A new list puts a view back at its top: where it was is kept.)
    // While a row is pressed it stays as it is: made anew between the press and
    // the release (a drive has less room, one was connected), the click is lost.
    property bool held: false
    property bool stale: false
    onRowsChanged: if (held) stale = true; else showRows()
    onHeldChanged: if (!held && stale) Qt.callLater(showRows)
    function showRows() {
        if (held)
            return
        stale = false
        const at = contentY - originY
        model = rows
        forceLayout()
        contentY = originY + Math.max(0, Math.min(at, contentHeight - height))
    }
    property var rows: {
        const rows = [{ type: "home", label: qsTr("Home"), target: "home" }, { type: "separator" }]
        for (const path of explorer.pinned)
            rows.push({ type: "pin", label: explorer.nameOf(path), target: path, path: path })
        if (explorer.pinned.length > 0)
            rows.push({ type: "separator" })
        rows.push({ type: "pc", label: qsTr("This PC"), target: "thispc", expandable: true, open: nav.pcOpen })
        if (nav.pcOpen)
            for (const drive of drives.drives)
                addDrive(rows, drive)
        if (drives.network.length > 0) {
            rows.push({ type: "network", label: qsTr("Network"), target: "", expandable: true, open: nav.networkOpen })
            if (nav.networkOpen)
                for (const share of drives.network)
                    addDrive(rows, share)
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
        readonly property bool connecting: nav.connecting !== "" && modelData.type === "drive" && modelData.drive.place === nav.connecting
        readonly property bool current: nav.connecting !== "" && nav.going ? connecting
                                       : !separator && modelData.target !== "" && modelData.target === nav.location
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
            onPressedChanged: nav.held = pressed
            onDoubleClicked: if (row.modelData.expandable === true) nav.toggle(row.modelData)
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
                onPressedChanged: nav.held = pressed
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
                        Accessible.name: row.modelData.open ? qsTr("Close %1").arg(row.modelData.label) : qsTr("Open %1").arg(row.modelData.label)
                        onPressedChanged: nav.held = pressed
                        onClicked: nav.toggle(row.modelData)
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
                    BusyIndicator {
                        visible: row.connecting
                        running: visible
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        padding: 1
                    }
                    FeFileIcon {
                        visible: !row.connecting && (row.modelData.type === "pin" || row.modelData.type === "drive" || row.modelData.type === "folder")
                        anchors.centerIn: parent
                        size: 18
                        kind: row.modelData.type === "drive" ? "other" : "folder"
                        drive: row.modelData.type === "drive" ? row.modelData.drive : null
                        isDir: row.modelData.type === "pin" || row.modelData.type === "folder"
                        path: row.modelData.path || ""
                    }
                }
                Label {
                    Layout.fillWidth: true
                    text: row.modelData.label || ""
                    textFormat: Text.PlainText
                    // Not connected yet.
                    opacity: row.modelData.type === "drive" && row.modelData.drive.place !== undefined && !row.modelData.drive.mounted && !row.connecting ? 0.6 : 1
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
