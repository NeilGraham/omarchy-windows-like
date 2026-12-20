import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "ConnectIcons.js" as ConnectIcons

// Bluetooth & devices > Keyboard: how soon and how fast a held key repeats,
// Num Lock at sign-in (Hyprland's settings, through hyprInput), and what the
// top row of keys sends (omarchy device keyboard toprow, which needs the
// password, so it runs in a terminal). Layouts are under Time & language.
SettingsPage {
    id: page
    pageId: "devices/keyboard"
    parentId: "devices"
    title: qsTr("Keyboard")
    description: qsTr("Repeat delay and rate, Num Lock, the top row of keys")
    keywords: "keyboard repeat delay rate numlock function keys fn media keys top row"

    readonly property var values: hyprInput.values
    readonly property bool ready: hyprInput.ready
    // mediakeys, fnkeys, unset, or unsupported (the keyboard keeps it itself).
    property string toprow: ""
    property bool toprowBusy: false

    function refresh() {
        hyprInput.refresh()
        sys.run(["omarchy", "device", "keyboard", "toprow"], (code, out) => page.toprow = code === 0 ? out.trim() : "unsupported")
    }
    onShownChanged: if (shown) refresh()

    function setToprow(value) {
        toprowBusy = true
        sys.terminal(["omarchy", "device", "keyboard", "toprow", value], () => {
            toprowBusy = false
            refresh()
        })
    }

    InfoBar {
        visible: !page.ready
        severity: "warning"
        text: qsTr("Hyprland isn't answering, so these settings can't be read or changed right now.")
    }
    InfoBar {
        visible: hyprInput.error !== ""
        severity: "error"
        text: hyprInput.error
    }

    SectionHeader { text: qsTr("Character repeat") }
    SliderCard {
        iconPath: ConnectIcons.repeat
        title: qsTr("Repeat delay")
        description: qsTr("How long a key is held before it starts repeating")
        keywords: "repeat delay key hold"
        enabled: page.ready
        from: 150
        to: 1000
        stepSize: 25
        sliderWidth: 240
        value: page.values.repeat_delay || 250
        format: v => qsTr("%1 ms").arg(Math.round(v))
        onCommitted: v => hyprInput.set("repeat_delay", v)
    }
    SliderCard {
        iconPath: ConnectIcons.repeat
        title: qsTr("Repeat rate")
        description: qsTr("How fast a held key repeats")
        keywords: "repeat rate speed key hold"
        enabled: page.ready
        from: 5
        to: 80
        stepSize: 1
        sliderWidth: 240
        value: page.values.repeat_rate || 40
        format: v => qsTr("%1 a second").arg(Math.round(v))
        onCommitted: v => hyprInput.set("repeat_rate", v)
    }
    SettingsCard {
        title: qsTr("Try it")
        description: qsTr("Hold a key down in the box")
        searchable: false
        TextField {
            Layout.preferredWidth: 300
            placeholderText: qsTr("Click here and hold down a key")
        }
    }

    SectionHeader { text: qsTr("Keys") }
    SwitchCard {
        iconPath: ConnectIcons.keyboard
        iconDuo: ConnectIcons.keyboardDuo
        title: qsTr("Num Lock on at sign-in")
        keywords: "numlock num lock number pad"
        enabled: page.ready
        isOn: page.values.numlock_by_default === true
        onSwitched: value => hyprInput.set("numlock_by_default", value)
    }
    ChoiceCard {
        visible: page.toprow !== "unsupported"
        iconPath: ConnectIcons.keyboard
        title: qsTr("Top row of keys")
        description: qsTr("What F1 to F12 do without Fn. Asks for your password, and some keyboards take it from the next start.")
        keywords: "function keys fn lock media keys f1 f12 top row"
        comboWidth: 220
        busy: page.toprowBusy
        options: [{ value: "mediakeys", label: qsTr("Media keys") }, { value: "fnkeys", label: qsTr("F1 to F12") }]
        value: page.toprow
        onActivated: v => page.setToprow(v)
    }
    SettingsCard {
        visible: page.toprow === "unsupported"
        iconPath: ConnectIcons.keyboard
        title: qsTr("Top row of keys")
        description: qsTr("This keyboard keeps its Fn lock itself: press Fn + Esc to switch between media keys and F1 to F12.")
        searchable: false
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        iconPath: ConnectIcons.typing
        title: qsTr("Keyboard layouts and input methods")
        description: qsTr("Time & language > Typing")
        keywords: "layout language input method"
        onClicked: page.navigate("time/typing")
    }
}
