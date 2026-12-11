import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// A folder's contents, or a search's results, in any of Windows' layouts:
// Large, Medium and Small icons, List, Details and Tiles. Selection is
// Windows': a click, Ctrl to add, Shift for a run, a drag over the background
// to draw a box, and the keyboard (arrows, Home, End, Page Up/Down, typing a
// name's first letters). F2 renames where the name is.
FocusScope {
    id: fv
    // large, medium, small, list, details, tiles
    property string mode: "details"
    property bool compact: false
    // What is on the clipboard to be moved, drawn faded.
    property var cutPaths: []
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent

    property var selected: ({})
    property int selRev: 0
    property string currentPath: ""
    property string anchorPath: ""
    property string renaming: ""
    property int hoverIndex: -1
    readonly property bool searchMode: folder.search !== ""
    readonly property Item activeView: mode === "details" ? list : grid
    readonly property int count: folder.count

    readonly property real rowHeight: compact ? 26 : 32
    readonly property real iconSize: ({ large: 96, medium: 48, small: 18, list: 18, details: 18, tiles: 44 })[mode] || 18
    readonly property real cellWidth: ({ large: 140, medium: 104, small: 240, list: 280, tiles: 300 })[mode] || 140
    readonly property real cellHeight: ({ large: 156, medium: 104, small: rowHeight, list: rowHeight,
                                          tiles: compact ? 60 : 70 })[mode] || 100

    // Details' columns; the name takes what is left.
    property real dateWidth: 170
    property real typeWidth: 160
    property real sizeWidth: 96
    property real locationWidth: 240
    readonly property real nameWidth: Math.max(200, width - 24 - dateWidth - typeWidth - sizeWidth - (searchMode ? locationWidth : 0))

    signal activated(var item)
    signal openSelection()
    // items: what was clicked (selected) or [] for the background; x, y in this item.
    signal menuRequested(var items, real x, real y)
    signal selectionMade()
    signal renamed(string path, string name)
    signal navigate(string direction)
    signal zoom(int steps)

    // ---------- Selection ----------

    function isSelected(path) { return selected[path] === true }

    function selectedPaths() {
        return Object.keys(selected).filter(p => selected[p] === true)
    }

    function selectedItems() {
        const out = []
        for (let i = 0; i < folder.count; ++i) {
            const item = folder.get(i)
            if (selected[item.path] === true)
                out.push(item)
        }
        return out
    }

    function changed() {
        selRev++
        selectionMade()
    }

    function selectOnly(index) {
        const item = folder.get(index)
        const next = {}
        if (item.path) {
            next[item.path] = true
            currentPath = item.path
            anchorPath = item.path
        }
        selected = next
        changed()
    }

    function toggle(index) {
        const item = folder.get(index)
        if (!item.path)
            return
        const next = Object.assign({}, selected)
        if (next[item.path])
            delete next[item.path]
        else
            next[item.path] = true
        selected = next
        currentPath = item.path
        anchorPath = item.path
        changed()
    }

    function selectRange(from, to, add) {
        const next = add ? Object.assign({}, selected) : {}
        const a = Math.max(0, Math.min(from, to)), b = Math.max(from, to)
        for (let i = a; i <= b && i < folder.count; ++i)
            next[folder.get(i).path] = true
        selected = next
        currentPath = folder.get(to).path || ""
        changed()
    }

    function selectAll() {
        const next = {}
        for (let i = 0; i < folder.count; ++i)
            next[folder.get(i).path] = true
        selected = next
        changed()
    }

    function selectNone() {
        selected = {}
        changed()
    }

    function invert() {
        const next = {}
        for (let i = 0; i < folder.count; ++i) {
            const path = folder.get(i).path
            if (!selected[path])
                next[path] = true
        }
        selected = next
        changed()
    }

    // After a paste, a new folder or a rename: what was made, selected and shown.
    function selectPaths(paths) {
        const next = {}
        let first = -1
        for (const path of paths) {
            const i = folder.indexOf(path)
            if (i < 0)
                continue
            next[path] = true
            if (first < 0 || i < first)
                first = i
        }
        selected = next
        if (first >= 0) {
            currentPath = folder.get(first).path
            anchorPath = currentPath
            activeView.positionViewAtIndex(first, ItemView.Contain)
        }
        changed()
    }

    // Items gone from the folder leave the selection.
    function prune() {
        let gone = false
        const next = {}
        for (const path of selectedPaths()) {
            if (folder.indexOf(path) >= 0)
                next[path] = true
            else
                gone = true
        }
        if (gone) {
            selected = next
            changed()
        }
    }

    function reset() {
        selected = {}
        currentPath = folder.count > 0 ? folder.get(0).path : ""
        anchorPath = currentPath
        renaming = ""
        list.contentY = list.originY
        grid.contentY = grid.originY
        grid.contentX = grid.originX
        changed()
    }

    function focusView() {
        keys.forceActiveFocus()
    }

    // ---------- Geometry ----------

    function columns() {
        return mode === "details" ? 1 : Math.max(1, Math.floor(grid.width / grid.cellWidth))
    }

    function rows() {
        return Math.max(1, Math.floor(grid.height / grid.cellHeight))
    }

    // Where item i is, in the view's content.
    function itemRect(i) {
        if (mode === "details")
            return Qt.rect(0, i * rowHeight, list.width, rowHeight)
        if (mode === "list") {
            const r = rows()
            return Qt.rect(Math.floor(i / r) * grid.cellWidth, (i % r) * grid.cellHeight, grid.cellWidth, grid.cellHeight)
        }
        const c = columns()
        return Qt.rect((i % c) * grid.cellWidth, Math.floor(i / c) * grid.cellHeight, grid.cellWidth, grid.cellHeight)
    }

    function indexAtPoint(x, y) {
        const v = activeView
        return v.indexAt(x + v.contentX, y + v.contentY)
    }

    // ---------- Renaming ----------

    function startRename(path) {
        const i = folder.indexOf(path)
        if (i < 0)
            return
        selectPaths([path])
        activeView.positionViewAtIndex(i, ItemView.Contain)
        renaming = path
        Qt.callLater(placeRename)
    }

    function placeRename() {
        const i = folder.indexOf(renaming)
        // A row just made has no delegate until the view lays out again.
        if (i >= 0 && !activeView.itemAtIndex(i))
            activeView.forceLayout()
        const item = i >= 0 ? activeView.itemAtIndex(i) : null
        if (!item || !item.nameItem) {
            renaming = ""
            return
        }
        const label = item.nameItem
        const at = label.mapToItem(renameField.parent, 0, 0)
        const iconLayout = mode === "large" || mode === "medium"
        renameField.width = iconLayout ? Math.max(cellWidth - 4, 120) : Math.min(Math.max(label.width + 48, 220), fv.width - at.x - 8)
        renameField.x = iconLayout ? Math.max(4, Math.min(at.x + label.width / 2 - renameField.width / 2, fv.width - renameField.width - 4)) : at.x - 6
        renameField.y = at.y + label.height / 2 - renameField.height / 2
        const entry = folder.get(i)
        renameField.text = entry.name
        renameField.forceActiveFocus()
        // The name without its extension, as Windows selects it.
        const dot = entry.isDir ? -1 : entry.name.lastIndexOf(".")
        renameField.select(0, dot > 0 ? dot : entry.name.length)
    }

    function finishRename(keep) {
        if (renaming === "")
            return
        const path = renaming, text = renameField.text
        renaming = ""
        focusView()
        if (keep)
            renamed(path, text)
    }

    Connections {
        target: folder
        function onListed() { fv.reset() }
        function onCountChanged() {
            fv.prune()
            if (fv.currentPath === "" && folder.count > 0)
                fv.currentPath = folder.get(0).path
        }
    }

    // ---------- Keys ----------

    Item {
        id: keys
        anchors.fill: parent
        focus: true
        activeFocusOnTab: true
        Accessible.role: Accessible.List
        Accessible.name: qsTr("Items")

        property string typed: ""
        Timer { id: typedReset; interval: 1000; onTriggered: keys.typed = "" }

        Keys.onPressed: event => {
            const n = folder.count
            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
            const shift = (event.modifiers & Qt.ShiftModifier) !== 0
            const alt = (event.modifiers & Qt.AltModifier) !== 0
            const current = Math.max(-1, folder.indexOf(fv.currentPath))
            let to = -2
            const c = fv.columns(), r = fv.rows()
            const page = fv.mode === "details" ? Math.max(1, Math.floor(list.height / fv.rowHeight) - 1)
                       : fv.mode === "list" ? r * Math.max(1, Math.floor(grid.width / grid.cellWidth))
                       : c * Math.max(1, Math.floor(grid.height / grid.cellHeight))
            switch (event.key) {
            case Qt.Key_Down: if (alt) return; to = current + (fv.mode === "details" || fv.mode === "list" ? 1 : c); break
            case Qt.Key_Up: if (alt) return; to = current < 0 ? 0 : current - (fv.mode === "details" || fv.mode === "list" ? 1 : c); break
            case Qt.Key_Right: if (alt || fv.mode === "details") return; to = current + (fv.mode === "list" ? r : 1); break
            case Qt.Key_Left: if (alt || fv.mode === "details") return; to = current - (fv.mode === "list" ? r : 1); break
            case Qt.Key_Home: to = 0; break
            case Qt.Key_End: to = n - 1; break
            case Qt.Key_PageDown: to = current + page; break
            case Qt.Key_PageUp: to = current - page; break
            case Qt.Key_Space:
                if (ctrl && current >= 0) { fv.toggle(current); event.accepted = true; return }
                break
            case Qt.Key_Return:
            case Qt.Key_Enter:
                if (alt) return
                if (fv.selectedPaths().length === 0 && current >= 0)
                    fv.selectOnly(current)
                fv.openSelection()
                event.accepted = true
                return
            case Qt.Key_Menu:
                fv.showMenuAtCurrent()
                event.accepted = true
                return
            case Qt.Key_F10:
                if (shift) { fv.showMenuAtCurrent(); event.accepted = true }
                return
            }
            if (to !== -2) {
                event.accepted = true
                if (n === 0)
                    return
                to = Math.max(0, Math.min(n - 1, to))
                if (shift)
                    fv.selectRange(Math.max(0, folder.indexOf(fv.anchorPath)), to, ctrl)
                else if (ctrl)
                    fv.currentPath = folder.get(to).path
                else
                    fv.selectOnly(to)
                fv.activeView.positionViewAtIndex(to, ItemView.Contain)
                return
            }
            // Typing a name's start selects it.
            if (!ctrl && !alt && event.text.length === 1 && event.text.trim() !== "" && n > 0) {
                const fresh = keys.typed === ""
                keys.typed += event.text
                typedReset.restart()
                let found = folder.find(keys.typed, fresh ? current + 1 : Math.max(0, current))
                if (found < 0 && keys.typed.length > 1 && keys.typed.split("").every(ch => ch === keys.typed[0]))
                    found = folder.find(event.text, current + 1)
                if (found >= 0) {
                    fv.selectOnly(found)
                    fv.activeView.positionViewAtIndex(found, ItemView.Contain)
                }
                event.accepted = true
            }
        }
    }

    function showMenuAtCurrent() {
        const i = folder.indexOf(currentPath)
        if (i >= 0 && !isSelected(currentPath))
            selectOnly(i)
        const item = i >= 0 ? activeView.itemAtIndex(i) : null
        const at = item ? item.mapToItem(fv, item.width / 2, item.height / 2) : Qt.point(40, 40)
        menuRequested(i >= 0 ? selectedItems() : [], at.x, at.y)
    }

    // ---------- Mouse ----------

    // One handler over the whole view: clicks, double clicks, the menu, the
    // box drawn to select, hover, and the wheel (Ctrl + wheel zooms, as in
    // Windows).
    component Pointer: MouseArea {
        id: pointer
        required property Flickable view
        anchors.fill: parent
        z: 10
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.BackButton | Qt.ForwardButton | Qt.MiddleButton
        property bool banding: false
        property point start
        property point end
        property var base: ({})
        property real edgeSpeed: 0

        function contentPoint(x, y) { return Qt.point(x + view.contentX - view.originX, y + view.contentY - view.originY) }

        function updateBand() {
            const p = contentPoint(mouseX, mouseY)
            end = p
            const x1 = Math.min(start.x, end.x), x2 = Math.max(start.x, end.x)
            const y1 = Math.min(start.y, end.y), y2 = Math.max(start.y, end.y)
            const next = Object.assign({}, base)
            for (let i = 0; i < folder.count; ++i) {
                const r = fv.itemRect(i)
                // In Details only the name's part of a row counts, as in Windows.
                const right = fv.mode === "details" ? r.x + Math.min(fv.nameWidth, r.width) : r.x + r.width
                if (r.x + 4 < x2 && right - 4 > x1 && r.y + 2 < y2 && r.y + r.height - 2 > y1)
                    next[folder.get(i).path] = true
            }
            fv.selected = next
            fv.selRev++
        }

        onPressed: mouse => {
            fv.finishRename(true)
            fv.focusView()
            if (mouse.button === Qt.BackButton) { fv.navigate("back"); return }
            if (mouse.button === Qt.ForwardButton) { fv.navigate("forward"); return }
            if (mouse.button === Qt.MiddleButton) return
            const i = fv.indexAtPoint(mouse.x, mouse.y)
            const ctrl = (mouse.modifiers & Qt.ControlModifier) !== 0
            const shift = (mouse.modifiers & Qt.ShiftModifier) !== 0
            if (mouse.button === Qt.RightButton) {
                if (i >= 0 && !fv.isSelected(folder.get(i).path))
                    fv.selectOnly(i)
                else if (i < 0 && !ctrl)
                    fv.selectNone()
                const at = pointer.mapToItem(fv, mouse.x, mouse.y)
                fv.menuRequested(i >= 0 ? fv.selectedItems() : [], at.x, at.y)
                return
            }
            if (i < 0) {
                if (!ctrl && !shift)
                    fv.selectNone()
                base = ctrl || shift ? Object.assign({}, fv.selected) : {}
                start = contentPoint(mouse.x, mouse.y)
                end = start
                banding = true
                return
            }
            if (shift)
                fv.selectRange(Math.max(0, folder.indexOf(fv.anchorPath)), i, ctrl)
            else if (ctrl)
                fv.toggle(i)
            else
                fv.selectOnly(i)
        }
        onDoubleClicked: mouse => {
            if (mouse.button !== Qt.LeftButton)
                return
            const i = fv.indexAtPoint(mouse.x, mouse.y)
            if (i >= 0)
                fv.activated(folder.get(i))
        }
        onPositionChanged: mouse => {
            fv.hoverIndex = fv.indexAtPoint(mouse.x, mouse.y)
            if (!banding)
                return
            updateBand()
            // Past an edge, the view scrolls on, as in Windows.
            edgeSpeed = mouse.y < 0 ? mouse.y : mouse.y > height ? mouse.y - height : 0
            if (fv.mode === "list")
                edgeSpeed = mouse.x < 0 ? mouse.x : mouse.x > width ? mouse.x - width : 0
        }
        onReleased: {
            if (banding) {
                banding = false
                edgeSpeed = 0
                fv.selectionMade()
            }
        }
        onCanceled: { banding = false; edgeSpeed = 0 }
        onExited: fv.hoverIndex = -1
        onWheel: wheel => {
            if (wheel.modifiers & Qt.ControlModifier) {
                fv.zoom(wheel.angleDelta.y > 0 ? 1 : -1)
                return
            }
            fv.finishRename(true)
            const horizontal = fv.mode === "list"
            const delta = (wheel.pixelDelta.y !== 0 ? wheel.pixelDelta.y : wheel.angleDelta.y / 120 * fv.rowHeight * 3)
                        || (wheel.pixelDelta.x !== 0 ? wheel.pixelDelta.x : wheel.angleDelta.x / 120 * fv.rowHeight * 3)
            if (horizontal)
                view.contentX = Math.max(view.originX, Math.min(view.contentX - delta, view.originX + view.contentWidth - view.width))
            else
                view.contentY = Math.max(view.originY, Math.min(view.contentY - delta, view.originY + view.contentHeight - view.height))
            if (banding)
                updateBand()
        }

        Timer {
            interval: 30
            repeat: true
            running: pointer.banding && pointer.edgeSpeed !== 0
            onTriggered: {
                const v = pointer.view
                if (fv.mode === "list")
                    v.contentX = Math.max(v.originX, Math.min(v.contentX + pointer.edgeSpeed / 3, v.originX + Math.max(0, v.contentWidth - v.width)))
                else
                    v.contentY = Math.max(v.originY, Math.min(v.contentY + pointer.edgeSpeed / 3, v.originY + Math.max(0, v.contentHeight - v.height)))
                pointer.updateBand()
            }
        }

        // The box being drawn.
        Rectangle {
            visible: pointer.banding && (Math.abs(pointer.end.x - pointer.start.x) > 2 || Math.abs(pointer.end.y - pointer.start.y) > 2)
            x: Math.min(pointer.start.x, pointer.end.x) - pointer.view.contentX + pointer.view.originX
            y: Math.min(pointer.start.y, pointer.end.y) - pointer.view.contentY + pointer.view.originY
            width: Math.abs(pointer.end.x - pointer.start.x)
            height: Math.abs(pointer.end.y - pointer.start.y)
            color: Qt.rgba(fv.accent.r, fv.accent.g, fv.accent.b, 0.18)
            border.color: fv.accent
            border.width: 1
        }
    }

    // How an item's background looks: selected, under the pointer, or not.
    component ItemBackground: Rectangle {
        required property int index
        required property string path
        readonly property bool chosen: fv.selRev >= 0 && fv.selected[path] === true
        radius: Math.min(4, theme.radius)
        color: chosen ? Qt.rgba(fv.accent.r, fv.accent.g, fv.accent.b, keys.activeFocus ? 0.26 : 0.16)
             : fv.hoverIndex === index ? Qt.rgba(fv.tint.r, fv.tint.g, fv.tint.b, 0.06)
             : "transparent"
        border.width: keys.activeFocus && fv.currentPath === path ? 1 : 0
        border.color: chosen ? fv.accent : Qt.rgba(fv.tint.r, fv.tint.g, fv.tint.b, 0.4)
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Details' column headings: click to sort, drag an edge to resize.
        Item {
            id: header
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            visible: fv.mode === "details"

            component Heading: Item {
                id: heading
                property string label
                property string key
                property bool alignRight: false
                property bool resizable: true
                signal resized(real width)
                height: parent.height
                readonly property bool sorted: folder.sortKey === key
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: 4
                    color: headingArea.containsMouse && heading.key !== "" ? Qt.rgba(fv.tint.r, fv.tint.g, fv.tint.b, 0.06) : "transparent"
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    layoutDirection: heading.alignRight ? Qt.RightToLeft : Qt.LeftToRight
                    spacing: 4
                    Label {
                        text: heading.label
                        font.pixelSize: 12
                        opacity: 0.75
                        elide: Text.ElideRight
                        Layout.maximumWidth: heading.width - 34
                    }
                    Icon {
                        visible: heading.sorted
                        path: folder.sortDescending ? FeIcons.chevronDown : "M7 14l5-5 5 5"
                        size: 12
                        color: fv.tint
                    }
                    Item { Layout.fillWidth: true }
                }
                MouseArea {
                    id: headingArea
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: heading.key !== ""
                    onClicked: {
                        if (folder.sortKey === heading.key) {
                            folder.sortDescending = !folder.sortDescending
                        } else {
                            folder.sortKey = heading.key
                            // Newest and biggest first, as Windows starts those.
                            folder.sortDescending = heading.key === "modified" || heading.key === "size"
                        }
                    }
                }
                // The edge between this column and the next.
                Rectangle {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 1
                    height: parent.height * 0.5
                    color: Qt.rgba(fv.tint.r, fv.tint.g, fv.tint.b, 0.15)
                }
                MouseArea {
                    visible: heading.resizable
                    width: 8
                    anchors.right: parent.right
                    anchors.rightMargin: -4
                    height: parent.height
                    cursorShape: Qt.SplitHCursor
                    property real pressX
                    property real startWidth
                    onPressed: mouse => { pressX = mapToItem(header, mouse.x, 0).x; startWidth = heading.width }
                    onPositionChanged: mouse => {
                        if (pressed)
                            heading.resized(Math.max(60, startWidth + mapToItem(header, mouse.x, 0).x - pressX))
                    }
                }
            }

            Row {
                x: 12
                height: parent.height
                Heading { width: fv.nameWidth; label: qsTr("Name"); key: "name"; resizable: false }
                Heading { visible: fv.searchMode; width: fv.locationWidth; label: qsTr("Folder"); key: ""; onResized: w => fv.locationWidth = w }
                Heading { width: fv.dateWidth; label: qsTr("Date modified"); key: "modified"; onResized: w => fv.dateWidth = w }
                Heading { width: fv.typeWidth; label: qsTr("Type"); key: "type"; onResized: w => fv.typeWidth = w }
                Heading { width: fv.sizeWidth; label: qsTr("Size"); key: "size"; alignRight: true; onResized: w => fv.sizeWidth = w }
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            // Details
            ListView {
                id: list
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                visible: fv.mode === "details"
                model: fv.mode === "details" ? folder : null
                interactive: false
                clip: true
                reuseItems: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                onContentYChanged: if (fv.renaming !== "") fv.finishRename(true)

                delegate: Item {
                    id: row
                    required property int index
                    required property string path
                    required property string name
                    required property string displayName
                    required property bool isDir
                    required property bool isLink
                    required property bool isImage
                    required property bool hidden
                    required property string kind
                    required property string typeText
                    required property string sizeText
                    required property string modifiedText
                    required property string location
                    readonly property Item nameItem: nameLabel
                    width: list.width
                    height: fv.rowHeight
                    opacity: hidden || fv.cutPaths.indexOf(path) >= 0 ? 0.55 : 1

                    ItemBackground {
                        index: row.index
                        path: row.path
                        anchors.fill: parent
                        anchors.topMargin: 1
                        anchors.bottomMargin: 1
                    }
                    Row {
                        anchors.fill: parent
                        Item {
                            width: fv.nameWidth
                            height: parent.height
                            FeFileIcon {
                                id: rowIcon
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                size: 18
                                kind: row.kind
                                isLink: row.isLink
                                path: row.path
                            }
                            Label {
                                id: nameLabel
                                anchors.left: rowIcon.right
                                anchors.leftMargin: 8
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: row.displayName
                                elide: Text.ElideRight
                                font.pixelSize: 13
                                opacity: fv.renaming === row.path ? 0 : 1
                            }
                        }
                        Label {
                            visible: fv.searchMode
                            width: fv.locationWidth
                            anchors.verticalCenter: parent.verticalCenter
                            leftPadding: 10
                            rightPadding: 10
                            text: row.location
                            elide: Text.ElideMiddle
                            font.pixelSize: 12
                            opacity: 0.7
                        }
                        Label {
                            width: fv.dateWidth
                            anchors.verticalCenter: parent.verticalCenter
                            leftPadding: 10
                            text: row.modifiedText
                            elide: Text.ElideRight
                            font.pixelSize: 12
                            opacity: 0.7
                        }
                        Label {
                            width: fv.typeWidth
                            anchors.verticalCenter: parent.verticalCenter
                            leftPadding: 10
                            rightPadding: 6
                            text: row.typeText
                            elide: Text.ElideRight
                            font.pixelSize: 12
                            opacity: 0.7
                        }
                        Label {
                            width: fv.sizeWidth
                            anchors.verticalCenter: parent.verticalCenter
                            rightPadding: 10
                            horizontalAlignment: Text.AlignRight
                            text: row.sizeText
                            font.pixelSize: 12
                            opacity: 0.7
                        }
                    }
                }

                Pointer { parent: list; view: list }
            }

            // Icons, List and Tiles
            GridView {
                id: grid
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.topMargin: 8
                anchors.rightMargin: 4
                visible: fv.mode !== "details"
                model: fv.mode !== "details" ? folder : null
                interactive: false
                clip: true
                reuseItems: true
                boundsBehavior: Flickable.StopAtBounds
                flow: fv.mode === "list" ? GridView.FlowTopToBottom : GridView.FlowLeftToRight
                cellWidth: fv.cellWidth
                cellHeight: fv.cellHeight
                ScrollBar.vertical: ScrollBar { policy: fv.mode === "list" ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded }
                ScrollBar.horizontal: ScrollBar { policy: fv.mode === "list" ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }
                onContentYChanged: if (fv.renaming !== "") fv.finishRename(true)
                onContentXChanged: if (fv.renaming !== "") fv.finishRename(true)

                delegate: Item {
                    id: cell
                    required property int index
                    required property string path
                    required property string name
                    required property string displayName
                    required property bool isDir
                    required property bool isLink
                    required property bool isImage
                    required property bool hidden
                    required property string kind
                    required property string typeText
                    required property string sizeText
                    required property string modifiedText
                    required property string location
                    readonly property bool iconLayout: fv.mode === "large" || fv.mode === "medium"
                    readonly property Item nameItem: iconLayout ? bigName : fv.mode === "tiles" ? tileName : smallName
                    width: grid.cellWidth
                    height: grid.cellHeight
                    opacity: hidden || fv.cutPaths.indexOf(path) >= 0 ? 0.55 : 1

                    ItemBackground {
                        index: cell.index
                        path: cell.path
                        anchors.fill: parent
                        anchors.margins: 2
                    }

                    // Large and Medium icons: the icon, the name under it.
                    Column {
                        visible: cell.iconLayout
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 6
                        spacing: 4
                        width: parent.width - 10
                        FeFileIcon {
                            anchors.horizontalCenter: parent.horizontalCenter
                            size: fv.iconSize
                            kind: cell.kind
                            isLink: cell.isLink
                            isImage: cell.isImage
                            path: cell.path
                            thumbnail: cell.iconLayout
                        }
                        Label {
                            id: bigName
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: cell.displayName
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            font.pixelSize: 12
                            opacity: fv.renaming === cell.path ? 0 : 1
                        }
                    }

                    // Small icons and List: a line each.
                    Row {
                        visible: fv.mode === "small" || fv.mode === "list"
                        anchors.verticalCenter: parent.verticalCenter
                        x: 8
                        spacing: 8
                        FeFileIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            size: 18
                            kind: cell.kind
                            isLink: cell.isLink
                            path: cell.path
                        }
                        Label {
                            id: smallName
                            anchors.verticalCenter: parent.verticalCenter
                            width: cell.width - 46
                            text: cell.displayName
                            elide: Text.ElideRight
                            font.pixelSize: 13
                            opacity: fv.renaming === cell.path ? 0 : 1
                        }
                    }

                    // Tiles: the icon, then the name, the type and the size.
                    Row {
                        visible: fv.mode === "tiles"
                        anchors.verticalCenter: parent.verticalCenter
                        x: 8
                        spacing: 10
                        FeFileIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            size: fv.iconSize
                            kind: cell.kind
                            isLink: cell.isLink
                            isImage: cell.isImage
                            path: cell.path
                            thumbnail: fv.mode === "tiles"
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            width: cell.width - fv.iconSize - 34
                            spacing: 1
                            Label {
                                id: tileName
                                width: parent.width
                                text: cell.displayName
                                elide: Text.ElideRight
                                font.pixelSize: 13
                                opacity: fv.renaming === cell.path ? 0 : 1
                            }
                            Label {
                                width: parent.width
                                text: fv.searchMode && cell.location !== "" ? cell.location : cell.typeText
                                elide: Text.ElideMiddle
                                font.pixelSize: 12
                                opacity: 0.65
                            }
                            Label {
                                width: parent.width
                                visible: text !== "" && !fv.compact
                                text: cell.sizeText
                                font.pixelSize: 12
                                opacity: 0.65
                            }
                        }
                    }
                }

                Pointer { parent: grid; view: grid }
            }

            // Empty, missing, or nothing found.
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 48
                width: Math.min(parent.width - 48, 520)
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: folder.count === 0 && !folder.searching
                text: folder.error !== "" ? folder.error
                    : fv.searchMode ? qsTr("No items match your search.")
                    : folder.unfilteredCount > 0 ? qsTr("No items match the filter.")
                    : qsTr("This folder is empty.")
                opacity: 0.65
            }

            BusyIndicator {
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 8
                width: 32
                height: 32
                running: folder.searching
                visible: running
            }

            TextField {
                id: renameField
                visible: fv.renaming !== ""
                z: 20
                font.pixelSize: 13
                selectByMouse: true
                topPadding: 4
                bottomPadding: 4
                Material.containerStyle: Material.Outlined
                implicitHeight: 30
                Keys.onReturnPressed: fv.finishRename(true)
                Keys.onEnterPressed: fv.finishRename(true)
                Keys.onEscapePressed: fv.finishRename(false)
                onActiveFocusChanged: if (!activeFocus && fv.renaming !== "") fv.finishRename(true)
            }
        }
    }
}
