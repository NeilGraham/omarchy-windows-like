import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// A page of settings: whatever the page puts in it, scrolling when it
// doesn't fit. The window shows its title (with its parents' before it, on a
// sub-page) and finds its cards for search.
//
// Pages are made the first time they are opened and kept after. `shown` is
// true while the page is in front and the window is active: look again at
// what the page shows when it turns true (onShownChanged), so it is current
// whenever it's looked at; stop polling when it turns false.
ScrollView {
    id: page
    required property string pageId
    required property string title
    // A sub-page names the page it belongs to: "package" for Snapping.
    property string parentId: ""
    // For search: what else the page is found by.
    property string description: ""
    property string keywords: ""
    property bool shown: false
    default property alias content: column.data

    // Asks the window to show another page: an id, or "id/argument" for a
    // page with show(argument).
    signal navigate(string target)

    // Scrolls a card into view and points at it, for a search result.
    function reveal(item) {
        const flick = page.contentItem
        const y = item.mapToItem(column, 0, 0).y
        flick.contentY = Math.max(0, Math.min(y - 48, flick.contentHeight - flick.height))
        if (typeof item.flash === "function")
            item.flash()
    }

    contentWidth: availableWidth
    contentHeight: column.implicitHeight + 32
    clip: true

    ColumnLayout {
        id: column
        // Room for the scroll bar, and no wider than Windows lets cards get.
        width: Math.min(page.availableWidth - 16, 1000)
        spacing: 4
    }
}
