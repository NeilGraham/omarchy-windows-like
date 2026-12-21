import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// The desktop on one screen, as Windows 11's: the desktop folder's files as
// icons down the left in columns (on the primary screen), each where it was
// put; dragged elsewhere, onto a folder, or tidied by Sort by; and the
// right-click menus, the files' as in File Explorer (FeItemMenus) and the
// desktop's own (View, Sort by, Refresh, New, the background, settings).
//
// The Recycle Bin is an icon among them (not a file: it can't be renamed or
// deleted), a place to drop things to delete, and hidden from View.
//
// The window lies on the bottom layer, over the wallpaper and under every
// window (DesktopShell.attach). Where the icons are, the icon size and the
// rest are kept with File Explorer's settings, under [desktop].
Window {
    id: win
    required property string screenName
    property bool primary: false

    color: "transparent"
    visible: false
    title: qsTr("Desktop")

    Material.theme: theme.dark ? Material.Dark : Material.Light
    Material.accent: theme.accent
    Material.background: theme.card
    Material.foreground: theme.foreground
    Material.roundedScale: theme.radius
    readonly property color tint: theme.foreground
    readonly property color accent: theme.accent

    Component.onCompleted: {
        desktop.attach(win, screenName)
        visible = true
        layoutLater.restart()
    }

    // The keyboard stays with the desktop while these are up (DesktopShell).
    readonly property bool menuOpen: itemMenus.opened || desktopMenu.visible || classicDesktopMenu.visible || binMenu.visible
    onMenuOpenChanged: if (!menuOpen) desktop.menuClosed()
    readonly property bool typing: renaming !== "" || confirm.visible || shortcuts.busy || conflictDialog.visible
    // Dragging too: the keys held say whether it copies or moves, and Esc stops it.
    readonly property bool busy: typing || menuOpen || explorer.drag.active
    onBusyChanged: {
        desktop.dragging = explorer.drag.active
        desktop.setBusy(win, busy)
    }
    onTypingChanged: if (typing) desktop.takeKeyboard(win)

    // ---------- Settings ----------

    function flag(key, fallback) {
        const v = explorer.setting("desktop/" + key, fallback)
        return v === true || v === "true"
    }
    property string iconSize: String(explorer.setting("desktop/iconSize", "medium"))
    property bool autoArrange: flag("autoArrange", false)
    property bool alignToGrid: flag("alignToGrid", true)
    property bool showIcons: flag("showIcons", true)
    property bool showBin: flag("recycleBin", true)
    readonly property var bin: typeof recycleBin !== "undefined" ? recycleBin : null
    // Its name among the positions and its path among the selected: with a
    // slash, no file can have the same.
    readonly property string binKey: "recycle-bin:/"
    // Where each icon was put, by its name: { name: { x, y } }.
    property var positions: {
        try {
            const kept = JSON.parse(explorer.setting("desktop/positions", "{}"))
            return kept && typeof kept === "object" ? kept : ({})
        } catch (e) {
            return ({})
        }
    }
    onIconSizeChanged: { explorer.setSetting("desktop/iconSize", iconSize); layoutLater.restart() }
    onAutoArrangeChanged: { explorer.setSetting("desktop/autoArrange", autoArrange); layoutLater.restart() }
    onAlignToGridChanged: { explorer.setSetting("desktop/alignToGrid", alignToGrid); layoutLater.restart() }
    onShowIconsChanged: explorer.setSetting("desktop/showIcons", showIcons)
    onShowBinChanged: { explorer.setSetting("desktop/recycleBin", showBin); layoutLater.restart() }
    function savePositions(next) {
        positions = next
        explorer.setSetting("desktop/positions", JSON.stringify(next))
        layoutLater.restart()
    }

    // The grid: a cell for each icon, columns from the left, top to bottom.
    readonly property var metrics: ({
        small: { w: 80, h: 76, icon: 32, font: 12 },
        medium: { w: 98, h: 100, icon: 48, font: 12 },
        large: { w: 130, h: 142, icon: 80, font: 13 }
    })[iconSize] || ({ w: 98, h: 100, icon: 48, font: 12 })
    readonly property int pad: 8
    readonly property int columns: Math.max(1, Math.floor((width - 2 * pad) / metrics.w))
    readonly property int rows: Math.max(1, Math.floor((height - 2 * pad) / metrics.h))
    onColumnsChanged: layoutLater.restart()
    onRowsChanged: layoutLater.restart()

    function cellPoint(c, r) { return Qt.point(pad + c * metrics.w, pad + r * metrics.h) }
    function cellOf(x, y) {
        return {
            c: Math.max(0, Math.min(columns - 1, Math.round((x - pad) / metrics.w))),
            r: Math.max(0, Math.min(rows - 1, Math.round((y - pad) / metrics.h)))
        }
    }

    // ---------- The icons ----------

    property var items: []
    Timer { id: layoutLater; interval: 30; onTriggered: win.layout() }
    Connections {
        target: folder
        function onCountChanged() { layoutLater.restart() }
        function onModelReset() { layoutLater.restart() }
        function onDataChanged() { layoutLater.restart() }
        function onRowsMoved() { layoutLater.restart() }
    }

    // Where every icon goes: where it was put (unless arranged by sort), else
    // the first free cell, in the folder's order.
    function layout() {
        if (!primary) {
            items = []
            return
        }
        const all = []
        if (bin && showBin)
            all.push({ isBin: true, name: binKey, path: binKey, displayName: qsTr("Recycle Bin"), kind: "other", isDir: false })
        for (let i = 0; i < folder.count; ++i)
            all.push(folder.get(i))
        const taken = {}
        const out = []
        const unplaced = []
        const key = (c, r) => c + "," + r
        for (const item of all) {
            const kept = autoArrange ? null : positions[item.name]
            if (!kept) {
                unplaced.push(item)
                continue
            }
            let x = Math.max(pad, Math.min(width - metrics.w, kept.x))
            let y = Math.max(pad, Math.min(height - metrics.h, kept.y))
            const cell = cellOf(x, y)
            if (alignToGrid) {
                if (taken[key(cell.c, cell.r)]) {
                    unplaced.push(item)
                    continue
                }
                const p = cellPoint(cell.c, cell.r)
                x = p.x
                y = p.y
            }
            taken[key(cell.c, cell.r)] = true
            out.push(Object.assign({}, item, { x: x, y: y }))
        }
        let c = 0, r = 0
        for (const item of unplaced) {
            while (taken[key(c, r)] && c < columns) {
                if (++r >= rows) {
                    r = 0
                    ++c
                }
            }
            const p = cellPoint(Math.min(c, columns - 1), r)
            taken[key(c, r)] = true
            out.push(Object.assign({}, item, { x: p.x, y: p.y }))
        }
        items = out
        selectedPaths = selectedPaths.filter(p => out.some(i => i.path === p))
        if (desktop.demo !== "" && !demoShown && out.length > 0)
            demoLater.start()
    }

    // Tests only: a menu opened by itself (OWL_DESKTOP_DEMO), where nothing clicks.
    property bool demoShown: false
    Timer {
        id: demoLater
        interval: 1200
        onTriggered: {
            win.demoShown = true
            const first = win.items.find(i => !i.isBin) || win.items[0]
            if (desktop.demo === "item" || desktop.demo === "itemclassic") {
                win.selectOnly(first.path)
                itemMenus.show(win.contentItem, first.x + 50, first.y + 50, desktop.demo === "itemclassic")
            } else {
                win.showDesktopMenu(win.width / 2, win.height / 3, desktop.demo === "classic")
                if (desktop.demo === "new" || desktop.demo === "view")
                    demoSub.start()
            }
        }
    }
    // ... and one of its submenus, opened from its line as the keys open it.
    Timer {
        id: demoSub
        interval: 600
        onTriggered: {
            const title = desktop.demo === "new" ? qsTr("New") : qsTr("View")
            for (let i = 0; i < desktopMenu.count; i++) {
                const line = desktopMenu.itemAt(i)
                if (line && line.subMenu && line.subMenu.title === title) {
                    desktopMenu.currentIndex = i
                    line.placeSubMenu()
                    line.subMenu.open()
                }
            }
        }
    }

    // ---------- Selection ----------

    property var selectedPaths: []
    // Files only: what is done to a selection isn't done to the Recycle Bin.
    readonly property var selection: items.filter(i => !i.isBin && selectedPaths.indexOf(i.path) >= 0)
    readonly property bool onlyBin: selection.length === 0 && isSelected(binKey)
    function isSelected(path) { return selectedPaths.indexOf(path) >= 0 }
    function selectOnly(path) { selectedPaths = path ? [path] : [] }
    function toggle(path) {
        selectedPaths = isSelected(path) ? selectedPaths.filter(p => p !== path) : selectedPaths.concat([path])
    }

    // ---------- What the menus ask of their host (FeItemMenus) ----------

    readonly property bool atFolder: true
    readonly property bool searching: false
    property string message: ""
    Timer { interval: 6000; running: win.message !== ""; onTriggered: win.message = "" }

    function paths() { return selection.map(i => i.path) }
    function openItem(item) {
        if (item.isBin)
            explorer.openWindow("recycle-bin")
        else if (item.isDir)
            explorer.openWindow(item.path)
        else if (!shortcuts.open(item.path) && !explorer.open(item.path))
            message = explorer.lastError()
    }
    function openSelection() { for (const item of items) if (isSelected(item.path)) openItem(item) }
    function cutSelection() { if (selection.length > 0) explorer.cut(paths()) }
    function copySelection() { if (selection.length > 0) explorer.copy(paths()) }
    function paste(into) {
        const dir = into || desktop.folder
        if (explorer.canPaste)
            explorer.paste(dir, "keep")
    }
    function renameSelection() { if (selection.length === 1) renaming = selection[0].path }
    function deleteSelection(permanently) {
        const list = paths()
        if (list.length === 0)
            return
        const what = list.length === 1 ? "'" + explorer.nameOf(list[0]) + "'" : qsTr("these %n item(s)", "", list.length)
        if (permanently) {
            confirm.ask({
                title: qsTr("Delete permanently?"),
                text: qsTr("Are you sure you want to permanently delete %1? They don't go to the Recycle Bin and can't be brought back.").arg(what),
                confirmText: qsTr("Delete"),
                accepted: () => explorer.remove(list)
            })
            return
        }
        const failed = explorer.trash(list)
        folder.reload()
        if (failed.length > 0)
            confirm.ask({
                title: qsTr("Delete permanently?"),
                text: qsTr("%n item(s) can't go to the Recycle Bin (the drive has none). Delete them permanently instead?", "", failed.length),
                confirmText: qsTr("Delete"),
                accepted: () => explorer.remove(failed)
            })
    }
    function showProperties() { if (!onlyBin) desktop.showInfo(selection.length > 0 ? paths() : [desktop.folder]) }
    function copyPaths() { if (!onlyBin) explorer.copyText((selection.length > 0 ? paths() : [desktop.folder]).map(p => "\"" + p + "\"").join("\n")) }
    function togglePin() {
        if (selection.length === 1 && selection[0].isDir)
            explorer.isPinned(selection[0].path) ? explorer.unpin(selection[0].path) : explorer.pin(selection[0].path)
    }
    function showInFolder(path) { explorer.openWindow(explorer.parentOf(path)) }
    function reloadAndSelect(list) {
        folder.reload()
        selectedPaths = list
    }

    Connections {
        target: explorer
        function onJobFinished(error, made) {
            if (error !== "")
                win.message = error
            win.putDropped(made)
            folder.reload()
        }
    }
    Connections {
        target: fileActions
        function onFinished(error, made) {
            if (error !== "")
                win.message = error
            folder.reload()
            win.selectedPaths = made
        }
    }

    // ---------- The Recycle Bin ----------

    function emptyBin() {
        if (!bin || !bin.full)
            return
        confirm.ask({
            title: qsTr("Empty Recycle Bin"),
            text: qsTr("Are you sure you want to permanently delete the %n item(s) in the Recycle Bin?", "", bin.total),
            confirmText: qsTr("Delete"),
            accepted: () => bin.empty()
        })
    }
    FeMenu {
        id: binMenu
        width: 240 + 2 * shade
        FeMenuItem { text: qsTr("Open"); iconPath: FeIcons.open; hint: qsTr("Enter"); font.bold: true; onTriggered: explorer.openWindow("recycle-bin") }
        FeMenuItem { text: qsTr("Empty Recycle Bin"); iconPath: FeIcons.trash; allowed: win.bin !== null && win.bin.full; onTriggered: win.emptyBin() }
    }
    Connections {
        target: win.bin
        function onFinished(what, error, made) {
            if (error !== "" && what !== "undo")
                win.message = error
            if (what === "undo" || made.length === 0)
                return
            folder.reload()
            win.selectedPaths = made
        }
    }
    // The keyboard's menu: for what is selected, the bin, or the desktop.
    function menuForSelection(full) {
        const item = items.find(i => onlyBin ? i.isBin : !i.isBin && isSelected(i.path))
        if (!item)
            showDesktopMenu(width / 2, height / 2, full)
        else if (item.isBin)
            binMenu.openAt(contentItem, item.x + 40, item.y + 40)
        else
            itemMenus.show(contentItem, item.x + 40, item.y + 40, full)
    }

    // ---------- New, from the menu: where it was right-clicked ----------

    property point menuPoint: Qt.point(pad, pad)
    function placeNew(made, named) {
        if (made === "") {
            message = explorer.lastError() || qsTr("That couldn't be made here.")
            return
        }
        if (!autoArrange) {
            const next = Object.assign({}, positions)
            next[explorer.nameOf(made)] = { x: menuPoint.x, y: menuPoint.y }
            savePositions(next)
        }
        folder.reload()
        selectedPaths = [made]
        if (named !== true)
            renaming = made
    }
    function newFolder() { placeNew(explorer.createFolder(desktop.folder)) }
    function newFile() { placeNew(explorer.createFile(desktop.folder)) }
    function newZip() { placeNew(fileActions.createEmptyZip(desktop.folder)) }

    // Sort by: arranged once in that order, as Windows does (not kept).
    function sortBy(key) {
        folder.sortKey = key
        folder.sortDescending = key === "modified" || key === "size"
        savePositions({})
    }

    // ---------- Renaming ----------

    property string renaming: ""
    function finishRename(path, name) {
        renaming = ""
        const old = explorer.nameOf(path)
        if (name.trim() === "" || name === old)
            return
        // A shortcut by the Name it shows, which its file goes by too.
        const shortcut = fileActions.shortcuts.rename(path, name)
        if (shortcut.handled)
            name = explorer.nameOf(shortcut.path)
        const error = shortcut.handled ? shortcut.error : explorer.rename(path, name.trim())
        if (error !== "") {
            message = error
            return
        }
        const next = Object.assign({}, positions)
        if (next[old] && name.trim() !== old) {
            next[name.trim()] = next[old]
            delete next[old]
        }
        savePositions(next)
        folder.reload()
        selectedPaths = [explorer.parentOf(path) + "/" + name.trim()]
    }

    // ---------- Dragging ----------

    property bool pressedOnIcon: false
    property point dragFrom
    property real dragDX: 0
    property real dragDY: 0
    property bool movingBin: false
    // Dropped on the bin.
    function binned(list) {
        const failed = explorer.trash(list)
        folder.reload()
        if (failed.length > 0)
            message = qsTr("%n item(s) can't go to the Recycle Bin (the drive has none).", "", failed.length)
    }
    function iconAt(x, y) {
        for (const item of items)
            if (x >= item.x && x < item.x + metrics.w - 4 && y >= item.y && y < item.y + metrics.h - 4)
                return item
        return null
    }
    function finishDrag() {
        put(items.filter(i => isSelected(i.path)).map(item => ({ name: item.name, x: item.x + dragDX, y: item.y + dragDY })))
        dragDX = 0
        dragDY = 0
    }
    // Icons ({ name, x, y }) kept where they are put.
    function put(moved) {
        const next = Object.assign({}, positions)
        const taken = {}
        for (const o of items.filter(i => !moved.some(m => m.name === i.name))) {
            const cell = cellOf(o.x, o.y)
            taken[cell.c + "," + cell.r] = true
        }
        for (const item of moved) {
            let x = item.x, y = item.y
            if (alignToGrid) {
                let cell = cellOf(x, y)
                // The nearest free cell, going down then right.
                let tries = 0
                while (taken[cell.c + "," + cell.r] && tries++ < columns * rows)
                    cell = cell.r + 1 < rows ? { c: cell.c, r: cell.r + 1 } : { c: (cell.c + 1) % columns, r: 0 }
                taken[cell.c + "," + cell.r] = true
                const p = cellPoint(cell.c, cell.r)
                x = p.x
                y = p.y
            }
            next[item.name] = { x: x, y: y }
        }
        savePositions(next)
    }

    // Files dropped here from elsewhere, or a copy of the desktop's own: put
    // where they were dropped. At once, so that they show nowhere else first;
    // those given another name ("a (2).txt") once they have it.
    property var dropPoint: null
    function putAt(names, x, y) {
        if (primary && !autoArrange && names.length > 0)
            put(names.map(n => ({ name: n, x: x - metrics.w / 2, y: y - metrics.h / 2 })))
    }
    function droppingHere(list, dir, x, y) {
        dropPoint = null
        if (dir !== desktop.folder)
            return
        const there = items.map(i => i.name)
        const fresh = list.map(p => explorer.nameOf(p)).filter(n => there.indexOf(n) < 0)
        putAt(fresh, x, y)
        dropPoint = { x: x, y: y, placed: there.concat(fresh) }
    }
    function putDropped(made) {
        if (dropPoint === null || made.length === 0 || !made.every(p => explorer.parentOf(p) === desktop.folder))
            return
        const at = dropPoint
        dropPoint = null
        putAt(made.map(p => explorer.nameOf(p)).filter(n => at.placed.indexOf(n) < 0), at.x, at.y)
    }
    function movedHere(list, x, y) {
        // Arranged automatically, an icon only goes into a folder.
        if (!primary || autoArrange)
            return
        if (explorer.drag.active) {
            dragDX = x - dragFrom.x
            dragDY = y - dragFrom.y
            finishDrag()
        } else {
            putAt(list.map(p => explorer.nameOf(p)), x, y)
        }
    }

    // ---------- The menus ----------

    property var tools: []
    function showDesktopMenu(x, y, full) {
        menuPoint = Qt.point(x, y)
        tools = fileActions.integrations().filter(t => t.shown && t.folders)
        const classic = full || fileActions.setting("classic", false)
        ;(classic ? classicDesktopMenu : desktopMenu).openAt(win.contentItem, x, y)
    }
    function exploreBackground() { desktop.run(["omarchy-shell", "shell", "summon", "omarchy.image-picker", JSON.stringify({ source: "backgrounds" })]) }
    function nextBackground() { desktop.run(["omarchy", "theme", "bg", "next"]) }
    function openSettings(page) { desktop.run(["windows-like-settings", "--page", page]) }

    FeItemMenus { id: itemMenus; host: win }
    ConfirmDialog { id: confirm }
    readonly property alias shortcuts: shortcuts
    FeShortcuts {
        id: shortcuts
        // By what was clicked: a window may be over the middle.
        wizardNear: win.menuPoint
        questionNear: win.dragFrom
        onMade: path => win.placeNew(path, true)
        onFailed: message => win.message = message
        onReturned: desktop.takeKeyboard(win)
    }
    FeConflictDialog { id: conflictDialog }
    FeDragSource { id: dragSource }

    FeMenu {
        id: desktopMenu
        width: 280 + 2 * shade
        FeSubMenu {
            title: qsTr("View")
            iconPath: FeIcons.largeIcons
            FeMenuItem { text: qsTr("Large icons"); hint: "Ctrl+Shift+2"; checkable: true; checked: win.iconSize === "large"; onTriggered: { win.iconSize = "large"; checked = Qt.binding(() => win.iconSize === "large") } }
            FeMenuItem { text: qsTr("Medium icons"); hint: "Ctrl+Shift+3"; checkable: true; checked: win.iconSize === "medium"; onTriggered: { win.iconSize = "medium"; checked = Qt.binding(() => win.iconSize === "medium") } }
            FeMenuItem { text: qsTr("Small icons"); hint: "Ctrl+Shift+4"; checkable: true; checked: win.iconSize === "small"; onTriggered: { win.iconSize = "small"; checked = Qt.binding(() => win.iconSize === "small") } }
            MenuSeparator {}
            FeMenuItem { text: qsTr("Auto arrange icons"); checkable: true; checked: win.autoArrange; onTriggered: { win.autoArrange = !win.autoArrange; checked = Qt.binding(() => win.autoArrange) } }
            FeMenuItem { text: qsTr("Align icons to grid"); checkable: true; checked: win.alignToGrid; onTriggered: { win.alignToGrid = !win.alignToGrid; checked = Qt.binding(() => win.alignToGrid) } }
            MenuSeparator {}
            FeMenuItem { text: qsTr("Show desktop icons"); checkable: true; checked: win.showIcons; onTriggered: { win.showIcons = !win.showIcons; checked = Qt.binding(() => win.showIcons) } }
            FeMenuItem { text: qsTr("Show Recycle Bin"); checkable: true; checked: win.showBin; onTriggered: { win.showBin = !win.showBin; checked = Qt.binding(() => win.showBin) } }
        }
        FeSubMenu {
            title: qsTr("Sort by")
            iconPath: FeIcons.sort
            FeMenuItem { text: qsTr("Name"); onTriggered: win.sortBy("name") }
            FeMenuItem { text: qsTr("Size"); onTriggered: win.sortBy("size") }
            FeMenuItem { text: qsTr("Item type"); onTriggered: win.sortBy("type") }
            FeMenuItem { text: qsTr("Date modified"); onTriggered: win.sortBy("modified") }
        }
        FeMenuItem { text: qsTr("Refresh"); iconPath: FeIcons.refresh; hint: "F5"; onTriggered: folder.reload() }
        MenuSeparator {}
        FeMenuItem { shown: explorer.canPaste; text: qsTr("Paste"); iconPath: FeIcons.paste; hint: "Ctrl+V"; onTriggered: win.paste() }
        FeMenuItem { shown: win.undos !== null && win.undos.canUndo; text: win.undos ? win.undos.undoText : ""; iconPath: FeIcons.restore; hint: "Ctrl+Z"; onTriggered: win.undos.undo() }
        FeMenuItem { shown: win.undos !== null && win.undos.canRedo; text: win.undos ? win.undos.redoText : ""; iconPath: FeIcons.redo; hint: "Ctrl+Y"; onTriggered: win.undos.redo() }
        FeSubMenu {
            title: qsTr("New")
            iconPath: FeIcons.plus
            FeMenuItem { text: qsTr("Folder"); iconPath: FeIcons.folderShape; hint: "Ctrl+Shift+N"; onTriggered: win.newFolder() }
            FeMenuItem { text: qsTr("Shortcut"); iconPath: FeIcons.shortcut; onTriggered: shortcuts.create(desktop.folder) }
            FeMenuItem { text: qsTr("Text Document"); iconPath: FeIcons.forKind("document"); onTriggered: win.newFile() }
            FeMenuItem { text: qsTr("Compressed (zipped) Folder"); iconPath: FeIcons.compress; onTriggered: win.newZip() }
        }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Explore background"); iconPath: FeIcons.forKind("image"); onTriggered: win.exploreBackground() }
        FeMenuItem { text: qsTr("Next background"); iconPath: FeIcons.forward; onTriggered: win.nextBackground() }
        FeMenuItem { text: qsTr("Display settings"); iconPath: FeIcons.pc; onTriggered: win.openSettings("display") }
        FeMenuItem { text: qsTr("Personalize"); iconPath: FeIcons.edit; onTriggered: win.openSettings("personalization") }
        MenuSeparator {}
        Instantiator {
            model: win.tools
            delegate: FeMenuItem {
                required property var modelData
                text: modelData.label
                appIcon: modelData.icon
                iconPath: FeIcons.command
                onTriggered: fileActions.runIntegration(modelData.id, [desktop.folder])
            }
            onObjectAdded: (index, object) => desktopMenu.insertItem(itemMenus.indexIn(desktopMenu, terminalLine) + index, object)
            onObjectRemoved: (index, object) => desktopMenu.removeItem(object)
        }
        FeMenuItem { id: terminalLine; text: qsTr("Open in Terminal"); iconPath: FeIcons.terminal; onTriggered: explorer.openTerminal(desktop.folder) }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Show more options"); iconPath: FeIcons.moreOptions; hint: "Shift+F10"; onTriggered: classicDesktopMenu.openAfter(desktopMenu, win.contentItem, win.menuPoint.x, win.menuPoint.y) }
    }

    // Show more options: the full one, as Windows 10 had it.
    FeMenu {
        id: classicDesktopMenu
        width: 260 + 2 * shade
        FeSubMenu {
            title: qsTr("View")
            FeMenuItem { text: qsTr("Large icons"); checkable: true; checked: win.iconSize === "large"; onTriggered: { win.iconSize = "large"; checked = Qt.binding(() => win.iconSize === "large") } }
            FeMenuItem { text: qsTr("Medium icons"); checkable: true; checked: win.iconSize === "medium"; onTriggered: { win.iconSize = "medium"; checked = Qt.binding(() => win.iconSize === "medium") } }
            FeMenuItem { text: qsTr("Small icons"); checkable: true; checked: win.iconSize === "small"; onTriggered: { win.iconSize = "small"; checked = Qt.binding(() => win.iconSize === "small") } }
            MenuSeparator {}
            FeMenuItem { text: qsTr("Auto arrange icons"); checkable: true; checked: win.autoArrange; onTriggered: { win.autoArrange = !win.autoArrange; checked = Qt.binding(() => win.autoArrange) } }
            FeMenuItem { text: qsTr("Align icons to grid"); checkable: true; checked: win.alignToGrid; onTriggered: { win.alignToGrid = !win.alignToGrid; checked = Qt.binding(() => win.alignToGrid) } }
            MenuSeparator {}
            FeMenuItem { text: qsTr("Show desktop icons"); checkable: true; checked: win.showIcons; onTriggered: { win.showIcons = !win.showIcons; checked = Qt.binding(() => win.showIcons) } }
            FeMenuItem { text: qsTr("Show Recycle Bin"); checkable: true; checked: win.showBin; onTriggered: { win.showBin = !win.showBin; checked = Qt.binding(() => win.showBin) } }
        }
        FeSubMenu {
            title: qsTr("Sort by")
            FeMenuItem { text: qsTr("Name"); onTriggered: win.sortBy("name") }
            FeMenuItem { text: qsTr("Size"); onTriggered: win.sortBy("size") }
            FeMenuItem { text: qsTr("Item type"); onTriggered: win.sortBy("type") }
            FeMenuItem { text: qsTr("Date modified"); onTriggered: win.sortBy("modified") }
        }
        FeMenuItem { text: qsTr("Refresh"); onTriggered: folder.reload() }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Paste"); allowed: explorer.canPaste; onTriggered: win.paste() }
        Instantiator {
            model: win.tools
            delegate: FeMenuItem {
                required property var modelData
                text: modelData.label
                appIcon: modelData.icon
                onTriggered: fileActions.runIntegration(modelData.id, [desktop.folder])
            }
            onObjectAdded: (index, object) => classicDesktopMenu.insertItem(itemMenus.indexIn(classicDesktopMenu, classicTerminal) + index, object)
            onObjectRemoved: (index, object) => classicDesktopMenu.removeItem(object)
        }
        FeMenuItem { id: classicTerminal; text: qsTr("Open in Terminal"); iconPath: FeIcons.terminal; onTriggered: explorer.openTerminal(desktop.folder) }
        MenuSeparator {}
        FeSubMenu {
            title: qsTr("New")
            FeMenuItem { text: qsTr("Folder"); iconPath: FeIcons.folderShape; onTriggered: win.newFolder() }
            FeMenuItem { text: qsTr("Shortcut"); iconPath: FeIcons.shortcut; onTriggered: shortcuts.create(desktop.folder) }
            FeMenuItem { text: qsTr("Text Document"); iconPath: FeIcons.forKind("document"); onTriggered: win.newFile() }
            FeMenuItem { text: qsTr("Compressed (zipped) Folder"); iconPath: FeIcons.compress; onTriggered: win.newZip() }
        }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Explore background"); onTriggered: win.exploreBackground() }
        FeMenuItem { text: qsTr("Next background"); onTriggered: win.nextBackground() }
        FeMenuItem { text: qsTr("Display settings"); iconPath: FeIcons.pc; onTriggered: win.openSettings("display") }
        FeMenuItem { text: qsTr("Personalize"); iconPath: FeIcons.edit; onTriggered: win.openSettings("personalization") }
    }

    // ---------- Keys ----------

    readonly property bool keysFree: !confirm.visible && !shortcuts.busy && renaming === "" && !itemMenus.opened && !desktopMenu.visible && !classicDesktopMenu.visible && !binMenu.visible
    Shortcut { sequence: "Delete"; enabled: win.keysFree; onActivated: win.deleteSelection(false) }
    Shortcut { sequence: "Shift+Delete"; enabled: win.keysFree; onActivated: win.deleteSelection(true) }
    readonly property var undos: typeof undoHistory !== "undefined" ? undoHistory : null
    Shortcut { sequence: "Ctrl+Z"; enabled: win.keysFree && win.undos !== null && win.undos.canUndo; onActivated: win.undos.undo() }
    Shortcut { sequences: ["Ctrl+Y", "Ctrl+Shift+Z"]; enabled: win.keysFree && win.undos !== null && win.undos.canRedo; onActivated: win.undos.redo() }
    Connections {
        target: win.undos
        function onFinished(error, from, to) {
            if (error !== "")
                win.message = error
            // A name changed back: its place goes with it.
            const next = Object.assign({}, win.positions)
            for (let i = 0; i < from.length; ++i) {
                const old = explorer.nameOf(from[i]), now = explorer.nameOf(to[i])
                if (old !== now && next[old] && explorer.parentOf(from[i]) === desktop.folder && explorer.parentOf(to[i]) === desktop.folder) {
                    next[now] = next[old]
                    delete next[old]
                }
            }
            win.savePositions(next)
            folder.reload()
            win.selectedPaths = to
        }
    }
    Shortcut { sequence: "F2"; enabled: win.keysFree; onActivated: win.renameSelection() }
    Shortcut { sequence: "F5"; enabled: win.keysFree; onActivated: folder.reload() }
    Shortcut { sequence: "Ctrl+C"; enabled: win.keysFree; onActivated: win.copySelection() }
    Shortcut { sequence: "Ctrl+X"; enabled: win.keysFree; onActivated: win.cutSelection() }
    Shortcut { sequence: "Ctrl+V"; enabled: win.keysFree; onActivated: win.paste() }
    Shortcut { sequence: "Ctrl+A"; enabled: win.keysFree; onActivated: win.selectedPaths = win.items.map(i => i.path) }
    Shortcut { sequence: "Ctrl+Shift+C"; enabled: win.keysFree; onActivated: win.copyPaths() }
    Shortcut { sequence: "Ctrl+Shift+N"; enabled: win.keysFree; onActivated: { win.menuPoint = Qt.point(win.pad, win.pad); win.newFolder() } }
    Shortcut { sequences: ["Return", "Enter"]; enabled: win.keysFree; onActivated: win.openSelection() }
    Shortcut { sequences: ["Alt+Return", "Alt+Enter"]; enabled: win.keysFree; onActivated: win.showProperties() }
    Shortcut { sequence: "Escape"; enabled: win.keysFree; onActivated: win.selectedPaths = [] }
    Shortcut { sequence: "Ctrl+Shift+2"; enabled: win.keysFree; onActivated: win.iconSize = "large" }
    Shortcut { sequence: "Ctrl+Shift+3"; enabled: win.keysFree; onActivated: win.iconSize = "medium" }
    Shortcut { sequence: "Ctrl+Shift+4"; enabled: win.keysFree; onActivated: win.iconSize = "small" }
    Shortcut { sequence: "Shift+F10"; enabled: win.keysFree; onActivated: win.menuForSelection(true) }
    Shortcut { sequence: "Menu"; enabled: win.keysFree; onActivated: win.menuForSelection(false) }

    // ---------- What is on screen ----------

    // The empty desktop: a click clears the selection, a drag selects with a
    // box, a right-click is the desktop's menu; a double-click opens
    // Omarchy's background picker, as it does on Omarchy's own desktop.
    MouseArea {
        id: backdrop
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        property point from
        property bool banding: false
        property var before: []
        onPressed: mouse => {
            win.renaming = ""
            if (mouse.button === Qt.RightButton) {
                win.selectedPaths = []
                win.showDesktopMenu(mouse.x, mouse.y, (mouse.modifiers & Qt.ShiftModifier) !== 0)
                return
            }
            from = Qt.point(mouse.x, mouse.y)
            before = (mouse.modifiers & Qt.ControlModifier) ? win.selectedPaths : []
            win.selectedPaths = before
            banding = true
        }
        onPositionChanged: mouse => {
            if (!banding)
                return
            band.x = Math.min(from.x, mouse.x)
            band.y = Math.min(from.y, mouse.y)
            band.width = Math.abs(mouse.x - from.x)
            band.height = Math.abs(mouse.y - from.y)
            band.visible = band.width > 3 || band.height > 3
            if (!band.visible)
                return
            const hit = win.items.filter(i => i.x < band.x + band.width && i.x + win.metrics.w - 4 > band.x
                                         && i.y < band.y + band.height && i.y + win.metrics.h - 4 > band.y).map(i => i.path)
            win.selectedPaths = before.concat(hit.filter(p => before.indexOf(p) < 0))
        }
        onReleased: {
            banding = false
            band.visible = false
        }
        onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton) win.exploreBackground() }
    }

    Rectangle {
        id: band
        visible: false
        color: Qt.rgba(win.accent.r, win.accent.g, win.accent.b, 0.22)
        border.color: Qt.rgba(win.accent.r, win.accent.g, win.accent.b, 0.8)
    }

    Item {
        anchors.fill: parent
        visible: win.primary && win.showIcons
        Repeater {
            model: win.items
            delegate: Item {
                id: tile
                required property var modelData
                readonly property bool selected: win.selectedPaths.indexOf(modelData.path) >= 0
                readonly property bool target: dropSurface.dropLight === modelData.path
                x: modelData.x + (win.movingBin && modelData.isBin === true ? win.dragDX : 0)
                y: modelData.y + (win.movingBin && modelData.isBin === true ? win.dragDY : 0)
                width: win.metrics.w - 4
                height: Math.max(win.metrics.h - 4, column.implicitHeight + 8)
                opacity: selected && explorer.drag.active ? 0.55 : explorer.clipboardCut && explorer.clipboardPaths.indexOf(modelData.path) >= 0 ? 0.55 : 1

                Rectangle {
                    anchors.fill: parent
                    radius: Math.min(6, theme.radius)
                    color: tile.selected || tile.target ? Qt.rgba(win.accent.r, win.accent.g, win.accent.b, 0.35)
                         : pointer.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                    border.width: tile.selected || tile.target ? 1 : 0
                    border.color: Qt.rgba(win.accent.r, win.accent.g, win.accent.b, 0.8)
                }
                Column {
                    id: column
                    width: parent.width
                    y: 6
                    spacing: 4
                    FeBinIcon {
                        visible: tile.modelData.isBin === true
                        anchors.horizontalCenter: parent.horizontalCenter
                        size: win.metrics.icon
                        full: visible && win.bin.full
                    }
                    FeFileIcon {
                        visible: tile.modelData.isBin !== true
                        anchors.horizontalCenter: parent.horizontalCenter
                        size: win.metrics.icon
                        kind: tile.modelData.kind
                        path: tile.modelData.path
                        isImage: tile.modelData.isImage === true
                        isLink: tile.modelData.isLink === true
                        appIcon: tile.modelData.appIcon || ""
                    }
                    Label {
                        visible: win.renaming !== tile.modelData.path
                        width: parent.width - 8
                        anchors.horizontalCenter: parent.horizontalCenter
                        horizontalAlignment: Text.AlignHCenter
                        text: tile.modelData.displayName || tile.modelData.name
                        textFormat: Text.PlainText
                        color: "white"
                        style: Text.Outline
                        styleColor: Qt.rgba(0, 0, 0, 0.6)
                        font.pixelSize: win.metrics.font
                        wrapMode: Text.Wrap
                        maximumLineCount: tile.selected ? 5 : 2
                        elide: Text.ElideRight
                    }
                    TextField {
                        id: renameField
                        visible: win.renaming === tile.modelData.path
                        width: parent.width + 24
                        anchors.horizontalCenter: parent.horizontalCenter
                        horizontalAlignment: Text.AlignHCenter
                        font.pixelSize: win.metrics.font
                        topPadding: 2
                        bottomPadding: 2
                        // (A new thing's icon comes with its name to type.)
                        onVisibleChanged: if (visible) begin()
                        Component.onCompleted: if (visible) begin()
                        function begin() {
                            // A shortcut by the Name it shows.
                            const shown = tile.modelData.appIcon && !tile.modelData.isLink
                            text = shown ? tile.modelData.displayName : tile.modelData.name
                            forceActiveFocus()
                            // The name without its extension, as Windows selects it.
                            const dot = tile.modelData.isDir || shown ? -1 : text.lastIndexOf(".")
                            select(0, dot > 0 ? dot : text.length)
                        }
                        onAccepted: win.finishRename(tile.modelData.path, text)
                        Keys.onEscapePressed: win.renaming = ""
                        onActiveFocusChanged: if (!activeFocus && visible) win.finishRename(tile.modelData.path, text)
                    }
                }

                MouseArea {
                    id: pointer
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onPressed: mouse => {
                        win.renaming = ""
                        const ctrl = (mouse.modifiers & Qt.ControlModifier) !== 0
                        if (mouse.button === Qt.RightButton) {
                            if (!tile.selected)
                                win.selectOnly(tile.modelData.path)
                            const at = mapToItem(win.contentItem, mouse.x, mouse.y)
                            if (tile.modelData.isBin) {
                                binMenu.openAt(win.contentItem, at.x, at.y)
                                return
                            }
                            itemMenus.show(win.contentItem, at.x, at.y, (mouse.modifiers & Qt.ShiftModifier) !== 0)
                            return
                        }
                        if (ctrl)
                            win.toggle(tile.modelData.path)
                        else if (!tile.selected)
                            win.selectOnly(tile.modelData.path)
                        win.dragFrom = mapToItem(win.contentItem, mouse.x, mouse.y)
                        win.pressedOnIcon = true
                    }
                    onPositionChanged: mouse => {
                        if (!pressed || !win.pressedOnIcon)
                            return
                        const at = mapToItem(win.contentItem, mouse.x, mouse.y)
                        if (Math.abs(at.x - win.dragFrom.x) + Math.abs(at.y - win.dragFrom.y) < 8)
                            return
                        // The bin goes about the desktop only.
                        if (tile.modelData.isBin) {
                            win.selectOnly(tile.modelData.path)
                            win.movingBin = true
                            win.dragDX = at.x - win.dragFrom.x
                            win.dragDY = at.y - win.dragFrom.y
                            return
                        }
                        // A real drag from the start: held, the pointer is
                        // the desktop's even over a window, which it can't see.
                        win.pressedOnIcon = false
                        if (!tile.selected)
                            win.toggle(tile.modelData.path)
                        dragSource.start(tile.modelData, win.paths(), win.metrics.icon, pointer)
                    }
                    onReleased: mouse => {
                        const clicked = win.pressedOnIcon
                        win.pressedOnIcon = false
                        if (win.movingBin) {
                            win.finishDrag()
                            win.movingBin = false
                            return
                        }
                        if (clicked && mouse.button === Qt.LeftButton && !(mouse.modifiers & Qt.ControlModifier)) {
                            win.selectOnly(tile.modelData.path)
                        }
                    }
                    onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton) win.openItem(tile.modelData) }
                }
            }
        }
    }

    // Dropped on: a folder's icon, else the desktop itself.
    Item {
        id: dropSurface
        anchors.fill: parent
        property string dropLight: ""
        function dropTargetAt(x, y) {
            const under = win.showIcons ? win.iconAt(x, y) : null
            if (under && under.isBin)
                return { path: "", bin: true, light: under.path, open: "" }
            return under && under.isDir && explorer.drag.paths.indexOf(under.path) < 0
                ? { path: under.path, light: under.path, open: "" } : { path: desktop.folder, light: "", open: "" }
        }
    }
    FeDrops {
        anchors.fill: parent
        blocked: win.typing || win.menuOpen
        places: [dropSurface]
        asks: conflictDialog
        onDropping: (list, dir, x, y) => win.droppingHere(list, dir, x, y)
        onStayed: (list, dir, x, y) => { if (dir === desktop.folder) win.movedHere(list, x, y) }
        onBinned: list => win.binned(list)
        onLinked: (made, dir) => { win.putDropped(made); folder.reload() }
        onFailed: message => win.message = message
    }

    // What went wrong (a name that's taken, a file that can't be moved).
    Rectangle {
        visible: win.message !== ""
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 24
        width: Math.min(parent.width - 48, note.implicitWidth + 32)
        height: note.implicitHeight + 20
        radius: Math.min(8, theme.radius)
        color: theme.card
        border.color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.2)
        Label {
            id: note
            anchors.centerIn: parent
            width: Math.min(implicitWidth, win.width - 80)
            text: win.message
            wrapMode: Text.WordWrap
        }
    }
}
