import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization > Colors. In Omarchy the colors are the theme's: whether
// it is light or dark and its accent come with it, so those are shown as
// they are, with the themes of the other kind a click away. What Omarchy
// lets you set over any theme is here as well: how see-through windows are
// (omarchy hyprland window transparency), their corners (omarchy hyprland
// corners) and the bar's background (omarchy bar background).
SettingsPage {
    id: page
    pageId: "personalization/colors"
    parentId: "personalization"
    title: qsTr("Colors")
    description: qsTr("Light or dark, accent color, transparency effects, window corners")
    keywords: "color colour dark light mode accent transparency"

    property var themes: []
    property string current: ""
    property bool light: false
    property var colorList: []
    property string transparency: ""
    property string corners: ""
    property string barBackground: ""
    property string busy: ""
    property string error: ""

    readonly property string themeName: personal.nameOf(page.current)
    readonly property var lightThemes: themes.filter(t => t.light)
    readonly property var darkThemes: themes.filter(t => !t.light)
    // The palette's colors (not its mode), accent first.
    readonly property var swatches: colorList.filter(p => /^#[0-9a-fA-F]{6,8}$/.test(p.color))

    function refresh() {
        page.current = personal.currentTheme()
        page.light = personal.currentThemeLight()
        page.colorList = personal.palette()
        desktop.reload()
        sys.run(["omarchy", "theme", "list", "--folders"], (code, out) => {
            if (code === 0)
                page.themes = personal.describeThemes(out.split("\n"))
        })
        read(["omarchy", "hyprland", "window", "transparency"], v => page.transparency = v)
        read(["omarchy", "hyprland", "corners"], v => page.corners = v)
        read(["omarchy", "bar", "background"], v => page.barBackground = v)
    }
    onShownChanged: if (shown) refresh()

    function read(command, done) {
        sys.run(command, (code, out) => { if (code === 0) done(out.trim().split("\n").pop()) })
    }
    // Sets one of them with its command, then reads them all again.
    function change(key, command) {
        page.busy = key
        page.error = ""
        sys.run(command, (code, out, err) => {
            page.busy = ""
            if (code !== 0)
                page.error = (err || out).trim() || qsTr("That couldn't be changed.")
            page.refresh()
        }, 60000)
    }

    DesktopPicture {
        id: desktop
        Layout.preferredWidth: 320
        Layout.preferredHeight: 218
        Layout.bottomMargin: 16
    }

    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    PzExpanderCard {
        iconPath: PIcons.mode
        iconDuo: PIcons.modeDuo
        title: qsTr("Choose your mode")
        description: qsTr("Each Omarchy theme is light or dark. To switch, pick a theme of the other kind.")
        keywords: "dark mode light mode night theme"

        trailingItems: Label {
            text: page.light ? qsTr("Light") : qsTr("Dark")
            opacity: 0.8
        }

        Label {
            Layout.fillWidth: true
            text: page.light ? qsTr("Dark themes") : qsTr("Light themes")
            opacity: 0.8
        }
        PzThemeGrid {
            themes: page.light ? page.darkThemes : page.lightThemes
            current: page.current
            minimumTileWidth: 130
            onApplied: page.refresh()
        }
    }

    ChoiceCard {
        iconPath: PIcons.transparency
        iconDuo: PIcons.transparencyDuo
        title: qsTr("Transparency effects")
        description: qsTr("Opaque windows, Omarchy's see-through terminals and apps, or glass behind every window")
        keywords: "transparent translucent opacity glass glassy blur acrylic mica"
        options: [
            { value: "opaque", label: qsTr("Opaque") },
            { value: "transparent", label: qsTr("Transparent") },
            { value: "glassy", label: qsTr("Glassy") }
        ]
        value: page.transparency
        busy: page.busy === "transparency"
        enabled: page.transparency !== ""
        onActivated: v => page.change("transparency", ["omarchy", "hyprland", "window", "transparency", v])
    }

    PzExpanderCard {
        id: accentCard
        iconPath: PIcons.colors
        iconDuo: PIcons.colorsDuo
        title: qsTr("Accent color")
        description: page.themeName !== "" ? qsTr("From the theme, %1. Pick another theme for other colors.").arg(page.themeName)
                                           : qsTr("From the theme")
        searchDescription: qsTr("The theme's accent and palette")
        keywords: "accent colour palette highlight"

        trailingItems: Rectangle {
            implicitWidth: 28
            implicitHeight: 28
            radius: Math.min(6, theme.radius)
            color: theme.accent
            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.3)
        }

        Label {
            Layout.fillWidth: true
            text: qsTr("Theme colors")
            opacity: 0.8
        }
        Flow {
            Layout.fillWidth: true
            spacing: 6
            Repeater {
                model: page.swatches
                Rectangle {
                    id: swatch
                    required property var modelData
                    width: 40
                    height: 40
                    radius: Math.min(6, theme.radius)
                    color: modelData.color
                    border.width: modelData.key === "accent" ? 2 : 1
                    border.color: modelData.key === "accent" ? theme.foreground : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.2)
                    HoverHandler { id: hover }
                    ToolTip.visible: hover.hovered
                    ToolTip.text: modelData.key.replace(/_/g, " ") + "  " + modelData.color
                    ToolTip.delay: 300
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            Label {
                Layout.fillWidth: true
                text: qsTr("A theme of your own can have any colors: copy one and change its colors.toml.")
                opacity: 0.65
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }
            Button {
                text: qsTr("Browse themes")
                onClicked: page.navigate("personalization/themes")
            }
        }
    }

    ChoiceCard {
        iconPath: PIcons.corners
        title: qsTr("Window corners")
        description: qsTr("Rounded or square corners on windows, or what the theme has")
        keywords: "rounded square sharp corners radius rounding"
        options: [
            { value: "theme", label: qsTr("As the theme has") },
            { value: "rounded", label: qsTr("Rounded") },
            { value: "sharp", label: qsTr("Square") }
        ]
        value: page.corners
        busy: page.busy === "corners"
        enabled: page.corners !== ""
        onActivated: v => page.change("corners", ["omarchy", "hyprland", "corners", v])
    }
    ChoiceCard {
        iconPath: PIcons.bar
        iconDuo: PIcons.barDuo
        title: qsTr("Bar background")
        description: qsTr("Behind Omarchy's bar, which is also the taskbar")
        keywords: "bar taskbar panel background transparent glassy opaque"
        options: [
            { value: "opaque", label: qsTr("Opaque") },
            { value: "glassy", label: qsTr("Glassy") },
            { value: "none", label: qsTr("None") }
        ]
        value: page.barBackground
        busy: page.busy === "bar"
        enabled: page.barBackground !== ""
        onActivated: v => page.change("bar", ["omarchy", "bar", "background", v])
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        searchable: false
        iconPath: PIcons.background
        iconDuo: PIcons.backgroundDuo
        title: qsTr("Background")
        description: qsTr("Your theme's pictures, your own picture")
        onClicked: page.navigate("personalization/background")
    }
    LinkCard {
        searchable: false
        iconPath: PIcons.visualEffects
        iconDuo: PIcons.visualEffectsDuo
        title: qsTr("Visual effects")
        description: qsTr("Animations, blur and shadows")
        onClicked: page.navigate("accessibility/visual")
    }
}
