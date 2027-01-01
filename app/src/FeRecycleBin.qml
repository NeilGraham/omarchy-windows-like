import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "FeIcons.js" as FeIcons

// The Recycle Bin in File Explorer: what was deleted, where it was and when
// it went, in columns to sort by and resize; Restore, Cut, Delete (for good,
// which asks) and Properties for what is selected; Empty Recycle Bin for all
// of it. Selecting is as in a folder: click, Ctrl, Shift, a box drawn over
// the rows, and the keyboard. The list itself is RecycleBin (recyclebin.h).
FocusScope {
    id: bv
    property bool compact: false
    // None in a file dialog, nor where a window is loaded without one.
    readonly property var bin: typeof recycleBin !== "undefined" ? recycleBin : null
    readonly property int count: bin ? bin.count : 0
    // For the status bar: "12 items  3.4 GB", all that is in it, not only
    // what a search shows ("3 of 12 items").
    readonly property string summary: {
        if (!bin)
            return ""
        const all = qsTr("%n item(s)", "", bin.total)
        const items = count < bin.total ? qsTr("%1 of %2").arg(count).arg(all) : all
        return bin.total === 0 ? items : items + "  " + (bin.sized ? explorer.formatSize(bin.bytes) : qsTr("%1 so far…").arg(explorer.formatSize(bin.bytes)))
    }
    readonly property color tint: Material.foreground
    readonly property color accent: theme.accent
    readonly property bool popupOpen: itemMenu.visible || binMenu.visible || sortMenu.visible
                                      || confirm.visible || clash.visible || facts.visible

    // What is selected, by its path in the trash.
    property var selected: ({})
    property int selRev: 0
    property string current: ""
    property string anchor: ""
    property int hoverIndex: -1
    signal selectionMade()
    signal navigate(string direction)

    readonly property real rowHeight: compact ? 26 : 32
    readonly property var columns: [
        { id: "origin", label: qsTr("Original location"), role: "origin", width: 220 },
        { id: "deleted", label: qsTr("Date deleted"), role: "deletedText", width: 170 },
        { id: "type", label: qsTr("Type"), role: "typeText", width: 150 },
        { id: "size", label: qsTr("Size"), role: "sizeText", width: 96, right: true }
    ]
    // Widths dragged to, kept; Name has what the others leave.
    property var widths: {
        try {
            const kept = JSON.parse(explorer.setting("recycleBin/columns", "{}"))
            return kept && typeof kept === "object" ? kept : ({})
        } catch (e) {
            return ({})
        }
    }
    function widthOf(column) { return widths[column.id] > 0 ? widths[column.id] : column.width }
    readonly property real nameWidth: Math.max(180, list.width - columns.reduce((sum, c) => sum + widthOf(c), 0))
    readonly property real rowWidth: nameWidth + columns.reduce((sum, c) => sum + widthOf(c), 0)

    Component.onCompleted: {
        if (!bin)
            return
        bin.sortKey = explorer.setting("recycleBin/sortKey", "name")
        bin.sortDescending = explorer.setting("recycleBin/sortDescending", false)
    }
    onVisibleChanged: if (bin) {
        // Folders are only counted while someone looks.
        bin.measuring = visible
        if (visible)
            bin.refresh()
    }
    function sortBy(key, descending) {
        bin.sortKey = key
        bin.sortDescending = descending
        explorer.setSetting("recycleBin/sortKey", key)
        explorer.setSetting("recycleBin/sortDescending", descending)
    }

    // ---------- Selection ----------

    function isSelected(id) { return selected[id] === true }
    function selectedIds() { return Object.keys(selected) }
    function selectedItems() {
        return selectedIds().map(id => bin.indexOf(id)).filter(i => i >= 0).sort((a, b) => a - b).map(i => bin.get(i))
    }
    function idAt(i) { return bin ? bin.idAt(i) : "" }
    function select(next) {
        selected = next
        selRev++
        selectionMade()
    }
    function selectOnly(i) {
        const id = idAt(i)
        if (id === "")
            return
        current = id
        anchor = id
        select({ [id]: true })
    }
    function toggle(i) {
        const id = idAt(i)
        if (id === "")
            return
        const next = Object.assign({}, selected)
        if (next[id])
            delete next[id]
        else
            next[id] = true
        current = id
        anchor = id
        select(next)
    }
    function selectRange(from, to, add) {
        const next = add ? Object.assign({}, selected) : {}
        for (let i = Math.max(0, Math.min(from, to)); i <= Math.max(from, to) && i < count; ++i)
            next[idAt(i)] = true
        current = idAt(to)
        select(next)
    }
    function selectAll() { if (count > 0) selectRange(0, count - 1, false) }
    function selectNone() { select({}) }
    function invert() {
        const next = {}
        for (let i = 0; i < count; ++i)
            if (!selected[idAt(i)])
                next[idAt(i)] = true
        select(next)
    }
    function focusView() { keys.forceActiveFocus() }

    // Things gone from the bin leave the selection; the view stays about
    // where it was, though the rows are new.
    property real keptY: 0
    Connections {
        target: bv.bin
        function onModelAboutToBeReset() { bv.keptY = list.contentY }
        function onModelReset() {
            list.forceLayout()
            list.contentY = Math.max(0, Math.min(bv.keptY, list.contentHeight - list.height))
            const ids = bv.selectedIds(), left = {}
            for (const id of ids)
                if (bv.bin.indexOf(id) >= 0)
                    left[id] = true
            if (Object.keys(left).length !== ids.length)
                bv.select(left)
            if (bv.bin.indexOf(bv.current) < 0)
                bv.current = bv.idAt(0)
        }
    }

    // ---------- Commands ----------

    function restoreSelected() { restore(selectedIds()) }
    function restoreAll() { if (bin) restore(bin.allIds()) }
    function restore(ids) {
        if (ids.length === 0)
            return
        const names = bin.conflicts(ids)
        if (names.length > 0)
            clash.ask(ids, names)
        else
            bin.restore(ids, "keep")
    }
    function deleteSelected() {
        const ids = selectedIds()
        if (ids.length === 0)
            return
        confirm.ask({
            title: ids.length === 1 ? qsTr("Delete File") : qsTr("Delete Multiple Items"),
            text: ids.length === 1 ? qsTr("Are you sure you want to permanently delete '%1'?").arg(bin.get(bin.indexOf(ids[0])).name)
                                   : qsTr("Are you sure you want to permanently delete these %n item(s)?", "", ids.length),
            confirmText: qsTr("Delete"),
            accepted: () => bin.remove(ids)
        })
    }
    function empty() {
        if (!bin || !bin.full)
            return
        confirm.ask({
            title: qsTr("Empty Recycle Bin"),
            text: qsTr("Are you sure you want to permanently delete the %n item(s) in the Recycle Bin?", "", bin.total),
            confirmText: qsTr("Delete"),
            accepted: () => bin.empty()
        })
    }
    function showProperties() {
        const items = selectedItems()
        if (items.length === 0)
            return
        facts.items = items
        facts.open()
    }

    function openItemMenu(item, x, y) { itemMenu.openAt(item, x, y) }
    function openBinMenu(item, x, y, elsewhere) {
        binMenu.elsewhere = elsewhere === true
        binMenu.openAt(item, x, y)
    }
    function openSortMenu(item) { sortMenu.openAt(item, 0, item.height) }
    // Open, from the sidebar's menu.
    signal openRequested()

    FeMenu {
        id: itemMenu
        width: 260 + 2 * shade
        FeMenuItem { text: qsTr("Restore"); iconPath: FeIcons.restore; font.bold: true; onTriggered: bv.restoreSelected() }
        FeMenuItem { text: qsTr("Cut"); iconPath: FeIcons.cut; hint: "Ctrl+X"; onTriggered: explorer.cut(bv.selectedIds()) }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Delete"); iconPath: FeIcons.deleteForever; hint: qsTr("Delete"); onTriggered: bv.deleteSelected() }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Properties"); iconPath: FeIcons.properties; hint: "Alt+Enter"; onTriggered: bv.showProperties() }
    }
    // The bin's own: on its empty space, and on its name in the sidebar.
    FeMenu {
        id: binMenu
        property bool elsewhere: false
        width: 260 + 2 * shade
        FeMenuItem { shown: binMenu.elsewhere; text: qsTr("Open"); iconPath: FeIcons.open; font.bold: true; onTriggered: bv.openRequested() }
        FeMenuItem { shown: binMenu.elsewhere; text: qsTr("Open in new window"); iconPath: FeIcons.newWindow; onTriggered: explorer.openWindow("recycle-bin") }
        FeMenuItem { text: qsTr("Empty Recycle Bin"); iconPath: FeIcons.trash; allowed: bv.bin !== null && bv.bin.full; onTriggered: bv.empty() }
        FeMenuItem { text: qsTr("Restore all items"); iconPath: FeIcons.restore; allowed: bv.bin !== null && bv.bin.full; onTriggered: bv.restoreAll() }
        FeMenuItem { shown: !binMenu.elsewhere; text: qsTr("Refresh"); iconPath: FeIcons.refresh; hint: "F5"; onTriggered: bv.bin.refresh() }
        FeMenuItem { shown: !binMenu.elsewhere; text: qsTr("Select all"); iconPath: FeIcons.check; hint: "Ctrl+A"; allowed: bv.count > 0; onTriggered: bv.selectAll() }
    }
    FeMenu {
        id: sortMenu
        Repeater {
            model: [{ id: "name", label: qsTr("Name") }].concat(bv.columns)
            delegate: FeMenuItem {
                required property var modelData
                text: modelData.label
                checkable: true
                checked: bv.bin !== null && bv.bin.sortKey === modelData.id
                onTriggered: { bv.sortBy(modelData.id, bv.bin.sortDescending); checked = Qt.binding(() => bv.bin.sortKey === modelData.id) }
            }
        }
        MenuSeparator {}
        FeMenuItem { text: qsTr("Ascending"); checkable: true; checked: bv.bin !== null && !bv.bin.sortDescending; onTriggered: { bv.sortBy(bv.bin.sortKey, false); checked = Qt.binding(() => !bv.bin.sortDescending) } }
        FeMenuItem { text: qsTr("Descending"); checkable: true; checked: bv.bin !== null && bv.bin.sortDescending; onTriggered: { bv.sortBy(bv.bin.sortKey, true); checked = Qt.binding(() => bv.bin.sortDescending) } }
    }

    ConfirmDialog { id: confirm; onClosed: bv.focusView() }

    // A dialog's button has the keys as it opens; again a moment later, as a
    // menu it was chosen from gives them back to the list as it goes.
    Timer {
        id: focusLater
        property Item item: null
        interval: 150
        function on(button) {
            item = button
            button.forceActiveFocus()
            restart()
        }
        onTriggered: if (item && item.visible) item.forceActiveFocus()
    }

    // Something is where it was: Windows' Replace or Skip Files.
    AppDialog {
        id: clash
        property var ids: []
        property var names: []
        function ask(what, taken) {
            ids = what
            names = taken
            open()
        }
        function answer(policy) {
            close()
            bv.bin.restore(ids, policy)
        }
        wide: 500
        title: qsTr("Replace or skip files")
        onOpened: focusLater.on(keepButton)
        onClosed: bv.focusView()
        ColumnLayout {
            width: parent.width
            spacing: 10
            Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: clash.names.length === 1
                      ? qsTr("There is something named '%1' where it was already.").arg(clash.names[0])
                      : qsTr("%n item(s) have something of the same name where they were already.", "", clash.names.length)
            }
            Button {
                Layout.fillWidth: true
                text: qsTr("Replace (what is there goes to the Recycle Bin)")
                onClicked: clash.answer("replace")
            }
            Button {
                Layout.fillWidth: true
                text: qsTr("Skip (leave it in the Recycle Bin)")
                onClicked: clash.answer("skip")
            }
            Button {
                id: keepButton
                Layout.fillWidth: true
                highlighted: true
                text: qsTr("Keep both (number the restored one)")
                onClicked: clash.answer("keep")
            }
        }
        footer: DialogButtonBox {
            Button { text: qsTr("Cancel"); DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
        }
    }

    // Properties, as Windows' for a deleted file: what it was, not the file
    // in the trash (Get Info could rename that).
    AppDialog {
        id: facts
        property var items: []
        readonly property var only: items.length === 1 ? items[0] : null
        wide: 480
        title: only ? qsTr("%1 Properties").arg(only.name) : qsTr("%n item(s)", "", items.length)
        onOpened: focusLater.on(closeButton)
        onClosed: bv.focusView()
        GridLayout {
            width: parent.width
            columns: 2
            columnSpacing: 16
            rowSpacing: 8
            Repeater {
                // A label, then what it says.
                model: {
                    const only = facts.only
                    if (only)
                        return [qsTr("Type"), only.typeText, qsTr("Original location"), only.origin || qsTr("Not known"),
                                qsTr("Size"), only.sizeText || qsTr("Still counting"), qsTr("Date deleted"), only.deletedText || qsTr("Not known")]
                    return [qsTr("Size"), explorer.formatSize(facts.items.reduce((sum, i) => sum + Math.max(0, i.size), 0))]
                }
                delegate: Label {
                    required property string modelData
                    required property int index
                    Layout.fillWidth: index % 2 === 1
                    Layout.alignment: Qt.AlignTop
                    text: modelData
                    opacity: index % 2 === 0 ? 0.7 : 1
                    wrapMode: index % 2 === 1 ? Text.WrapAtWordBoundaryOrAnywhere : Text.NoWrap
                }
            }
        }
        footer: DialogButtonBox {
            Button { text: qsTr("Restore"); onClicked: { facts.close(); bv.restore(facts.items.map(i => i.path)) } }
            Button { id: closeButton; text: qsTr("Close"); DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
        }
    }

    // ---------- Keys ----------

    Item {
        id: keys
        anchors.fill: parent
        focus: true
        activeFocusOnTab: true
        Accessible.role: Accessible.List
        Accessible.name: qsTr("Recycle Bin")
        property string typed: ""
        Timer { id: typedReset; interval: 1000; onTriggered: keys.typed = "" }

        Keys.onPressed: event => {
            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
            const shift = (event.modifiers & Qt.ShiftModifier) !== 0
            const at = bv.bin ? bv.bin.indexOf(bv.current) : -1
            const page = Math.max(1, Math.floor(list.height / bv.rowHeight) - 1)
            let to = -2
            if (event.modifiers & Qt.AltModifier)
                return
            switch (event.key) {
            case Qt.Key_Down: to = bv.selectedIds().length === 0 && !ctrl ? Math.max(0, at) : at + 1; break
            case Qt.Key_Up: to = at - 1; break
            case Qt.Key_Home: to = 0; break
            case Qt.Key_End: to = bv.count - 1; break
            case Qt.Key_PageDown: to = at + page; break
            case Qt.Key_PageUp: to = at - page; break
            case Qt.Key_Space: if (ctrl) { bv.toggle(at); event.accepted = true; return } break
            case Qt.Key_A: if (ctrl) { bv.selectAll(); event.accepted = true; return } break
            case Qt.Key_Return:
            case Qt.Key_Enter: bv.showProperties(); event.accepted = true; return
            case Qt.Key_Menu: bv.menuAtCurrent(); event.accepted = true; return
            case Qt.Key_F10: if (shift) { bv.menuAtCurrent(); event.accepted = true } return
            }
            if (to !== -2) {
                event.accepted = true
                if (bv.count === 0)
                    return
                to = Math.max(0, Math.min(bv.count - 1, to))
                if (shift)
                    bv.selectRange(Math.max(0, bv.bin.indexOf(bv.anchor)), to, ctrl)
                else if (ctrl)
                    bv.current = bv.idAt(to)
                else
                    bv.selectOnly(to)
                list.positionViewAtIndex(to, ListView.Contain)
                return
            }
            // Typing a name's start selects it.
            if (!ctrl && event.text.length === 1 && event.text.trim() !== "" && bv.count > 0) {
                const fresh = keys.typed === ""
                keys.typed += event.text
                typedReset.restart()
                const found = bv.bin.find(keys.typed, fresh ? at + 1 : Math.max(0, at))
                if (found >= 0) {
                    bv.selectOnly(found)
                    list.positionViewAtIndex(found, ListView.Contain)
                }
                event.accepted = true
            }
        }
    }
    function menuAtCurrent() {
        if (selectedIds().length === 0) {
            openBinMenu(bv, 40, 60)
            return
        }
        const i = bin.indexOf(current)
        const row = i >= 0 ? list.itemAtIndex(i) : null
        const at = row ? row.mapToItem(bv, 120, row.height / 2) : Qt.point(40, 60)
        openItemMenu(bv, at.x, at.y)
    }

    // ---------- What is on screen ----------

    component Heading: Item {
        id: heading
        property string label
        property string key
        property bool alignRight: false
        // Name's width is what the others leave.
        property bool resizable: true
        signal resized(real width)
        height: parent ? parent.height : 0
        Accessible.role: Accessible.ColumnHeader
        Accessible.name: label
        Rectangle {
            anchors.fill: parent
            anchors.margins: 2
            radius: 4
            color: headingArea.containsMouse ? Qt.rgba(bv.tint.r, bv.tint.g, bv.tint.b, 0.06) : "transparent"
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
                visible: bv.bin !== null && bv.bin.sortKey === heading.key
                path: bv.bin && bv.bin.sortDescending ? FeIcons.chevronDown : "M7 14l5-5 5 5"
                size: 12
                color: bv.tint
            }
            Item { Layout.fillWidth: true }
        }
        MouseArea {
            id: headingArea
            anchors.fill: parent
            hoverEnabled: true
            onClicked: {
                if (!bv.bin)
                    return
                // Newest and biggest first, as Windows starts those.
                const again = bv.bin.sortKey === heading.key
                bv.sortBy(heading.key, again ? !bv.bin.sortDescending : heading.key === "deleted" || heading.key === "size")
            }
        }
        Rectangle {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 1
            height: parent.height * 0.5
            color: Qt.rgba(bv.tint.r, bv.tint.g, bv.tint.b, 0.15)
        }
        MouseArea {
            visible: heading.resizable
            anchors.right: parent.right
            width: 8
            height: parent.height
            cursorShape: Qt.SplitHCursor
            preventStealing: true
            property real pressX
            property real pressWidth
            onPressed: mouse => { pressX = mapToItem(bv, mouse.x, 0).x; pressWidth = heading.width }
            onPositionChanged: mouse => { if (pressed) heading.resized(Math.max(60, pressWidth + mapToItem(bv, mouse.x, 0).x - pressX)) }
            onReleased: explorer.setSetting("recycleBin/columns", JSON.stringify(bv.widths))
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            clip: true
            Row {
                x: 12 - list.contentX
                height: parent.height
                Heading { width: bv.nameWidth; label: qsTr("Name"); key: "name"; resizable: false }
                Repeater {
                    model: bv.columns
                    delegate: Heading {
                        required property var modelData
                        width: bv.widthOf(modelData)
                        label: modelData.label
                        key: modelData.id
                        alignRight: modelData.right === true
                        onResized: w => bv.widths = Object.assign({}, bv.widths, { [modelData.id]: Math.round(w) })
                    }
                }
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: list
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 14
                model: bv.bin
                interactive: false
                clip: true
                reuseItems: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.HorizontalAndVerticalFlick
                contentWidth: bv.rowWidth
                ScrollBar.vertical: FeScrollBar { view: list; parent: list.parent; anchors { top: parent.top; right: parent.right; bottom: parent.bottom } }
                ScrollBar.horizontal: FeScrollBar { view: list; parent: list.parent; anchors { left: list.left; right: list.right; bottom: parent.bottom } }

                delegate: Item {
                    id: row
                    required property int index
                    required property var model
                    required property string itemId
                    required property string title
                    required property string kind
                    required property bool isDir
                    required property bool isLink
                    readonly property bool chosen: bv.selRev >= 0 && bv.selected[itemId] === true
                    width: bv.rowWidth
                    height: bv.rowHeight
                    // Cut, to be pasted somewhere: faded, as in a folder.
                    opacity: explorer.clipboardCut && explorer.clipboardPaths.indexOf(itemId) >= 0 ? 0.55 : 1

                    Rectangle {
                        anchors.fill: parent
                        anchors.topMargin: 1
                        anchors.bottomMargin: 1
                        radius: Math.min(4, theme.radius)
                        color: row.chosen ? Qt.rgba(bv.accent.r, bv.accent.g, bv.accent.b, keys.activeFocus ? 0.26 : 0.16)
                             : bv.hoverIndex === row.index ? Qt.rgba(bv.tint.r, bv.tint.g, bv.tint.b, 0.06) : "transparent"
                        border.width: keys.activeFocus && bv.current === row.itemId ? 1 : 0
                        border.color: row.chosen ? bv.accent : Qt.rgba(bv.tint.r, bv.tint.g, bv.tint.b, 0.4)
                    }
                    Row {
                        anchors.fill: parent
                        Item {
                            width: bv.nameWidth
                            height: parent.height
                            FeFileIcon {
                                id: rowIcon
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                size: 18
                                kind: row.kind
                                isDir: row.isDir
                                isLink: row.isLink
                            }
                            Label {
                                anchors.left: rowIcon.right
                                anchors.leftMargin: 8
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: row.title
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.pixelSize: 13
                            }
                        }
                        Repeater {
                            model: bv.columns
                            delegate: Label {
                                required property var modelData
                                width: bv.widthOf(modelData)
                                anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                                leftPadding: 10
                                rightPadding: 10
                                horizontalAlignment: modelData.right ? Text.AlignRight : Text.AlignLeft
                                text: row.model[modelData.role] || ""
                                textFormat: Text.PlainText
                                elide: modelData.id === "origin" ? Text.ElideMiddle : Text.ElideRight
                                font.pixelSize: 12
                                opacity: 0.7
                            }
                        }
                    }
                }

                MouseArea {
                    id: pointer
                    parent: list
                    anchors.fill: parent
                    z: -1
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.BackButton | Qt.ForwardButton
                    property bool banding: false
                    property point from
                    property point to
                    property real edge: 0
                    property var before: ({})
                    function rowAt(x, y) { return x + list.contentX < bv.rowWidth ? list.indexAt(10, y + list.contentY) : -1 }
                    function band() {
                        to = Qt.point(mouseX + list.contentX, mouseY + list.contentY)
                        const next = Object.assign({}, before)
                        const top = Math.min(from.y, to.y), bottom = Math.max(from.y, to.y)
                        if (Math.min(from.x, to.x) < bv.rowWidth && Math.abs(to.x - from.x) + bottom - top > 4)
                            for (let i = Math.max(0, Math.floor(top / bv.rowHeight)); i < bv.count && i * bv.rowHeight < bottom; ++i)
                                next[bv.idAt(i)] = true
                        bv.select(next)
                    }
                    onPressed: mouse => {
                        bv.focusView()
                        if (mouse.button === Qt.BackButton) { bv.navigate("back"); return }
                        if (mouse.button === Qt.ForwardButton) { bv.navigate("forward"); return }
                        const i = rowAt(mouse.x, mouse.y)
                        const ctrl = (mouse.modifiers & Qt.ControlModifier) !== 0
                        const shift = (mouse.modifiers & Qt.ShiftModifier) !== 0
                        if (mouse.button === Qt.RightButton) {
                            const at = mapToItem(bv, mouse.x, mouse.y)
                            if (i < 0) {
                                bv.selectNone()
                                bv.openBinMenu(bv, at.x, at.y)
                                return
                            }
                            if (!bv.isSelected(bv.idAt(i)))
                                bv.selectOnly(i)
                            bv.openItemMenu(bv, at.x, at.y)
                            return
                        }
                        if (i < 0) {
                            before = ctrl || shift ? bv.selected : ({})
                            from = Qt.point(mouse.x + list.contentX, mouse.y + list.contentY)
                            to = from
                            banding = true
                            bv.select(before)
                        } else if (shift) {
                            bv.selectRange(Math.max(0, bv.bin.indexOf(bv.anchor)), i, ctrl)
                        } else if (ctrl) {
                            bv.toggle(i)
                        } else {
                            bv.selectOnly(i)
                        }
                    }
                    onPositionChanged: mouse => {
                        bv.hoverIndex = rowAt(mouse.x, mouse.y)
                        if (!banding)
                            return
                        band()
                        edge = mouse.y < 0 ? mouse.y : mouse.y > height ? mouse.y - height : 0
                    }
                    onReleased: { banding = false; edge = 0 }
                    onCanceled: { banding = false; edge = 0 }
                    onExited: bv.hoverIndex = -1
                    // A deleted file isn't opened: its Properties, as Windows.
                    onDoubleClicked: mouse => {
                        if (mouse.button === Qt.LeftButton && rowAt(mouse.x, mouse.y) >= 0)
                            bv.showProperties()
                    }
                    function scroll(dx, dy) {
                        list.contentY = Math.max(0, Math.min(list.contentY + dy, list.contentHeight - list.height))
                        list.contentX = Math.max(0, Math.min(list.contentX + dx, list.contentWidth - list.width))
                    }
                    onWheel: wheel => {
                        // As in a folder (FeFolderView).
                        if (wheel.phase === Qt.ScrollEnd) {
                            scroller.letGo()
                            return
                        }
                        const hand = wheel.phase !== Qt.NoScrollPhase && (wheel.pixelDelta.x !== 0 || wheel.pixelDelta.y !== 0)
                        const d = hand ? wheel.pixelDelta.y * 2.5 : wheel.angleDelta.y / 120 * bv.rowHeight * 3
                        const sideways = hand ? wheel.pixelDelta.x * 2.5 : wheel.angleDelta.x / 120 * bv.rowHeight * 3
                        const across = (wheel.modifiers & Qt.ShiftModifier) !== 0 || d === 0
                        if (d !== 0 || sideways !== 0)
                            scroller.push(-(d || sideways), across, hand)
                    }
                    FeScroll { id: scroller; view: list }
                    Connections {
                        target: list
                        enabled: pointer.banding && scroller.moving
                        function onContentYChanged() { pointer.band() }
                    }
                    // Past an edge, the view scrolls on.
                    Timer {
                        interval: 30
                        repeat: true
                        running: pointer.banding && pointer.edge !== 0
                        onTriggered: { pointer.scroll(0, pointer.edge / 3); pointer.band() }
                    }
                    Rectangle {
                        visible: pointer.banding && (width > 3 || height > 3)
                        x: Math.min(pointer.from.x, pointer.to.x) - list.contentX
                        y: Math.min(pointer.from.y, pointer.to.y) - list.contentY
                        width: Math.abs(pointer.to.x - pointer.from.x)
                        height: Math.abs(pointer.to.y - pointer.from.y)
                        color: Qt.rgba(bv.accent.r, bv.accent.g, bv.accent.b, 0.2)
                        border.color: Qt.rgba(bv.accent.r, bv.accent.g, bv.accent.b, 0.7)
                    }
                }
            }

            Column {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 56
                spacing: 12
                visible: bv.bin !== null && bv.bin.loaded && bv.count === 0
                FeBinIcon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    size: 64
                    full: bv.bin !== null && bv.bin.full
                    opacity: 0.8
                }
                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: bv.bin && bv.bin.full ? qsTr("No items match your search.") : qsTr("Recycle Bin is empty")
                    opacity: 0.65
                }
            }
        }
    }
}
