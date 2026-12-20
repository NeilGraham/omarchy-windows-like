import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization, as Windows 11 opens it: this desktop as it looks now
// beside a few themes to apply with a click, then a page for each part of
// the look. Omarchy's theme is the whole look at once (colors, background,
// bar, terminals, light or dark), so it comes first.
SettingsPage {
    id: page
    pageId: "personalization"
    title: qsTr("Personalization")
    description: qsTr("Theme, background, colors, lock screen, fonts")
    keywords: "theme appearance look customize desktop wallpaper"

    property var themes: []
    property string current: ""

    function refresh() {
        page.current = personal.currentTheme()
        desktop.reload()
        sys.run(["omarchy", "theme", "list", "--folders"], (code, out) => {
            if (code === 0)
                page.themes = personal.describeThemes(out.split("\n"))
        })
    }
    onShownChanged: if (shown) refresh()

    // The shell repoints the background once its transition is done, so
    // the desktop is looked at again a moment after a theme is applied.
    Timer {
        id: settle
        interval: 1500
        onTriggered: desktop.reload()
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.bottomMargin: 16
        spacing: 24

        DesktopPicture {
            id: desktop
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: Math.min(300, page.availableWidth * 0.36)
            Layout.preferredHeight: Layout.preferredWidth * 0.68
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: 10
            Label {
                text: qsTr("Select a theme to apply")
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            PzThemeGrid {
                id: grid
                themes: page.themes
                current: page.current
                limit: 6
                minimumTileWidth: 128
                onApplied: {
                    page.refresh()
                    settle.restart()
                }
            }
            Label {
                visible: page.themes.length === 0
                text: qsTr("Looking for themes…")
                opacity: 0.6
            }
        }
    }

    LinkCard {
        iconPath: PIcons.background
        iconDuo: PIcons.backgroundDuo
        title: qsTr("Background")
        description: qsTr("Your theme's pictures, your own picture, intros")
        keywords: "wallpaper desktop picture image photo slideshow"
        onClicked: page.navigate("personalization/background")
    }
    LinkCard {
        iconPath: PIcons.colors
        iconDuo: PIcons.colorsDuo
        title: qsTr("Colors")
        description: qsTr("Light or dark, accent color, transparency effects, window corners")
        keywords: "accent dark mode light mode transparency glass blur corners rounded"
        onClicked: page.navigate("personalization/colors")
    }
    LinkCard {
        iconPath: PIcons.themes
        iconDuo: PIcons.themesDuo
        title: qsTr("Themes")
        description: qsTr("All themes, install from git, remove")
        keywords: "theme install download remove delete update git"
        onClicked: page.navigate("personalization/themes")
    }
    LinkCard {
        iconPath: PIcons.lockscreen
        iconDuo: PIcons.lockscreenDuo
        title: qsTr("Lock screen")
        description: qsTr("Screensaver, its text or picture, when the screen locks")
        keywords: "lock screen screensaver idle branding logo"
        onClicked: page.navigate("personalization/lockscreen")
    }
    LinkCard {
        iconPath: PIcons.fonts
        title: qsTr("Fonts")
        description: qsTr("Monospace font, Chinese, Japanese and Korean text")
        keywords: "font typeface monospace terminal nerd font cjk"
        onClicked: page.navigate("personalization/fonts")
    }
    LinkCard {
        iconPath: PIcons.appIcons
        iconDuo: PIcons.appIconsDuo
        title: qsTr("App icons")
        description: qsTr("The icon set for apps in the launcher and dock")
        keywords: "icons icon set papercraft arcade"
        onClicked: page.navigate("personalization/icons")
    }
    LinkCard {
        iconPath: PIcons.start
        iconDuo: PIcons.startDuo
        title: qsTr("Start")
        description: qsTr("Layout, recent apps and files, folders, pinned apps")
        keywords: "start menu pinned recent"
        onClicked: page.navigate("personalization/start")
    }
    LinkCard {
        iconPath: Icons.taskbar
        title: qsTr("Taskbar")
        description: qsTr("Taskbar items, alignment, position, pinned apps")
        keywords: "taskbar bar panel"
        onClicked: page.navigate("personalization/taskbar")
    }
}
