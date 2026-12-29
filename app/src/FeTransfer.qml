import QtQuick
import QtQuick.Window

// A copy, a move or a delete under way, as Windows 11 shows it: folded, what
// goes where and a bar; with More details, how fast it went along the way as a
// graph, the file it is at, the time and the items left.
//
// Drawn after Windows' own rather than in the theme: its measures, its light
// colors (a green bar) with a light theme and its dark ones (blue) with a dark
// one. The title bar is its own too, as Windows' has the clock and a greyed
// Maximize; hypr/windows-like.lua leaves out Omarchy's.
Window {
    id: win
    readonly property bool dark: theme.dark
    readonly property color paper: dark ? "#2c2c2c" : "#ffffff"
    readonly property color bar: dark ? "#1a2032" : "#ffffff"
    readonly property color ink: dark ? "#ffffff" : "#1a1a1a"
    readonly property color link: dark ? "#7fd6f2" : "#0066cc"
    readonly property color rule: dark ? "#4d4d4d" : "#ebebeb"
    readonly property color frame: dark ? "#505050" : transfer.details ? "#bcbcbc" : "#d1d1d1"
    readonly property color empty: dark ? "#2c2c2c" : transfer.details ? "#ffffff" : "#e6e6e6"
    readonly property color fill: transfer.paused ? (dark ? "#fce100" : "#dacb26") : dark ? "#60cdff" : "#06b025"
    readonly property color wash: Qt.tint(empty, Qt.alpha(fill, dark ? 0.32 : 0.3))
    readonly property color grid: dark ? "#2f3639" : "#e3eee5"
    readonly property var fonts: Qt.fontFamilies()
    readonly property string face: ["Segoe UI Variable Text", "Segoe UI", "Selawik", "Noto Sans"].find(f => fonts.indexOf(f) >= 0) || Qt.application.font.family

    readonly property string state: transfer.paused ? qsTr("Paused - %1% complete").arg(transfer.percent) : qsTr("%1% complete").arg(transfer.percent)
    // "…% complete" is how Hyprland's rules and the title bar's tabs know it.
    title: state
    color: paper
    flags: Qt.Window | Qt.FramelessWindowHint
    width: 448
    height: tall
    minimumWidth: 448
    maximumWidth: 448
    minimumHeight: tall
    maximumHeight: tall
    readonly property int tall: transfer.details ? 289 : 164
    onClosing: close => { close.accepted = false; transfer.cancelAll() }

    component Say: Text {
        color: win.ink
        font.family: win.face
        font.pixelSize: 12
        textFormat: Text.PlainText
        verticalAlignment: Text.AlignVCenter
    }
    // Two strokes across: Close, and Cancel.
    component Cross: Item {
        id: cross
        property real size: 10
        property real thick: 1
        anchors.centerIn: parent
        width: size
        height: size
        Repeater {
            model: [45, -45]
            Rectangle {
                required property real modelData
                anchors.centerIn: parent
                width: cross.size * 1.414
                height: cross.thick
                rotation: modelData
                color: win.ink
                antialiasing: true
            }
        }
    }
    component Press: Item {
        id: press
        property string says: ""
        property color lit: Qt.alpha(win.ink, 0.09)
        readonly property alias hovered: area.containsMouse
        signal clicked()
        Accessible.role: Accessible.Button
        Accessible.name: says
        Accessible.onPressAction: clicked()
        activeFocusOnTab: enabled
        Keys.onSpacePressed: clicked()
        Keys.onReturnPressed: clicked()
        Rectangle {
            anchors.fill: parent
            color: area.containsMouse && press.enabled ? press.lit : "transparent"
            border.width: press.activeFocus ? 1 : 0
            border.color: win.ink
        }
        MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; onClicked: press.clicked() }
    }

    // ---------- The title bar ----------

    Rectangle {
        width: parent.width
        height: 28
        color: win.bar
        MouseArea {
            anchors.fill: parent
            onPressed: win.startSystemMove()
        }
        // The clock.
        Rectangle {
            x: 6.5
            y: 6
            width: 16
            height: 16
            radius: 8
            antialiasing: true
            border.color: "#8c8c8c"
            gradient: Gradient {
                GradientStop { position: 0; color: "#ffffff" }
                GradientStop { position: 1; color: "#dcdcdc" }
            }
            Rectangle { x: 7.5; y: 3.5; width: 1; height: 5; color: "#5a5a5a" }
            Rectangle { x: 7.5; y: 7.5; width: 4; height: 1; color: "#5a5a5a" }
        }
        Say {
            x: 27
            width: 270
            height: parent.height
            text: win.title
            elide: Text.ElideRight
        }
        Press {
            x: 309
            width: 46
            height: parent.height
            says: qsTr("Minimize")
            onClicked: win.showMinimized()
            Rectangle { anchors.centerIn: parent; width: 10; height: 1; color: win.ink }
        }
        Item {
            x: 355
            width: 46
            height: parent.height
            Rectangle {
                anchors.centerIn: parent
                width: 10
                height: 10
                radius: 1
                color: "transparent"
                border.color: Qt.alpha(win.ink, 0.36)
            }
        }
        Press {
            x: 401
            width: 47
            height: parent.height
            says: qsTr("Close")
            lit: "#c42b1c"
            onClicked: transfer.cancelAll()
            Cross {}
        }
    }

    // ---------- What goes where ----------

    Text {
        id: heading
        x: 26
        y: 38
        width: 396
        height: 22
        color: win.ink
        font.family: win.face
        font.pixelSize: 12
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.RichText
        clip: true
        text: { transfer.percent; transfer.counting; return transfer.heading(String(win.link)) }
        onLinkActivated: link => transfer.openFolder(decodeURIComponent(link))
        HoverHandler { cursorShape: heading.hoveredLink !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor }
    }
    Say {
        x: 26
        y: 58
        height: 24
        font.pixelSize: 16
        text: transfer.counting ? qsTr("Calculating...") : win.state
    }
    Press {
        x: 355.5
        y: 63
        width: 19
        height: 18
        says: transfer.paused ? qsTr("Resume") : qsTr("Pause")
        onClicked: transfer.togglePause()
        // Framed in the light one.
        Rectangle { anchors.fill: parent; visible: !win.dark; color: "transparent"; border.color: "#b4b4b4" }
        Row {
            anchors.centerIn: parent
            visible: !transfer.paused
            spacing: win.dark ? 2 : 3
            Rectangle { width: win.dark ? 2.5 : 1.5; height: 8; color: win.ink }
            Rectangle { width: win.dark ? 2.5 : 1.5; height: 8; color: win.ink }
        }
        Canvas {
            anchors.centerIn: parent
            visible: transfer.paused
            width: 8
            height: 9
            property color ink: win.ink
            onInkChanged: requestPaint()
            onPaint: {
                const c = getContext("2d")
                c.reset()
                c.fillStyle = ink
                c.moveTo(0.5, 0)
                c.lineTo(8, 4.5)
                c.lineTo(0.5, 9)
                c.fill()
            }
        }
    }
    Press {
        x: 403.5
        y: 63
        width: 19
        height: 18
        says: qsTr("Cancel")
        onClicked: transfer.cancel()
        Cross { size: win.dark ? 8 : 7; thick: win.dark ? 1.2 : 1.8 }
    }

    // ---------- Folded: the bar ----------

    Rectangle {
        visible: !transfer.details
        x: 26
        y: 90
        width: 395
        height: 16
        color: win.empty
        border.color: win.frame
        Item {
            x: win.dark ? 1 : 0
            y: x
            width: Math.round((parent.width - 2 * x) * transfer.progress)
            height: parent.height - 2 * y
            clip: true
            Rectangle { anchors.fill: parent; color: win.fill }
            // The light that runs along it.
            Rectangle {
                id: shine
                width: 84
                height: parent.height
                visible: !transfer.paused
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Qt.alpha(shine.tone, 0) }
                    GradientStop { position: 0.5; color: shine.tone }
                    GradientStop { position: 1; color: Qt.alpha(shine.tone, 0) }
                }
                readonly property color tone: win.dark ? "#b4e8ff" : "#71e276"
                NumberAnimation on x {
                    running: win.visible && !transfer.details && !transfer.paused
                    from: -84
                    to: 395
                    duration: 2200
                    loops: Animation.Infinite
                }
            }
        }
    }

    // ---------- More details: the graph ----------

    Item {
        visible: transfer.details
        x: 26
        y: 87
        width: 395
        height: 83
        Canvas {
            id: graph
            anchors.fill: parent
            property var points: transfer.graph
            property var tones: [win.fill, win.dark]
            onPointsChanged: requestPaint()
            onTonesChanged: requestPaint()
            onVisibleChanged: if (visible) requestPaint()
            onPaint: {
                const c = getContext("2d"), w = width - 2, h = height - 2
                const y = v => 1 + h - Math.max(0, Math.min(1, v)) * h
                c.reset()
                c.fillStyle = win.empty
                c.fillRect(0, 0, width, height)
                const done = Math.round(w * transfer.progress)
                c.fillStyle = win.wash
                c.fillRect(1, 1, done, h)
                // Ten across, and lines up to how fast it goes.
                const across = () => {
                    for (let i = 1; i < 10; ++i)
                        c.fillRect(1 + Math.round(w * i / 10), 1, 1, h)
                }
                c.fillStyle = win.grid
                across()
                const level = transfer.level * h
                for (let up = 7.3; up < level + 7.3 && up < h; up += 7.3)
                    c.fillRect(1, Math.round(1 + h - up), w, 1)
                c.fillStyle = win.wash
                c.globalAlpha = 0.8
                c.fillRect(1, 1, done, h)
                c.globalAlpha = 1
                if (points.length > 0) {
                    c.fillStyle = win.fill
                    c.beginPath()
                    c.moveTo(1, 1 + h)
                    c.lineTo(1, y(points[0].y))
                    for (const p of points)
                        c.lineTo(1 + p.x * w, y(p.y))
                    c.lineTo(1 + done, y(points[points.length - 1].y))
                    c.lineTo(1 + done, 1 + h)
                    c.fill()
                }
                c.strokeStyle = win.frame
                c.lineWidth = 1
                c.strokeRect(0.5, 0.5, width - 1, height - 1)
            }
        }
        // How fast it goes now.
        Rectangle {
            id: now
            x: 1
            width: parent.width - 2
            height: 1
            y: Math.round(parent.height - 1 - transfer.level * (parent.height - 2))
            visible: transfer.level > 0
            color: win.dark ? "#bdbdbd" : "#000000"
        }
        Say {
            anchors.right: parent.right
            anchors.rightMargin: 5
            y: Math.max(1, now.y - 18)
            height: 17
            text: transfer.speedText
        }
    }

    Repeater {
        model: [
            { label: qsTr("Name:"), value: transfer.name },
            { label: qsTr("Time remaining:"), value: transfer.timeText },
            { label: qsTr("Items remaining:"), value: transfer.itemsText }
        ]
        Row {
            required property var modelData
            required property int index
            visible: transfer.details
            x: 26
            y: 180 + 17 * index
            spacing: 4
            Say { id: label; height: 17; text: parent.modelData.label }
            Say { height: 17; width: 391 - label.width; text: parent.modelData.value; elide: Text.ElideMiddle }
        }
    }

    // ---------- More details, Fewer details ----------

    Rectangle { y: fold.y - 1; width: parent.width; height: 1; color: win.rule }
    Item {
        id: fold
        y: transfer.details ? 245 : 121
        width: parent.width
        height: parent.height - y
        Press {
            x: 26
            anchors.verticalCenter: parent.verticalCenter
            width: more.x + more.width + 10
            height: 26
            says: more.text
            onClicked: transfer.details = !transfer.details
            Canvas {
                x: 5
                anchors.verticalCenter: parent.verticalCenter
                width: 10
                height: 6
                property var look: [transfer.details, win.ink]
                onLookChanged: requestPaint()
                onPaint: {
                    const c = getContext("2d"), up = transfer.details
                    c.reset()
                    c.strokeStyle = win.ink
                    c.lineWidth = 1
                    c.moveTo(0.7, up ? 5.3 : 0.7)
                    c.lineTo(5, up ? 1 : 5)
                    c.lineTo(9.3, up ? 5.3 : 0.7)
                    c.stroke()
                }
            }
            Say { id: more; x: 24; height: parent.height; text: transfer.details ? qsTr("Fewer details") : qsTr("More details") }
        }
    }
}
