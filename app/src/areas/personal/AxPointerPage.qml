import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Accessibility > Mouse pointer: its size, and its style when there's more
// than one pointer theme. Omarchy sets the size for the session in
// Hyprland's environment (XCURSOR_SIZE and HYPRCURSOR_SIZE, 24); Settings
// keeps your size in a marked block of ~/.config/hypr/looknfeel.lua, which
// Hyprland reads after Omarchy's defaults, and changes it at once too:
// Hyprland's own pointer (hyprctl setcursor), GTK apps (gsettings) and apps
// started from now on (the session's environment).
SettingsPage {
    id: page
    pageId: "accessibility/pointer"
    parentId: "accessibility"
    title: qsTr("Mouse pointer")
    description: qsTr("Mouse pointer size and style")
    keywords: "cursor mouse pointer size bigger arrow style theme"

    readonly property int normal: 24
    property int size: normal
    property string chosenTheme: ""
    property bool saved: false
    property var themes: []
    // The theme the session draws now (gsettings, else the environment).
    property string liveTheme: ""
    property bool busy: false
    property string error: ""

    function refresh() {
        const p = personal.pointer()
        page.size = p.size
        page.chosenTheme = p.theme
        page.saved = p.saved
        page.themes = personal.cursorThemes()
        sizeSlider.value = p.size
        sys.run(["gsettings", "get", "org.gnome.desktop.interface", "cursor-theme"], (code, out) => {
            const name = code === 0 ? out.trim().replace(/^'|'$/g, "") : ""
            page.liveTheme = page.chosenTheme !== "" ? page.chosenTheme
                           : sys.env("XCURSOR_THEME") !== "" ? sys.env("XCURSOR_THEME")
                           : name !== "" ? name : "default"
        })
    }
    onShownChanged: if (shown) refresh()

    // Saves the size and theme, then shows them now.
    function apply(size, themeId) {
        page.error = ""
        if (!personal.savePointer(size, themeId)) {
            page.error = qsTr("Couldn't save the pointer in %1.").arg(personal.looknfeelPath())
            return
        }
        live(size, themeId)
    }
    function reset() {
        page.error = ""
        if (!personal.clearPointer()) {
            page.error = qsTr("Couldn't change %1.").arg(personal.looknfeelPath())
            return
        }
        sys.run(["gsettings", "reset", "org.gnome.desktop.interface", "cursor-theme"])
        sys.run(["systemctl", "--user", "unset-environment", "XCURSOR_THEME"])
        live(page.normal, "")
    }
    function live(size, themeId) {
        page.busy = true
        const drawn = themeId !== "" ? themeId : (page.liveTheme !== "" ? page.liveTheme : "default")
        const env = ["XCURSOR_SIZE=" + size, "HYPRCURSOR_SIZE=" + size]
        if (themeId !== "") {
            env.push("XCURSOR_THEME=" + themeId)
            sys.run(["gsettings", "set", "org.gnome.desktop.interface", "cursor-theme", themeId])
        }
        sys.run(["gsettings", "set", "org.gnome.desktop.interface", "cursor-size", String(size)])
        sys.run(["systemctl", "--user", "set-environment"].concat(env))
        sys.run(["hyprctl", "setcursor", drawn, String(size)], () => {
            page.busy = false
            page.refresh()
        })
    }

    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    SectionHeader { text: qsTr("Mouse pointer") }

    ChoiceCard {
        visible: page.themes.length > 1
        iconPath: PIcons.colors
        iconDuo: PIcons.colorsDuo
        title: qsTr("Mouse pointer style")
        description: qsTr("The pointer themes installed on this computer")
        keywords: "cursor theme style pointer"
        comboWidth: 220
        options: [{ value: "", label: qsTr("Omarchy's (%1)").arg(page.liveTheme === "default" ? "Adwaita" : page.liveTheme) }]
                 .concat(page.themes.map(t => ({ value: t.id, label: t.name })))
        value: page.chosenTheme
        busy: page.busy
        onActivated: v => page.apply(page.size, v)
    }
    SettingsCard {
        visible: page.themes.length <= 1
        // The choice above is the one search finds.
        searchable: false
        iconPath: PIcons.colors
        iconDuo: PIcons.colorsDuo
        title: qsTr("Mouse pointer style")
        description: qsTr("Only one pointer theme is installed. Others come as packages (Breeze's is breeze, Bibata's is in the AUR), and show here once installed.")
        searchDescription: qsTr("The pointer themes installed on this computer")
        keywords: "cursor theme style pointer"
        Label {
            text: page.themes.length === 1 ? page.themes[0].name : "Adwaita"
            opacity: 0.8
        }
    }

    SettingsCard {
        iconPath: PIcons.pointer
        iconDuo: PIcons.pointerDuo
        title: qsTr("Size")
        description: page.saved ? qsTr("%1 px. Saved for when you next sign in, too.").arg(sizeSlider.value)
                                : qsTr("%1 px, Omarchy's size").arg(sizeSlider.value)
        searchDescription: qsTr("How big the mouse pointer is")
        keywords: "cursor size bigger larger pointer"

        Icon {
            path: PIcons.pointer
            color: Material.foreground
            size: 14
            lineWidth: 1.4
        }
        Slider {
            id: sizeSlider
            Layout.preferredWidth: 220
            from: 16
            to: 96
            stepSize: 8
            snapMode: Slider.SnapAlways
            value: page.normal
            enabled: !page.busy
            onPressedChanged: if (!pressed && value !== page.size) page.apply(value, page.chosenTheme)
            Keys.onReleased: event => {
                if ((event.key === Qt.Key_Left || event.key === Qt.Key_Right) && value !== page.size)
                    page.apply(value, page.chosenTheme)
            }
        }
        Icon {
            path: PIcons.pointer
            color: Material.foreground
            size: 26
            lineWidth: 1.4
        }
    }
    SettingsCard {
        visible: page.saved
        title: qsTr("Back to Omarchy's pointer")
        description: qsTr("Size 24, and the theme Omarchy uses")
        keywords: "reset default cursor"
        Button {
            text: qsTr("Reset")
            enabled: !page.busy
            onClicked: page.reset()
        }
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        searchable: false
        iconPath: PIcons.magnifier
        iconDuo: PIcons.magnifierDuo
        title: qsTr("Magnifier")
        description: qsTr("Zoom in around the pointer")
        onClicked: page.navigate("accessibility/magnifier")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.devices
        title: qsTr("Bluetooth & devices")
        description: qsTr("Mouse, touchpad, keyboard")
        onClicked: page.navigate("devices")
    }
}
