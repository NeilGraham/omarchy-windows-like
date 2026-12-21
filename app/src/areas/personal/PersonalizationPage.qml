import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization, as Windows 11 opens it: this desktop as it looks now
// with the themes used most to apply with a click, then a page for each part
// of the look, Themes first. Omarchy's theme is the whole look at once (colors, background,
// bar, terminals, light or dark), so it comes first.
SettingsPage {
    id: page
    pageId: "personalization"
    title: qsTr("Personalization")
    description: qsTr("Theme, background, colors, lock screen, fonts")
    keywords: "theme appearance look customize desktop wallpaper"

    property var themes: []
    property string current: ""
    // The ones used most first (Personal::favoriteThemes).
    readonly property var favorites: personal.favoriteThemes(themes.map(t => t.id)).map(id => themes.find(t => t.id === id))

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

    // Side by side, or the themes under the desktop when there isn't room.
    GridLayout {
        id: top
        readonly property bool wide: page.availableWidth >= 640
        Layout.fillWidth: true
        Layout.bottomMargin: 16
        columns: wide ? 2 : 1
        columnSpacing: 24
        rowSpacing: 16

        DesktopPicture {
            id: desktop
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: top.wide ? Math.min(300, page.availableWidth * 0.36) : 240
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
                themes: page.favorites
                current: page.current
                // Two rows beside the desktop, one under it.
                limit: top.wide ? 6 : columns
                minimumTileWidth: top.wide ? 128 : 116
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
        iconPath: PIcons.themes
        iconDuo: PIcons.themesDuo
        title: qsTr("Themes")
        description: page.themes.length > 0 ? qsTr("All %1 themes, install from git, remove").arg(page.themes.length)
                                            : qsTr("All themes, install from git, remove")
        searchDescription: qsTr("All themes, install from git, remove")
        keywords: "theme install download remove delete update git"
        onClicked: page.navigate("personalization/themes")
    }
    LinkCard {
        iconPath: PIcons.background
        iconDuo: PIcons.backgroundDuo
        title: qsTr("Background")
        description: qsTr("Your theme's pictures, your own picture, intros")
        keywords: "wallpaper desktop picture image photo slideshow"
        onClicked: page.navigate("personalization/background")
    }
    SettingSwitch {
        path: "desktop.enabled"
        iconPath: PIcons.desktop
        iconDuo: PIcons.desktopDuo
        title: qsTr("Desktop icons")
        description: qsTr("Files in %1 on the desktop, and the desktop's right-click menu").arg("~/Desktop")
        keywords: "desktop icons files right click menu wallpaper"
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
