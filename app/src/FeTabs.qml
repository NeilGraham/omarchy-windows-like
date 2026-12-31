import QtQuick

// File Explorer's tabs, as Windows 11's: which there are, in what order, and
// what each keeps while another is in front. FeTabStrip draws them.
//
// The window is one, and always shows the tab in front: its location, its
// histories, its view, and "folder" are that tab's, and nothing else needs to
// know that there are others. A change of tabs takes all that off the window
// (host.takeTab), has the folder's model put its rows aside
// (FolderModel.exchange), and puts the other tab's there (host.putTab).
//
// host is the window, with:
//   canOpenTabs       false in a file dialog, which has none
//   popupOpen         a menu or a dialog has the keys
//   takeTab()         what the tab in front has, as an object
//   putTab(state)     the window as that tab had it; or, for one with
//                     state.fresh, its location gone to for the first time
//   message, close()
Item {
    id: tabs
    property var host
    readonly property alias model: list
    readonly property alias count: list.count
    property int current: 0
    // While one tab makes way for another: what changes in the window then is
    // no choice of anybody's, and isn't kept as one.
    property bool switching: false
    // By tabId, for all but the one in front.
    property var kept: ({})
    // The last ones closed, for Ctrl + Shift + T: { at, state }.
    property var closed: []
    property int lastId: 0

    // { tabId, location }: home, thispc, recycle-bin, or a folder's path.
    ListModel { id: list }

    function nameFor(location) {
        return location === "home" ? qsTr("Home") : location === "thispc" ? qsTr("This PC")
             : location === "recycle-bin" ? qsTr("Recycle Bin") : explorer.nameOf(location)
    }

    function locationAt(index) {
        return index === current ? host.location : list.get(index).location
    }

    // The window went somewhere: the tab in front is there now.
    function wentTo(location) {
        if (list.count === 0)
            list.append({ tabId: ++lastId, location: location })
        else
            list.setProperty(current, "location", location)
    }

    // A tab at a place, last unless "at" says where; in front unless
    // "background". False when the place isn't there.
    function open(target, options) {
        const o = options || {}
        if (target === "" || (target !== "home" && target !== "thispc" && target !== "recycle-bin" && !explorer.isDir(target))) {
            host.message = qsTr("%1 isn't there any more.").arg(target)
            return false
        }
        // As the last window was left: the view and the sort picked last.
        add({ location: target, backStack: [], forwardStack: [], visited: [],
              viewMode: explorer.setting("view/mode", "details"),
              sortKey: explorer.setting("view/sortKey", "name"),
              sortDescending: explorer.setting("view/sortDescending", false) },
            o.at === undefined ? list.count : o.at, o.background === true)
        return true
    }

    // A tab that goes to its place when it is first shown.
    function add(state, at, background) {
        const id = ++lastId
        kept[id] = Object.assign({}, state, { fresh: true, parked: 0 })
        list.insert(at, { tabId: id, location: state.location })
        if (at <= current)
            current++
        if (!background)
            activate(at)
    }

    function activate(index) {
        if (index === current || index < 0 || index >= list.count)
            return
        const from = list.get(current).tabId, to = list.get(index).tabId
        switching = true
        const was = host.takeTab()
        const next = kept[to]
        delete kept[to]
        was.parked = folder.exchange(next.parked)
        kept[from] = was
        current = index
        host.putTab(next)
        switching = false
    }

    function step(by) {
        activate((current + by + list.count) % list.count)
    }

    // The last one closes the window.
    function close(index) {
        if (index < 0 || index >= list.count)
            return
        if (list.count === 1) {
            host.close()
            return
        }
        if (index === current)
            activate(index + 1 < list.count ? index + 1 : index - 1)
        const id = list.get(index).tabId
        const state = kept[id]
        delete kept[id]
        if (state.parked)
            folder.discard(state.parked)
        closed = closed.concat([{ at: index, state: state }]).slice(-20)
        list.remove(index)
        if (index < current)
            current--
    }

    function closeOthers(index) {
        activate(index)
        for (let i = list.count - 1; i >= 0; --i)
            if (i !== current)
                close(i)
    }

    function closeRight(index) {
        if (current > index)
            activate(index)
        for (let i = list.count - 1; i > index; --i)
            close(i)
    }

    function reopen() {
        if (closed.length === 0)
            return
        const last = closed[closed.length - 1]
        closed = closed.slice(0, -1)
        add(last.state, Math.min(last.at, list.count), false)
    }

    // Beside it, with where it has been.
    function duplicate(index) {
        add(index === current ? host.takeTab() : kept[list.get(index).tabId], index + 1, false)
    }

    function moveToNewWindow(index) {
        if (list.count > 1 && explorer.openWindow(locationAt(index)))
            close(index)
    }

    function move(from, to) {
        if (from === to || to < 0 || to >= list.count)
            return
        list.move(from, to, 1)
        if (current === from)
            current = to
        else if (from < current && to >= current)
            current--
        else if (from > current && to <= current)
            current++
    }

    // ---------- In the title bar ----------

    // What another window needs to open a tab as it is here (its place and
    // where it has been; the rows are read again).
    function dataOf(index) {
        const id = list.get(index).tabId, front = index === current
        const from = front ? host : kept[id]
        return JSON.stringify({ location: locationAt(index), backStack: from.backStack, forwardStack: from.forwardStack, visited: from.visited,
                                viewMode: from.viewMode, sortKey: front ? folder.sortKey : from.sortKey,
                                sortDescending: front ? folder.sortDescending : from.sortDescending })
    }

    function tell() {
        if (host.titleBar === null || list.count === 0)
            return
        const all = []
        for (let i = 0; i < list.count; ++i)
            all.push({ id: list.get(i).tabId, label: i === current ? host.locationName : nameFor(list.get(i).location), data: dataOf(i) })
        host.titleBar.show(host, all, current)
    }
    function tellSoon() { Qt.callLater(tell) }
    onCurrentChanged: tellSoon()
    Connections {
        target: list
        function onCountChanged() { tabs.tellSoon() }
        function onDataChanged() { tabs.tellSoon() }
        function onRowsMoved() { tabs.tellSoon() }
    }
    Connections {
        target: tabs.host
        function onLocationNameChanged() { tabs.tellSoon() }
        function onVisibleChanged() { tabs.tellSoon() }
    }

    function indexOf(id) {
        for (let i = 0; i < list.count; ++i)
            if (list.get(i).tabId === id)
                return i
        return -1
    }

    Connections {
        target: tabs.host.titleBar
        function onSelectAsked(id) { tabs.activate(tabs.indexOf(id)); tabs.tell() }
        function onCloseAsked(id) { tabs.close(tabs.indexOf(id)); tabs.tell() }
        function onNewAsked() { tabs.host.openTab("home"); tabs.tell() }
        function onMoveAsked(id, index) { tabs.move(tabs.indexOf(id), index); tabs.tell() }
        function onDetachAsked(id) { tabs.moveToNewWindow(tabs.indexOf(id)); tabs.tell() }
        function onAdoptAsked(index, data) {
            tabs.add(JSON.parse(data), Math.max(0, Math.min(index, list.count)), false)
            tabs.tell()
        }
        function onLeaveAsked() {
            tabs.host.leaving = true
            tabs.host.close()
        }
    }

    // ---------- Keys ----------
    // (Ctrl + W is the window's: in a file dialog it closes that.)

    readonly property bool keysFree: host.canOpenTabs && !host.popupOpen
    Shortcut { sequence: "Ctrl+T"; context: Qt.WindowShortcut; enabled: tabs.keysFree; onActivated: host.openTab("home") }
    Shortcut { sequence: "Ctrl+Shift+T"; context: Qt.WindowShortcut; enabled: tabs.keysFree; onActivated: host.reopenTab() }
    Shortcut { sequence: "Ctrl+Tab"; context: Qt.WindowShortcut; enabled: tabs.keysFree; onActivated: tabs.step(1) }
    Shortcut { sequences: ["Ctrl+Shift+Tab", "Ctrl+Shift+Backtab"]; context: Qt.WindowShortcut; enabled: tabs.keysFree; onActivated: tabs.step(-1) }
    Shortcut { sequence: "Ctrl+Shift+PgUp"; context: Qt.WindowShortcut; enabled: tabs.keysFree; onActivated: tabs.move(tabs.current, tabs.current - 1) }
    Shortcut { sequence: "Ctrl+Shift+PgDown"; context: Qt.WindowShortcut; enabled: tabs.keysFree; onActivated: tabs.move(tabs.current, tabs.current + 1) }
    Instantiator {
        model: 9
        delegate: Shortcut {
            required property int index
            sequence: "Ctrl+" + (index + 1)
            context: Qt.WindowShortcut
            enabled: tabs.keysFree
            onActivated: tabs.activate(index)
        }
    }
}
