import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// File Explorer, laid out like Windows 11's in the Omarchy theme: the command
// bar (New, Cut, Copy, Paste, Rename, Delete, Sort, View, Filter and more),
// the address row (Back, Forward, Up, the address bar and search), the
// navigation pane, the folder, and the status bar.
//
// The same window is every app's Open and Save As dialog (`chooser`, a
// request through the portal: filechooser.h), as Windows' are: the address
// row, the navigation pane and the folder, and at the bottom the file name,
// its type and Open or Save. Opening a file there chooses it.
ApplicationWindow {
    id: win
    width: choosing ? 900 : 1180
    height: choosing ? 600 : 760
    minimumWidth: choosing ? 560 : 640
    minimumHeight: choosing ? 380 : 420
    visible: true
    title: choosing ? chooserTitle : qsTr("%1 - File Explorer").arg(locationName)
    color: theme.window

    Material.theme: theme.dark ? Material.Dark : Material.Light
    Material.accent: theme.accent
    Material.background: theme.card
    Material.foreground: theme.foreground
    Material.roundedScale: theme.radius

    readonly property color tint: Material.foreground

    // ---------- As a file dialog ----------

    readonly property var request: typeof chooser !== "undefined" ? chooser : null
    readonly property bool choosing: request !== null
    readonly property var chooserOptions: choosing ? request.options : ({})
    readonly property string chooserMode: choosing ? chooserOptions.mode : ""
    readonly property bool saving: chooserMode === "save"
    // Choosing a folder: to open one, or where a few files are saved.
    readonly property bool pickingFolder: choosing && (chooserOptions.directory === true || chooserMode === "saveFiles")
    readonly property var chooserFilters: choosing ? (chooserOptions.filters || []) : []
    property int filterIndex: choosing ? chooserOptions.currentFilter : -1
    // The app's own choices: id -> what is picked.
    property var choiceValues: ({})
    readonly property string chooserTitle: chooserOptions.title ? chooserOptions.title
        : pickingFolder ? qsTr("Select Folder") : saving ? qsTr("Save As") : qsTr("Open")
    readonly property string acceptText: chooserOptions.acceptLabel ? String(chooserOptions.acceptLabel).replace(/_/g, "")
        : pickingFolder ? qsTr("Select Folder") : saving || chooserMode === "saveFiles" ? qsTr("Save") : qsTr("Open")

    // home, thispc, or a folder's path
    property string location: ""
    property var backStack: []
    property var forwardStack: []
    property var visited: []
    readonly property bool atFolder: location !== "" && location !== "home" && location !== "thispc"
    readonly property string folderPath: atFolder ? location : ""
    readonly property string locationName: location === "home" ? qsTr("Home")
                                         : location === "thispc" ? qsTr("This PC")
                                         : location === explorer.home ? explorer.nameOf(location)
                                         : explorer.nameOf(location)

    // The window's settings, kept for next time.
    property string viewMode: explorer.setting("view/mode", "details")
    property bool compact: explorer.setting("view/compact", false)
    property bool navVisible: explorer.setting("view/navigationPane", true)
    property real navWidth: explorer.setting("view/navigationWidth", 240)
    onViewModeChanged: explorer.setSetting("view/mode", viewMode)
    onCompactChanged: explorer.setSetting("view/compact", compact)
    onNavVisibleChanged: explorer.setSetting("view/navigationPane", navVisible)

    // What is selected, in whichever view shows.
    property var selection: []
    property string message: ""
    property bool helpVisible: false
    readonly property bool typing: activeFocusItem !== null && activeFocusItem.cursorPosition !== undefined
    // A menu or a dialog has the keys while it is open.
    readonly property bool popupOpen: [newMenu, sortMenu, viewMenu, filterMenu, moreMenu, itemMenu, classicMenu, backgroundMenu, driveMenu,
                                       navMenu, confirm, conflictDialog].some(p => p.visible) || address.menuOpen
    readonly property bool keysFree: !typing && !popupOpen

    readonly property var viewModes: [
        { id: "large", label: qsTr("Large icons"), icon: FeIcons.largeIcons, keys: "Ctrl+Shift+2" },
        { id: "medium", label: qsTr("Medium icons"), icon: FeIcons.largeIcons, keys: "Ctrl+Shift+3" },
        { id: "small", label: qsTr("Small icons"), icon: FeIcons.listView, keys: "Ctrl+Shift+4" },
        { id: "list", label: qsTr("List"), icon: FeIcons.listView, keys: "Ctrl+Shift+5" },
        { id: "details", label: qsTr("Details"), icon: FeIcons.details, keys: "Ctrl+Shift+6" },
        { id: "tiles", label: qsTr("Tiles"), icon: FeIcons.tiles, keys: "Ctrl+Shift+7" }
    ]
    // Ctrl + wheel goes through them smallest to largest.
    readonly property var zoomOrder: ["details", "list", "small", "tiles", "medium", "large"]
    readonly property var filterKinds: [
        { id: "folder", label: qsTr("Folders") },
        { id: "document", label: qsTr("Documents") },
        { id: "image", label: qsTr("Pictures") },
        { id: "video", label: qsTr("Videos") },
        { id: "audio", label: qsTr("Music") },
        { id: "archive", label: qsTr("Archives") },
        { id: "code", label: qsTr("Code and text") },
        { id: "program", label: qsTr("Programs") },
        { id: "other", label: qsTr("Other") }
    ]
    readonly property var sortKeys: [
        { id: "name", label: qsTr("Name") },
        { id: "modified", label: qsTr("Date modified") },
        { id: "type", label: qsTr("Type") },
        { id: "size", label: qsTr("Size") }
    ]

    // ---------- Places ----------

    function startTarget() {
        const start = typeof startLocation === "string" ? startLocation : ""
        if (start === "" || start === "home")
            return "home"
        if (start === "this-pc" || start === "thispc")
            return "thispc"
        const dir = explorer.resolve(start, explorer.home)
        if (dir !== "")
            return dir
        // A file: its folder, with it selected.
        if (explorer.exists(start)) {
            Qt.callLater(() => folderView.selectPaths([start]))
            return explorer.parentOf(start)
        }
        message = qsTr("Can't find '%1'.").arg(start)
        return "home"
    }

    function go(target, record) {
        if (target === "")
            return
        if (target !== "home" && target !== "thispc" && !explorer.isDir(target)) {
            message = qsTr("%1 isn't there any more.").arg(target)
            return
        }
        if (target === location && folder.search === "")
            return
        if (record !== false && location !== "" && location !== target) {
            backStack = backStack.concat([location])
            forwardStack = []
        }
        location = target
        searchField.text = ""
        folder.kinds = []
        if (atFolder) {
            if (folder.path === target)
                folder.search = ""
            folder.path = target
        } else {
            folder.path = ""
        }
        if (location === "home")
            homeView.refresh()
        homeView.chosen = ""
        pcView.chosenId = ""
        visited = [location].concat(visited.filter(v => v !== location)).slice(0, 12)
        updateSelection()
        focusContent()
    }

    function back() {
        if (backStack.length === 0)
            return
        const target = backStack[backStack.length - 1]
        backStack = backStack.slice(0, -1)
        forwardStack = forwardStack.concat([location])
        go(target, false)
    }

    function forward() {
        if (forwardStack.length === 0)
            return
        const target = forwardStack[forwardStack.length - 1]
        forwardStack = forwardStack.slice(0, -1)
        backStack = backStack.concat([location])
        go(target, false)
    }

    // A drive's top folder, or the whole filesystem's, goes up to This PC.
    function upTarget() {
        if (location === "home")
            return ""
        if (location === "thispc")
            return "home"
        if (location === "/" || driveAt(location, true) !== null)
            return "thispc"
        return explorer.parentOf(location)
    }

    function up() {
        const target = upTarget()
        if (target !== "") {
            const from = location
            go(target)
            if (atFolder)
                Qt.callLater(() => folderView.selectPaths([from]))
        }
    }

    // The drive a path is on (its mount point is the path when exact).
    function driveAt(path, exact) {
        let best = null
        for (const d of drives.drives.concat(drives.network)) {
            if (!d.mounted || !d.path)
                continue
            const inside = d.path === "/" ? path.startsWith("/") : path === d.path || path.startsWith(d.path + "/")
            if (inside && (best === null || d.path.length > best.path.length))
                best = d
        }
        return best !== null && (!exact || best.path === path) ? best : null
    }

    readonly property var crumbs: {
        if (location === "home")
            return [{ label: qsTr("Home"), target: "home", icon: FeIcons.home }]
        if (location === "thispc" || location === "")
            return [{ label: qsTr("This PC"), target: "thispc", icon: FeIcons.pc }]
        const home = explorer.home
        let out, rest, base
        if (location === home || location.startsWith(home + "/")) {
            out = [{ label: explorer.nameOf(home), target: home, icon: FeIcons.home }]
            base = home
        } else {
            const d = driveAt(location, false)
            base = d ? d.path : "/"
            out = [{ label: qsTr("This PC"), target: "thispc", icon: FeIcons.pc },
                   { label: d ? d.title : "/", target: base }]
        }
        rest = location.slice(base.length).split("/").filter(s => s !== "")
        let path = base === "/" ? "" : base
        for (const part of rest) {
            path += "/" + part
            out.push({ label: part, target: path })
        }
        if (folder.search !== "")
            out.push({ label: qsTr("Search results"), target: location })
        return out
    }

    // ---------- Selection and commands ----------

    function updateSelection() {
        if (atFolder)
            selection = folderView.selectedItems()
        else if (location === "home" && homeView.chosen !== "")
            selection = [explorer.info(homeView.chosen)]
        else
            selection = []
    }

    function selectedPaths() {
        return selection.map(item => item.path)
    }

    function chosenDrive() {
        if (location !== "thispc" || pcView.chosenId === "")
            return null
        for (const d of drives.drives.concat(drives.network))
            if (d.id === pcView.chosenId)
                return d
        return null
    }

    function activate(item) {
        if (choosing && !item.isDir) {
            nameField.text = item.name
            acceptChoice()
            return
        }
        if (item.isDir)
            go(item.path)
        else if (!explorer.open(item.path))
            message = explorer.lastError()
    }

    function openSelection() {
        if (choosing) {
            if (selection.length === 1 && selection[0].isDir)
                go(selection[0].path)
            else
                acceptChoice()
            return
        }
        const items = selection
        if (items.length === 1) {
            activate(items[0])
            return
        }
        for (const item of items)
            if (!item.isDir)
                explorer.open(item.path)
    }

    function openDrive(drive) {
        if (drive.mounted && drive.path)
            go(drive.path)
        else
            drives.mount(drive)
    }

    function focusContent() {
        if (atFolder)
            folderView.focusView()
        else if (location === "thispc")
            pcView.forceActiveFocus()
        else
            homeView.forceActiveFocus()
    }

    function cutSelection() {
        if (selection.length > 0)
            explorer.cut(selectedPaths())
    }

    function copySelection() {
        if (selection.length > 0)
            explorer.copy(selectedPaths())
    }

    function paste(into) {
        const dir = into || folderPath
        if (dir === "" || !explorer.canPaste)
            return
        const conflicts = explorer.pasteConflicts(dir)
        if (conflicts.length > 0)
            conflictDialog.ask(dir, conflicts)
        else
            explorer.paste(dir, "keep")
    }

    function renameSelection() {
        if (atFolder && selection.length === 1)
            folderView.startRename(selection[0].path)
    }

    function deleteSelection(permanently) {
        const paths = selectedPaths()
        if (paths.length === 0)
            return
        const what = paths.length === 1 ? "'" + explorer.nameOf(paths[0]) + "'" : qsTr("these %n item(s)", "", paths.length)
        if (permanently) {
            confirm.ask({
                title: qsTr("Delete permanently?"),
                text: qsTr("Are you sure you want to permanently delete %1? They don't go to the Trash and can't be brought back.").arg(what),
                confirmText: qsTr("Delete"),
                accepted: () => explorer.remove(paths)
            })
            return
        }
        const failed = explorer.trash(paths)
        folder.reload()
        updateSelection()
        if (failed.length > 0)
            confirm.ask({
                title: qsTr("Delete permanently?"),
                text: qsTr("%n item(s) can't go to the Trash (the drive has none). Delete them permanently instead?", "", failed.length),
                confirmText: qsTr("Delete"),
                accepted: () => explorer.remove(failed)
            })
    }

    function newFolder() {
        if (!atFolder)
            return
        const made = explorer.createFolder(folderPath)
        if (made === "") {
            message = explorer.lastError()
            return
        }
        folder.reload()
        folderView.startRename(made)
    }

    function newFile() {
        if (!atFolder)
            return
        const made = explorer.createFile(folderPath)
        if (made === "") {
            message = explorer.lastError()
            return
        }
        folder.reload()
        folderView.startRename(made)
    }

    function showProperties() {
        const drive = chosenDrive()
        if (drive) {
            win.openInfo({ drive: drive })
            return
        }
        const paths = selectedPaths()
        if (paths.length > 0)
            win.openInfo({ paths: paths })
        else if (atFolder)
            win.openInfo({ paths: [folderPath] })
    }

    // The folder a folder command means: the one selected, else where you are.
    function targetFolder() {
        if (selection.length === 1 && selection[0].isDir)
            return selection[0].path
        return folderPath !== "" ? folderPath : explorer.home
    }

    function copyPaths() {
        const paths = selectedPaths()
        explorer.copyText((paths.length > 0 ? paths : [targetFolder()]).map(p => "\"" + p + "\"").join("\n"))
    }

    function togglePin() {
        const path = targetFolder()
        if (explorer.isPinned(path))
            explorer.unpin(path)
        else
            explorer.pin(path)
    }

    function setView(mode) {
        viewMode = mode
        if (!atFolder)
            return
        Qt.callLater(() => {
            const i = folder.indexOf(folderView.currentPath)
            if (i >= 0)
                folderView.activeView.positionViewAtIndex(i, ItemView.Contain)
        })
    }

    function zoom(steps) {
        const i = zoomOrder.indexOf(viewMode)
        setView(zoomOrder[Math.max(0, Math.min(zoomOrder.length - 1, (i < 0 ? 0 : i) + steps))])
    }

    function toggleKind(kind) {
        const kinds = folder.kinds.slice()
        const i = kinds.indexOf(kind)
        if (i >= 0)
            kinds.splice(i, 1)
        else
            kinds.push(kind)
        folder.kinds = kinds
    }

    function search(text) {
        if (!atFolder) {
            go(explorer.home)
            searchField.text = text
        }
        folder.search = text
    }

    function typedAddress(text) {
        const t = text.trim()
        if (t === "")
            return
        if (t.toLowerCase() === qsTr("Home").toLowerCase() || t === "home") {
            go("home")
            return
        }
        if (t.toLowerCase() === qsTr("This PC").toLowerCase()) {
            go("thispc")
            return
        }
        const dir = explorer.resolve(t, folderPath)
        if (dir !== "") {
            go(dir)
            return
        }
        const file = t.startsWith("~/") ? explorer.home + t.slice(1) : t
        if (explorer.exists(file) && explorer.open(file))
            return
        message = qsTr("Can't find '%1'. Check the spelling and try again.").arg(t)
    }

    // ---------- Choosing (a file dialog) ----------

    // The folder typed names are taken from: where you are, else home.
    function chooserBase() {
        return atFolder ? folderPath : explorer.home
    }
    function absolutePath(name, base) {
        if (name.startsWith("/"))
            return name
        if (name === "~" || name.startsWith("~/"))
            return explorer.home + name.slice(1)
        return base + "/" + name
    }
    // What is in the name box: one name, or several in quotes ("a.txt" "b.txt").
    function typedNames(text) {
        const t = text.trim()
        if (t === "")
            return []
        if (!t.includes('"'))
            return [t]
        const names = []
        const quoted = /"([^"]+)"/g
        let m
        while ((m = quoted.exec(t)) !== null)
            names.push(m[1])
        return names
    }
    // A name with no extension gets the one of the type picked ("*.png"), as Windows' Save As does.
    function withExtension(name) {
        const f = chooserFilters[filterIndex]
        if (!f || name.includes(".") || f.patterns.length !== 1)
            return name
        const m = /^\*(\.[A-Za-z0-9_+-]+)$/.exec(f.patterns[0])
        return m ? name + m[1] : name
    }
    function applyFilter() {
        const f = chooserFilters[filterIndex]
        const all = f && f.patterns.some(p => p === "*" || p === "*.*")
        folder.nameFilters = f && !all ? f.patterns : []
        folder.mimeFilters = f && !all ? f.mimes : []
    }
    function finishWith(paths) {
        request.accept(paths, filterIndex, choiceValues)
    }

    // Open, Save or Select Folder: what the name box says, else what is selected.
    function acceptChoice() {
        if (!choosing)
            return
        const text = nameField.text.trim()
        const base = chooserBase()
        if (pickingFolder) {
            let dir = text === "" ? (atFolder ? folderPath : "") : explorer.resolve(text, base)
            if (text === "" && selection.length === 1 && selection[0].isDir)
                dir = selection[0].path
            if (dir === "") {
                message = text === "" ? qsTr("Choose a folder first.") : qsTr("Can't find '%1'. Check the spelling and try again.").arg(text)
                return
            }
            if (chooserMode === "saveFiles") {
                const names = chooserOptions.files || []
                const there = names.filter(n => explorer.exists(dir + "/" + n))
                const done = () => finishWith(names.map(n => dir + "/" + n))
                if (there.length > 0)
                    replaceDialog.ask(there.length === 1 ? qsTr("%1 already exists.").arg(there[0])
                                                         : qsTr("%1 of these files already exist in %2.").arg(there.length).arg(explorer.nameOf(dir)), done)
                else
                    done()
                return
            }
            finishWith([dir])
            return
        }
        const names = typedNames(text)
        if (!saving) {
            if (names.length === 0) {
                const files = selection.filter(i => !i.isDir)
                if (files.length > 0)
                    finishWith((chooserOptions.multiple ? files : files.slice(0, 1)).map(i => i.path))
                else if (selection.length === 1)
                    go(selection[0].path)
                return
            }
            if (names.length === 1) {
                const dir = explorer.resolve(names[0], base)
                if (dir !== "") {
                    go(dir)
                    nameField.text = ""
                    return
                }
            }
            const paths = names.map(n => absolutePath(n, base))
            const missing = paths.filter(p => !explorer.exists(p))
            if (missing.length > 0) {
                message = qsTr("%1\nFile not found. Check the file name and try again.").arg(explorer.nameOf(missing[0]))
                return
            }
            finishWith(chooserOptions.multiple ? paths : paths.slice(0, 1))
            return
        }
        // Save As
        if (names.length === 0)
            return
        const name = names[0]
        const dir = explorer.resolve(name, base)
        if (dir !== "") {
            go(dir)
            nameField.text = ""
            return
        }
        const path = absolutePath(withExtension(name), base)
        if (!explorer.isDir(explorer.parentOf(path))) {
            message = qsTr("%1 doesn't exist. Check the folder name and try again.").arg(explorer.parentOf(path))
            return
        }
        if (explorer.exists(path))
            replaceDialog.ask(qsTr("%1 already exists.").arg(explorer.nameOf(path)), () => finishWith([path]))
        else
            finishWith([path])
    }

    // Tests answer the dialog as a person would: a name, then Enter.
    function testChoose(text) {
        nameField.text = text
        acceptChoice()
    }

    // What is selected goes in the name box, as Windows writes it.
    onSelectionChanged: {
        if (!choosing || nameField.activeFocus)
            return
        const files = selection.filter(i => !i.isDir)
        if (pickingFolder) {
            if (selection.length === 1 && selection[0].isDir)
                nameField.text = selection[0].name
        } else if (files.length === 1) {
            nameField.text = files[0].name
        } else if (files.length > 1 && !saving) {
            nameField.text = files.map(i => '"' + i.name + '"').join(" ")
        }
    }

    onClosing: if (choosing) request.cancel()

    // ---------- What happens ----------

    Component.onCompleted: {
        if (choosing) {
            folder.dirsOnly = pickingFolder
            applyFilter()
            const values = {}
            for (const c of chooserOptions.choices || [])
                values[c.id] = c.selected
            choiceValues = values
            nameField.text = chooserOptions.currentName || ""
            // The name without its extension is selected, ready to type over.
            const dot = nameField.text.lastIndexOf(".")
            if (saving)
                Qt.callLater(() => { nameField.forceActiveFocus(); nameField.select(0, dot > 0 ? dot : nameField.text.length) })
        }
        folder.showHidden = explorer.setting("view/showHidden", false)
        folder.showExtensions = explorer.setting("view/showExtensions", true)
        folder.sortKey = explorer.setting("view/sortKey", "name")
        folder.sortDescending = explorer.setting("view/sortDescending", false)
        go(startTarget(), false)
    }

    Connections {
        target: folder
        function onOptionsChanged() {
            explorer.setSetting("view/showHidden", folder.showHidden)
            explorer.setSetting("view/showExtensions", folder.showExtensions)
            explorer.setSetting("view/sortKey", folder.sortKey)
            explorer.setSetting("view/sortDescending", folder.sortDescending)
        }
        function onCountChanged() { win.updateSelection() }
    }

    Connections {
        target: explorer
        function onJobFinished(error, made) {
            if (error !== "")
                win.message = error
            folder.reload()
            if (win.atFolder && made.length > 0 && made.every(p => explorer.parentOf(p) === win.folderPath))
                folderView.selectPaths(made)
        }
    }

    // Compressing and extracting: the archive or folder made, selected.
    Connections {
        target: fileActions
        function onFinished(error, made) {
            if (error !== "")
                win.message = error
            folder.reload()
            if (win.atFolder && made.length > 0 && made.every(p => explorer.parentOf(p) === win.folderPath))
                Qt.callLater(() => folderView.selectPaths(made))
        }
    }

    Connections {
        target: drives
        function onMounted(id, path) { win.go(path) }
        function onStatusChanged() { if (drives.error !== "") win.message = drives.error }
    }

    Timer {
        interval: 9000
        running: win.message !== ""
        onTriggered: win.message = ""
    }

    // ---------- Keys ----------

    Shortcut { sequences: ["Alt+Left", "Back"]; context: Qt.WindowShortcut; onActivated: win.back() }
    Shortcut { sequences: ["Alt+Right", "Forward"]; context: Qt.WindowShortcut; onActivated: win.forward() }
    Shortcut { sequence: "Alt+Up"; context: Qt.WindowShortcut; onActivated: win.up() }
    Shortcut { sequence: "Backspace"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.up() }
    Shortcut { sequences: ["Ctrl+L", "Alt+D", "F4"]; context: Qt.WindowShortcut; onActivated: address.edit() }
    Shortcut { sequences: ["Ctrl+F", "Ctrl+E", "F3"]; context: Qt.WindowShortcut; onActivated: { searchField.forceActiveFocus(); searchField.selectAll() } }
    Shortcut { sequences: ["F5", "Ctrl+R"]; context: Qt.WindowShortcut; onActivated: win.refresh() }
    Shortcut { sequence: "Ctrl+C"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.copySelection() }
    Shortcut { sequence: "Ctrl+X"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.cutSelection() }
    Shortcut { sequence: "Ctrl+V"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.paste() }
    Shortcut { sequence: "Delete"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.deleteSelection(false) }
    Shortcut { sequence: "Shift+Delete"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.deleteSelection(true) }
    Shortcut { sequence: "F2"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.renameSelection() }
    Shortcut { sequence: "Ctrl+A"; context: Qt.WindowShortcut; enabled: win.keysFree && win.atFolder; onActivated: folderView.selectAll() }
    Shortcut { sequence: "Ctrl+Shift+N"; context: Qt.WindowShortcut; onActivated: win.newFolder() }
    Shortcut { sequence: "Ctrl+Shift+C"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.copyPaths() }
    Shortcut { sequences: ["Alt+Return", "Alt+Enter", "Ctrl+I"]; context: Qt.WindowShortcut; onActivated: win.showProperties() }
    Shortcut { sequence: "Ctrl+N"; context: Qt.WindowShortcut; onActivated: explorer.openWindow(win.atFolder ? win.folderPath : win.location) }
    Shortcut { sequence: "Ctrl+W"; context: Qt.WindowShortcut; onActivated: win.close() }
    Shortcut { sequence: "Ctrl+H"; context: Qt.WindowShortcut; onActivated: folder.showHidden = !folder.showHidden }
    Shortcut { sequences: ["Ctrl+=", "Ctrl++"]; context: Qt.WindowShortcut; onActivated: win.zoom(1) }
    Shortcut { sequence: "Ctrl+-"; context: Qt.WindowShortcut; onActivated: win.zoom(-1) }
    Shortcut { sequence: "F1"; context: Qt.WindowShortcut; onActivated: win.helpVisible = !win.helpVisible }
    Shortcut {
        sequence: "Esc"
        context: Qt.WindowShortcut
        enabled: win.helpVisible || (win.keysFree && (folder.search !== "" || win.selection.length > 0))
        onActivated: {
            if (win.helpVisible)
                win.helpVisible = false
            else if (folder.search !== "")
                win.search("")
            else if (win.atFolder)
                folderView.selectNone()
        }
    }
    Instantiator {
        model: win.viewModes
        delegate: Shortcut {
            required property var modelData
            sequence: modelData.keys
            context: Qt.WindowShortcut
            onActivated: win.setView(modelData.id)
        }
    }

    function refresh() {
        if (atFolder)
            folder.reload()
        else if (location === "home")
            homeView.refresh()
        drives.refresh()
    }

    // ---------- Menus ----------

    // A MenuItem that is left out, not just greyed, when it doesn't apply.
    component Item_: MenuItem {
        id: plainItem
        property bool shown: true
        visible: shown
        height: shown ? implicitHeight : 0
        hoverEnabled: true
        background: MenuLight { item: plainItem }
    }
    // A menu line's light, while the pointer or the keys are on it.
    component MenuLight: Rectangle {
        property MenuItem item
        implicitWidth: 200
        implicitHeight: 36
        x: 4
        width: item ? item.width - 8 : 0
        radius: Math.min(4, theme.radius)
        color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, item && item.down ? 0.12 : item && (item.highlighted || item.hovered) ? 0.08 : 0)
    }
    component Separator_: MenuSeparator {
        property bool shown: true
        visible: shown
        height: shown ? implicitHeight : 0
    }
    component Check_: MenuItem {
        id: checkItem
        checkable: true
        hoverEnabled: true
        background: MenuLight { item: checkItem }
    }

    FeMenu {
        id: newMenu
        Item_ { text: qsTr("Folder"); onTriggered: win.newFolder() }
        Item_ { text: qsTr("Text document"); onTriggered: win.newFile() }
    }

    FeMenu {
        id: sortMenu
        Repeater {
            model: win.sortKeys
            delegate: Check_ {
                required property var modelData
                text: modelData.label
                checked: folder.sortKey === modelData.id
                onTriggered: { folder.sortKey = modelData.id; checked = Qt.binding(() => folder.sortKey === modelData.id) }
            }
        }
        MenuSeparator {}
        Check_ { text: qsTr("Ascending"); checked: !folder.sortDescending; onTriggered: { folder.sortDescending = false; checked = Qt.binding(() => !folder.sortDescending) } }
        Check_ { text: qsTr("Descending"); checked: folder.sortDescending; onTriggered: { folder.sortDescending = true; checked = Qt.binding(() => folder.sortDescending) } }
    }

    FeMenu {
        id: viewMenu
        Repeater {
            model: win.viewModes
            delegate: Check_ {
                required property var modelData
                text: modelData.label
                checked: win.viewMode === modelData.id
                onTriggered: { win.setView(modelData.id); checked = Qt.binding(() => win.viewMode === modelData.id) }
            }
        }
        MenuSeparator {}
        Check_ { text: qsTr("Compact view"); checked: win.compact; onTriggered: win.compact = checked }
        FeMenu {
            title: qsTr("Show")
            Check_ { text: qsTr("Navigation pane"); checked: win.navVisible; onTriggered: win.navVisible = checked }
            Check_ { text: qsTr("File name extensions"); checked: folder.showExtensions; onTriggered: folder.showExtensions = checked }
            Check_ { text: qsTr("Hidden items"); checked: folder.showHidden; onTriggered: folder.showHidden = checked }
        }
    }

    FeMenu {
        id: filterMenu
        Repeater {
            model: win.filterKinds
            delegate: Check_ {
                required property var modelData
                text: modelData.label
                checked: folder.kinds.indexOf(modelData.id) >= 0
                onTriggered: { win.toggleKind(modelData.id); checked = Qt.binding(() => folder.kinds.indexOf(modelData.id) >= 0) }
            }
        }
        MenuSeparator {}
        Item_ { text: qsTr("Clear filters"); enabled: folder.kinds.length > 0; onTriggered: folder.kinds = [] }
    }

    FeMenu {
        id: moreMenu
        Item_ { text: qsTr("Select all"); enabled: win.atFolder; onTriggered: folderView.selectAll() }
        Item_ { text: qsTr("Select none"); enabled: win.atFolder; onTriggered: folderView.selectNone() }
        Item_ { text: qsTr("Invert selection"); enabled: win.atFolder; onTriggered: folderView.invert() }
        MenuSeparator {}
        Item_ { text: qsTr("Open in Terminal"); onTriggered: explorer.openTerminal(win.targetFolder()) }
        Item_ { text: qsTr("New window"); onTriggered: explorer.openWindow(win.atFolder ? win.folderPath : win.location) }
        Item_ { text: qsTr("Copy as path"); onTriggered: win.copyPaths() }
        Item_ {
            shown: win.atFolder || (win.selection.length === 1 && win.selection[0].isDir)
            text: explorer.pinned.indexOf(win.targetFolder()) >= 0 ? qsTr("Unpin from Quick access") : qsTr("Pin to Quick access")
            onTriggered: win.togglePin()
        }
        MenuSeparator {}
        Item_ { text: qsTr("Properties"); enabled: win.atFolder || win.selection.length > 0 || win.chosenDrive() !== null; onTriggered: win.showProperties() }
        Item_ { text: qsTr("Keyboard shortcuts"); onTriggered: win.helpVisible = true }
    }

    // ---------- Right-click on things ----------
    // What was clicked is win.selection. Windows 11's menu first: what is
    // done most as icons along its top, then the rest, and "Show more options"
    // for the full one (Shift + right-click and Shift + F10 open that at
    // once, and Settings can make it the one that opens).
    readonly property var menuPaths: selection.map(i => i.path)
    readonly property bool menuSingle: selection.length === 1
    readonly property bool menuOneFolder: menuSingle && selection[0].isDir === true
    readonly property bool menuOneFile: menuSingle && selection[0].isDir !== true
    readonly property bool menuElsewhere: menuSingle && (folder.search !== "" || !atFolder)
    // Everything selected is in one folder (Compress to takes them together).
    readonly property bool menuTogether: selection.length > 0 && selection.every(i => explorer.parentOf(i.path) === explorer.parentOf(selection[0].path))
    property var menuApps: []
    property var menuTools: []
    property bool menuOnStart: false
    property bool menuFavorite: false
    property bool menuText: false
    property bool menuArchive: false
    property bool menuWindows: false
    property string menuEditor: ""
    readonly property bool menuPermanent: fileActions.setting("showDeletePermanently", true)

    // Where the last right-click menu opened, for Show more options.
    property var menuAnchor: ({ item: null, x: 0, y: 0 })
    function showItemMenu(parentItem, x, y, full) {
        const p = menuPaths[0] || ""
        menuApps = menuOneFile ? fileActions.openWithApps(p) : []
        menuTools = fileActions.integrations().filter(t => t.shown && (menuOneFolder ? t.folders : t.files))
        menuOnStart = menuSingle && fileActions.isPinnedToStart(p)
        menuFavorite = menuSingle && fileActions.isFavorite(p)
        menuText = menuOneFile && fileActions.isText(p)
        menuArchive = menuOneFile && fileActions.isArchive(p)
        menuWindows = menuOneFile && fileActions.isWindowsProgram(p)
        menuEditor = menuText ? fileActions.editorName() : ""
        const classic = full || fileActions.setting("classic", false)
        menuAnchor = { item: parentItem, x: x, y: y }
        ;(classic ? classicMenu : itemMenu).openAt(parentItem, x, y)
    }
    // Where an item is in a menu (to put lines made later before it).
    function indexIn(menu, item) {
        for (let i = 0; i < menu.count; ++i)
            if (menu.itemAt(i) === item)
                return i
        return menu.count
    }
    function compressSelection(format) { fileActions.compress(menuPaths, format) }
    function sendTo(folderPath) {
        explorer.copyTo(menuPaths, folderPath)
    }
    readonly property var compressFormats: [
        { id: "zip", label: qsTr("ZIP File") },
        { id: "7z", label: qsTr("7z File") },
        { id: "tar", label: qsTr("TAR File") },
        { id: "tar.gz", label: qsTr("TAR.GZ File") },
        { id: "tar.xz", label: qsTr("TAR.XZ File") },
        { id: "tar.zst", label: qsTr("TAR.ZST File") }
    ]

    // One of the icons along the top of Windows 11's menu.
    component MenuTool: ToolButton {
        id: tool
        property string iconPath
        property string label
        signal chosen()
        Layout.fillWidth: true
        implicitWidth: Math.max(64, labelText.implicitWidth + 16)
        implicitHeight: 62
        hoverEnabled: true
        focusPolicy: Qt.NoFocus
        Accessible.name: label
        ToolTip.visible: hovered && !enabled
        onClicked: { itemMenu.close(); tool.chosen() }
        // A rounded rectangle when pointed at or pressed, not Material's circle.
        background: Rectangle {
            radius: Math.min(6, theme.radius)
            color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, tool.down ? 0.12 : tool.hovered ? 0.07 : 0)
        }
        contentItem: ColumnLayout {
            spacing: 4
            opacity: tool.enabled ? 1 : 0.4
            Icon {
                Layout.alignment: Qt.AlignHCenter
                path: tool.iconPath
                color: theme.accent
                size: 20
            }
            Label {
                id: labelText
                Layout.alignment: Qt.AlignHCenter
                text: tool.label
                font.pixelSize: 12
            }
        }
    }

    FeMenu {
        id: itemMenu
        // As wide as Windows 11's, so its lines and shortcuts fit.
        width: 320 + 2 * shade
        // Its submenus' own lines have icons too.
        delegate: FeMenuItem {}
        // The commands done most, as icons.
        Item {
            implicitWidth: tools.implicitWidth + 16
            implicitHeight: tools.implicitHeight + 8
            RowLayout {
                id: tools
                x: 8
                y: 2
                width: parent.width - 16
                spacing: 2
                MenuTool { iconPath: FeIcons.cut; label: qsTr("Cut"); onChosen: win.cutSelection() }
                MenuTool { iconPath: FeIcons.copy; label: qsTr("Copy"); onChosen: win.copySelection() }
                MenuTool { iconPath: FeIcons.rename; label: qsTr("Rename"); enabled: win.atFolder && win.menuSingle; onChosen: win.renameSelection() }
                MenuTool { visible: !win.menuOneFolder; iconPath: FeIcons.share; label: qsTr("Share"); onChosen: fileActions.share(win.menuPaths) }
                MenuTool { iconPath: FeIcons.trash; label: qsTr("Delete"); enabled: win.atFolder; onChosen: win.deleteSelection(false) }
            }
            Rectangle {
                anchors.bottom: parent.bottom
                x: 4
                width: parent.width - 8
                height: 1
                color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.1)
            }
        }
        FeMenuItem { text: qsTr("Open"); iconPath: FeIcons.open; hint: qsTr("Enter"); font.bold: true; onTriggered: win.openSelection() }
        FeMenuItem { shown: win.menuOneFolder; text: qsTr("Open in new window"); iconPath: FeIcons.newWindow; onTriggered: explorer.openWindow(win.menuPaths[0]) }
        FeSubMenu {
            id: openWithMenu
            title: qsTr("Open with")
            iconPath: FeIcons.openWith
            shown: win.menuOneFile && win.menuApps.length > 0
            Instantiator {
                model: win.menuApps
                delegate: FeMenuItem {
                    required property var modelData
                    text: modelData.isDefault ? qsTr("%1 (default)").arg(modelData.name) : modelData.name
                    appIcon: modelData.icon
                    onTriggered: fileActions.openWith(modelData.id, win.menuPaths)
                }
                onObjectAdded: (index, object) => openWithMenu.insertItem(index, object)
                onObjectRemoved: (index, object) => openWithMenu.removeItem(object)
            }
            MenuSeparator {}
            FeMenuItem { text: qsTr("Choose default apps"); onTriggered: fileActions.openSettings("apps/defaults") }
        }
        FeMenuItem { shown: win.menuElsewhere; text: qsTr("Open file location"); iconPath: FeIcons.open; onTriggered: { const p = win.menuPaths[0]; win.go(explorer.parentOf(p)); Qt.callLater(() => folderView.selectPaths([p])) } }
        FeMenuItem { shown: win.menuText; text: qsTr("Edit in %1").arg(win.menuEditor); iconPath: FeIcons.edit; onTriggered: fileActions.edit(win.menuPaths[0]) }
        FeMenuItem { shown: win.menuArchive; text: qsTr("Extract all"); iconPath: FeIcons.extract; onTriggered: fileActions.extract(win.menuPaths[0]) }
        FeMenuItem { shown: win.menuWindows; text: qsTr("Troubleshoot compatibility"); iconPath: FeIcons.windows; onTriggered: fileActions.openSettings("compatibility") }
        FeMenuItem {
            shown: win.menuOneFolder
            text: win.menuOneFolder && explorer.pinned.indexOf(win.menuPaths[0]) >= 0 ? qsTr("Unpin from Quick access") : qsTr("Pin to Quick access")
            iconPath: FeIcons.pin
            onTriggered: win.togglePin()
        }
        FeMenuItem {
            shown: win.menuSingle
            text: win.menuOnStart ? qsTr("Unpin from Start") : qsTr("Pin to Start")
            iconPath: FeIcons.startPin
            onTriggered: fileActions.setPinnedToStart(win.menuPaths[0], !win.menuOnStart)
        }
        FeMenuItem {
            shown: win.menuSingle
            text: win.menuFavorite ? qsTr("Remove from Favorites") : qsTr("Add to Favorites")
            iconPath: FeIcons.star
            onTriggered: fileActions.setFavorite(win.menuPaths[0], !win.menuFavorite)
        }
        FeSubMenu {
            id: compressMenu
            title: qsTr("Compress to")
            iconPath: FeIcons.compress
            shown: win.menuTogether && !win.menuElsewhere
            Instantiator {
                model: win.compressFormats
                delegate: FeMenuItem {
                    required property var modelData
                    text: modelData.label
                    onTriggered: win.compressSelection(modelData.id)
                }
                onObjectAdded: (index, object) => compressMenu.insertItem(index, object)
                onObjectRemoved: (index, object) => compressMenu.removeItem(object)
            }
        }
        FeMenuItem { text: qsTr("Copy as path"); iconPath: FeIcons.copyPath; hint: "Ctrl+Shift+C"; onTriggered: win.copyPaths() }
        FeMenuItem { text: qsTr("Properties"); iconPath: FeIcons.properties; hint: "Alt+Enter"; onTriggered: win.showProperties() }
        // Apps that open files and folders: Open with Code, and your own.
        MenuSeparator { visible: win.menuTools.length > 0 || win.menuOneFolder; height: visible ? implicitHeight : 0 }
        Instantiator {
            model: win.menuTools
            delegate: FeMenuItem {
                required property var modelData
                text: modelData.label
                appIcon: modelData.icon
                iconPath: FeIcons.command
                onTriggered: fileActions.runIntegration(modelData.id, win.menuPaths)
            }
            onObjectAdded: (index, object) => itemMenu.insertItem(win.indexIn(itemMenu, terminalLine) + index, object)
            onObjectRemoved: (index, object) => itemMenu.removeItem(object)
        }
        FeMenuItem { id: terminalLine; shown: win.menuOneFolder; text: qsTr("Open in Terminal"); iconPath: FeIcons.terminal; onTriggered: explorer.openTerminal(win.menuPaths[0]) }
        MenuSeparator { visible: win.atFolder && win.menuPermanent; height: visible ? implicitHeight : 0 }
        FeMenuItem { shown: win.atFolder && win.menuPermanent; text: qsTr("Delete permanently"); iconPath: FeIcons.deleteForever; hint: "Shift+Delete"; onTriggered: win.deleteSelection(true) }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Show more options"); iconPath: FeIcons.moreOptions; hint: "Shift+F10"; onTriggered: Qt.callLater(() => classicMenu.openAt(win.menuAnchor.item, win.menuAnchor.x, win.menuAnchor.y)) }
    }

    // The full menu, as Windows' "Show more options" has it.
    FeMenu {
        id: classicMenu
        width: 260 + 2 * shade
        Item_ { text: qsTr("Open"); font.bold: true; onTriggered: win.openSelection() }
        Item_ { shown: win.menuOneFolder; text: qsTr("Open in new window"); onTriggered: explorer.openWindow(win.menuPaths[0]) }
        Item_ {
            shown: win.menuOneFolder
            text: win.menuOneFolder && explorer.pinned.indexOf(win.menuPaths[0]) >= 0 ? qsTr("Unpin from Quick access") : qsTr("Pin to Quick access")
            onTriggered: win.togglePin()
        }
        Item_ { shown: win.menuOneFolder; text: qsTr("Open in Terminal"); onTriggered: explorer.openTerminal(win.menuPaths[0]) }
        Instantiator {
            model: win.menuTools
            delegate: Item_ {
                required property var modelData
                text: modelData.label
                onTriggered: fileActions.runIntegration(modelData.id, win.menuPaths)
            }
            onObjectAdded: (index, object) => classicMenu.insertItem(4 + index, object)
            onObjectRemoved: (index, object) => classicMenu.removeItem(object)
        }
        Item_ { shown: win.menuElsewhere; text: qsTr("Open file location"); onTriggered: { const p = win.menuPaths[0]; win.go(explorer.parentOf(p)); Qt.callLater(() => folderView.selectPaths([p])) } }
        FeMenu {
            id: classicOpenWith
            title: qsTr("Open with")
            Instantiator {
                model: win.menuApps
                delegate: Item_ {
                    required property var modelData
                    text: modelData.isDefault ? qsTr("%1 (default)").arg(modelData.name) : modelData.name
                    onTriggered: fileActions.openWith(modelData.id, win.menuPaths)
                }
                onObjectAdded: (index, object) => classicOpenWith.insertItem(index, object)
                onObjectRemoved: (index, object) => classicOpenWith.removeItem(object)
            }
            MenuSeparator {}
            Item_ { text: qsTr("Choose default apps"); onTriggered: fileActions.openSettings("apps/defaults") }
        }
        Item_ { shown: win.menuText; text: qsTr("Edit in %1").arg(win.menuEditor); onTriggered: fileActions.edit(win.menuPaths[0]) }
        Item_ { shown: win.menuArchive; text: qsTr("Extract all"); onTriggered: fileActions.extract(win.menuPaths[0]) }
        Item_ { shown: win.menuWindows; text: qsTr("Troubleshoot compatibility"); onTriggered: fileActions.openSettings("compatibility") }
        Item_ { shown: win.menuSingle; text: win.menuOnStart ? qsTr("Unpin from Start") : qsTr("Pin to Start"); onTriggered: fileActions.setPinnedToStart(win.menuPaths[0], !win.menuOnStart) }
        Item_ { shown: win.menuSingle; text: win.menuFavorite ? qsTr("Remove from Favorites") : qsTr("Add to Favorites"); onTriggered: fileActions.setFavorite(win.menuPaths[0], !win.menuFavorite) }
        MenuSeparator {}
        Item_ { text: qsTr("Copy as path"); onTriggered: win.copyPaths() }
        Item_ { text: qsTr("Share"); onTriggered: fileActions.share(win.menuPaths) }
        FeMenu {
            id: sendToMenu
            title: qsTr("Send to")
            Item_ {
                text: qsTr("Compressed (zipped) folder")
                enabled: win.menuTogether && !win.menuElsewhere
                onTriggered: win.compressSelection("zip")
            }
            Item_ {
                text: qsTr("Desktop (create shortcut)")
                enabled: fileActions.desktopFolder() !== ""
                onTriggered: { for (const p of win.menuPaths) fileActions.createShortcut(p, fileActions.desktopFolder()) }
            }
            Item_ {
                text: qsTr("Documents")
                enabled: fileActions.documentsFolder() !== ""
                onTriggered: win.sendTo(fileActions.documentsFolder())
            }
            Item_ {
                text: qsTr("LocalSend")
                onTriggered: fileActions.share(win.menuPaths)
            }
            // Drives that can be taken out, as Windows lists them.
            Instantiator {
                model: drives.drives.filter(d => d.removable === true && d.mounted === true && (d.path || "") !== "")
                delegate: Item_ {
                    required property var modelData
                    text: modelData.label || modelData.name || modelData.path
                    onTriggered: win.sendTo(modelData.path)
                }
                onObjectAdded: (index, object) => sendToMenu.insertItem(4 + index, object)
                onObjectRemoved: (index, object) => sendToMenu.removeItem(object)
            }
        }
        MenuSeparator {}
        Item_ { text: qsTr("Cut"); onTriggered: win.cutSelection() }
        Item_ { text: qsTr("Copy"); onTriggered: win.copySelection() }
        Item_ { shown: win.menuOneFolder && explorer.canPaste; text: qsTr("Paste into folder"); onTriggered: win.paste(win.menuPaths[0]) }
        Separator_ { shown: win.atFolder }
        Item_ { shown: win.atFolder; text: qsTr("Create shortcut"); onTriggered: { const made = win.menuPaths.map(p => fileActions.createShortcut(p)).filter(p => p !== ""); folder.reload(); Qt.callLater(() => folderView.selectPaths(made)) } }
        Item_ { shown: win.atFolder; text: qsTr("Delete"); onTriggered: win.deleteSelection(false) }
        Item_ { shown: win.atFolder && win.menuPermanent; text: qsTr("Delete permanently"); onTriggered: win.deleteSelection(true) }
        Item_ { shown: win.atFolder && win.menuSingle; text: qsTr("Rename"); onTriggered: win.renameSelection() }
        MenuSeparator {}
        Item_ { text: qsTr("Properties"); onTriggered: win.showProperties() }
    }

    // Right-click on a folder's empty space.
    FeMenu {
        id: backgroundMenu
        FeMenu {
            title: qsTr("View")
            Repeater {
                model: win.viewModes
                delegate: Check_ {
                    required property var modelData
                    text: modelData.label
                    checked: win.viewMode === modelData.id
                    onTriggered: { win.setView(modelData.id); checked = Qt.binding(() => win.viewMode === modelData.id) }
                }
            }
        }
        FeMenu {
            title: qsTr("Sort by")
            Repeater {
                model: win.sortKeys
                delegate: Check_ {
                    required property var modelData
                    text: modelData.label
                    checked: folder.sortKey === modelData.id
                    onTriggered: { folder.sortKey = modelData.id; checked = Qt.binding(() => folder.sortKey === modelData.id) }
                }
            }
            MenuSeparator {}
            Check_ { text: qsTr("Ascending"); checked: !folder.sortDescending; onTriggered: { folder.sortDescending = false; checked = Qt.binding(() => !folder.sortDescending) } }
            Check_ { text: qsTr("Descending"); checked: folder.sortDescending; onTriggered: { folder.sortDescending = true; checked = Qt.binding(() => folder.sortDescending) } }
        }
        Item_ { text: qsTr("Refresh"); onTriggered: win.refresh() }
        MenuSeparator {}
        Item_ { text: qsTr("Paste"); enabled: explorer.canPaste; onTriggered: win.paste() }
        FeMenu {
            title: qsTr("New")
            MenuItem { text: qsTr("Folder"); onTriggered: win.newFolder() }
            MenuItem { text: qsTr("Text document"); onTriggered: win.newFile() }
        }
        MenuSeparator {}
        Item_ { text: qsTr("Open in Terminal"); onTriggered: explorer.openTerminal(win.folderPath) }
        Item_ { text: qsTr("Select all"); onTriggered: folderView.selectAll() }
        Item_ {
            text: explorer.pinned.indexOf(win.folderPath) >= 0 ? qsTr("Unpin from Quick access") : qsTr("Pin to Quick access")
            onTriggered: explorer.pinned.indexOf(win.folderPath) >= 0 ? explorer.unpin(win.folderPath) : explorer.pin(win.folderPath)
        }
        MenuSeparator {}
        Item_ { text: qsTr("Properties"); onTriggered: win.openInfo({ paths: [win.folderPath] }) }
    }

    // Right-click on a drive.
    FeMenu {
        id: driveMenu
        property var drive: null
        Item_ {
            text: driveMenu.drive && !driveMenu.drive.mounted ? qsTr("Mount and open") : qsTr("Open")
            font.bold: true
            onTriggered: win.openDrive(driveMenu.drive)
        }
        Item_ {
            shown: driveMenu.drive !== null && driveMenu.drive.mounted === true
            text: qsTr("Open in new window")
            onTriggered: explorer.openWindow(driveMenu.drive.path)
        }
        Item_ {
            shown: driveMenu.drive !== null && driveMenu.drive.mounted === true
            text: qsTr("Open in Terminal")
            onTriggered: explorer.openTerminal(driveMenu.drive.path)
        }
        Item_ {
            // Removable drives only, as in Windows.
            shown: driveMenu.drive !== null && driveMenu.drive.removable === true
                   && (driveMenu.drive.mounted === true || (driveMenu.drive.cryptDevice || "") !== "")
            text: qsTr("Eject")
            onTriggered: drives.eject(driveMenu.drive)
        }
        Item_ {
            shown: driveMenu.drive !== null && driveMenu.drive.mounted === true
            text: qsTr("Copy as path")
            onTriggered: explorer.copyText("\"" + driveMenu.drive.path + "\"")
        }
        MenuSeparator {}
        Item_ { text: qsTr("Properties"); onTriggered: win.openInfo({ drive: driveMenu.drive }) }
    }

    // Right-click in the navigation pane.
    FeMenu {
        id: navMenu
        property var entry: null
        readonly property string path: entry ? (entry.path || (entry.drive ? entry.drive.path : "") || "") : ""
        Item_ { text: qsTr("Open"); font.bold: true; onTriggered: navMenu.entry.drive ? win.openDrive(navMenu.entry.drive) : win.go(navMenu.entry.target) }
        Item_ { shown: navMenu.path !== ""; text: qsTr("Open in new window"); onTriggered: explorer.openWindow(navMenu.path) }
        Item_ { shown: navMenu.path !== ""; text: qsTr("Open in Terminal"); onTriggered: explorer.openTerminal(navMenu.path) }
        Item_ { shown: navMenu.entry !== null && navMenu.entry.type === "pin"; text: qsTr("Unpin from Quick access"); onTriggered: explorer.unpin(navMenu.path) }
        Item_ {
            shown: navMenu.entry !== null && navMenu.entry.type === "drive" && navMenu.entry.drive.removable === true && navMenu.entry.drive.mounted === true
            text: qsTr("Eject")
            onTriggered: drives.eject(navMenu.entry.drive)
        }
        Separator_ { shown: navMenu.path !== "" || (navMenu.entry !== null && navMenu.entry.type === "drive") }
        Item_ {
            shown: navMenu.path !== "" || (navMenu.entry !== null && navMenu.entry.type === "drive")
            text: qsTr("Properties")
            onTriggered: navMenu.entry.drive ? win.openInfo({ drive: navMenu.entry.drive }) : win.openInfo({ paths: [navMenu.path] })
        }
    }

    // ---------- Dialogs ----------

    ConfirmDialog { id: confirm }

    // Get Info windows open from here: one for each item (a summary past
    // eight), or for a drive. Windows of their own, not this one's children:
    // a child window would answer to this window's shortcuts (Esc, Ctrl + W).
    property var infoWindows: []
    function openInfo(what) {
        const component = Qt.createComponent("FeInfo.qml")
        const make = props => {
            const window = component.createObject(win, Object.assign({ owned: true, transientParent: null }, props))
            if (!window) {
                console.warn(component.errorString())
                return
            }
            window.reveal.connect(path => {
                win.go(explorer.parentOf(path))
                Qt.callLater(() => folderView.selectPaths([path]))
                win.requestActivate()
            })
            window.Component.destruction.connect(() => win.infoWindows = win.infoWindows.filter(w => w !== window))
            win.infoWindows = win.infoWindows.concat([window])
            // In front with the keys, as a new window is.
            window.requestActivate()
        }
        if (what.drive)
            make({ drive: what.drive })
        else if (what.paths.length > 8)
            make({ paths: what.paths })
        else
            for (const path of what.paths)
                make({ path: path })
    }

    // Pasting over what is there: Windows' Replace or Skip Files.
    Dialog {
        id: conflictDialog
        property string folderPath: ""
        property var names: []
        function ask(dir, conflicts) {
            folderPath = dir
            names = conflicts
            open()
        }
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        width: Math.min(500, parent ? parent.width - 32 : 500)
        title: qsTr("Replace or skip files")
        onOpened: keepButton.forceActiveFocus()
        ColumnLayout {
            width: parent.width
            spacing: 10
            Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: conflictDialog.names.length === 1
                      ? qsTr("The destination already has a file named '%1'.").arg(conflictDialog.names[0])
                      : qsTr("The destination has %n item(s) with the same names.", "", conflictDialog.names.length)
            }
            Button {
                Layout.fillWidth: true
                text: qsTr("Replace them")
                onClicked: { conflictDialog.close(); explorer.paste(conflictDialog.folderPath, "replace") }
            }
            Button {
                Layout.fillWidth: true
                text: qsTr("Skip them")
                onClicked: { conflictDialog.close(); explorer.paste(conflictDialog.folderPath, "skip") }
            }
            Button {
                id: keepButton
                Layout.fillWidth: true
                highlighted: true
                text: qsTr("Keep both (number the new ones)")
                onClicked: { conflictDialog.close(); explorer.paste(conflictDialog.folderPath, "keep") }
            }
        }
        footer: DialogButtonBox {
            Button { text: qsTr("Cancel"); DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
        }
    }

    // Save As over a file that is there: Windows asks, with No as the default.
    Dialog {
        id: replaceDialog
        property string text: ""
        property var then: null
        function ask(what, action) {
            text = what
            then = action
            open()
        }
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        width: Math.min(440, win.width - 40)
        title: qsTr("Confirm Save As")
        onOpened: noButton.forceActiveFocus()
        onAccepted: if (then) then()
        Label {
            width: parent.width
            wrapMode: Text.WordWrap
            text: replaceDialog.text + "\n" + qsTr("Do you want to replace it?")
        }
        footer: DialogButtonBox {
            Button { text: qsTr("Yes"); DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole }
            Button { id: noButton; text: qsTr("No"); DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
        }
    }
    Shortcut { sequence: "Escape"; context: Qt.WindowShortcut; enabled: win.choosing && !win.popupOpen && !replaceDialog.visible; onActivated: win.request.cancel() }

    // ---------- The window ----------

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            // The command bar
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 48
                Layout.leftMargin: 8
                Layout.rightMargin: 8
                spacing: 2

                FeButton { visible: !win.choosing; iconPath: FeIcons.plus; label: qsTr("New"); dropdown: true; enabled: win.atFolder; onClicked: newMenu.openAt(this, 0, height) }
                // A file dialog has Windows' Open and Save As bar: a new folder, then sorting and the view.
                FeButton { visible: win.choosing; iconPath: FeIcons.plus; label: qsTr("New folder"); enabled: win.atFolder; onClicked: win.newFolder() }
                Rectangle { Layout.preferredWidth: 1; Layout.preferredHeight: 24; Layout.leftMargin: 4; Layout.rightMargin: 4; color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.14) }
                FeButton { visible: !win.choosing; iconPath: FeIcons.cut; tip: qsTr("Cut (Ctrl+X)"); enabled: win.selection.length > 0; onClicked: win.cutSelection() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.copy; tip: qsTr("Copy (Ctrl+C)"); enabled: win.selection.length > 0; onClicked: win.copySelection() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.paste; tip: qsTr("Paste (Ctrl+V)"); enabled: win.atFolder && explorer.canPaste; onClicked: win.paste() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.rename; tip: qsTr("Rename (F2)"); enabled: win.atFolder && win.selection.length === 1; onClicked: win.renameSelection() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.properties; tip: qsTr("Properties (Alt+Enter)"); enabled: win.atFolder || win.selection.length > 0 || win.chosenDrive() !== null; onClicked: win.showProperties() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.trash; tip: qsTr("Delete (Delete)"); enabled: win.atFolder && win.selection.length > 0; onClicked: win.deleteSelection(false) }
                Rectangle { visible: !win.choosing; Layout.preferredWidth: 1; Layout.preferredHeight: 24; Layout.leftMargin: 4; Layout.rightMargin: 4; color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.14) }
                FeButton { iconPath: FeIcons.sort; label: qsTr("Sort"); dropdown: true; enabled: win.atFolder; onClicked: sortMenu.openAt(this, 0, height) }
                FeButton { iconPath: FeIcons.view; label: qsTr("View"); dropdown: true; onClicked: viewMenu.openAt(this, 0, height) }
                FeButton {
                    visible: !win.choosing
                    iconPath: FeIcons.filter
                    label: folder.kinds.length > 0 ? qsTr("Filter (%1)").arg(folder.kinds.length) : qsTr("Filter")
                    dropdown: true
                    checked: folder.kinds.length > 0
                    enabled: win.atFolder
                    onClicked: filterMenu.openAt(this, 0, height)
                }
                Rectangle { visible: !win.choosing; Layout.preferredWidth: 1; Layout.preferredHeight: 24; Layout.leftMargin: 4; Layout.rightMargin: 4; color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.14) }
                FeButton { visible: !win.choosing; iconPath: FeIcons.more; tip: qsTr("See more"); onClicked: moreMenu.openAt(this, 0, height) }
                Item { Layout.fillWidth: true }
                FeButton { visible: !win.choosing; iconPath: FeIcons.terminal; tip: qsTr("Open in Terminal"); onClicked: explorer.openTerminal(win.targetFolder()) }
            }

            // The address row
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 46
                Layout.leftMargin: 8
                Layout.rightMargin: 12
                spacing: 2

                FeButton { iconPath: FeIcons.back; mirrorIcon: true; tip: qsTr("Back (Alt+Left)"); enabled: win.backStack.length > 0; implicitWidth: 36; onClicked: win.back() }
                FeButton { iconPath: FeIcons.forward; mirrorIcon: true; tip: qsTr("Forward (Alt+Right)"); enabled: win.forwardStack.length > 0; implicitWidth: 36; onClicked: win.forward() }
                FeButton {
                    iconPath: FeIcons.chevronDown
                    tip: qsTr("Recent locations")
                    implicitWidth: 28
                    enabled: win.visited.length > 1
                    onClicked: recentMenu.openAt(this, 0, height)
                    FeMenu {
                        id: recentMenu
                        Instantiator {
                            model: win.visited
                            delegate: MenuItem {
                                required property string modelData
                                text: modelData === "home" ? qsTr("Home") : modelData === "thispc" ? qsTr("This PC") : modelData
                                checkable: true
                                checked: modelData === win.location
                                onTriggered: win.go(modelData)
                            }
                            onObjectAdded: (index, object) => recentMenu.insertItem(index, object)
                            onObjectRemoved: (index, object) => recentMenu.removeItem(object)
                        }
                    }
                }
                FeButton { iconPath: FeIcons.up; tip: qsTr("Up to \"%1\" (Alt+Up)").arg(win.upTarget() === "home" ? qsTr("Home") : win.upTarget() === "thispc" ? qsTr("This PC") : explorer.nameOf(win.upTarget())); enabled: win.upTarget() !== ""; implicitWidth: 36; onClicked: win.up() }

                FeAddressBar {
                    id: address
                    Layout.fillWidth: true
                    Layout.leftMargin: 6
                    Layout.rightMargin: 8
                    crumbs: win.crumbs
                    editText: win.atFolder ? win.folderPath : win.locationName
                    visited: win.visited.map(v => ({ label: v === "home" ? qsTr("Home") : v === "thispc" ? qsTr("This PC") : v, target: v }))
                    onGo: target => win.go(target)
                    onTyped: text => win.typedAddress(text)
                    onRefresh: win.refresh()
                }

                TextField {
                    id: searchField
                    Layout.preferredWidth: Math.min(320, Math.max(180, win.width * 0.24))
                    Layout.preferredHeight: 34
                    // Not Material's label that floats up on focus: Windows' hint goes when you type.
                    placeholderText: activeFocus || text !== "" ? "" : qsTr("Search %1").arg(win.location === "thispc" || win.location === "home" ? qsTr("Home") : win.locationName)
                    font.pixelSize: 13
                    leftPadding: 32
                    rightPadding: text !== "" ? 30 : 10
                    topPadding: 0
                    bottomPadding: 0
                    selectByMouse: true
                    Accessible.name: qsTr("Search")
                    onTextEdited: win.search(text)
                    Keys.onReturnPressed: win.search(text)
                    Keys.onEscapePressed: { text = ""; win.search(""); win.focusContent() }
                    Keys.onDownPressed: win.focusContent()
                    background: Rectangle {
                        radius: Math.min(6, theme.radius)
                        color: theme.card
                        border.width: 1
                        border.color: searchField.activeFocus ? theme.accent : Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.14)
                    }
                    Icon {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        path: FeIcons.search
                        size: 15
                        color: win.tint
                        opacity: 0.7
                    }
                    ToolButton {
                        visible: searchField.text !== ""
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 28
                        height: 28
                        padding: 0
                        focusPolicy: Qt.NoFocus
                        onClicked: { searchField.text = ""; win.search("") }
                        contentItem: Item { Icon { anchors.centerIn: parent; path: FeIcons.close; size: 12; color: win.tint } }
                    }
                }
            }

            // Something to say: an error, a drive that wouldn't mount.
            Rectangle {
                Layout.fillWidth: true
                Layout.leftMargin: 12
                Layout.rightMargin: 12
                Layout.bottomMargin: 6
                visible: win.message !== ""
                implicitHeight: messageRow.implicitHeight + 12
                radius: Math.min(6, theme.radius)
                color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.07)
                border.width: 1
                border.color: theme.danger
                RowLayout {
                    id: messageRow
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 4
                    Label {
                        Layout.fillWidth: true
                        text: win.message
                        wrapMode: Text.WordWrap
                    }
                    ToolButton {
                        implicitWidth: 30
                        implicitHeight: 30
                        onClicked: win.message = ""
                        contentItem: Item { Icon { anchors.centerIn: parent; path: FeIcons.close; size: 12; color: win.tint } }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                FeNavPane {
                    id: navPane
                    Layout.preferredWidth: win.navWidth
                    Layout.fillHeight: true
                    Layout.bottomMargin: 4
                    visible: win.navVisible
                    location: win.location
                    pcOpen: explorer.setting("view/thisPcOpen", true)
                    onPcOpenChanged: explorer.setSetting("view/thisPcOpen", pcOpen)
                    onGo: target => win.go(target)
                    onOpenDrive: drive => win.openDrive(drive)
                    onMenuRequested: (entry, x, y) => {
                        if (entry.type === "separator" || entry.type === "network")
                            return
                        navMenu.entry = entry
                        navMenu.openAt(navPane, x, y)
                    }
                }

                // Drag to make the pane wider or narrower.
                MouseArea {
                    Layout.preferredWidth: 6
                    Layout.fillHeight: true
                    visible: win.navVisible
                    cursorShape: Qt.SplitHCursor
                    property real pressX
                    property real startWidth
                    onPressed: mouse => { pressX = mapToItem(null, mouse.x, 0).x; startWidth = win.navWidth }
                    onPositionChanged: mouse => {
                        if (pressed)
                            win.navWidth = Math.max(150, Math.min(win.width * 0.5, startWidth + mapToItem(null, mouse.x, 0).x - pressX))
                    }
                    onReleased: explorer.setSetting("view/navigationWidth", win.navWidth)
                }

                // Where you are, on the theme's lighter shade, as Windows 11's
                // content sits on white beside its Mica.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    color: theme.card
                    radius: Math.min(8, theme.radius)
                    // Square where it meets the window's edges.
                    Rectangle { anchors.right: parent.right; anchors.top: parent.top; width: parent.radius; height: parent.radius; color: parent.color }
                    Rectangle { anchors.right: parent.right; anchors.bottom: parent.bottom; width: parent.radius; height: parent.radius; color: parent.color }
                    Rectangle { anchors.left: parent.left; anchors.bottom: parent.bottom; width: parent.radius; height: parent.radius; color: parent.color }

                    FeHome {
                        id: homeView
                        anchors.fill: parent
                        visible: win.location === "home"
                        onChosenChanged: win.updateSelection()
                        onOpenItem: item => win.activate(item)
                        onPropertiesRequested: item => win.openInfo({ paths: [item.path] })
                        onMenuRequested: (item, x, y) => {
                            homeView.chosen = item.path
                            win.updateSelection()
                            win.showItemMenu(homeView, x, y, false)
                        }
                    }

                    FeThisPc {
                        id: pcView
                        anchors.fill: parent
                        visible: win.location === "thispc"
                        onOpenDrive: drive => win.openDrive(drive)
                        onPropertiesRequested: drive => win.openInfo({ drive: drive })
                        onMenuRequested: (drive, x, y) => {
                            driveMenu.drive = drive
                            driveMenu.openAt(pcView, x, y)
                        }
                    }

                    FeFolderView {
                        id: folderView
                        anchors.fill: parent
                        anchors.topMargin: 4
                        visible: win.atFolder
                        mode: win.viewMode
                        compact: win.compact
                        cutPaths: explorer.clipboardCut ? explorer.clipboardPaths : []
                        onSelectionMade: win.updateSelection()
                        onActivated: item => win.activate(item)
                        onOpenSelection: win.openSelection()
                        onNavigate: direction => direction === "back" ? win.back() : win.forward()
                        onZoom: steps => win.zoom(steps)
                        onRenamed: (path, name) => {
                            const error = explorer.rename(path, name)
                            if (error !== "") {
                                win.message = error
                                return
                            }
                            folder.reload()
                            folderView.selectPaths([explorer.parentOf(path) + "/" + name.trim()])
                        }
                        onMenuRequested: (items, x, y, full) => {
                            win.updateSelection()
                            if (items.length > 0)
                                win.showItemMenu(folderView, x, y, full)
                            else
                                backgroundMenu.openAt(folderView, x, y)
                        }
                    }
                }
            }

            // A file dialog's bottom: the name, its type, the app's own choices,
            // and Open or Save, as in Windows' dialogs.
            GridLayout {
                visible: win.choosing
                Layout.fillWidth: true
                Layout.leftMargin: 16
                Layout.rightMargin: 16
                Layout.topMargin: 10
                Layout.bottomMargin: 14
                columns: 3
                columnSpacing: 10
                rowSpacing: 8

                Label {
                    text: win.pickingFolder ? qsTr("Folder:") : qsTr("File name:")
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                }
                TextField {
                    id: nameField
                    Layout.fillWidth: true
                    Layout.columnSpan: win.saving || win.pickingFolder || win.chooserFilters.length === 0 ? 2 : 1
                    Layout.preferredHeight: 36
                    topPadding: 0
                    bottomPadding: 0
                    selectByMouse: true
                    Accessible.name: win.pickingFolder ? qsTr("Folder") : qsTr("File name")
                    Keys.onReturnPressed: win.acceptChoice()
                    Keys.onEnterPressed: win.acceptChoice()
                    Keys.onEscapePressed: win.request.cancel()
                }
                // Open: the type beside the name.
                ComboBox {
                    visible: !win.saving && !win.pickingFolder && win.chooserFilters.length > 0
                    Layout.preferredWidth: 240
                    model: win.chooserFilters.map(f => f.name)
                    currentIndex: win.filterIndex
                    onActivated: index => { win.filterIndex = index; win.applyFilter() }
                }

                // Save As: the type under the name.
                Label {
                    visible: win.saving && win.chooserFilters.length > 0
                    text: qsTr("Save as type:")
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                }
                ComboBox {
                    visible: win.saving && win.chooserFilters.length > 0
                    Layout.fillWidth: true
                    Layout.columnSpan: 2
                    model: win.chooserFilters.map(f => f.name)
                    currentIndex: win.filterIndex
                    onActivated: index => { win.filterIndex = index; win.applyFilter() }
                }

                // The app's own choices: drop-downs, and tick boxes for those with no options.
                Flow {
                    visible: (win.chooserOptions.choices || []).length > 0
                    Layout.columnSpan: 3
                    Layout.fillWidth: true
                    spacing: 16
                    Repeater {
                        model: win.chooserOptions.choices || []
                        delegate: RowLayout {
                            id: choiceRow
                            required property var modelData
                            readonly property bool tick: modelData.options.length === 0
                            spacing: 8
                            CheckBox {
                                visible: choiceRow.tick
                                text: choiceRow.modelData.label
                                checked: win.choiceValues[choiceRow.modelData.id] === "true"
                                onToggled: { const v = Object.assign({}, win.choiceValues); v[choiceRow.modelData.id] = checked ? "true" : "false"; win.choiceValues = v }
                            }
                            Label { visible: !choiceRow.tick; text: choiceRow.modelData.label + ":" }
                            ComboBox {
                                visible: !choiceRow.tick
                                Layout.preferredWidth: 200
                                model: choiceRow.modelData.options
                                textRole: "label"
                                valueRole: "id"
                                currentIndex: choiceRow.modelData.options.findIndex(o => o.id === win.choiceValues[choiceRow.modelData.id])
                                onActivated: { const v = Object.assign({}, win.choiceValues); v[choiceRow.modelData.id] = currentValue; win.choiceValues = v }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.columnSpan: 3
                    Layout.fillWidth: true
                    spacing: 8
                    Item { Layout.fillWidth: true }
                    Button {
                        text: win.acceptText
                        highlighted: true
                        Layout.preferredWidth: Math.max(110, implicitWidth)
                        enabled: win.pickingFolder ? (win.atFolder || nameField.text.trim() !== "")
                               : nameField.text.trim() !== "" || win.selection.some(i => !i.isDir)
                        onClicked: win.acceptChoice()
                    }
                    Button {
                        text: qsTr("Cancel")
                        Layout.preferredWidth: Math.max(110, implicitWidth)
                        onClicked: win.request.cancel()
                    }
                }
            }

            // The status bar
            RowLayout {
                visible: !win.choosing
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                Layout.leftMargin: 14
                Layout.rightMargin: 8
                spacing: 12

                Label {
                    font.pixelSize: 12
                    opacity: 0.75
                    text: win.location === "thispc" ? qsTr("%n item(s)", "", drives.drives.length + drives.network.length)
                        : !win.atFolder ? ""
                        : folder.kinds.length > 0 ? qsTr("%1 of %2").arg(folder.count).arg(qsTr("%n item(s)", "", folder.unfilteredCount))
                        : qsTr("%n item(s)", "", folder.count)
                }
                Label {
                    visible: win.selection.length > 0
                    font.pixelSize: 12
                    opacity: 0.75
                    text: {
                        const files = win.selection.filter(i => !i.isDir)
                        const bytes = files.reduce((sum, i) => sum + Math.max(0, i.size || 0), 0)
                        const selected = qsTr("%n item(s) selected", "", win.selection.length)
                        return files.length > 0 ? selected + "  " + explorer.formatSize(bytes) : selected
                    }
                }
                Label {
                    visible: folder.searching || folder.searchLimited
                    font.pixelSize: 12
                    opacity: 0.75
                    text: folder.searching ? qsTr("Searching…") : qsTr("Stopped at %1 results").arg(5000)
                }
                Item { Layout.fillWidth: true }

                // A copy, a move or a delete under way.
                RowLayout {
                    visible: explorer.busy
                    spacing: 8
                    Label {
                        Layout.maximumWidth: 360
                        text: explorer.jobText
                        elide: Text.ElideMiddle
                        font.pixelSize: 12
                    }
                    ProgressBar {
                        Layout.preferredWidth: 140
                        indeterminate: explorer.jobProgress < 0
                        value: Math.max(0, explorer.jobProgress)
                    }
                    ToolButton {
                        implicitWidth: 26
                        implicitHeight: 26
                        padding: 0
                        Accessible.name: qsTr("Cancel")
                        ToolTip.visible: hovered
                        ToolTip.text: qsTr("Cancel")
                        onClicked: explorer.cancel()
                        contentItem: Item { Icon { anchors.centerIn: parent; path: FeIcons.close; size: 11; color: win.tint } }
                    }
                }

                FeButton {
                    implicitWidth: 30
                    implicitHeight: 26
                    iconPath: FeIcons.details
                    tip: qsTr("Details")
                    checked: win.viewMode === "details"
                    onClicked: win.setView("details")
                }
                FeButton {
                    implicitWidth: 30
                    implicitHeight: 26
                    iconPath: FeIcons.largeIcons
                    tip: qsTr("Large icons")
                    checked: win.viewMode === "large"
                    onClicked: win.setView("large")
                }
            }
        }

        // Keyboard shortcuts (F1)
        Rectangle {
            anchors.fill: parent
            visible: win.helpVisible
            color: "#cc000000"
            MouseArea {
                anchors.fill: parent
                onClicked: win.helpVisible = false
            }
            Pane {
                anchors.centerIn: parent
                padding: 24
                Material.roundedScale: theme.radius
                GridLayout {
                    columns: 4
                    columnSpacing: 24
                    rowSpacing: 6
                    Repeater {
                        // Key, then what it does.
                        model: [
                            "Alt + ←, Alt + →", qsTr("Back, forward"),
                            "Alt + ↑, Backspace", qsTr("Up a folder"),
                            "Ctrl + L, Alt + D", qsTr("Type an address"),
                            "Ctrl + F, F3", qsTr("Search"),
                            "Enter", qsTr("Open"),
                            "Alt + Enter", qsTr("Properties"),
                            "F2", qsTr("Rename"),
                            "Ctrl + Shift + N", qsTr("New folder"),
                            "Ctrl + C, X, V", qsTr("Copy, cut, paste"),
                            "Delete", qsTr("Move to the Trash"),
                            "Shift + Delete", qsTr("Delete permanently"),
                            "Ctrl + A", qsTr("Select all"),
                            "Ctrl + H", qsTr("Show hidden items"),
                            "Ctrl + Shift + 2…7", qsTr("Change the view"),
                            "Ctrl + wheel", qsTr("Bigger or smaller icons"),
                            "F5", qsTr("Refresh"),
                            "Ctrl + N", qsTr("New window"),
                            "Ctrl + W", qsTr("Close"),
                            "Menu", qsTr("Right-click menu"),
                            "Shift + F10", qsTr("The full right-click menu"),
                            "Ctrl + Shift + C", qsTr("Copy as path"),
                            "F1", qsTr("Show or hide these shortcuts")
                        ]
                        delegate: Label {
                            required property var modelData
                            required property int index
                            text: modelData
                            font.bold: index % 2 === 0
                        }
                    }
                }
            }
        }
    }
}
