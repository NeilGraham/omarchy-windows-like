pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons // qmllint disable import
import qs.Commons as Commons // qmllint disable import

// Super + Shift + S, as Windows 11's Snipping Tool: the screen dims and a
// small bar at its top offers a rectangle, a window or the full screen. The
// picture goes on the clipboard and into the screenshots folder, and the
// notification that says so opens it to draw on.
//
// The picking, the saving and the drawing are Omasnap's, Omarchy's own
// screenshot tool (on Print): this is only the bar before it. A click beside
// the bar begins with what is lit, as in Windows; the arrows and Enter, or R,
// W and F, do without the pointer; Escape, or the keys again, leave it.
// hypr/windows-like.lua sends windows-like-snip, on a Windows workspace.
Item {
    id: snip

    // WindowsLike.qml: withAlpha.
    required property var host

    property bool shown: false
    property int index: 0
    property string monitorName: ""
    readonly property var modes: [
        { id: "region", label: "Rectangle", key: Qt.Key_R, glyph: "region" },
        { id: "windows", label: "Window", key: Qt.Key_W, glyph: "window" },
        { id: "fullscreen", label: "Full screen", key: Qt.Key_F, glyph: "screen" }
    ]

    function toggle() {
        if (snip.shown) {
            snip.shown = false;
            return;
        }
        var monitor = Hyprland.focusedMonitor;
        snip.monitorName = monitor ? monitor.name : "";
        snip.index = 0;
        snip.shown = true;
    }

    // Without --notify, which has the notification's click only show the
    // picture; an Omarchy without Omasnap takes it its own way.
    readonly property string script: 'if command -v omasnap >/dev/null; then'
        + ' [ -n "${OMASNAP_SCREENSHOT_DIR:-}" ] || [ -z "${OMARCHY_SCREENSHOT_DIR:-}" ] || export OMASNAP_SCREENSHOT_DIR="$OMARCHY_SCREENSHOT_DIR";'
        + ' exec omasnap --copy --save "$1"; fi; exec omarchy-capture-screenshot "$1"'

    function take(i) {
        if (!snip.shown)
            return;
        snip.shown = false;
        later.mode = snip.modes[i].id;
        later.restart();
    }
    // Once the bar and the dimming are off the screen: not in the picture.
    Timer {
        id: later
        property string mode: ""
        interval: 200
        onTriggered: Quickshell.execDetached(["sh", "-c", snip.script, "snip", later.mode])
    }

    Loader {
        active: snip.shown
        sourceComponent: PanelWindow {
            id: surface
            screen: {
                var screens = Quickshell.screens;
                for (var i = 0; i < screens.length; i++)
                    if (screens[i].name === snip.monitorName)
                        return screens[i];
                return screens.length > 0 ? screens[0] : null;
            }
            anchors {
                top: true
                right: true
                bottom: true
                left: true
            }
            color: "#59000000"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "windows-like-snip"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.CrossCursor
                onPressed: function(mouse) {
                    if (mouse.button === Qt.RightButton)
                        snip.shown = false;
                }
                onClicked: function(mouse) {
                    if (mouse.button === Qt.LeftButton)
                        snip.take(snip.index);
                }
            }

            Item {
                anchors.fill: parent
                focus: true
                Keys.onPressed: function(event) {
                    var n = snip.modes.length;
                    if (event.key === Qt.Key_Escape) {
                        snip.shown = false;
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        snip.take(snip.index);
                    } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Right) {
                        snip.index = (snip.index + 1) % n;
                    } else if (event.key === Qt.Key_Backtab || event.key === Qt.Key_Left) {
                        snip.index = (snip.index + n - 1) % n;
                    } else {
                        for (var i = 0; i < n; i++)
                            if (event.key === snip.modes[i].key && event.modifiers === Qt.NoModifier)
                                snip.take(i);
                    }
                    event.accepted = true;
                }
            }

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 24
                width: buttons.width + 12
                height: 56
                radius: Math.max(Style.cornerRadius, 8)
                color: Commons.Color.popups.background
                border.width: 1
                border.color: snip.host.withAlpha(Commons.Color.popups.text, 0.18)

                MouseArea {
                    anchors.fill: parent // the bar itself begins nothing
                }

                Row {
                    id: buttons
                    x: 6
                    y: 6
                    spacing: 4
                    Repeater {
                        model: snip.modes
                        delegate: Rectangle {
                            id: button
                            required property var modelData
                            required property int index
                            readonly property bool lit: snip.index === button.index
                            readonly property color ink: Commons.Color.popups.text
                            width: face.width + 24
                            height: 44
                            radius: Math.max(Style.cornerRadius, 6)
                            color: button.lit ? snip.host.withAlpha(button.ink, 0.12) : "transparent"
                            border.width: button.lit ? 2 : 0
                            border.color: Commons.Color.accent
                            Accessible.role: Accessible.Button
                            Accessible.name: button.modelData.label

                            Row {
                                id: face
                                anchors.centerIn: parent
                                spacing: 8
                                // A corner-marked rectangle, a window with its title bar, a screen on its foot.
                                Item {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 20
                                    height: 16
                                    readonly property string glyph: button.modelData.glyph
                                    Rectangle {
                                        width: parent.width
                                        height: parent.glyph === "screen" ? 13 : 16
                                        radius: 2
                                        color: "transparent"
                                        border.width: 2
                                        border.color: Commons.Color.accent
                                    }
                                    Rectangle {
                                        visible: parent.glyph === "window"
                                        width: parent.width
                                        height: 5
                                        radius: 2
                                        color: Commons.Color.accent
                                    }
                                    Rectangle {
                                        visible: parent.glyph === "screen"
                                        x: 5
                                        y: 14
                                        width: 10
                                        height: 2
                                        color: Commons.Color.accent
                                    }
                                    Rectangle {
                                        visible: parent.glyph === "region"
                                        x: 6
                                        y: 7
                                        width: 8
                                        height: 2
                                        color: Commons.Color.accent
                                    }
                                    Rectangle {
                                        visible: parent.glyph === "region"
                                        x: 9
                                        y: 4
                                        width: 2
                                        height: 8
                                        color: Commons.Color.accent
                                    }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: button.modelData.label
                                    textFormat: Text.PlainText
                                    color: button.ink
                                    font.family: Style.font.menuFamily
                                    font.pixelSize: Style.font.body
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                onEntered: snip.index = button.index
                                onClicked: snip.take(button.index)
                            }
                        }
                    }
                }
            }
        }
    }
}
