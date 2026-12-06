import QtCore
import QtQuick

// A table's columns, as Windows' Task Manager keeps them: each can be dragged
// wider or narrower by the line at its heading's end, and a right-click on the
// headings ticks which ones show. Kept between runs, per table.
//
// columns: [{ key, title, width | fill, right, text, hidden, fixed }]
//   width   its width to begin with; `fill` shares what the others leave
//   hidden  not shown until ticked
//   fixed   always shown (the name)
QtObject {
    id: state
    property string name: ""
    property var columns: []
    // The width the columns share.
    property real available: 0
    // What was changed by hand: key -> width, key -> shown.
    property var widths: ({})
    property var shown: ({})
    readonly property int minimum: 44

    readonly property var visible: columns.filter(c => state.isShown(c))
    readonly property bool changed: Object.keys(widths).length > 0 || Object.keys(shown).length > 0

    function isShown(column) {
        if (column.fixed)
            return true
        return shown[column.key] !== undefined ? shown[column.key] === true : column.hidden !== true
    }

    function widthOf(column) {
        if (widths[column.key] !== undefined)
            return widths[column.key]
        if (!column.fill)
            return column.width
        let taken = 0, shares = 0
        for (const c of visible) {
            if (widths[c.key] !== undefined)
                taken += widths[c.key]
            else if (c.fill)
                shares += c.fill
            else
                taken += c.width
        }
        return Math.max(column.least || 120, Math.floor((available - taken) * column.fill / shares))
    }

    function resize(key, width) {
        const next = Object.assign({}, widths)
        next[key] = Math.max(minimum, Math.round(width))
        widths = next
    }

    // A double click on the line: back to the width it began with.
    function resetWidth(key) {
        const next = Object.assign({}, widths)
        delete next[key]
        widths = next
    }

    function toggle(key) {
        for (const c of columns) {
            if (c.key !== key || c.fixed)
                continue
            const next = Object.assign({}, shown)
            const now = !isShown(c)
            if (now === (c.hidden !== true))
                delete next[key]
            else
                next[key] = now
            shown = next
        }
    }

    function reset() {
        widths = ({})
        shown = ({})
    }

    // Kept in the file main.cpp names (none in tests, which start from the
    // columns as they are written).
    property var store: null
    onWidthsChanged: if (store) store.widths = JSON.stringify(widths)
    onShownChanged: if (store) store.shown = JSON.stringify(shown)
    Component.onCompleted: {
        if (name === "" || typeof columnsFile !== "string" || columnsFile === "")
            return
        const kept = storeComponent.createObject(state, { location: "file://" + columnsFile, category: name })
        try {
            const w = JSON.parse(kept.widths || "{}"), s = JSON.parse(kept.shown || "{}")
            if (w && typeof w === "object" && !Array.isArray(w))
                widths = w
            if (s && typeof s === "object" && !Array.isArray(s))
                shown = s
        } catch (e) {
        }
        store = kept
    }

    property Component storeComponent: Component {
        Settings {
            property string widths: ""
            property string shown: ""
        }
    }
}
