import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "ConnectIcons.js" as ConnectIcons

// Bluetooth & devices > Mouse, as on Windows 11: the primary button, pointer
// speed and precision, and scrolling. These are Hyprland's input settings
// (hyprInput): applied at once, and kept in ~/.config/hypr/input.lua.
SettingsPage {
    id: page
    pageId: "devices/mouse"
    parentId: "devices"
    title: qsTr("Mouse")
    description: qsTr("Buttons, pointer speed, scrolling")
    keywords: "mouse pointer cursor speed sensitivity acceleration precision scroll wheel left handed primary button"

    readonly property var values: hyprInput.values
    readonly property bool ready: hyprInput.ready

    onShownChanged: if (shown) hyprInput.refresh()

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

    ChoiceCard {
        iconPath: ConnectIcons.mouse
        iconDuo: ConnectIcons.mouseDuo
        title: qsTr("Primary mouse button")
        keywords: "left handed right handed swap buttons primary"
        enabled: page.ready
        options: [{ value: false, label: qsTr("Left") }, { value: true, label: qsTr("Right") }]
        value: page.values.left_handed === true
        onActivated: v => hyprInput.set("left_handed", v)
    }
    SliderCard {
        iconPath: ConnectIcons.pointer
        iconDuo: ConnectIcons.pointerDuo
        title: qsTr("Mouse pointer speed")
        description: qsTr("The touchpad's pointer speed too")
        keywords: "pointer cursor speed sensitivity fast slow"
        enabled: page.ready
        from: 0
        to: 20
        stepSize: 1
        value: Math.round(((page.values.sensitivity || 0) + 1) * 10)
        onCommitted: v => hyprInput.set("sensitivity", (v - 10) / 10)
    }
    SwitchCard {
        iconPath: ConnectIcons.speed
        title: qsTr("Enhance pointer precision")
        description: qsTr("The pointer goes further the faster the mouse moves. Off, it moves exactly as far as the mouse does, which many gamers prefer.")
        keywords: "acceleration accel profile flat adaptive precision raw input gaming"
        enabled: page.ready
        isOn: page.values.accel_profile !== "flat"
        onSwitched: value => hyprInput.set("accel_profile", value ? "adaptive" : "flat")
    }

    SectionHeader { text: qsTr("Scrolling") }
    ChoiceCard {
        iconPath: ConnectIcons.scroll
        title: qsTr("Scrolling direction")
        description: qsTr("Which way the page moves when the wheel rolls down")
        keywords: "scroll direction natural reverse invert wheel"
        enabled: page.ready
        comboWidth: 240
        options: [{ value: false, label: qsTr("Down motion scrolls down") }, { value: true, label: qsTr("Down motion scrolls up") }]
        value: page.values.natural_scroll === true
        onActivated: v => hyprInput.set("natural_scroll", v)
    }
    SliderCard {
        iconPath: ConnectIcons.scroll
        title: qsTr("Scroll speed")
        description: qsTr("How far one turn of the wheel scrolls")
        keywords: "scroll speed lines wheel factor"
        enabled: page.ready
        from: 0.2
        to: 3
        stepSize: 0.1
        value: page.values.scroll_factor || 1
        format: v => qsTr("%1×").arg(Number(v).toLocaleString(Qt.locale(), "f", 1))
        onCommitted: v => hyprInput.set("scroll_factor", v)
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        iconPath: ConnectIcons.touchpad
        iconDuo: ConnectIcons.touchpadDuo
        title: qsTr("Touchpad")
        description: qsTr("Taps, gestures, scrolling")
        searchable: false
        onClicked: page.navigate("devices/touchpad")
    }
    Label {
        Layout.fillWidth: true
        Layout.topMargin: 12
        Layout.leftMargin: 4
        text: qsTr("Saved in %1, after Omarchy's own settings.").arg(hyprInput.configPath.replace(sys.home, "~"))
        opacity: 0.55
        font.pixelSize: 12
        wrapMode: Text.WordWrap
    }
}
