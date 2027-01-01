import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons
import "Icons.js" as Icons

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
    // Narrower, the command bar's buttons are icons alone, as Windows' are;
    // it would push everything past the window's edge.
    readonly property bool roomy: width >= (choosing ? 0 : 880)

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

    // home, thispc, recycle-bin, or a folder's path
    property string location: ""
    property var backStack: []
    property var forwardStack: []
    property var visited: []
    readonly property bool atFolder: location !== "" && location !== "home" && location !== "thispc" && !atBin
    readonly property bool atBin: location === "recycle-bin"
    readonly property var bin: typeof recycleBin !== "undefined" ? recycleBin : null
    // Made when it is first gone to.
    readonly property var binView: binLoader.item
    readonly property string folderPath: atFolder ? location : ""
    readonly property string locationName: location === "home" ? qsTr("Home")
                                         : location === "thispc" ? qsTr("This PC")
                                         : atBin ? qsTr("Recycle Bin")
                                         : driveAt(location, true) !== null && driveAt(location, true).place !== undefined ? driveAt(location, true).title
                                         : explorer.nameOf(location)

    // The window's settings, kept for next time.
    property string viewMode: explorer.setting("view/mode", "details")
    property bool compact: explorer.setting("view/compact", false)
    property bool navVisible: explorer.setting("view/navigationPane", true)
    property real navWidth: explorer.setting("view/navigationWidth", 240)
    // (Changing tabs brings the other's view back, which is no new choice.)
    onViewModeChanged: if (!tabs.switching) explorer.setSetting("view/mode", viewMode)
    // The preview pane (Alt + P): hidden by itself where it would leave the
    // list too little room, and back when there is.
    property bool previewVisible: explorer.setting("view/previewPane", false)
    property real previewWidth: explorer.setting("view/previewWidth", 300)
    readonly property real previewRoom: width - (navVisible ? navWidth + 6 : 0) - 340
    readonly property bool previewShown: previewVisible && !choosing && previewRoom >= 200
    onPreviewVisibleChanged: explorer.setSetting("view/previewPane", previewVisible)
    onCompactChanged: explorer.setSetting("view/compact", compact)
    onNavVisibleChanged: explorer.setSetting("view/navigationPane", navVisible)

    // What is selected, in whichever view shows.
    property var selection: []
    property string message: ""
    property bool helpVisible: false
    readonly property bool typing: activeFocusItem !== null && activeFocusItem.cursorPosition !== undefined
    // A menu or a dialog has the keys while it is open.
    readonly property bool popupOpen: [newMenu, sortMenu, viewMenu, filterMenu, moreMenu, itemMenus, backgroundMenu, driveMenu,
                                       navMenu, addressMenu, confirm, conflictDialog].some(p => p.visible) || pcMenu.visible || address.menuOpen || tabStrip.menuOpen || (binView !== null && binView.popupOpen) || shortcuts.busy || network.busy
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

    // ---------- Tabs ----------
    // All that is in this window (location, the histories, viewMode, the
    // selection, "folder" and folderView) is the tab's in front; the others'
    // is kept by FeTabs until they are. Something new that a tab should keep
    // of its own goes in takeTab and putTab.
    FeTabs { id: tabs; host: win }
    readonly property bool canOpenTabs: !choosing
    // In the title bar, beside foot's, where the plugin draws them (TitleTabs):
    // the same tabs, and the strip here isn't there.
    readonly property var titleBar: !choosing && typeof titleTabs !== "undefined" ? titleTabs : null
    readonly property bool titleBarTabs: titleBar !== null && titleBar.available
    onLocationChanged: tabs.wentTo(location)

    // Opens a folder (or "home", "thispc") in a tab, in front or behind this
    // one. This is also the way in for other programs' folders, should they
    // open as tabs one day: they open windows now (Explorer::openWindow,
    // main.cpp), and a window that is asked to over a socket would call this
    // (QMetaObject::invokeMethod(window, "openTab", …)).
    function openTab(target, background) {
        return canOpenTabs && tabs.open(target, { background: background === true })
    }
    // A window that closes leaves where it was for Ctrl + Shift + T in another.
    property bool leaving: false // its tabs went to another window
    function keepClosed() {
        const list = JSON.parse(String(explorer.setting("tabs/closed", "[]")))
        explorer.setSetting("tabs/closed", JSON.stringify(list.concat([location]).slice(-20)))
    }
    function reopenTab() {
        if (tabs.closed.length > 0) {
            tabs.reopen()
            return
        }
        const list = JSON.parse(String(explorer.setting("tabs/closed", "[]")))
        const last = list.pop()
        explorer.setSetting("tabs/closed", JSON.stringify(list))
        if (last)
            openTab(last)
    }

    function takeTab() {
        folderView.finishRename(true)
        return {
            location: location, backStack: backStack, forwardStack: forwardStack, visited: visited,
            viewMode: viewMode, sortKey: folder.sortKey, sortDescending: folder.sortDescending,
            searchText: searchField.text, view: atFolder ? folderView.keep() : null,
            homeChosen: homeView.chosen, homeY: homeView.contentY, pcChosen: pcView.chosenId, pcY: pcView.contentY
        }
    }

    function putTab(tab) {
        backStack = tab.backStack
        forwardStack = tab.forwardStack
        visited = tab.visited
        viewMode = tab.viewMode
        if (tab.fresh) {
            folder.sortKey = tab.sortKey
            folder.sortDescending = tab.sortDescending
            homeView.contentY = 0
            pcView.contentY = 0
            location = ""
            go(tab.location, false)
            // Gone since (a tab opened again): Home, and go() has said so.
            if (location === "")
                go("home", false)
            return
        }
        location = tab.location
        searchField.text = tab.searchText
        if (win.bin)
            win.bin.search = atBin ? tab.searchText : ""
        if (location === "home")
            homeView.refresh()
        homeView.chosen = tab.homeChosen
        homeView.contentY = tab.homeY
        pcView.chosenId = tab.pcChosen
        pcView.contentY = tab.pcY
        if (tab.view)
            folderView.putBack(tab.view)
        updateSelection()
        focusContent()
    }

    // ---------- Places ----------

    function startTarget() {
        const start = typeof startLocation === "string" ? startLocation : ""
        if (start === "" || start === "home")
            return "home"
        if (start === "this-pc" || start === "thispc")
            return "thispc"
        if (start === "recycle-bin" && win.bin)
            return start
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
        if (target !== "home" && target !== "thispc" && target !== "recycle-bin" && !explorer.isRemote(target) && !explorer.isDir(target)) {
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
        if (win.bin)
            win.bin.search = ""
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
        if (location === "thispc" || atBin)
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

    // What the status bar says while a server is waited for. gvfs may have a
    // drive connected that this window has yet to reach.
    property var reached: ({})
    readonly property var loadingFrom: folder.loading ? driveAt(folder.path, false) : null
    readonly property string waitingFor: network.connectingTo !== "" ? qsTr("Connecting to %1…").arg(network.connectingTo)
                                       : !folder.loading ? ""
                                       : loadingFrom !== null && reached[loadingFrom.id] !== true ? qsTr("Connecting to %1…").arg(loadingFrom.title)
                                       : qsTr("Waiting for the server…")
    Connections {
        target: folder
        function onLoadingChanged() {
            const d = folder.loading || folder.path === "" ? null : win.driveAt(folder.path, false)
            if (d !== null)
                win.reached[d.id] = true
        }
    }

    // The drive a path is on (its mount point is the path when exact).
    function driveAt(path, exact) {
        let best = null
        for (const d of drives.drives.concat(drives.network)) {
            if (!d.mounted || !d.path)
                continue
            // (A network drive opens at your own folder: its top is further up.)
            const top = d.root || d.path
            const inside = top === "/" ? path.startsWith("/") : path === top || path.startsWith(top + "/")
            if (inside && (best === null || top.length > (best.root || best.path).length))
                best = d
        }
        return best !== null && (!exact || (best.root || best.path) === path) ? best : null
    }

    readonly property var crumbs: {
        if (location === "home")
            return [{ label: qsTr("Home"), target: "home", icon: FeIcons.home }]
        if (atBin)
            return [{ label: qsTr("Recycle Bin"), target: "recycle-bin", icon: FeIcons.trash }]
        if (location === "thispc" || location === "")
            return [{ label: qsTr("This PC"), target: "thispc", icon: FeIcons.pc }]
        const home = explorer.home
        let out, rest, base
        if (location === home || location.startsWith(home + "/")) {
            out = [{ label: explorer.nameOf(home), target: home, icon: FeIcons.home }]
            base = home
        } else {
            const d = driveAt(location, false)
            base = d ? d.root || d.path : "/"
            // A network drive starts the trail itself, and every folder from
            // the server's top is in it, as in its address (sftp://home/home/bob),
            // also where the drive opens further down: Up only takes one away.
            out = d && d.kind === "network"
                ? [{ label: d.title, target: base, icon: Icons.forItem(d) }]
                : [{ label: qsTr("This PC"), target: "thispc", icon: FeIcons.pc },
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
        else if (atBin)
            selection = binView.selectedItems()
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
        else if (!shortcuts.open(item.path) && !explorer.open(item.path))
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
            if (!item.isDir && !shortcuts.open(item.path))
                explorer.open(item.path)
    }

    function openDrive(drive) {
        if (drive.mounted && drive.path)
            go(drive.path)
        else if (drive.place !== undefined)
            network.open(drive.place)
        else
            drives.mount(drive)
    }

    function focusContent() {
        if (atFolder)
            folderView.focusView()
        else if (location === "thispc")
            pcView.forceActiveFocus()
        else if (atBin)
            binView.focusView()
        else
            homeView.forceActiveFocus()
    }

    function cutSelection() {
        if (selection.length > 0)
            explorer.cut(selectedPaths())
    }

    function copySelection() {
        if (selection.length > 0 && !atBin)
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
        if (atBin) {
            binView.deleteSelected()
            return
        }
        const paths = selectedPaths()
        if (paths.length === 0)
            return
        const what = paths.length === 1 ? "'" + explorer.nameOf(paths[0]) + "'" : qsTr("these %n item(s)", "", paths.length)
        if (permanently) {
            confirm.ask({
                title: qsTr("Delete permanently?"),
                text: qsTr("Are you sure you want to permanently delete %1? They don't go to the Recycle Bin and can't be brought back.").arg(what),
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
                text: qsTr("%n item(s) can't go to the Recycle Bin (the drive has none). Delete them permanently instead?", "", failed.length),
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
        if (atBin) {
            binView.showProperties()
            return
        }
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
        if (selection.length === 1 && selection[0].isDir && !atBin)
            return selection[0].path
        return folderPath !== "" ? folderPath : explorer.home
    }

    function copyPaths() {
        if (atBin)
            return
        const paths = selectedPaths()
        explorer.copyText(explorer.pathVersions(paths.length > 0 ? paths : [targetFolder()])[0].text)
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
        if (atBin) {
            win.bin.search = text
            return
        }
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
        if (win.bin && (t.toLowerCase() === qsTr("Recycle Bin").toLowerCase() || t === "recycle-bin" || t.startsWith("trash:"))) {
            go("recycle-bin")
            return
        }
        // As Copy as path writes one, too.
        const given = /^".*"$/.test(t) ? t.slice(1, -1) : t
        const server = given.match(/^((?:[^\s\/:@]+@)?[^\s\/:@]{2,}):(\/.*)$/)
        if (/^[a-z][a-z0-9+.-]+:\/\//i.test(given) && !given.startsWith("file:")) {
            goToAddress(given)
            return
        }
        // "home:/srv", as scp has it, for a server there is.
        if (server && drives.network.some(d => explorer.sameServer("sftp://" + server[1], d.device || explorer.addressOf(d.path)))) {
            goToAddress("sftp://" + server[1] + server[2].replace(/[%#?]/g, c => encodeURIComponent(c)))
            return
        }
        goToPath(given, t)
    }

    // An address on a network drive: connected to first where it has to be,
    // and added to This PC where it isn't there.
    function goToAddress(text) {
        for (const d of drives.network) {
            const path = d.mounted ? explorer.pathOf(text, d.root || d.path) : ""
            if (path !== "") {
                goToPath(path, text)
                return
            }
        }
        const known = drives.network.find(d => d.place !== undefined && !d.mounted && explorer.sameServer(text, d.device))
        if (known)
            network.openAt(known.place, text)
        else if (network.available && !choosing && /^(sftp|ftp|ftps|ftpis):/i.test(text))
            network.addFor(text)
        else
            message = qsTr("Can't find '%1'. Check the spelling and try again.").arg(text)
    }

    function goToPath(given, typed) {
        const t = given
        const dir = explorer.resolve(t, folderPath)
        if (dir !== "") {
            go(dir)
            return
        }
        const file = t.startsWith("~/") ? explorer.home + t.slice(1) : t
        if (explorer.exists(file) && (shortcuts.open(file) || explorer.open(file)))
            return
        message = qsTr("Can't find '%1'. Check the spelling and try again.").arg(typed)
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
                else if (selection.length === 1 && chooserOptions.folders === true)
                    finishWith([selection[0].path])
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
        } else if (chooserOptions.folders === true && selection.length === 1) {
            // A folder can be what is chosen (a shortcut's): not the file before it.
            nameField.text = ""
        } else if (files.length > 1 && !saving) {
            nameField.text = files.map(i => '"' + i.name + '"').join(" ")
        }
    }

    onClosing: {
        if (choosing)
            request.cancel()
        else if (!leaving)
            keepClosed()
    }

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
        // Read before any is set: each one set has all of them saved.
        const kept = {
            showHidden: explorer.setting("view/showHidden", false), showExtensions: explorer.setting("view/showExtensions", true),
            sortKey: explorer.setting("view/sortKey", "name"), sortDescending: explorer.setting("view/sortDescending", false),
            groupKey: explorer.setting("view/groupKey", ""), groupDescending: explorer.setting("view/groupDescending", false)
        }
        for (const option in kept)
            folder[option] = kept[option]
        go(startTarget(), false)
    }

    Connections {
        target: folder
        function onOptionsChanged() {
            if (tabs.switching)
                return
            explorer.setSetting("view/showHidden", folder.showHidden)
            explorer.setSetting("view/showExtensions", folder.showExtensions)
            explorer.setSetting("view/sortKey", folder.sortKey)
            explorer.setSetting("view/sortDescending", folder.sortDescending)
            explorer.setSetting("view/groupKey", folder.groupKey)
            explorer.setSetting("view/groupDescending", folder.groupDescending)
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
            navPane.lookAgain(win.folderPath)
            for (const parent of made.map(p => explorer.parentOf(p)).filter((p, i, all) => all.indexOf(p) === i))
                navPane.lookAgain(parent)
        }
    }
    Connections {
        target: explorer
        function onChangeMade(change, from, to) { if (win.atFolder) navPane.lookAgain(win.folderPath) }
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

    // Restored, undone or redone: what is back in this folder, selected.
    function broughtBack(error, made) {
        if (error !== "")
            message = error
        if (!atFolder)
            return
        folder.reload()
        if (made.length > 0 && made.every(p => explorer.parentOf(p) === folderPath))
            Qt.callLater(() => folderView.selectPaths(made))
    }
    Connections {
        target: win.bin
        function onFinished(what, error, made) { if (what !== "undo") win.broughtBack(error, made) }
    }
    Connections {
        target: win.undos
        function onFinished(error, from, to) { win.broughtBack(error, to) }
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

    Shortcut { sequences: ["Alt+Left", "Back"]; context: Qt.WindowShortcut; enabled: !win.popupOpen; onActivated: win.back() }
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
    readonly property var undos: typeof undoHistory !== "undefined" ? undoHistory : null
    Shortcut { sequence: "Ctrl+Z"; context: Qt.WindowShortcut; enabled: win.keysFree && win.undos !== null && win.undos.canUndo; onActivated: win.undos.undo() }
    Shortcut { sequences: ["Ctrl+Y", "Ctrl+Shift+Z"]; context: Qt.WindowShortcut; enabled: win.keysFree && win.undos !== null && win.undos.canRedo; onActivated: win.undos.redo() }
    Shortcut { sequence: "F2"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.renameSelection() }
    Shortcut { sequence: "Ctrl+A"; context: Qt.WindowShortcut; enabled: win.keysFree && win.atFolder; onActivated: folderView.selectAll() }
    Shortcut { sequence: "Ctrl+Shift+N"; context: Qt.WindowShortcut; onActivated: win.newFolder() }
    Shortcut { sequence: "Ctrl+Shift+C"; context: Qt.WindowShortcut; enabled: win.keysFree; onActivated: win.copyPaths() }
    Shortcut { sequences: ["Alt+Return", "Alt+Enter", "Ctrl+I"]; context: Qt.WindowShortcut; onActivated: win.showProperties() }
    Shortcut { sequence: "Ctrl+N"; context: Qt.WindowShortcut; onActivated: explorer.openWindow(win.atFolder ? win.folderPath : win.location) }
    Shortcut { sequence: "Ctrl+W"; context: Qt.WindowShortcut; enabled: win.choosing || !win.popupOpen; onActivated: win.canOpenTabs ? tabs.close(tabs.current) : win.close() }
    Shortcut { sequence: "Alt+P"; context: Qt.WindowShortcut; enabled: !win.choosing; onActivated: win.previewVisible = !win.previewVisible }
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
            else if (win.atBin)
                binView.selectNone()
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
        else if (atBin)
            win.bin.refresh()
        drives.refresh()
    }

    // ---------- Menus ----------

    // A MenuItem that is left out, not just greyed, when it doesn't apply.
    component Item_: MenuItem {
        id: plainItem
        property bool shown: true
        // Greyed (allowed false) or left out (shown false): either way the
        // arrow keys pass it by.
        property bool allowed: true
        enabled: shown && allowed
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

    FeLater {
        id: newMenu
        FeMenu {
            width: 280 + 2 * shade
            FeMenuItem { text: qsTr("Folder"); iconPath: FeIcons.folderShape; hint: "Ctrl+Shift+N"; onTriggered: win.newFolder() }
            FeMenuItem { text: qsTr("Shortcut"); iconPath: FeIcons.shortcut; onTriggered: shortcuts.create(win.folderPath) }
            FeMenuItem { text: qsTr("Text Document"); iconPath: FeIcons.forKind("document"); onTriggered: win.newFile() }
            FeMenuItem { text: qsTr("Compressed (zipped) Folder"); iconPath: FeIcons.compress; onTriggered: win.newZip() }
        }
    }

    FeLater {
        id: sortMenu
        FeMenu {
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
            MenuSeparator {}
            FeGroupMenu {}
        }
    }

    FeLater {
        id: viewMenu
        FeMenu {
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
                Check_ { visible: !win.choosing; height: visible ? implicitHeight : 0; text: qsTr("Preview pane"); checked: win.previewVisible; onTriggered: win.previewVisible = checked }
                Check_ { text: qsTr("File name extensions"); checked: folder.showExtensions; onTriggered: folder.showExtensions = checked }
                Check_ { text: qsTr("Hidden items"); checked: folder.showHidden; onTriggered: folder.showHidden = checked }
            }
        }
    }

    FeLater {
        id: filterMenu
        FeMenu {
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
            Item_ { text: qsTr("Clear filters"); allowed: folder.kinds.length > 0; onTriggered: folder.kinds = [] }
        }
    }

    FeLater {
        id: moreMenu
        FeMenu {
            Item_ { text: qsTr("Select all"); allowed: win.atFolder || win.atBin; onTriggered: (win.atBin ? binView : folderView).selectAll() }
            Item_ { text: qsTr("Select none"); allowed: win.atFolder || win.atBin; onTriggered: (win.atBin ? binView : folderView).selectNone() }
            Item_ { text: qsTr("Invert selection"); allowed: win.atFolder || win.atBin; onTriggered: (win.atBin ? binView : folderView).invert() }
            MenuSeparator {}
            Item_ { shown: network.available && !win.choosing; text: qsTr("Add a network drive…"); onTriggered: network.add() }
            Item_ { text: qsTr("Open in Terminal"); onTriggered: explorer.openTerminal(win.targetFolder()) }
            Item_ { shown: win.canOpenTabs; text: qsTr("New tab"); onTriggered: win.openTab("home") }
            Item_ { text: qsTr("New window"); onTriggered: explorer.openWindow(win.atFolder ? win.folderPath : win.location) }
            Item_ { text: qsTr("Copy as path"); allowed: !win.atBin; onTriggered: win.copyPaths() }
            Item_ {
                shown: win.atFolder || (win.selection.length === 1 && win.selection[0].isDir && !win.atBin)
                text: explorer.pinned.indexOf(win.targetFolder()) >= 0 ? qsTr("Unpin from Quick access") : qsTr("Pin to Quick access")
                onTriggered: win.togglePin()
            }
            MenuSeparator {}
            Item_ { text: qsTr("Properties"); allowed: win.atFolder || win.selection.length > 0 || win.chosenDrive() !== null; onTriggered: win.showProperties() }
            Item_ { text: qsTr("Keyboard shortcuts"); onTriggered: win.helpVisible = true }
        }
    }

    // ---------- Right-click on things ----------
    // The menus of files and folders (FeItemMenus), for what is selected.
    FeLater { id: itemMenus; FeItemMenus { host: win } }
    readonly property var itemMenu: itemMenus.made ? itemMenus.made.itemMenu : null
    readonly property var classicMenu: itemMenus.made ? itemMenus.made.classicMenu : null
    readonly property var openWithMenu: itemMenus.made ? itemMenus.made.openWithMenu : null
    function showItemMenu(parentItem, x, y, full) { itemMenus.now(parentItem).show(parentItem, x, y, full) }
    // What FeItemMenus asks of its host, beyond what the window has anyway.
    readonly property bool searching: folder.search !== ""
    function showInFolder(path) {
        win.go(explorer.parentOf(path))
        Qt.callLater(() => folderView.selectPaths([path]))
    }
    function reloadAndSelect(paths) {
        folder.reload()
        Qt.callLater(() => folderView.selectPaths(paths))
    }

    // Right-click on a folder's empty space, as Windows 11 has it: View, Sort
    // by, Refresh, New ▸ (folder, text document, compressed folder), then the
    // rest. The desktop's menu has the same New (DesktopMenus).
    property var backgroundTools: []
    function showBackgroundMenu(parentItem, x, y) {
        backgroundTools = fileActions.integrations().filter(t => t.shown && t.folders)
        backgroundMenu.openAt(parentItem, x, y)
    }
    function newZip() {
        if (!atFolder)
            return
        const made = fileActions.createEmptyZip(folderPath)
        if (made === "") {
            message = qsTr("A compressed folder couldn't be made here.")
            return
        }
        folder.reload()
        folderView.startRename(made)
    }
    FeLater {
        id: backgroundMenu
        FeMenu {
            id: backgroundLines
            // Where a line is, to put those made later before it.
            function before(line) {
                for (let i = 0; i < count; ++i)
                    if (itemAt(i) === line)
                        return i
                return count
            }
            width: 280 + 2 * shade
            FeSubMenu {
                title: qsTr("View")
                iconPath: FeIcons.view
                Repeater {
                    model: win.viewModes
                    delegate: FeMenuItem {
                        required property var modelData
                        text: modelData.label
                        hint: modelData.keys
                        checkable: true
                        checked: win.viewMode === modelData.id
                        onTriggered: { win.setView(modelData.id); checked = Qt.binding(() => win.viewMode === modelData.id) }
                    }
                }
            }
            FeSubMenu {
                title: qsTr("Sort by")
                iconPath: FeIcons.sort
                Repeater {
                    model: win.sortKeys
                    delegate: FeMenuItem {
                        required property var modelData
                        text: modelData.label
                        checkable: true
                        checked: folder.sortKey === modelData.id
                        onTriggered: { folder.sortKey = modelData.id; checked = Qt.binding(() => folder.sortKey === modelData.id) }
                    }
                }
                MenuSeparator {}
                FeMenuItem { text: qsTr("Ascending"); checkable: true; checked: !folder.sortDescending; onTriggered: { folder.sortDescending = false; checked = Qt.binding(() => !folder.sortDescending) } }
                FeMenuItem { text: qsTr("Descending"); checkable: true; checked: folder.sortDescending; onTriggered: { folder.sortDescending = true; checked = Qt.binding(() => folder.sortDescending) } }
            }
            FeGroupMenu {}
            FeMenuItem { text: qsTr("Refresh"); iconPath: FeIcons.refresh; hint: "F5"; onTriggered: win.refresh() }
            MenuSeparator {}
            FeMenuItem { text: qsTr("Paste"); iconPath: FeIcons.paste; hint: "Ctrl+V"; allowed: explorer.canPaste; onTriggered: win.paste() }
            FeMenuItem { shown: win.undos !== null && win.undos.canUndo; text: win.undos ? win.undos.undoText : ""; iconPath: FeIcons.restore; hint: "Ctrl+Z"; onTriggered: win.undos.undo() }
            FeMenuItem { shown: win.undos !== null && win.undos.canRedo; text: win.undos ? win.undos.redoText : ""; iconPath: FeIcons.redo; hint: "Ctrl+Y"; onTriggered: win.undos.redo() }
            FeSubMenu {
                title: qsTr("New")
                iconPath: FeIcons.plus
                FeMenuItem { text: qsTr("Folder"); iconPath: FeIcons.folderShape; hint: "Ctrl+Shift+N"; onTriggered: win.newFolder() }
                FeMenuItem { text: qsTr("Shortcut"); iconPath: FeIcons.shortcut; onTriggered: shortcuts.create(win.folderPath) }
                FeMenuItem { text: qsTr("Text Document"); iconPath: FeIcons.forKind("document"); onTriggered: win.newFile() }
                FeMenuItem { text: qsTr("Compressed (zipped) Folder"); iconPath: FeIcons.compress; onTriggered: win.newZip() }
            }
            MenuSeparator {}
            Instantiator {
                model: win.backgroundTools
                delegate: FeMenuItem {
                    required property var modelData
                    text: modelData.label
                    appIcon: modelData.icon
                    iconPath: FeIcons.command
                    onTriggered: fileActions.runIntegration(modelData.id, [win.folderPath])
                }
                onObjectAdded: (index, object) => backgroundLines.insertItem(backgroundLines.before(backgroundTerminal) + index, object)
                onObjectRemoved: (index, object) => backgroundLines.removeItem(object)
            }
            FeMenuItem { id: backgroundTerminal; text: qsTr("Open in Terminal"); iconPath: FeIcons.terminal; onTriggered: explorer.openTerminal(win.folderPath) }
            FeMenuItem { text: qsTr("Select all"); iconPath: FeIcons.check; hint: "Ctrl+A"; onTriggered: folderView.selectAll() }
            FeMenuItem {
                text: explorer.pinned.indexOf(win.folderPath) >= 0 ? qsTr("Unpin from Quick access") : qsTr("Pin to Quick access")
                iconPath: FeIcons.pin
                onTriggered: explorer.pinned.indexOf(win.folderPath) >= 0 ? explorer.unpin(win.folderPath) : explorer.pin(win.folderPath)
            }
            MenuSeparator {}
            FeMenuItem { text: qsTr("Properties"); iconPath: FeIcons.properties; hint: "Alt+Enter"; onTriggered: win.openInfo({ paths: [win.folderPath] }) }
        }
    }

    // Right-click on the address bar.
    FeLater {
        id: addressMenu
        property string path: ""
        FeMenu {
            width: 250 + 2 * shade
            FeMenuItem {
                text: qsTr("Copy address")
                iconPath: FeIcons.copyPath
                allowed: addressMenu.path !== ""
                onTriggered: explorer.copyText(explorer.addressOf(addressMenu.path))
            }
            FeCopyPathMenu { paths: addressMenu.path !== "" ? [addressMenu.path] : [] }
            FeMenuItem { text: qsTr("Edit address"); iconPath: FeIcons.edit; hint: "Ctrl+L"; onTriggered: editSoon.restart() }
        }
    }
    // (Once the menu has given the keys back.)
    Timer { id: editSoon; interval: 320; onTriggered: address.edit() }

    // Right-click on a drive.
    FeLater {
        id: driveMenu
        property var drive: null
        FeMenu {
            plain: true
            Item_ {
                text: !driveMenu.drive || driveMenu.drive.mounted ? qsTr("Open") : driveMenu.drive.place !== undefined ? qsTr("Connect") : qsTr("Mount and open")
                font.bold: true
                onTriggered: win.openDrive(driveMenu.drive)
            }
            Item_ {
                shown: win.canOpenTabs && driveMenu.drive !== null && driveMenu.drive.mounted === true
                text: qsTr("Open in new tab")
                onTriggered: win.openTab(driveMenu.drive.path)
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
                onTriggered: explorer.copyText(explorer.pathVersions([driveMenu.drive.path])[0].text)
            }
            FeCopyPathMenu { paths: driveMenu.drive !== null && driveMenu.drive.mounted === true ? [driveMenu.drive.path] : [] }
            Item_ {
                shown: driveMenu.drive !== null && driveMenu.drive.place !== undefined && driveMenu.drive.mounted === true
                text: qsTr("Disconnect")
                onTriggered: network.disconnect(driveMenu.drive.place)
            }
            Separator_ { shown: driveMenu.drive !== null && driveMenu.drive.place !== undefined }
            Item_ { shown: driveMenu.drive !== null && driveMenu.drive.place !== undefined; text: qsTr("Change…"); onTriggered: network.edit(driveMenu.drive.place) }
            Item_ { shown: driveMenu.drive !== null && driveMenu.drive.place !== undefined; text: qsTr("Remove from This PC…"); onTriggered: network.remove(driveMenu.drive.place) }
            MenuSeparator {}
            Item_ { text: qsTr("Properties"); allowed: driveMenu.drive !== null && (driveMenu.drive.place === undefined || driveMenu.drive.mounted === true); onTriggered: win.openInfo({ drive: driveMenu.drive }) }
        }
    }

    // This PC itself: a right-click between the drives, or on it at the left.
    FeLater {
        id: pcMenu
        FeMenu {
            FeMenuItem { shown: network.available && !win.choosing; text: qsTr("Add a network drive…"); iconPath: FeIcons.plus; onTriggered: network.add() }
            FeMenuItem { shown: win.location !== "thispc"; text: qsTr("Open This PC"); iconPath: FeIcons.pc; onTriggered: win.go("thispc") }
            FeMenuItem { text: qsTr("Refresh"); iconPath: FeIcons.refresh; hint: "F5"; onTriggered: win.refresh() }
        }
    }

    FeNetwork {
        id: network
        onOpened: (id, path) => { if (win.location !== path) win.go(path) }
        onOpenedAt: (path, text) => win.goToPath(path, text)
        // What was on it isn't there now.
        onClosed: root => {
            if (win.location === root || win.location.startsWith(root + "/"))
                win.go("thispc", false)
            navPane.setOpen(root, false)
        }
        onFailed: message => win.message = message
        location: win.location
    }

    // Right-click in the navigation pane.
    FeLater {
        id: navMenu
        property var entry: null
        readonly property string path: entry ? (entry.path || (entry.drive ? entry.drive.path : "") || "") : ""
        FeMenu {
            Item_ { text: qsTr("Open"); font.bold: true; onTriggered: navMenu.entry.drive ? win.openDrive(navMenu.entry.drive) : win.go(navMenu.entry.target) }
            Item_ { shown: win.canOpenTabs && navMenu.entry !== null && (navMenu.entry.target || "") !== ""; text: qsTr("Open in new tab"); onTriggered: win.openTab(navMenu.entry.target) }
            Item_ { shown: navMenu.path !== ""; text: qsTr("Open in new window"); onTriggered: explorer.openWindow(navMenu.path) }
            Item_ { shown: navMenu.path !== ""; text: qsTr("Open in Terminal"); onTriggered: explorer.openTerminal(navMenu.path) }
            Item_ { shown: navMenu.entry !== null && navMenu.entry.type === "pin"; text: qsTr("Unpin from Quick access"); onTriggered: explorer.unpin(navMenu.path) }
            Item_ {
                shown: navMenu.entry !== null && navMenu.entry.type === "folder"
                text: explorer.pinned.indexOf(navMenu.path) >= 0 ? qsTr("Unpin from Quick access") : qsTr("Pin to Quick access")
                onTriggered: explorer.isPinned(navMenu.path) ? explorer.unpin(navMenu.path) : explorer.pin(navMenu.path)
            }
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
    }

    // ---------- Dialogs ----------

    FeLater { id: confirm; over: win.contentItem; ConfirmDialog {} }
    FeShortcuts {
        id: shortcuts
        onMade: path => win.reloadAndSelect([path])
        onFailed: message => win.message = message
    }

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

    // Pasting or dropping over what is there.
    FeLater { id: conflictDialog; over: win.contentItem; FeConflictDialog {} }

    // Save As over a file that is there: Windows asks, with No as the default.
    FeLater {
        id: replaceDialog
        over: win.contentItem
        AppDialog {
            id: replaceQuestion
            property string text: ""
            property var then: null
            function ask(what, action) {
                text = what
                then = action
                open()
            }
            wide: 440
            title: qsTr("Confirm Save As")
            onOpened: noButton.forceActiveFocus()
            onAccepted: if (then) then()
            Label {
                width: parent.width
                wrapMode: Text.WordWrap
                text: replaceQuestion.text + "\n" + qsTr("Do you want to replace it?")
            }
            footer: DialogButtonBox {
                Button { text: qsTr("Yes"); DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole }
                Button { id: noButton; text: qsTr("No"); DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
            }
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

            FeTabStrip {
                id: tabStrip
                visible: win.canOpenTabs && !win.titleBarTabs
                Layout.fillWidth: true
                tabs: tabs
                onLeave: win.focusContent()
            }

            // The command bar
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 48
                Layout.leftMargin: 8
                Layout.rightMargin: 8
                spacing: 2

                FeButton { visible: !win.choosing; iconPath: FeIcons.plus; label: win.roomy ? qsTr("New") : ""; tip: qsTr("New"); dropdown: true; enabled: win.atFolder; onClicked: newMenu.openAt(this, 0, height) }
                // A file dialog has Windows' Open and Save As bar: a new folder, then sorting and the view.
                FeButton { visible: win.choosing; iconPath: FeIcons.plus; label: qsTr("New folder"); enabled: win.atFolder; onClicked: win.newFolder() }
                Rectangle { Layout.preferredWidth: 1; Layout.preferredHeight: 24; Layout.leftMargin: 4; Layout.rightMargin: 4; color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.14) }
                FeButton { visible: !win.choosing; iconPath: FeIcons.cut; tip: qsTr("Cut (Ctrl+X)"); enabled: win.selection.length > 0; onClicked: win.cutSelection() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.copy; tip: qsTr("Copy (Ctrl+C)"); enabled: win.selection.length > 0 && !win.atBin; onClicked: win.copySelection() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.paste; tip: qsTr("Paste (Ctrl+V)"); enabled: win.atFolder && explorer.canPaste; onClicked: win.paste() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.rename; tip: qsTr("Rename (F2)"); enabled: win.atFolder && win.selection.length === 1; onClicked: win.renameSelection() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.properties; tip: qsTr("Properties (Alt+Enter)"); enabled: win.atFolder || win.selection.length > 0 || win.chosenDrive() !== null; onClicked: win.showProperties() }
                FeButton { visible: !win.choosing; iconPath: FeIcons.trash; tip: qsTr("Delete (Delete)"); enabled: (win.atFolder || win.atBin) && win.selection.length > 0; onClicked: win.deleteSelection(false) }
                Rectangle { visible: !win.choosing; Layout.preferredWidth: 1; Layout.preferredHeight: 24; Layout.leftMargin: 4; Layout.rightMargin: 4; color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.14) }
                FeButton { iconPath: FeIcons.sort; label: win.roomy ? qsTr("Sort") : ""; tip: qsTr("Sort"); dropdown: true; enabled: win.atFolder || win.atBin; onClicked: win.atBin ? binView.openSortMenu(this) : sortMenu.openAt(this, 0, height) }
                FeButton { iconPath: FeIcons.view; label: win.roomy ? qsTr("View") : ""; tip: qsTr("View"); dropdown: true; onClicked: viewMenu.openAt(this, 0, height) }
                FeButton {
                    visible: !win.choosing
                    iconPath: FeIcons.filter
                    label: win.roomy ? tip : ""
                    tip: folder.kinds.length > 0 ? qsTr("Filter (%1)").arg(folder.kinds.length) : qsTr("Filter")
                    dropdown: true
                    checked: folder.kinds.length > 0
                    enabled: win.atFolder
                    onClicked: filterMenu.openAt(this, 0, height)
                }
                Rectangle { visible: !win.choosing; Layout.preferredWidth: 1; Layout.preferredHeight: 24; Layout.leftMargin: 4; Layout.rightMargin: 4; color: Qt.rgba(win.tint.r, win.tint.g, win.tint.b, 0.14) }
                // The Recycle Bin's own, as Windows has them; their names while there is room.
                FeButton {
                    visible: win.atBin
                    iconPath: FeIcons.trash
                    label: win.width > 1000 ? qsTr("Empty Recycle Bin") : ""
                    tip: qsTr("Empty Recycle Bin")
                    enabled: win.atBin && win.bin.full
                    onClicked: binView.empty()
                }
                FeButton {
                    visible: win.atBin
                    iconPath: FeIcons.restore
                    label: win.width > 1000 ? tip : ""
                    tip: win.selection.length > 0 ? qsTr("Restore the selected items") : qsTr("Restore all items")
                    enabled: win.atBin && win.bin.full
                    onClicked: win.selection.length > 0 ? binView.restoreSelected() : binView.restoreAll()
                }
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
                                text: modelData === "home" ? qsTr("Home") : modelData === "thispc" ? qsTr("This PC") : modelData === "recycle-bin" ? qsTr("Recycle Bin") : modelData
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
                    editText: win.atFolder ? explorer.addressOf(win.folderPath) : win.locationName
                    visited: win.visited.map(v => ({ label: v === "home" ? qsTr("Home") : v === "thispc" ? qsTr("This PC") : v === "recycle-bin" ? qsTr("Recycle Bin") : explorer.addressOf(v), target: v }))
                    onGo: target => win.go(target)
                    onTyped: text => win.typedAddress(text)
                    onRefresh: win.refresh()
                    onMenuAsked: (target, x, y) => {
                        addressMenu.path = target.startsWith("/") ? target : target === "" ? win.folderPath : ""
                        addressMenu.openAt(this, x, y)
                    }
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
                    connecting: network.connectingPlace
                    going: network.going
                    pcOpen: explorer.setting("view/thisPcOpen", true)
                    onPcOpenChanged: explorer.setSetting("view/thisPcOpen", pcOpen)
                    showHidden: folder.showHidden
                    onOpenChanged: paths => explorer.setSetting("view/openFolders", JSON.stringify(paths))
                    Component.onCompleted: {
                        let open = []
                        try { open = JSON.parse(explorer.setting("view/openFolders", "[]")) } catch (e) { open = [] }
                        for (const path of Array.isArray(open) ? open : [])
                            setOpen(String(path), true)
                    }
                    onGo: target => win.go(target)
                    onOpenDrive: drive => win.openDrive(drive)
                    onOpenedInTab: target => win.openTab(target, true)
                    onMenuRequested: (entry, x, y) => {
                        if (entry.type === "separator")
                            return
                        if (entry.type === "pc" || entry.type === "network") {
                            pcMenu.openAt(navPane, x, y)
                            return
                        }
                        // A network drive kept here has its own (Connect, Change…).
                        if (entry.type === "drive" && entry.drive.place !== undefined) {
                            driveMenu.drive = entry.drive
                            driveMenu.openAt(navPane, x, y)
                            return
                        }
                        if (entry.type === "bin") {
                            binLoader.active = true
                            binView.openBinMenu(navPane, x, y, true)
                            return
                        }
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
                        onOpenedInTab: path => win.openTab(path, true)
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
                        onOpenedInTab: path => win.openTab(path, true)
                        onPropertiesRequested: drive => win.openInfo({ drive: drive })
                        onMenuRequested: (drive, x, y) => {
                            driveMenu.drive = drive
                            driveMenu.openAt(pcView, x, y)
                        }
                        canAdd: network.available && !win.choosing
                        onAddNetwork: network.add()
                        onBackgroundMenuRequested: (x, y) => pcMenu.openAt(pcView, x, y)
                    }

                    Loader {
                        id: binLoader
                        property bool wanted: win.atBin
                        // Once there, it stays (its menus and questions are in it).
                        onWantedChanged: if (wanted) active = true
                        active: false
                        anchors.fill: parent
                        anchors.topMargin: 4
                        visible: win.atBin
                        sourceComponent: FeRecycleBin {
                            compact: win.compact
                            onSelectionMade: win.updateSelection()
                            onNavigate: direction => direction === "back" ? win.back() : win.forward()
                            onOpenRequested: win.go("recycle-bin")
                        }
                    }

                    FeFolderView {
                        id: folderView
                        menuOpen: win.popupOpen
                        anchors.fill: parent
                        anchors.topMargin: 4
                        visible: win.atFolder
                        mode: win.viewMode
                        compact: win.compact
                        canDrag: !win.choosing
                        cutPaths: explorer.clipboardCut ? explorer.clipboardPaths : []
                        onSelectionMade: win.updateSelection()
                        onActivated: item => win.activate(item)
                        onOpenSelection: win.openSelection()
                        onNavigate: direction => direction === "back" ? win.back() : win.forward()
                        onZoom: steps => win.zoom(steps)
                        onOpenedInTab: path => win.openTab(path, true)
                        onRenamed: (path, name) => {
                            const shortcut = fileActions.shortcuts.rename(path, name)
                            const error = shortcut.handled ? shortcut.error : explorer.rename(path, name)
                            if (error !== "") {
                                win.message = error
                                return
                            }
                            folder.reload()
                            folderView.selectPaths([shortcut.path || explorer.parentOf(path) + "/" + name.trim()])
                        }
                        onMenuRequested: (items, x, y, full) => {
                            win.updateSelection()
                            if (items.length > 0)
                                win.showItemMenu(folderView, x, y, full)
                            else
                                win.showBackgroundMenu(folderView, x, y)
                        }
                    }
                }

                // Drag to make the preview pane wider or narrower.
                MouseArea {
                    Layout.preferredWidth: 6
                    Layout.leftMargin: -6
                    Layout.fillHeight: true
                    z: 1
                    visible: win.previewShown
                    cursorShape: Qt.SplitHCursor
                    property real pressX
                    property real startWidth
                    onPressed: mouse => { pressX = mapToItem(null, mouse.x, 0).x; startWidth = previewPane.width }
                    onPositionChanged: mouse => {
                        if (pressed)
                            win.previewWidth = Math.max(200, Math.min(win.previewRoom, startWidth + (pressX - mapToItem(null, mouse.x, 0).x) * (LayoutMirroring.enabled ? -1 : 1)))
                    }
                    onReleased: explorer.setSetting("view/previewWidth", win.previewWidth)
                }
                FePreviewPane {
                    id: previewPane
                    Layout.preferredWidth: Math.min(win.previewWidth, win.previewRoom)
                    Layout.fillHeight: true
                    visible: win.previewShown
                    active: win.previewShown
                    selection: win.selection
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
                AppComboBox {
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
                AppComboBox {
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
                            AppComboBox {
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
                               : nameField.text.trim() !== "" || win.selection.some(i => !i.isDir || win.chooserOptions.folders === true)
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
                        : win.atBin ? (win.binView !== null ? win.binView.summary : "")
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

                // A network drive being connected to, or that hasn't said yet
                // what is in the folder.
                Label {
                    visible: win.waitingFor !== ""
                    Layout.maximumWidth: win.width / 2
                    font.pixelSize: 12
                    opacity: 0.75
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    text: win.waitingFor
                }
                ProgressBar {
                    visible: win.waitingFor !== ""
                    Layout.preferredWidth: 140
                    indeterminate: visible
                    Accessible.name: win.waitingFor
                }
                FeButton {
                    visible: network.connectingTo !== ""
                    implicitWidth: 30
                    implicitHeight: 26
                    iconPath: Icons.close
                    tip: qsTr("Cancel")
                    onClicked: network.cancel()
                }

                Label {
                    visible: win.bin !== null && win.bin.busy
                    text: visible ? win.bin.busyText : ""
                    font.pixelSize: 12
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

        // Files dropped on the window (not on a file dialog).
        FeDrops {
            anchors.fill: parent
            enabled: !win.choosing
            blocked: win.popupOpen || win.helpVisible
            places: [folderView, navPane, address]
            asks: conflictDialog
            onBinned: list => {
                const failed = explorer.trash(list)
                folder.reload()
                if (failed.length > 0)
                    win.message = qsTr("%n item(s) can't go to the Recycle Bin (the drive has none).", "", failed.length)
            }
            onRested: target => win.go(target)
            onLinked: (made, dir) => {
                folder.reload()
                if (dir === win.folderPath)
                    folderView.selectPaths(made)
            }
            onFailed: message => win.message = message
        }

        // Keyboard shortcuts (F1)
        FeLater {
            id: keysDialog
            over: win.contentItem
            KeysDialog {
                columns: 4
                withF1: true
                onClosed: win.helpVisible = false
                // A key, then what it does.
                keys: [
                    "Alt + ←, Alt + →", qsTr("Back, forward"),
                    "Alt + ↑, Backspace", qsTr("Up a folder"),
                    "Ctrl + L, Alt + D", qsTr("Type an address"),
                    "Ctrl + F, F3", qsTr("Search"),
                    "Enter", qsTr("Open"),
                    "Alt + Enter", qsTr("Properties"),
                    "F2", qsTr("Rename"),
                    "Ctrl + Shift + N", qsTr("New folder"),
                    "Ctrl + C, X, V", qsTr("Copy, cut, paste"),
                    "Delete", qsTr("Move to the Recycle Bin"),
                    "Ctrl + Z, Ctrl + Y", qsTr("Undo, redo"),
                    "Shift + Delete", qsTr("Delete permanently"),
                    "Ctrl + A", qsTr("Select all"),
                    "Ctrl + H", qsTr("Show hidden items"),
                    "Alt + P", qsTr("Show the preview pane"),
                    "Ctrl + Shift + 2…7", qsTr("Change the view"),
                    "Ctrl + wheel", qsTr("Bigger or smaller icons"),
                    "F5", qsTr("Refresh"),
                    "Ctrl + N", qsTr("New window"),
                    "Ctrl + T, Ctrl + W", qsTr("New tab, close the tab"),
                    "Ctrl + Tab, Ctrl + 1…9", qsTr("Next tab, that tab"),
                    "Ctrl + Shift + T", qsTr("Open the last tab closed again"),
                    "Menu", qsTr("Right-click menu"),
                    "Shift + F10", qsTr("The full right-click menu"),
                    "Ctrl + Shift + C", qsTr("Copy as path"),
                    "F1", qsTr("Show or hide these shortcuts")
                ]
            }
        }
        Connections {
            target: win
            function onHelpVisibleChanged() { if (win.helpVisible) keysDialog.open(); else keysDialog.close() }
        }
    }
}
