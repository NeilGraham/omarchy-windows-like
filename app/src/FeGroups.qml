import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import "FeIcons.js" as FeIcons

// A folder grouped (Group by), in any view: a heading over each group, its
// files under it as the view draws them. Where everything goes is reckoned by
// folder.layout (GroupLayout), and only what is on screen is made. It answers
// what FeFolderView asks of its ListView and GridView, by the folder's rows.
Flickable {
    id: view
    // The view it is in, and what a file is drawn with there.
    property Item owner: null
    property Component delegate: null
    property int columns: 1
    property real cellWidth: 100
    property real cellHeight: 32
    readonly property real headingHeight: 36
    readonly property var layout: folder.layout
    // The heading the keys are on, by its group's id; and under the pointer.
    property string current: ""
    property int hovered: -1

    contentHeight: layout.height + 8
    interactive: false
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
    ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }

    readonly property var shape: [columns, cellWidth, cellHeight, headingHeight]
    onShapeChanged: layout.arrange(columns, cellWidth, cellHeight, headingHeight)
    Component.onCompleted: { layout.arrange(columns, cellWidth, cellHeight, headingHeight); look() }
    onContentYChanged: look()
    onHeightChanged: { look(); keepIn() }
    onContentHeightChanged: keepIn()
    onVisibleChanged: look()
    function look() { layout.look(contentY, visible ? height : 0) }
    function keepIn() { contentY = Math.max(0, Math.min(contentY, contentHeight - height)) }

    // ---------- As a ListView has them ----------

    function indexAt(x, y) { return layout.rowAt(x, y) }
    function forceLayout() {}
    function itemAtIndex(row) {
        const place = layout.placeOf(row)
        return place >= 0 ? places.itemAt(place) : null
    }
    function positionViewAtIndex(row, mode) {
        // One in a folded group is only shown by unfolding it.
        if (layout.folded(row))
            layout.fold(layout.groupOf(row), false)
        show(layout.itemRect(row))
    }
    function show(r) {
        if (r.height === 0)
            return
        // With its heading, when it is the first under it.
        const above = layout.headingAt(r.y - 1) >= 0 ? headingHeight : 0
        if (r.y - above < contentY)
            contentY = Math.max(0, r.y - above)
        else if (r.y + r.height > contentY + height)
            contentY = Math.max(0, Math.min(r.y + r.height - height, contentHeight - height))
    }
    function showHeading(group) { show(layout.headingRect(group)) }

    // ---------- What is on screen ----------

    Repeater {
        id: places
        model: view.layout
        delegate: view.delegate
        onItemAdded: (index, item) => view.put(index, item)
    }
    function put(place, item) {
        const row = layout.rowAtPlace(place)
        item.visible = row >= 0
        if (row < 0)
            return
        const r = layout.itemRect(row)
        item.x = r.x
        item.y = r.y
    }
    Connections {
        target: view.layout
        function onPlaced() {
            for (let i = 0; i < places.count; ++i) {
                const item = places.itemAt(i)
                if (item)
                    view.put(i, item)
            }
        }
    }

    // Read once for all the headings: it is made anew each time it is asked for.
    readonly property var groups: layout.groups
    Repeater {
        model: view.layout.groupCount
        delegate: Item {
            id: heading
            required property int index
            readonly property var group: view.groups[index] || ({ id: "", label: "", count: 0, folded: false, y: 0 })
            readonly property bool focused: view.current !== "" && view.current === group.id && view.owner.keysHere
            // Those far off aren't drawn.
            visible: y + height > view.contentY && y < view.contentY + view.height
            y: group.y
            width: Math.max(view.width, view.contentWidth)
            height: view.headingHeight
            Accessible.role: Accessible.Heading
            Accessible.name: label.text
            Rectangle {
                anchors.fill: parent
                anchors.topMargin: 3
                anchors.bottomMargin: 3
                radius: Math.min(4, theme.radius)
                color: view.hovered === heading.index ? Qt.rgba(label.color.r, label.color.g, label.color.b, 0.06) : "transparent"
                border.width: heading.focused ? 1 : 0
                border.color: theme.accent
            }
            Icon {
                x: 8
                anchors.verticalCenter: parent.verticalCenter
                path: heading.group.folded ? FeIcons.chevronRight : FeIcons.chevronDown
                size: 13
                color: label.color
                mirrorable: true
            }
            Label {
                id: label
                x: 28
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("%1 (%2)").arg(heading.group.label).arg(heading.group.count)
                color: theme.foreground
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }
            Rectangle {
                x: label.x + label.width + 12
                width: Math.max(0, view.width - x - 8)
                height: 1
                anchors.verticalCenter: parent.verticalCenter
                color: Qt.rgba(label.color.r, label.color.g, label.color.b, 0.12)
            }
        }
    }
}
