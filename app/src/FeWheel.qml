import QtQuick

// The wheel and the touchpad over a view that isn't a folder's (the sidebar,
// Home, This PC, Get Info), which then moves as a folder does (FeScroll).
//
// Not Qt's own way: that takes a notch of the wheel for the 15 pixels it also
// says on Wayland, and runs on for a second after, when a click only stops it
// and opens nothing. The view is "interactive: false" for that.
MouseArea {
    id: wheelArea
    required property Flickable view
    parent: view
    anchors.fill: parent
    z: 10
    acceptedButtons: Qt.NoButton
    onWheel: wheel => {
        if (wheel.phase === Qt.ScrollEnd) {
            scroller.letGo()
            return
        }
        const hand = wheel.phase !== Qt.NoScrollPhase && wheel.pixelDelta.y !== 0
        const delta = hand ? wheel.pixelDelta.y * 2.5 : wheel.angleDelta.y / 120 * 96
        if (delta !== 0)
            scroller.push(-delta, false, hand)
    }
    FeScroll { id: scroller; view: wheelArea.view }
}
