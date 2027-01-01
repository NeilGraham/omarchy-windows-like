import QtQuick

// A menu or a dialog that is made when it is first wanted, and let go of a
// while after it closes: most are never opened in a window, and each that has
// been holds a window, with its drawing, of its own.
//
//     FeLater { id: sortMenu; FeMenu { … } }     sortMenu.openAt(item, x, y)
//     FeLater { id: confirm; ConfirmDialog {} }  confirm.ask({ … })
//
// What it is to be opened with and what its lines ask for (driveMenu.drive) is
// a property of this, which is always there.
QtObject {
    id: later
    default property Component what
    // Whose window it is over, for what is opened without an item.
    property Item over: null
    property var made: null
    // (FeItemMenus, two menus in one, says so itself.)
    readonly property bool visible: made !== null && (made.host !== undefined ? made.opened : made.visible) === true

    function now(item) {
        rest.stop()
        if (made === null)
            made = what.createObject(item && item.Window.contentItem ? item.Window.contentItem : over)
        if (!visible)
            rest.start()
        return made
    }
    function openAt(item, x, y) { now(item).openAt(item, x, y) }
    function open() { now().open() }
    function ask(...what) { now().ask(...what) }
    function close() { if (made !== null) made.close() }

    onVisibleChanged: if (visible) rest.stop(); else rest.restart()
    // (Opening again at once is quicker with what is there.)
    property Timer rest: Timer {
        interval: 20000
        onTriggered: {
            if (later.made === null || later.visible)
                return
            const old = later.made
            later.made = null
            old.destroy()
            if (typeof popups !== "undefined")
                popups.tidy()
        }
    }
}
