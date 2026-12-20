import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Accessibility > Visual effects: animations (`omarchy toggle animations`,
// which also turns blur and shadows off, as Omarchy does for a computer
// without a graphics card), and transparency, which lives with the colors.
SettingsPage {
    id: page
    pageId: "accessibility/visual"
    parentId: "accessibility"
    title: qsTr("Visual effects")
    description: qsTr("Animations, transparency")
    keywords: "animations motion reduce blur shadows transparency effects"

    property bool animations: true
    property bool known: false
    property bool busy: false
    property string transparency: ""

    function refresh() {
        // Succeeds when animations are off, by the toggle or because Hyprland draws without a GPU.
        sys.run(["omarchy", "hyprland", "animations", "off"], code => {
            page.animations = code !== 0
            page.known = true
        })
        sys.run(["omarchy", "hyprland", "window", "transparency"], (code, out) => { if (code === 0) page.transparency = out.trim() })
    }
    onShownChanged: if (shown) refresh()

    SwitchCard {
        iconPath: PIcons.animation
        iconDuo: PIcons.animationDuo
        title: qsTr("Animation effects")
        description: qsTr("Windows, workspaces and menus move into place. Off also turns off blur and shadows, which helps a computer without a graphics card.")
        keywords: "animation motion reduce movement blur shadows"
        isOn: page.animations
        enabled: page.known
        busy: page.busy
        onSwitched: value => {
            page.busy = true
            sys.run(["omarchy", "toggle", "animations", value ? "on" : "off"], () => {
                page.busy = false
                page.refresh()
            })
        }
    }
    LinkCard {
        iconPath: PIcons.transparency
        iconDuo: PIcons.transparencyDuo
        title: qsTr("Transparency effects")
        description: page.transparency === "opaque" ? qsTr("Off: windows are opaque")
                   : page.transparency === "glassy" ? qsTr("Glassy: every window is see-through, blurred")
                   : page.transparency === "transparent" ? qsTr("On: Omarchy's terminals and some apps are see-through")
                   : qsTr("How see-through windows are")
        searchDescription: qsTr("How see-through windows are")
        keywords: "transparent translucent opacity glass blur"
        onClicked: page.navigate("personalization/colors")
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        searchable: false
        iconPath: PIcons.colors
        iconDuo: PIcons.colorsDuo
        title: qsTr("Colors")
        description: qsTr("Light or dark, accent color, window corners")
        onClicked: page.navigate("personalization/colors")
    }
}
