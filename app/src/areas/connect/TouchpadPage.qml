import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "ConnectIcons.js" as ConnectIcons

// Bluetooth & devices > Touchpad, as on Windows 11: the touchpad on or off
// (omarchy device touchpad, which Omarchy keeps across restarts), taps,
// scrolling and the gestures Omarchy sets up. Taps and scrolling are
// Hyprland's touchpad settings (hyprInput, kept in ~/.config/hypr/input.lua).
SettingsPage {
    id: page
    pageId: "devices/touchpad"
    parentId: "devices"
    title: qsTr("Touchpad")
    description: qsTr("Taps, gestures, scrolling")
    keywords: "touchpad trackpad tap click right click two finger natural scroll gestures typing palm"

    readonly property var values: hyprInput.values
    readonly property bool ready: hyprInput.ready
    property string device: ""
    property bool checked: false
    property bool off: false
    property bool busy: false
    property bool gesturesOff: false
    readonly property string offFile: sys.home + "/.local/state/omarchy/toggles/hypr/touchpad-disabled-name"

    function refresh() {
        hyprInput.refresh()
        page.off = sys.exists(offFile)
        sys.run(["omarchy", "hw", "touchpad"], (code, out) => {
            page.device = code === 0 ? out.trim() : ""
            page.checked = true
        })
        // omarchy_default_gestures = false in hyprland.lua turns Omarchy's gestures off.
        const lua = sys.readFile(sys.home + "/.config/hypr/hyprland.lua")
        page.gesturesOff = /^\s*omarchy_default_gestures\s*=\s*false/m.test(lua)
    }
    onShownChanged: if (shown) refresh()

    function setOn(on) {
        busy = true
        sys.run(["omarchy", "device", "touchpad", on ? "on" : "off"], () => {
            busy = false
            page.off = sys.exists(offFile)
        })
    }

    InfoBar {
        visible: page.checked && page.device === ""
        text: qsTr("No touchpad was found on this PC. These settings apply to any touchpad connected later.")
    }
    InfoBar {
        visible: hyprInput.error !== ""
        severity: "error"
        text: hyprInput.error
    }

    SwitchCard {
        iconPath: ConnectIcons.touchpad
        iconDuo: ConnectIcons.touchpadDuo
        title: qsTr("Touchpad")
        description: page.device !== "" ? page.device : ""
        searchDescription: qsTr("Turn the touchpad on or off")
        keywords: "touchpad on off disable enable"
        enabled: page.device !== ""
        isOn: !page.off
        busy: page.busy
        onSwitched: value => page.setOn(value)
    }
    SliderCard {
        iconPath: ConnectIcons.pointer
        iconDuo: ConnectIcons.pointerDuo
        title: qsTr("Cursor speed")
        description: qsTr("The mouse's pointer speed too")
        keywords: "cursor pointer speed sensitivity"
        enabled: page.ready
        from: 0
        to: 20
        stepSize: 1
        value: Math.round(((page.values.sensitivity || 0) + 1) * 10)
        onCommitted: v => hyprInput.set("sensitivity", (v - 10) / 10)
    }

    SectionHeader { text: qsTr("Taps") }
    SwitchCard {
        iconPath: ConnectIcons.tap
        title: qsTr("Tap with a single finger to single-click")
        keywords: "tap to click touch"
        enabled: page.ready
        isOn: page.values["touchpad.tap_to_click"] !== false
        onSwitched: value => hyprInput.set("touchpad.tap_to_click", value)
    }
    SwitchCard {
        iconPath: ConnectIcons.tap
        title: qsTr("Tap twice and drag to select")
        description: qsTr("Off, a tap only ever clicks")
        keywords: "tap drag select double tap"
        enabled: page.ready
        isOn: page.values["touchpad.tap_and_drag"] !== false
        onSwitched: value => hyprInput.set("touchpad.tap_and_drag", value)
    }
    ChoiceCard {
        iconPath: ConnectIcons.touchpad
        title: qsTr("Right-click")
        keywords: "right click secondary two finger corner clickfinger"
        enabled: page.ready
        comboWidth: 260
        options: [{ value: true, label: qsTr("Press with two fingers") },
                  { value: false, label: qsTr("Press the lower-right corner") }]
        value: page.values["touchpad.clickfinger_behavior"] === true
        onActivated: v => hyprInput.set("touchpad.clickfinger_behavior", v)
    }
    SwitchCard {
        iconPath: ConnectIcons.keyboard
        title: qsTr("Turn the touchpad off while typing")
        description: qsTr("So a palm on it doesn't move the pointer")
        keywords: "disable while typing palm rejection"
        enabled: page.ready
        isOn: page.values["touchpad.disable_while_typing"] !== false
        onSwitched: value => hyprInput.set("touchpad.disable_while_typing", value)
    }

    SectionHeader { text: qsTr("Scroll") }
    ChoiceCard {
        iconPath: ConnectIcons.scroll
        title: qsTr("Scrolling direction")
        description: qsTr("Which way the page moves when two fingers move down")
        keywords: "scroll direction natural reverse invert two finger"
        enabled: page.ready
        comboWidth: 240
        options: [{ value: false, label: qsTr("Down motion scrolls down") }, { value: true, label: qsTr("Down motion scrolls up") }]
        value: page.values["touchpad.natural_scroll"] === true
        onActivated: v => hyprInput.set("touchpad.natural_scroll", v)
    }
    SliderCard {
        iconPath: ConnectIcons.scroll
        title: qsTr("Scroll speed")
        keywords: "scroll speed factor"
        enabled: page.ready
        from: 0.1
        to: 2
        stepSize: 0.05
        value: page.values["touchpad.scroll_factor"] || 1
        format: v => qsTr("%1×").arg(Number(v).toLocaleString(Qt.locale(), "f", 2))
        onCommitted: v => hyprInput.set("touchpad.scroll_factor", v)
    }

    SectionHeader { text: qsTr("Gestures") }
    ExpanderCard {
        iconPath: ConnectIcons.gesture
        title: qsTr("Three- and four-finger gestures")
        description: page.gesturesOff ? qsTr("Off: omarchy_default_gestures = false in hyprland.lua")
                                      : qsTr("Swipe between workspaces, open the menu, move windows")
        searchDescription: qsTr("Swipe between workspaces, open the menu, move windows")
        keywords: "gestures swipe three finger four finger workspace"
        expanded: true
        Repeater {
            model: [
                [qsTr("Three fingers left or right"), qsTr("The workspace beside this one")],
                [qsTr("Three fingers up"), qsTr("The AI console")],
                [qsTr("Three fingers down"), qsTr("The Omarchy menu")],
                [qsTr("Four fingers left or right"), qsTr("Take the window to the workspace beside")],
                [qsTr("Four fingers down"), qsTr("Full screen")]
            ]
            RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Layout.leftMargin: 38
                Label { text: parent.modelData[0]; Layout.preferredWidth: 260; opacity: page.gesturesOff ? 0.5 : 1 }
                Label { text: parent.modelData[1]; Layout.fillWidth: true; opacity: 0.65; elide: Text.ElideRight }
            }
        }
    }
}
