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
    // A menu is open or still fading out (FileExplorer's popupOpen).
    property bool menuOpen: false
    // Renaming was chosen from a menu that isn't gone yet. As it goes it gives
    // the keys back to the files, which is not the user leaving the name.
    property bool renamingFromMenu: false
    onMenuOpenChanged: if (!menuOpen) Qt.callLater(menuGone)
    function menuGone() {
        if (!renamingFromMenu || menuOpen)
            return
        renamingFromMenu = false
        if (renaming !== "")
            renameField.forceActiveFocus()
    }
    property int hoverIndex: -1
    readonly property string hoverPath: hoverIndex >= 0 && folder.count > 0 ? folder.pathAt(hoverIndex) : ""
    readonly property bool searchMode: folder.search !== ""
    readonly property bool grouped: folder.groupKey !== ""
    readonly property Item activeView: grouped ? groups : mode === "details" ? list : grid
    // List runs down, then across, unless it is grouped.
    readonly property bool sideways: mode === "list" && !grouped
    readonly property bool keysHere: keys.activeFocus
    readonly property int count: folder.count

    readonly property real rowHeight: compact ? 26 : 32
    readonly property real iconSize: ({ large: 96, medium: 48, small: 18, list: 18, details: 18, tiles: 44 })[mode] || 18
    readonly property real cellWidth: ({ large: 140, medium: 104, small: 240, list: 280, tiles: 300 })[mode] || 140
    readonly property real cellHeight: ({ large: 156, medium: 104, small: rowHeight, list: rowHeight,
                                          tiles: compact ? 60 : 70 })[mode] || 100

    // Details' columns, as Windows has them: right-click the headings to
    // choose which show, drag one to move it, drag an edge to resize. Name
    // is always first. Kept in file-explorer.ini.
    readonly property var columnDefs: ({
        location: { label: qsTr("Folder"), menuLabel: qsTr("Folder (search results)"), role: "location", sort: "", width: 240, searchOnly: true },
        modified: { label: qsTr("Date modified"), role: "modifiedText", sort: "modified", width: 170 },
        created: { label: qsTr("Date created"), role: "createdText", sort: "created", width: 170 },
        type: { label: qsTr("Type"), role: "typeText", sort: "type", width: 160 },
        size: { label: qsTr("Size"), role: "sizeText", sort: "size", width: 96, right: true },
        extension: { label: qsTr("Extension"), role: "suffix", sort: "", width: 90 },
        owner: { label: qsTr("Owner"), role: "owner", sort: "", width: 110 },
        permissions: { label: qsTr("Permissions"), role: "permissions", sort: "", width: 120, mono: true }
    })
    readonly property var defaultColumns: [
        { id: "location", width: 240, shown: true }, { id: "modified", width: 170, shown: true },
        { id: "type", width: 160, shown: true }, { id: "size", width: 96, shown: true },
        { id: "created", width: 170, shown: false }, { id: "extension", width: 90, shown: false },
        { id: "owner", width: 110, shown: false }, { id: "permissions", width: 120, shown: false }
    ]
    property var columns: loadColumns()
    readonly property var shownColumns: columns.filter(c => c.shown && (!columnDefs[c.id].searchOnly || searchMode))
    // Widths while an edge is dragged: kept apart from the columns
    // themselves, whose headings would be made again with each step (and
    // the drag lost); saved into them when it is let go.
    property var liveWidths: ({})
    function widthOf(column) {
        return liveWidths[column.id] !== undefined ? liveWidths[column.id] : column.width
    }
    readonly property real columnsWidth: shownColumns.reduce((sum, c) => sum + widthOf(c), 0)
    // Name fills what the others leave until its edge is dragged; then it
    // keeps its width like the rest (Reset columns lets it fill again).
    property real nameColumnWidth: Number(explorer.setting("details/nameWidth", 0)) || 0
    readonly property real nameWidth: nameColumnWidth > 0 ? nameColumnWidth : Math.max(220, list.width - columnsWidth)
    readonly property real rowWidth: nameWidth + columnsWidth
    // A heading being dragged to a new place: its id and where the pointer is.
    property string draggingColumn: ""
    property real dragX: 0

    function loadColumns() {
        let saved = []
        try {
            saved = JSON.parse(explorer.setting("details/columns", "[]"))
        } catch (e) {
            saved = []
        }
        // What was kept, in its order, then any column it didn't know.
        const known = saved.filter(c => c && columnDefs[c.id] !== undefined)
        for (const c of defaultColumns)
            if (!known.some(k => k.id === c.id))
                known.push(Object.assign({}, c))
        return known
    }

    function saveColumns(next) {
        columns = next
        explorer.setSetting("details/columns", JSON.stringify(next))
    }

    function toggleColumn(id) {
        saveColumns(columns.map(c => c.id === id ? Object.assign({}, c, { shown: !c.shown }) : c))
    }

    function resizeColumn(id, width) {
        const next = Object.assign({}, liveWidths)
        next[id] = Math.round(width)
        liveWidths = next
    }

    // The widths dragged to, kept.
    function keepWidths() {
        const widths = liveWidths
        liveWidths = {}
        saveColumns(columns.map(c => widths[c.id] !== undefined ? Object.assign({}, c, { width: widths[c.id] }) : c))
        explorer.setSetting("details/nameWidth", nameColumnWidth)
    }

    // Moves a column before another (or to the end: before "").
    function moveColumn(id, before) {
        if (id === before)
            return
        const moving = columns.find(c => c.id === id)
        const rest = columns.filter(c => c.id !== id)
        const at = before === "" ? rest.length : rest.findIndex(c => c.id === before)
        rest.splice(at < 0 ? rest.length : at, 0, moving)
        saveColumns(rest)
    }

    // Where a dragged heading would land: the column it goes before, and the
    // x of the line that shows it.
    function dropAt(x) {
        let left = nameWidth
        for (const c of shownColumns) {
            if (x < left + widthOf(c) / 2)
                return { before: c.id, x: left }
            left += widthOf(c)
        }
        return { before: "", x: left }
    }

    signal activated(var item)
    signal openSelection()
    // items: what was clicked (selected) or [] for the background; x, y in this item.
    // full: Windows' full menu at once (Shift + right-click, Shift + F10).
    signal menuRequested(var items, real x, real y, bool full)
    signal selectionMade()
    signal renamed(string path, string name)
    signal navigate(string direction)
    signal zoom(int steps)
    // A middle click on a folder: File Explorer opens it in a tab behind this one.
    signal openedInTab(string path)

    // ---------- Tabs ----------

    // What a tab keeps of its view while another is in front, and putting it
    // back (once the folder and the layout are the tab's again).
    function keep() {
        const v = activeView
        return { selected: selected, currentPath: currentPath, anchorPath: anchorPath,
                 x: v.contentX - v.originX, y: v.contentY - v.originY, width: v.width, height: v.height,
                 first: Math.max(0, v.indexAt(v.contentX + 2, v.contentY + 2)) }
    }

    function putBack(kept) {
        const v = activeView
        selected = kept.selected
        currentPath = kept.currentPath
        anchorPath = kept.anchorPath
        prune()
        v.forceLayout()
        // The window made another size meanwhile: icons lie differently.
        if (mode !== "details" && (v.width !== kept.width || v.height !== kept.height)) {
            v.positionViewAtIndex(kept.first, GridView.Beginning)
        } else {
            v.contentX = v.originX + Math.max(0, Math.min(kept.x, v.contentWidth - v.width))
            v.contentY = v.originY + Math.max(0, Math.min(kept.y, v.contentHeight - v.height))
        }
        changed()
    }

    // ---------- Selection ----------

    function isSelected(path) { return selected[path] === true }

    function selectedPaths() {
        return Object.keys(selected).filter(p => selected[p] === true)
    }

    function selectedItems() {
        const out = []
        for (let i = 0; i < folder.count; ++i) {
            if (selected[folder.pathAt(i)] === true)
                out.push(folder.get(i))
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
            if (!grouped || !folder.layout.folded(i))
                next[folder.pathAt(i)] = true
        selected = next
        currentPath = folder.get(to).path || ""
        changed()
    }

    // A group's files, with a click on its heading.
    function selectGroup(group, add) {
        const next = add ? Object.assign({}, selected) : {}
        for (const i of folder.layout.rowsOf(group))
            next[folder.pathAt(i)] = true
        selected = next
        currentPath = ""
        groups.current = groups.groups[group].id
        changed()
    }

    function selectAll() {
        const next = {}
        for (let i = 0; i < folder.count; ++i)
            next[folder.pathAt(i)] = true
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
            const path = folder.pathAt(i)
            if (!selected[path])
                next[path] = true
        }
        selected = next
        changed()
    }

    // After a paste, a new folder or a rename: what was made, selected and shown.
    // (A server that is still answering: once it has.)
    property var selectLater: []
    property string renameLater: ""
    Connections {
        target: folder
        function onArrived() {
            const paths = fv.selectLater, name = fv.renameLater
            fv.selectLater = []
            fv.renameLater = ""
            if (name !== "")
                fv.startRename(name)
            else if (paths.length > 0)
                fv.selectPaths(paths)
        }
        function onPathChanged() { fv.selectLater = []; fv.renameLater = "" }
    }
    function selectPaths(paths) {
        if (folder.loading)
            selectLater = paths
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
        groups.contentY = 0
        groups.contentX = 0
        groups.current = ""
        changed()
    }

    function focusView() {
        keys.forceActiveFocus()
    }

    // ---------- Geometry ----------

    onCurrentPathChanged: if (currentPath !== "") groups.current = ""

    function columnCount() {
        if (grouped)
            return groups.columns
        return mode === "details" ? 1 : Math.max(1, Math.floor(grid.width / grid.cellWidth))
    }

    function rows() {
        return Math.max(1, Math.floor(grid.height / grid.cellHeight))
    }

    // Where item i is, in the view's content.
    function itemRect(i) {
        if (grouped)
            return folder.layout.itemRect(i)
        if (mode === "details")
            return Qt.rect(0, i * rowHeight, rowWidth, rowHeight)
        if (mode === "list") {
            const r = rows()
            return Qt.rect(Math.floor(i / r) * grid.cellWidth, (i % r) * grid.cellHeight, grid.cellWidth, grid.cellHeight)
        }
        const c = columnCount()
        return Qt.rect((i % c) * grid.cellWidth, Math.floor(i / c) * grid.cellHeight, grid.cellWidth, grid.cellHeight)
    }

    function indexAtPoint(x, y) {
        const v = activeView
        return v.indexAt(x + v.contentX, y + v.contentY)
    }

    // ---------- Renaming ----------

    function startRename(path) {
        const i = folder.indexOf(path)
        if (i < 0 && folder.loading)
            renameLater = path
        if (i < 0)
            return
        selectPaths([path])
        activeView.positionViewAtIndex(i, ItemView.Contain)
        renaming = path
        renamingFromMenu = menuOpen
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
        // Within the name's own room (Details' Name column, a tile, a line),
        // as in Windows: never over the next column.
        renameField.width = iconLayout ? Math.max(cellWidth - 4, 120) : Math.max(label.width + 12, 80)
        renameField.x = iconLayout ? Math.max(4, Math.min(at.x + label.width / 2 - renameField.width / 2, fv.width - renameField.width - 4)) : at.x - 6
        renameField.y = at.y + label.height / 2 - renameField.height / 2
        const entry = folder.get(i)
        // A shortcut by the Name it shows (Shortcuts.rename).
        const name = entry.appIcon !== "" && !entry.isLink ? entry.displayName : entry.name
        renameField.text = name
        renameField.forceActiveFocus()
        // The name without its extension, as Windows selects it.
        const dot = entry.isDir || name !== entry.name ? -1 : name.lastIndexOf(".")
        renameField.select(0, dot > 0 ? dot : name.length)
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

    // Among groups the arrows go by what is on screen, headings too: ← and →
    // fold and unfold one, Space selects its files.
    function groupKey(event, ctrl, shift) {
        const row = folder.indexOf(currentPath)
        const group = row < 0 ? folder.layout.groupOfId(groups.current) : -1
        const right = LayoutMirroring.enabled ? Qt.Key_Left : Qt.Key_Right
        if (group >= 0) {
            const folded = groups.groups[group].folded
            if (event.key === Qt.Key_Right || event.key === Qt.Key_Left) {
                folder.layout.fold(group, event.key !== right)
                return true
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (event.modifiers & Qt.AltModifier)
                    return false
                folder.layout.fold(group, !folded)
                return true
            }
            if (event.key === Qt.Key_Space) {
                selectGroup(group, ctrl)
                return true
            }
        }
        const way = ({ [Qt.Key_Up]: "up", [Qt.Key_Down]: "down", [Qt.Key_Home]: "home", [Qt.Key_End]: "end",
                       [Qt.Key_PageUp]: "pageup", [Qt.Key_PageDown]: "pagedown",
                       [Qt.Key_Left]: groups.columns > 1 ? "left" : "", [Qt.Key_Right]: groups.columns > 1 ? "right" : "" })[event.key]
        if (!way || (event.modifiers & Qt.AltModifier))
            return false
        const page = groups.height - groups.cellHeight
        let to = folder.layout.step(way, row, group, page)
        // Shift selects on past a heading.
        for (let i = 0; shift && to.row < 0 && i < groups.groups.length; ++i) {
            const on = folder.layout.step(way === "up" || way === "left" ? way : "down", -1, to.group, page)
            if (on.group === to.group)
                return true
            to = on
        }
        if (to.row >= 0) {
            if (shift)
                selectRange(Math.max(0, folder.indexOf(anchorPath)), to.row, ctrl)
            else if (ctrl)
                currentPath = folder.pathAt(to.row)
            else
                selectOnly(to.row)
            groups.positionViewAtIndex(to.row, ItemView.Contain)
        } else if (to.group >= 0) {
            if (!ctrl)
                selectNone()
            currentPath = ""
            groups.current = groups.groups[to.group].id
            groups.showHeading(to.group)
        }
        return true
    }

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
            if (fv.grouped && fv.groupKey(event, ctrl, shift)) {
                event.accepted = true
                return
            }
            const current = Math.max(-1, folder.indexOf(fv.currentPath))
            let to = -2
            const c = fv.columnCount(), r = fv.rows()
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
                fv.showMenuAtCurrent(false)
                event.accepted = true
                return
            case Qt.Key_F10:
                if (shift) { fv.showMenuAtCurrent(true); event.accepted = true }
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

    function showMenuAtCurrent(full) {
        const i = folder.indexOf(currentPath)
        if (i >= 0 && !isSelected(currentPath))
            selectOnly(i)
        const item = i >= 0 ? activeView.itemAtIndex(i) : null
        const at = item ? item.mapToItem(fv, item.width / 2, item.height / 2) : Qt.point(40, 40)
        menuRequested(i >= 0 ? selectedItems() : [], at.x, at.y, full === true)
    }

    // ---------- Dragging files ----------

    // Files can be dragged out (not from a file dialog).
    property bool canDrag: true
    FeDragSource { id: dragSource }

    // Dropped on (FeDrops): a folder in the list, else the one it shows. In
    // Details a folder is its name's part of the row, as in Windows; the
    // rest is room to drop in a folder full of folders.
    property string dropLight: ""
    function dropTargetAt(x, y) {
        const p = activeView.mapFromItem(fv, x, y)
        const i = p.x < 0 || p.y < 0 || (mode === "details" && p.x + activeView.contentX - activeView.originX > nameWidth) ? -1 : indexAtPoint(p.x, p.y)
        const item = i >= 0 ? folder.get(i) : null
        if (item && item.isDir && explorer.drag.paths.indexOf(item.path) < 0)
            return { path: item.path, light: item.path, open: item.path }
        // Search results are in many folders: none to drop into.
        return searchMode ? null : { path: folder.path, light: "", open: "" }
    }
    // Near an edge, the view scrolls on.
    function dropScroll(x, y) {
        const v = activeView, p = v.mapFromItem(fv, x, y)
        const at = sideways ? p.x : p.y, room = sideways ? v.width : v.height
        const step = at < 28 ? -12 : at > room - 28 ? 12 : 0
        if (step === 0)
            return
        if (sideways)
            v.contentX = Math.max(v.originX, Math.min(v.contentX + step, v.originX + Math.max(0, v.contentWidth - v.width)))
        else
            v.contentY = Math.max(v.originY, Math.min(v.contentY + step, v.originY + Math.max(0, v.contentHeight - v.height)))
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
        // The item pressed, to drag it; and whether letting go selects it
        // alone (one of several selected, pressed: they may all be dragged).
        property string held: ""
        property point heldAt
        property bool alone: false

        function contentPoint(x, y) { return Qt.point(x + view.contentX - view.originX, y + view.contentY - view.originY) }

        function updateBand() {
            const p = contentPoint(mouseX, mouseY)
            end = p
            const x1 = Math.min(start.x, end.x), x2 = Math.max(start.x, end.x)
            const y1 = Math.min(start.y, end.y), y2 = Math.max(start.y, end.y)
            const next = Object.assign({}, base)
            if (fv.grouped) {
                // In Details only the name's part of a row counts, as below.
                const wide = fv.mode === "details" && x1 > fv.nameWidth ? [] : folder.layout.rowsIn(Qt.rect(x1, y1, x2 - x1, y2 - y1))
                for (const i of wide)
                    next[folder.pathAt(i)] = true
            } else for (let i = 0; i < folder.count; ++i) {
                const r = fv.itemRect(i)
                // In Details only the name's part of a row counts, as in Windows.
                const right = fv.mode === "details" ? r.x + Math.min(fv.nameWidth, r.width) : r.x + r.width
                if (r.x + 4 < x2 && right - 4 > x1 && r.y + 2 < y2 && r.y + r.height - 2 > y1)
                    next[folder.get(i).path] = true
            }
            fv.selected = next
            fv.selRev++
        }

        // A second, slower click on the name of the one thing selected renames
        // it, as in Windows (not a double click, nor the click that focused).
        function onName(i, x, y) {
            const item = view.itemAtIndex(i)
            if (!item || !item.nameItem)
                return false
            const label = item.nameItem
            const p = pointer.mapToItem(label, x, y)
            const iconLayout = fv.mode === "large" || fv.mode === "medium"
            const right = iconLayout ? label.width : Math.min(label.width, label.paintedWidth + 6)
            return p.x >= -2 && p.x <= right && p.y >= -2 && p.y <= label.height + 2
        }
        Timer {
            id: slowRename
            property string path: ""
            interval: Qt.styleHints.mouseDoubleClickInterval + 150
            onTriggered: {
                if (fv.renaming === "" && fv.selectedPaths().length === 1 && fv.isSelected(path))
                    fv.startRename(path)
            }
        }

        onPressed: mouse => {
            scroller.stop()
            const hadFocus = keys.activeFocus
            const wasOnly = fv.selectedPaths().length === 1 ? fv.selectedPaths()[0] : ""
            slowRename.stop()
            held = ""
            alone = false
            fv.finishRename(true)
            fv.focusView()
            if (mouse.button === Qt.BackButton) { fv.navigate("back"); return }
            if (mouse.button === Qt.ForwardButton) { fv.navigate("forward"); return }
            const i = fv.indexAtPoint(mouse.x, mouse.y)
            if (mouse.button === Qt.MiddleButton) {
                if (i >= 0 && folder.get(i).isDir)
                    fv.openedInTab(folder.get(i).path)
                return
            }
            const ctrl = (mouse.modifiers & Qt.ControlModifier) !== 0
            const shift = (mouse.modifiers & Qt.ShiftModifier) !== 0
            const heading = fv.grouped && mouse.button === Qt.LeftButton ? folder.layout.headingAt(contentPoint(mouse.x, mouse.y).y) : -1
            if (heading >= 0) {
                // Its arrow folds; the rest of it selects what is under it.
                if (contentPoint(mouse.x, mouse.y).x < 26)
                    foldHeading(heading)
                else
                    fv.selectGroup(heading, ctrl)
                return
            }
            if (mouse.button === Qt.RightButton) {
                if (i >= 0 && !fv.isSelected(folder.get(i).path))
                    fv.selectOnly(i)
                else if (i < 0 && !ctrl)
                    fv.selectNone()
                const at = pointer.mapToItem(fv, mouse.x, mouse.y)
                fv.menuRequested(i >= 0 ? fv.selectedItems() : [], at.x, at.y, shift)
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
            held = folder.get(i).path
            heldAt = Qt.point(mouse.x, mouse.y)
            if (shift)
                fv.selectRange(Math.max(0, folder.indexOf(fv.anchorPath)), i, ctrl)
            else if (ctrl)
                fv.toggle(i)
            else if (fv.isSelected(held))
                alone = true
            else
                fv.selectOnly(i)
            if (!ctrl && !shift && hadFocus && wasOnly !== "" && wasOnly === folder.get(i).path && onName(i, mouse.x, mouse.y)) {
                slowRename.path = wasOnly
                slowRename.restart()
            }
        }
        function foldHeading(group) {
            folder.layout.fold(group, !groups.groups[group].folded)
        }
        onDoubleClicked: mouse => {
            slowRename.stop()
            if (mouse.button !== Qt.LeftButton)
                return
            const heading = fv.grouped ? folder.layout.headingAt(contentPoint(mouse.x, mouse.y).y) : -1
            if (heading >= 0) {
                // (Its arrow has folded with each press.)
                if (contentPoint(mouse.x, mouse.y).x >= 26)
                    foldHeading(heading)
                return
            }
            const i = fv.indexAtPoint(mouse.x, mouse.y)
            if (i >= 0)
                fv.activated(folder.get(i))
        }
        onPositionChanged: mouse => {
            if (pressed)
                slowRename.stop()
            fv.hoverIndex = fv.indexAtPoint(mouse.x, mouse.y)
            groups.hovered = fv.grouped && !pressed ? folder.layout.headingAt(contentPoint(mouse.x, mouse.y).y) : -1
            if (held !== "" && pressed && fv.canDrag
                && Math.abs(mouse.x - heldAt.x) + Math.abs(mouse.y - heldAt.y) >= Qt.styleHints.startDragDistance) {
                const i = folder.indexOf(held)
                held = ""
                alone = false
                if (i < 0)
                    return
                // Ctrl + press took it out of the selection: dragged, it is in.
                if (!fv.isSelected(folder.get(i).path))
                    fv.toggle(i)
                dragSource.start(folder.get(i), fv.selectedPaths(), fv.iconSize, pointer)
                return
            }
            if (!banding)
                return
            updateBand()
            // Past an edge, the view scrolls on, as in Windows.
            edgeSpeed = mouse.y < 0 ? mouse.y : mouse.y > height ? mouse.y - height : 0
            if (fv.sideways)
                edgeSpeed = mouse.x < 0 ? mouse.x : mouse.x > width ? mouse.x - width : 0
        }
        onReleased: {
            const i = alone ? folder.indexOf(held) : -1
            held = ""
            alone = false
            if (i >= 0)
                fv.selectOnly(i)
            if (banding) {
                banding = false
                edgeSpeed = 0
                fv.selectionMade()
            }
        }
        onCanceled: { banding = false; edgeSpeed = 0; held = ""; alone = false }
        onExited: { fv.hoverIndex = -1; groups.hovered = -1 }
        onWheel: wheel => {
            if (wheel.modifiers & Qt.ControlModifier) {
                if (wheel.angleDelta.y !== 0)
                    fv.zoom(wheel.angleDelta.y > 0 ? 1 : -1)
                return
            }
            if (wheel.phase === Qt.ScrollEnd) {
                scroller.letGo()
                return
            }
            fv.finishRename(true)
            // (On Wayland a wheel's notch has pixels too, 15 of them: half a row.
            // Only fingers begin and end.)
            const hand = wheel.phase !== Qt.NoScrollPhase && (wheel.pixelDelta.y !== 0 || wheel.pixelDelta.x !== 0)
            const horizontal = fv.sideways || (fv.mode === "details" && ((wheel.modifiers & Qt.ShiftModifier) || (wheel.angleDelta.y === 0 && wheel.angleDelta.x !== 0)))
            // A touchpad's are tiny on Wayland: as far as in other programs (GTK's factor).
            const delta = hand ? (wheel.pixelDelta.y || wheel.pixelDelta.x) * 2.5
                               : (wheel.angleDelta.y || wheel.angleDelta.x) / 120 * fv.rowHeight * 3
            if (delta !== 0)
                scroller.push(-delta, horizontal, hand)
        }
        FeScroll {
            id: scroller
            view: pointer.view
            // What lies under the pointer now.
            onSettled: if (pointer.containsMouse && !pointer.pressed) fv.hoverIndex = fv.indexAtPoint(pointer.mouseX, pointer.mouseY)
        }
        Connections {
            target: pointer.view
            enabled: pointer.banding && scroller.moving
            function onContentYChanged() { pointer.updateBand() }
            function onContentXChanged() { pointer.updateBand() }
        }

        Timer {
            interval: 30
            repeat: true
            running: pointer.banding && pointer.edgeSpeed !== 0
            onTriggered: {
                const v = pointer.view
                if (fv.sideways)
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
        color: fv.dropLight === path ? Qt.rgba(fv.accent.r, fv.accent.g, fv.accent.b, 0.4)
             : chosen ? Qt.rgba(fv.accent.r, fv.accent.g, fv.accent.b, keys.activeFocus ? 0.26 : 0.16)
             : fv.hoverPath === path && path !== "" ? Qt.rgba(fv.tint.r, fv.tint.g, fv.tint.b, 0.06)
             : "transparent"
        border.width: keys.activeFocus && fv.currentPath === path ? 1 : 0
        border.color: chosen ? fv.accent : Qt.rgba(fv.tint.r, fv.tint.g, fv.tint.b, 0.4)
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Details' column headings: click to sort, drag one to move it, drag an
        // edge to resize, right-click to choose which show.
        Item {
            id: header
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            visible: fv.mode === "details"
            clip: true

            component Heading: Item {
                id: heading
                property string label
                property string key
                property string columnId: ""
                property bool alignRight: false
                property bool resizable: true
                signal resized(real width)
                height: parent.height
                opacity: fv.draggingColumn !== "" && fv.draggingColumn === columnId ? 0.45 : 1
                readonly property bool sorted: key !== "" && folder.sortKey === key
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: 4
                    color: headingArea.containsMouse && fv.draggingColumn === "" ? Qt.rgba(fv.tint.r, fv.tint.g, fv.tint.b, 0.06) : "transparent"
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
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    property real pressX
                    property bool dragging: false
                    onPressed: mouse => {
                        pressX = mapToItem(header, mouse.x, 0).x
                        dragging = false
                        if (mouse.button === Qt.RightButton) {
                            const at = mapToItem(fv, mouse.x, mouse.y)
                            columnMenu.openAt(fv, at.x, at.y)
                        }
                    }
                    onPositionChanged: mouse => {
                        if (!pressed || heading.columnId === "" || !(pressedButtons & Qt.LeftButton))
                            return
                        const x = mapToItem(header, mouse.x, 0).x
                        if (!dragging && Math.abs(x - pressX) > 6) {
                            dragging = true
                            fv.draggingColumn = heading.columnId
                        }
                        if (dragging)
                            fv.dragX = x - headingRow.x
                    }
                    onReleased: mouse => {
                        if (dragging) {
                            fv.moveColumn(heading.columnId, fv.dropAt(fv.dragX).before)
                            fv.draggingColumn = ""
                            dragging = false
                            return
                        }
                        if (mouse.button !== Qt.LeftButton || heading.key === "")
                            return
                        if (folder.sortKey === heading.key) {
                            folder.sortDescending = !folder.sortDescending
                        } else {
                            folder.sortKey = heading.key
                            // Newest and biggest first, as Windows starts those.
                            folder.sortDescending = heading.key === "modified" || heading.key === "created" || heading.key === "size"
                        }
                    }
                    onCanceled: { dragging = false; fv.draggingColumn = "" }
                }
                // The edge between this column and the next.
                Rectangle {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 1
                    height: parent.height * 0.5
                    color: Qt.rgba(fv.tint.r, fv.tint.g, fv.tint.b, 0.15)
                }
                // Inside the heading, not over the next one, which is drawn
                // on top and would take the press to move its column instead.
                MouseArea {
                    visible: heading.resizable
                    width: 8
                    anchors.right: parent.right
                    height: parent.height
                    cursorShape: Qt.SplitHCursor
                    property real pressX
                    property real startWidth
                    onPressed: mouse => { pressX = mapToItem(header, mouse.x, 0).x; startWidth = heading.width }
                    onPositionChanged: mouse => {
                        if (pressed)
                            heading.resized(Math.max(60, startWidth + mapToItem(header, mouse.x, 0).x - pressX))
                    }
                    onReleased: fv.keepWidths()
                    // A double click on the edge goes back to the width it began with.
                    onDoubleClicked: {
                        if (heading.columnId === "") {
                            fv.nameColumnWidth = 0
                        } else {
                            const def = fv.defaultColumns.find(c => c.id === heading.columnId)
                            fv.resizeColumn(heading.columnId, def ? def.width : 120)
                        }
                        fv.keepWidths()
                    }
                }
            }

            // Right-click on the background of the headings too.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                onPressed: mouse => {
                    const at = mapToItem(fv, mouse.x, mouse.y)
                    columnMenu.openAt(fv, at.x, at.y)
                }
            }

            Row {
                id: headingRow
                x: 12 - (fv.grouped ? groups.contentX : list.contentX)
                height: parent.height
                Heading {
                    width: fv.nameWidth
                    label: qsTr("Name")
                    key: "name"
                    onResized: w => fv.nameColumnWidth = Math.round(w)
                }
                Repeater {
                    model: fv.shownColumns
                    delegate: Heading {
                        required property var modelData
                        width: fv.widthOf(modelData)
                        columnId: modelData.id
                        label: fv.columnDefs[modelData.id].label
                        key: fv.columnDefs[modelData.id].sort
                        alignRight: fv.columnDefs[modelData.id].right === true
                        onResized: w => fv.resizeColumn(modelData.id, w)
                    }
                }
            }

            // Where a dragged heading would go.
            Rectangle {
                visible: fv.draggingColumn !== ""
                x: headingRow.x + fv.dropAt(fv.dragX).x - 1
                width: 3
                height: parent.height
                radius: 1.5
                color: theme.accent
            }
        }

        FeMenu {
            id: columnMenu
            Repeater {
                model: fv.columns
                delegate: MenuItem {
                    required property var modelData
                    text: fv.columnDefs[modelData.id].menuLabel || fv.columnDefs[modelData.id].label
                    checkable: true
                    checked: modelData.shown
                    onTriggered: fv.toggleColumn(modelData.id)
                }
            }
            MenuSeparator {}
            MenuItem {
                text: qsTr("Reset columns")
                onTriggered: {
                    fv.saveColumns(fv.defaultColumns.map(c => Object.assign({}, c)))
                    fv.nameColumnWidth = 0
                    explorer.setSetting("details/nameWidth", 0)
                }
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
                anchors.rightMargin: 14
                visible: fv.mode === "details" && !fv.grouped
                model: fv.mode === "details" && !fv.grouped ? folder : null
                interactive: false
                clip: true
                reuseItems: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.HorizontalAndVerticalFlick
                contentWidth: fv.rowWidth
                ScrollBar.vertical: FeScrollBar { view: list; parent: list.parent; anchors { top: parent.top; right: parent.right; bottom: parent.bottom } }
                ScrollBar.horizontal: FeScrollBar { view: list; parent: list.parent; anchors { left: list.left; right: list.right; bottom: parent.bottom } }
                onContentYChanged: if (fv.renaming !== "") fv.finishRename(true)
                onContentXChanged: if (fv.renaming !== "") fv.finishRename(true)

                delegate: Item {
                    id: row
                    required property int index
                    required property var model
                    required property string path
                    required property string displayName
                    required property bool isLink
                    required property bool hidden
                    required property string kind
                    required property string appIcon
                    readonly property Item nameItem: nameLabel
                    width: fv.rowWidth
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
                                appIcon: row.appIcon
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
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.pixelSize: 13
                                opacity: fv.renaming === row.path ? 0 : 1
                            }
                        }
                        Repeater {
                            model: fv.shownColumns
                            delegate: Label {
                                required property var modelData
                                readonly property var def: fv.columnDefs[modelData.id]
                                width: fv.widthOf(modelData)
                                anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                                leftPadding: 10
                                rightPadding: 10
                                horizontalAlignment: def.right ? Text.AlignRight : Text.AlignLeft
                                text: row.model[def.role] || ""
                                elide: modelData.id === "location" ? Text.ElideMiddle : Text.ElideRight
                                font.pixelSize: 12
                                font.family: def.mono ? "monospace" : Qt.application.font.family
                                opacity: 0.7
                            }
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
                anchors.rightMargin: 14
                visible: fv.mode !== "details" && !fv.grouped
                model: fv.mode !== "details" && !fv.grouped ? folder : null
                interactive: false
                clip: true
                reuseItems: true
                boundsBehavior: Flickable.StopAtBounds
                flow: fv.mode === "list" ? GridView.FlowTopToBottom : GridView.FlowLeftToRight
                cellWidth: fv.cellWidth
                cellHeight: fv.cellHeight
                ScrollBar.vertical: FeScrollBar { view: grid; visible: grid.visible && !fv.sideways && size < 0.999; parent: grid.parent; anchors { top: parent.top; right: parent.right; bottom: parent.bottom } }
                ScrollBar.horizontal: FeScrollBar { view: grid; visible: grid.visible && fv.sideways && size < 0.999; parent: grid.parent; anchors { left: grid.left; right: grid.right; bottom: parent.bottom } }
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
                    required property string appIcon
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
                            appIcon: cell.appIcon
                            isImage: cell.isImage
                            path: cell.path
                            thumbnail: cell.iconLayout
                        }
                        Label {
                            id: bigName
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: cell.displayName
                            textFormat: Text.PlainText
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
                            appIcon: cell.appIcon
                            path: cell.path
                        }
                        Label {
                            id: smallName
                            anchors.verticalCenter: parent.verticalCenter
                            width: cell.width - 46
                            text: cell.displayName
                            textFormat: Text.PlainText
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
                            appIcon: cell.appIcon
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
                                textFormat: Text.PlainText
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

            // Any of them, grouped.
            FeGroups {
                id: groups
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 14
                visible: fv.grouped
                ScrollBar.vertical: FeScrollBar { view: groups; parent: groups.parent; anchors { top: parent.top; right: parent.right; bottom: parent.bottom } }
                ScrollBar.horizontal: FeScrollBar { view: groups; parent: groups.parent; anchors { left: groups.left; right: groups.right; bottom: parent.bottom } }
                owner: fv
                delegate: fv.mode === "details" ? list.delegate : grid.delegate
                columns: fv.mode === "details" ? 1 : Math.max(1, Math.floor(width / fv.cellWidth))
                cellWidth: fv.mode === "details" ? fv.rowWidth : fv.cellWidth
                cellHeight: fv.mode === "details" ? fv.rowHeight : fv.cellHeight
                contentWidth: fv.mode === "details" ? fv.rowWidth : width
                onContentYChanged: if (fv.renaming !== "") fv.finishRename(true)
                onContentXChanged: if (fv.renaming !== "") fv.finishRename(true)

                Pointer { parent: groups; view: groups }
            }

            // Empty, missing, or nothing found.
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 48
                width: Math.min(parent.width - 48, 520)
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: folder.count === 0 && !folder.searching && !folder.loading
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
                running: folder.searching || (folder.loading && folder.count === 0)
                visible: running
            }

            TextField {
                id: renameField
                visible: fv.renaming !== ""
                z: 20
                font.pixelSize: 13
                selectByMouse: true
                // (Still selected when the keys come back from a menu.)
                persistentSelection: true
                topPadding: 4
                bottomPadding: 4
                Material.containerStyle: Material.Outlined
                implicitHeight: 30
                Keys.onReturnPressed: fv.finishRename(true)
                Keys.onEnterPressed: fv.finishRename(true)
                Keys.onEscapePressed: fv.finishRename(false)
                onActiveFocusChanged: if (!activeFocus && fv.renaming !== "" && !fv.renamingFromMenu) fv.finishRename(true)
            }
        }
    }
}
