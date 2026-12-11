pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons // qmllint disable import
import qs.Commons as Commons // qmllint disable import

// Alt + Tab, as on Windows 11: while Alt is held, a picture of each window,
// the one used before this one picked; Tab (Shift + Tab back), the arrows or
// the pointer pick another, and letting go of Alt goes to it. A quick
// Alt + Tab goes straight back to the window used before, without showing
// anything. Escape, or a click beside the pictures, leaves things as they
// were.
//
// The windows are those on the workspaces on screen, and those minimized from
// them, in the order they were last used. hypr/windows-like.lua sends what the
// keys do, as custom events windows-like-switch:open | open-back | next |
// prev | pick, on a Windows workspace (Omarchy's looks keep cycling focus).
Item {
    id: sw

    // WindowsLike.qml: iconFor, toplevelFor, run, raiseLua, withAlpha.
    required property var host

    property bool pending: false       // asked, the windows not read yet
    property bool open: false          // read, and Alt still held
    property bool shown: false         // the pictures are on screen
    property int steps: 0              // Tabs pressed before the windows were read
    property bool pickWhenRead: false  // Alt let go before they were
    property var windows: []
    property int index: 0
    property string monitorName: ""

    function handle(cmd) {
        if (cmd === "open" || cmd === "open-back" || cmd === "next" || cmd === "prev") {
            var d = cmd === "open" || cmd === "next" ? 1 : -1;
            if (sw.open) {
                sw.step(d);
            } else if (sw.pending) {
                sw.steps += d;
            } else {
                sw.pending = true;
                sw.steps = d;
                sw.pickWhenRead = false;
                reader.running = true;
            }
        } else if (cmd === "pick") {
            if (sw.open)
                sw.pick();
            else if (sw.pending)
                sw.pickWhenRead = true;
        }
    }

    function step(d) {
        if (sw.windows.length > 0)
            sw.index = (sw.index + d + sw.windows.length) % sw.windows.length;
    }

    function reset() {
        sw.pending = false;
        sw.open = false;
        sw.shown = false;
        sw.pickWhenRead = false;
        showTimer.stop();
    }

    function cancel() {
        sw.reset();
    }

    function pick() {
        var w = sw.windows[sw.index];
        sw.reset();
        if (!w)
            return;
        var sel = "address:" + w.address;
        var lua = [];
        // A minimized one comes back to the workspace it was minimized from.
        if (w.minimizedFrom > 0)
            lua.push("hl.dispatch(hl.dsp.window.move({ workspace = '" + w.minimizedFrom + "', follow = false, window = '" + sel + "' }))");
        lua.push(sw.host.raiseLua(sel));
        // Once the pictures have gone: the keyboard they held goes back to the
        // window it came from, which would undo the focus asked for before.
        pickTimer.lua = lua;
        pickTimer.restart();
    }

    Timer {
        id: pickTimer
        property var lua: []
        interval: 80
        onTriggered: sw.host.run(pickTimer.lua)
    }

    // The windows to offer, from hyprctl, most recently used first.
    function offered(clients, monitors) {
        var visible = [];
        for (var i = 0; i < monitors.length; i++)
            if (monitors[i].activeWorkspace)
                visible.push(Number(monitors[i].activeWorkspace.id));
        var out = [];
        for (var j = 0; j < clients.length; j++) {
            var c = clients[j];
            if (!c || c.mapped === false || c.hidden === true || !c.workspace)
                continue;
            var ws = Number(c.workspace.id);
            var from = 0;
            if (String(c.workspace.name) === "special:minimized") {
                var tags = c.tags || [];
                for (var t = 0; t < tags.length; t++) {
                    var m = /^omarchy-minimized-from-(\d+)\*?$/.exec(String(tags[t]));
                    if (m)
                        from = Number(m[1]);
                }
                if (visible.indexOf(from) < 0)
                    continue;
            } else if (visible.indexOf(ws) < 0) {
                continue;
            }
            out.push({
                address: String(c.address),
                title: String(c.title || c.class || ""),
                client: c,
                minimizedFrom: from,
                ratio: c.size && c.size[1] > 0 ? c.size[0] / c.size[1] : 1.6,
                order: Number(c.focusHistoryID)
            });
        }
        out.sort(function(a, b) {
            return (a.order < 0 ? 1e9 : a.order) - (b.order < 0 ? 1e9 : b.order);
        });
        return out;
    }

    Process {
        id: reader
        command: ["sh", "-c", "hyprctl -j clients; printf '\\n@@OWL@@\\n'; hyprctl -j monitors"]
        stdout: StdioCollector {
            onStreamFinished: {
                var parts = String(text).split("\n@@OWL@@\n").map(function(p) {
                    try {
                        return JSON.parse(p);
                    } catch (e) {
                        return null;
                    }
                });
                if (!sw.pending)
                    return;
                var monitors = parts[1] || [];
                var list = sw.offered(parts[0] || [], monitors);
                sw.pending = false;
                if (list.length === 0) {
                    sw.reset();
                    return;
                }
                for (var i = 0; i < monitors.length; i++)
                    if (monitors[i].focused)
                        sw.monitorName = String(monitors[i].name);
                sw.windows = list;
                sw.index = ((sw.steps % list.length) + list.length) % list.length;
                if (sw.pickWhenRead) {
                    sw.open = true;
                    sw.pick();
                    return;
                }
                sw.open = true;
                showTimer.restart();
            }
        }
    }

    // Shown only once Alt has been held a moment: a quick Alt + Tab switches
    // without anything coming up.
    Timer {
        id: showTimer
        interval: 110
        onTriggered: if (sw.open) sw.shown = true
    }

    Loader {
        active: sw.shown
        sourceComponent: PanelWindow { // qmllint disable uncreatable-type
            id: surface
            screen: {
                var screens = Quickshell.screens;
                for (var i = 0; i < screens.length; i++)
                    if (screens[i].name === sw.monitorName)
                        return screens[i];
                return screens.length > 0 ? screens[0] : null;
            }
            anchors {
                top: true
                right: true
                bottom: true
                left: true
            }
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "windows-like-switcher"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            // Beside the pictures: leave things as they were.
            MouseArea {
                anchors.fill: parent
                onClicked: sw.cancel()
            }

            Item {
                anchors.fill: parent
                focus: true
                Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Escape) {
                        sw.cancel();
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        sw.pick();
                    } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Right || event.key === Qt.Key_Down) {
                        sw.step(1);
                    } else if (event.key === Qt.Key_Backtab || event.key === Qt.Key_Left || event.key === Qt.Key_Up) {
                        sw.step(-1);
                    } else {
                        return;
                    }
                    event.accepted = true;
                }
                Keys.onReleased: function(event) {
                    if (event.key === Qt.Key_Alt && sw.open) {
                        sw.pick();
                        event.accepted = true;
                    }
                }
            }

            Rectangle {
                id: panel
                readonly property int pad: 14
                readonly property int thumbHeight: sw.windows.length > 12 ? 100 : (sw.windows.length > 6 ? 130 : 160)
                // All the cards in one row, as wide as they come.
                readonly property real rowWidth: {
                    var sum = 0;
                    for (var i = 0; i < sw.windows.length; i++)
                        sum += panel.thumbWidthFor(sw.windows[i].ratio) + 16 + (i > 0 ? flow.spacing : 0);
                    return sum;
                }
                function thumbWidthFor(ratio) {
                    return Math.round(Math.max(110, Math.min(300, panel.thumbHeight * ratio)));
                }
                anchors.centerIn: parent
                width: Math.min(surface.width * 0.9, rowWidth + 2 * pad)
                height: flow.height + 2 * pad
                radius: Math.max(Style.cornerRadius, 8)
                color: sw.host.withAlpha(Commons.Color.popups.background, 0.94)
                border.width: 1
                border.color: sw.host.withAlpha(Commons.Color.popups.text, 0.12)

                MouseArea {
                    anchors.fill: parent // the panel itself doesn't cancel
                }

                Flow {
                    id: flow
                    x: panel.pad
                    y: panel.pad
                    width: panel.width - 2 * panel.pad
                    spacing: 8

                    Repeater {
                        id: cards
                        model: sw.windows
                        delegate: Rectangle {
                            id: card
                            required property var modelData
                            required property int index
                            readonly property bool current: sw.index === card.index
                            readonly property int thumbWidth: panel.thumbWidthFor(card.modelData.ratio)
                            width: thumbWidth + 16
                            height: panel.thumbHeight + 44
                            radius: Math.max(Style.cornerRadius, 6)
                            color: card.current ? sw.host.withAlpha(Commons.Color.popups.text, 0.10)
                                : (cardMouse.containsMouse ? sw.host.withAlpha(Commons.Color.popups.text, 0.05) : "transparent")
                            border.width: card.current ? 2 : 0
                            border.color: Commons.Color.accent

                            Row {
                                id: titleRow
                                x: 8
                                y: 8
                                width: card.thumbWidth
                                spacing: 6
                                Image {
                                    width: 16
                                    height: 16
                                    sourceSize: Qt.size(32, 32)
                                    source: sw.host.iconFor(card.modelData.client)
                                }
                                Text {
                                    width: card.thumbWidth - 22
                                    text: card.modelData.title
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    color: Commons.Color.popups.text
                                    font.family: Style.font.menuFamily
                                    font.pixelSize: Style.font.body
                                }
                            }

                            Item {
                                x: 8
                                y: 32
                                width: card.thumbWidth
                                height: panel.thumbHeight
                                ScreencopyView {
                                    id: capture
                                    anchors.fill: parent
                                    readonly property var toplevel: { Hyprland.toplevels.values; return sw.host.toplevelFor(card.modelData.address) }
                                    captureSource: card.modelData.minimizedFrom === 0 && toplevel && toplevel.wayland ? toplevel.wayland : null
                                    live: false
                                    paintCursor: false
                                    Component.onCompleted: if (captureSource) captureFrame()
                                }
                                // Nothing to show (minimized, or not drawn yet): its icon.
                                Image {
                                    anchors.centerIn: parent
                                    visible: !capture.hasContent
                                    width: 48
                                    height: 48
                                    sourceSize: Qt.size(96, 96)
                                    source: sw.host.iconFor(card.modelData.client)
                                }
                            }

                            MouseArea {
                                id: cardMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: {
                                    sw.index = card.index;
                                    sw.pick();
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
