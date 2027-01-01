import QtQuick

// How a view moves with the wheel and the touchpad. A notch of the wheel is
// gone to quickly but evenly, and the next ones add to it; under the fingers
// of a touchpad the view goes where they go, and runs on when they let go.
// It moves once for each frame that is drawn, however many events there are:
// a fast wheel or touchpad sends many more, and the rows of each would be made.
//
// Anything else that moves the view (the keys, its scroll bar) ends it.
Item {
    id: scroll
    required property Flickable view
    readonly property alias moving: frames.running
    signal settled()

    property bool across: false
    // "notch", "hand" or "run"
    property string how: ""
    property real goal: 0
    property real at: 0      // where it is, finer than a pixel
    property real put: 0     // where it was left
    property real speed: 0   // pixels a second, running on
    property var moves: []   // of the fingers, lately: { time, by }

    function here() { return across ? view.contentX - view.originX : view.contentY - view.originY }
    function most() { return Math.max(0, across ? view.contentWidth - view.width : view.contentHeight - view.height) }
    function held(x) { return Math.max(0, Math.min(most(), x)) }
    function place(x) {
        at = held(x)
        const ratio = view.Screen.devicePixelRatio || 1
        put = Math.round(at * ratio) / ratio
        if (across)
            view.contentX = view.originX + put
        else
            view.contentY = view.originY + put
    }

    // A wheel spun quickly goes further with each notch, up to three times as
    // far: a folder of thousands is got through, and one notch stays exact.
    property real lastNotch: 0
    property real gain: 1
    property int streak: 0
    function spun(by) {
        const now = Date.now()
        streak = now - lastNotch < 90 && by * (goal - at || by) > 0 ? streak + 1 : 0
        lastNotch = now
        gain = Math.min(3, 1 + 0.25 * Math.max(0, streak - 2))
        return by * gain
    }

    // by: how far, down or right being more. hand: a touchpad's fingers.
    function push(by, sideways, hand) {
        if (!hand)
            by = spun(by)
        const other = !moving || across !== sideways || Math.abs(here() - put) > 1
        across = sideways
        if (other || how === "run")
            at = put = here()
        // The other way: at once, not after what was still to go.
        const from = other || how !== (hand ? "hand" : "notch") || (goal - at) * by < 0 ? at : goal
        how = hand ? "hand" : "notch"
        goal = held(from + by)
        if (hand) {
            const now = Date.now()
            moves = moves.filter(m => now - m.time < 90).concat([{ time: now, by: by }])
        }
        frames.start()
    }
    // The fingers left the touchpad.
    function letGo() {
        const now = Date.now(), last = moves.filter(m => now - m.time < 90)
        moves = []
        if (how !== "hand" || last.length < 3 || now - last[last.length - 1].time > 50)
            return
        const time = Math.max(16, now - last[0].time)
        speed = Math.max(-9000, Math.min(9000, last.slice(1).reduce((sum, m) => sum + m.by, 0) / time * 1000))
        if (Math.abs(speed) < 120)
            return
        if (moving)
            place(goal)
        else
            at = put = here()
        how = "run"
        frames.start()
    }
    function stop() {
        if (!moving)
            return
        frames.stop()
        settled()
    }

    FrameAnimation {
        id: frames
        onTriggered: {
            if (Math.abs(scroll.here() - scroll.put) > 1) {
                scroll.stop()
                return
            }
            const time = Math.max(0.004, Math.min(0.05, frameTime))
            if (scroll.how === "hand") {
                scroll.place(scroll.goal)
                scroll.stop()
            } else if (scroll.how === "notch") {
                const next = scroll.at + (scroll.goal - scroll.at) * (1 - Math.exp(-time / 0.045))
                const there = Math.abs(scroll.goal - next) < 0.5
                scroll.place(there ? scroll.goal : next)
                if (there)
                    scroll.stop()
            } else {
                const before = scroll.at
                scroll.place(before + scroll.speed * time)
                scroll.speed *= Math.exp(-time / 0.325)
                if (Math.abs(scroll.speed) < 25 || scroll.at === before)
                    scroll.stop()
            }
        }
    }
}
