import QtQuick
import QtQuick.Controls

// Starts a drag of files out of a window (explorer.drag), with a picture of
// the one taken hold of and how many go with it. Never seen itself: it is
// drawn once, as the picture that goes along under the pointer.
Item {
    id: source
    // Not `visible: false`: what is in it wouldn't follow what it shows.
    opacity: 0
    enabled: false
    width: 74
    height: 74

    property var item: ({})
    property var paths: []
    property Item from: null
    // Always drawn as big, from the size it has in the window (its thumbnail
    // is there already, at that size).
    readonly property real shown: 48
    property real iconSize: 48

    // item: the one under the pointer (as FolderModel gives it); size: its
    // icon's, where it was drawn; holder: the MouseArea with the press.
    function start(what, list, size, holder) {
        if (explorer.drag.active || late.running || list.length === 0)
            return
        item = what
        paths = list
        from = holder
        iconSize = size >= 40 ? size : shown
        late.restart()
        const scale = Math.max(1, Screen.devicePixelRatio)
        card.grabToImage(result => source.go(result.image), Qt.size(Math.ceil(width * scale), Math.ceil(height * scale)))
    }
    function go(image) {
        if (!late.running)
            return
        late.stop()
        explorer.drag.begin(from, paths, image, width)
    }
    // No picture in time: the drag doesn't wait for it.
    Timer {
        id: late
        interval: 250
        onTriggered: explorer.drag.begin(source.from, source.paths)
    }

    Item {
        id: card
        anchors.fill: parent
        Item {
            x: 16
            y: 18
            scale: source.shown / source.iconSize
            transformOrigin: Item.TopLeft
            opacity: 0.85
            FeFileIcon {
                visible: source.paths.length > 1
                x: 7 / parent.scale
                y: -7 / parent.scale
                opacity: 0.45
                size: source.iconSize
                kind: source.item.kind || "other"
            }
            FeFileIcon {
                size: source.iconSize
                kind: source.item.kind || "other"
                path: source.item.path || ""
                isImage: source.item.isImage === true
                isLink: source.item.isLink === true
            }
        }
        Rectangle {
            visible: source.paths.length > 1
            x: 40 - width / 2
            y: 44 - height / 2
            width: Math.max(24, count.implicitWidth + 14)
            height: 24
            radius: Math.min(4, theme.radius)
            color: theme.accent
            border.width: 1
            border.color: theme.accentForeground
            Label {
                id: count
                anchors.centerIn: parent
                text: source.paths.length
                color: theme.accentForeground
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }
        }
    }
}
