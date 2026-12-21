import QtQuick
import QtQuick.Controls
import "FeIcons.js" as FeIcons

// Files dropped on a window, from another of ours or from another app: laid
// over the whole window (it takes drags only, never the mouse), it finds what
// is under the pointer, says what a drop would do beside it, opens what the
// pointer rests on, and copies, moves or links what is dropped.
//
// places are the items that can be dropped on. Each has
//   dropTargetAt(x, y)  in its own coordinates: null, or { path: the folder it
//                       goes into ("" for none), bin: true for the Recycle
//                       Bin, light: what lights up (given
//                       back as dropLight), open: where resting on it goes }
//   dropLight           a string to light the target by, set from here
// and if it scrolls, dropScroll(x, y), called again and again while over it.
DropArea {
    id: drops
    property var places: []
    // Asked about names that are there already (FeConflictDialog).
    property var asks: null
    // Off while a dialog is up (nothing under it can be meant).
    property bool blocked: false

    // Rested on for a second: a folder or a place to go to.
    signal rested(string target)
    // About to be copied, moved or linked there.
    signal dropping(var paths, string folder, real x, real y)
    // Dropped where they are already.
    signal stayed(var paths, string folder, real x, real y)
    signal linked(var made, string folder)
    // Dropped on the Recycle Bin.
    signal binned(var paths)
    signal failed(string message)

    property var paths: []
    property string keys_: ""
    property int allowed: 0
    property point at
    property Item place: null
    property var target: null
    property string action: ""
    property string caption: ""

    // Text from outside is only ever taken as the names of files here.
    function taken(drag) {
        paths = drag.hasUrls ? explorer.drag.localPaths(drag.urls) : []
        keys_ = drag.formats.indexOf(explorer.drag.keysFormat) >= 0 ? drag.getDataAsString(explorer.drag.keysFormat) : ""
        // Ours can always be moved, whatever other apps are told.
        allowed = keys_ !== "" ? Qt.CopyAction | Qt.MoveAction : drag.supportedActions
    }

    function look() {
        let found = null, where = null
        if (!blocked && paths.length > 0) {
            for (const p of places) {
                if (!p || !p.visible)
                    continue
                const inside = p.mapFromItem(drops, at.x, at.y)
                if (inside.x < 0 || inside.y < 0 || inside.x >= p.width || inside.y >= p.height)
                    continue
                found = p
                where = p.dropTargetAt(inside.x, inside.y)
                break
            }
        }
        if (place && place !== found)
            place.dropLight = ""
        place = found
        target = where
        const verdict = where && where.bin ? { action: "bin", caption: qsTr("Move to Recycle Bin") }
                      : where && where.path !== "" ? explorer.drag.judge(paths, where.path, allowed, explorer.drag.modifiers(keys_)) : { action: "", caption: "" }
        action = verdict.action
        caption = verdict.caption
        if (found)
            found.dropLight = where && action !== "" && action !== "stay" ? where.light : ""
        const open = where && where.open ? where.open : ""
        if (open !== rest.target) {
            rest.target = open
            rest.from = at
            rest.stop()
        }
        // What opened may have another folder just there: not that one too,
        // until the pointer moves.
        if (open !== "" && !rest.running && !rest.done(at))
            rest.start()
    }

    function clear() {
        if (place)
            place.dropLight = ""
        place = null
        target = null
        action = ""
        caption = ""
        paths = []
        rest.stop()
        rest.target = ""
        rest.opened = Qt.point(-100, -100)
    }

    // What the other side is told, of what it knows: a link is ours to make,
    // so a copy to it.
    function answer(event) {
        if (action === "")
            event.accepted = false
        else
            event.accept(action === "move" && (event.supportedActions & Qt.MoveAction) ? Qt.MoveAction
                         : (event.supportedActions & Qt.CopyAction) ? Qt.CopyAction : event.proposedAction)
    }

    onEntered: drag => {
        clear()
        taken(drag)
        at = Qt.point(drag.x, drag.y)
        look()
        // Taken in even where it can't go yet, to be told of it moving on.
        drag.accepted = paths.length > 0
    }
    onPositionChanged: drag => {
        at = Qt.point(drag.x, drag.y)
        look()
        answer(drag)
    }
    onExited: clear()
    onDropped: drop => {
        at = Qt.point(drop.x, drop.y)
        look()
        answer(drop)
        const list = paths, what = action, folder = target ? target.path : "", x = at.x, y = at.y
        clear()
        if (what === "stay")
            stayed(list, folder, x, y)
        else if (what === "bin")
            binned(list)
        else if (what !== "")
            perform(list, folder, what, x, y)
    }

    function perform(list, folder, what, x, y) {
        if (what === "link") {
            dropping(list, folder, x, y)
            const made = list.map(p => fileActions.createShortcut(p, folder)).filter(p => p !== "")
            if (made.length < list.length)
                failed(qsTr("Couldn't create a shortcut in %1.").arg(explorer.nameOf(folder)))
            linked(made, folder)
            return
        }
        const run = policy => {
            dropping(list, folder, x, y)
            if (what === "move")
                explorer.moveTo(list, folder, policy)
            else
                explorer.copyTo(list, folder, policy)
        }
        const same = explorer.drag.conflicts(list, folder)
        if (same.length > 0 && asks)
            asks.ask(folder, same, run)
        else
            run("keep")
    }

    // Keys pressed, a list scrolled under a pointer that stays: looked at again.
    Timer {
        interval: 50
        repeat: true
        running: drops.containsDrag
        onTriggered: {
            if (drops.place && drops.place.dropScroll) {
                const p = drops.place.mapFromItem(drops, drops.at.x, drops.at.y)
                drops.place.dropScroll(p.x, p.y)
            }
            drops.look()
        }
    }
    Timer {
        id: rest
        property string target: ""
        property point from
        property point opened: Qt.point(-100, -100)
        function done(p) { return Math.abs(p.x - opened.x) + Math.abs(p.y - opened.y) < 8 }
        interval: 1000
        onTriggered: {
            opened = drops.at
            drops.rested(target)
        }
    }

    // "Move to Documents", beside the pointer.
    Rectangle {
        readonly property color ink: theme.foreground
        visible: drops.containsDrag && drops.caption !== ""
        z: 1
        x: Math.max(4, Math.min(drops.at.x + 16, drops.width - width - 4))
        // Under the picture (FeDragSource), or over the pointer at the bottom.
        y: drops.at.y + 76 + height > drops.height ? Math.max(4, drops.at.y - 12 - height) : drops.at.y + 76
        width: Math.min(row.implicitWidth + 18, drops.width - 8)
        height: 28
        radius: Math.min(6, theme.radius)
        color: theme.card
        border.width: 1
        border.color: Qt.rgba(ink.r, ink.g, ink.b, 0.25)
        Row {
            id: row
            anchors.verticalCenter: parent.verticalCenter
            x: 9
            spacing: 6
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                size: 14
                path: drops.action === "move" ? FeIcons.forward : drops.action === "copy" ? FeIcons.plus : "M6 18L18 6 M9 6h9v9"
                color: theme.accent
                mirrorable: true
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, 320)
                elide: Text.ElideMiddle
                text: drops.caption
                color: theme.foreground
                font.pixelSize: 12
            }
        }
    }
}
