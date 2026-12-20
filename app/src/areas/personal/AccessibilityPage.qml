import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Accessibility, as Windows 11 lays it out: what helps you see the screen.
// Each is a page of its own, made of what Omarchy and Hyprland really have:
// one text size for the whole desktop, the pointer's size, animations, and
// Hyprland's zoom as a magnifier.
SettingsPage {
    id: page
    pageId: "accessibility"
    title: qsTr("Accessibility")
    description: qsTr("Text size, mouse pointer, visual effects, magnifier")
    keywords: "accessibility ease of access vision low vision"

    SectionHeader { text: qsTr("Vision") }
    LinkCard {
        iconPath: PIcons.textSize
        title: qsTr("Text size")
        description: qsTr("Text size in the bar, apps and terminals")
        keywords: "text size bigger larger font scale zoom"
        onClicked: page.navigate("accessibility/textsize")
    }
    LinkCard {
        iconPath: PIcons.visualEffects
        iconDuo: PIcons.visualEffectsDuo
        title: qsTr("Visual effects")
        description: qsTr("Animations, transparency")
        keywords: "animation motion reduce blur shadows transparency"
        onClicked: page.navigate("accessibility/visual")
    }
    LinkCard {
        iconPath: PIcons.pointer
        iconDuo: PIcons.pointerDuo
        title: qsTr("Mouse pointer")
        description: qsTr("Mouse pointer size and style")
        keywords: "cursor mouse pointer size bigger arrow"
        onClicked: page.navigate("accessibility/pointer")
    }
    LinkCard {
        iconPath: PIcons.magnifier
        iconDuo: PIcons.magnifierDuo
        title: qsTr("Magnifier")
        description: qsTr("Zoom in around the pointer, zoom level, shortcuts")
        keywords: "zoom magnify magnifier enlarge"
        onClicked: page.navigate("accessibility/magnifier")
    }
    LinkCard {
        iconPath: PIcons.mode
        iconDuo: PIcons.modeDuo
        title: qsTr("Light and dark themes")
        description: qsTr("Pick a light theme, or one with more contrast")
        keywords: "contrast high contrast light dark theme colors"
        onClicked: page.navigate("personalization/colors")
    }
}
