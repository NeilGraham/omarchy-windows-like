import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Accessibility > Magnifier: Hyprland zooms the whole screen around the
// pointer (cursor:zoom_factor, 1 = off), the zoom Omarchy's Super + Ctrl + Z
// steps up. It's set live with `hyprctl eval` and lasts until Hyprland
// reloads its config or you sign out, as Windows' Magnifier lasts until it's
// closed. The page looks again every couple of seconds while it's open,
// since the shortcut changes it too.
SettingsPage {
    id: page
    pageId: "accessibility/magnifier"
    parentId: "accessibility"
    title: qsTr("Magnifier")
    description: qsTr("Zoom in around the pointer")
    keywords: "magnifier zoom magnify enlarge"

    property real factor: 1
    property bool known: false
    property real level: 2
    property bool rigid: false

    readonly property bool on: factor > 1.001

    function refresh() {
        sys.runJson(["hyprctl", "-j", "getoption", "cursor:zoom_factor"], (ok, value) => {
            if (!ok)
                return
            page.factor = value.float
            page.known = true
            if (page.on)
                page.level = page.factor
        })
        sys.runJson(["hyprctl", "-j", "getoption", "cursor:zoom_rigid"], (ok, value) => { if (ok) page.rigid = !!value.bool })
    }
    onShownChanged: if (shown) refresh()
    Timer {
        interval: 2000
        repeat: true
        running: page.shown
        onTriggered: page.refresh()
    }

    function setCursor(key, value) {
        // Numbers and true/false only: nothing typed reaches the Lua.
        sys.run(["hyprctl", "eval", "hl.config({ cursor = { " + key + " = " + value + " } })"], () => page.refresh())
    }
    function setZoom(factor) {
        setCursor("zoom_factor", Number(factor).toFixed(2))
    }

    InfoBar {
        visible: !page.known
        text: qsTr("Hyprland didn't answer, so the magnifier can't be changed from here.")
    }

    SwitchCard {
        iconPath: PIcons.magnifier
        iconDuo: PIcons.magnifierDuo
        title: qsTr("Magnifier")
        description: qsTr("Zooms the screen in around the pointer. It stays on until you turn it off, Hyprland reloads its settings, or you sign out.")
        searchDescription: qsTr("Zoom the screen in around the pointer")
        keywords: "magnifier zoom on off"
        isOn: page.on
        enabled: page.known
        onSwitched: value => page.setZoom(value ? page.level : 1)
    }
    SliderCard {
        iconPath: PIcons.magnifier
        title: qsTr("Zoom level")
        description: page.on ? qsTr("How far the magnifier zooms in") : qsTr("How far the magnifier zooms in when it's on")
        searchDescription: qsTr("How far the magnifier zooms in")
        keywords: "zoom level factor magnification"
        from: 1.5
        to: 6
        stepSize: 0.5
        value: page.level
        format: v => qsTr("%1×").arg(Number(v).toLocaleString(Qt.locale(), "f", v % 1 === 0 ? 0 : 1))
        enabled: page.known
        onCommitted: v => {
            page.level = v
            if (page.on)
                page.setZoom(v)
        }
    }
    SwitchCard {
        iconPath: PIcons.follow
        title: qsTr("Keep the pointer in the middle")
        description: qsTr("The view moves with every move of the pointer. Off, it moves only when the pointer nears an edge.")
        keywords: "follow mouse pointer centered rigid"
        isOn: page.rigid
        enabled: page.known
        onSwitched: value => page.setCursor("zoom_rigid", value ? "true" : "false")
    }
    SettingsCard {
        iconPath: PIcons.keyboard
        title: qsTr("Keyboard shortcuts")
        description: qsTr("Super + Ctrl + Z zooms in one step more; Super + Ctrl + Alt + Z turns the magnifier off. These are Omarchy's, unless you changed them in bindings.lua.")
        searchDescription: qsTr("Zoom in and out with the keyboard")
        keywords: "shortcut keys hotkey zoom"
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        searchable: false
        iconPath: PIcons.textSize
        title: qsTr("Text size")
        description: qsTr("Make text bigger everywhere instead")
        onClicked: page.navigate("accessibility/textsize")
    }
    LinkCard {
        searchable: false
        iconPath: PIcons.pointer
        iconDuo: PIcons.pointerDuo
        title: qsTr("Mouse pointer")
        description: qsTr("A bigger pointer")
        onClicked: page.navigate("accessibility/pointer")
    }
}
