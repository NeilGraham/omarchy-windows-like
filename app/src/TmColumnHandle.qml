import QtQuick

// The line at the end of a column's heading: drag it to make the column wider
// or narrower, double-click it for the width it began with. As on Windows.
MouseArea {
    id: handle
    property var columns  // a TmColumns
    property var column
    // The width it has now (a column that shares the room has none of its own).
    property var startWidthOf: () => columns.widthOf(column)
    property real startX: 0
    property real startWidth: 0
    readonly property bool mirrored: Qt.application.layoutDirection === Qt.RightToLeft

    anchors.top: parent.top
    anchors.bottom: parent.bottom
    anchors.right: parent.right
    width: 9
    z: 2
    hoverEnabled: true
    preventStealing: true
    cursorShape: Qt.SplitHCursor
    onPressed: mouse => {
        startX = mapToGlobal(mouse.x, 0).x
        startWidth = startWidthOf()
    }
    onPositionChanged: mouse => {
        if (!pressed)
            return
        const moved = mapToGlobal(mouse.x, 0).x - startX
        columns.resize(column.key, startWidth + (mirrored ? -moved : moved))
    }
    onDoubleClicked: columns.resetWidth(column.key)

    Rectangle {
        anchors.right: parent.right
        width: handle.containsMouse || handle.pressed ? 2 : 0
        height: parent.height
        color: theme.accent
    }
}
