import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// A dialog in a window of its own, over every other window and in the middle
// of the one it belongs to (of the screen, for the desktop's), as Windows' are.
// Nothing is drawn over the app; its window just doesn't answer meanwhile.
// Every dialog in these apps is one of these.
//
// Hyprland centres it, and hypr/windows-like.lua leaves out its title bar: the
// title is drawn here. It is as big as its content, or as `wide` and `tall`.
Dialog {
    id: app
    property real wide: 0
    property real tall: 0
    readonly property real wantedWidth: Math.ceil(wide > 0 ? wide : implicitWidth)
    readonly property real wantedHeight: Math.ceil(tall > 0 ? tall : implicitHeight)

    popupType: Popup.Window
    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    dim: false
    focus: true
    width: wantedWidth
    height: wantedHeight

    // Its window can't be made another size, and follows the content's.
    function holdSize() {
        if (visible && typeof popups !== "undefined")
            popups.holdSize(contentItem, wantedWidth, wantedHeight)
    }
    onWantedWidthChanged: Qt.callLater(holdSize)
    onWantedHeightChanged: Qt.callLater(holdSize)

    background: Rectangle { color: theme.card }
    header: Label {
        text: app.title
        visible: text !== ""
        padding: 24
        bottomPadding: 0
        font.pixelSize: 18
        font.weight: Font.DemiBold
        wrapMode: Text.WordWrap
    }
}
