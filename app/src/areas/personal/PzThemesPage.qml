import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization > Themes: the theme in use, every theme to apply, and the
// ones of your own: install one from a git repository (omarchy theme install,
// in a terminal, since it clones and then applies it), remove one (omarchy
// theme remove), or pull the git ones again (omarchy theme update).
SettingsPage {
    id: page
    pageId: "personalization/themes"
    parentId: "personalization"
    title: qsTr("Themes")
    description: qsTr("Apply, install and remove themes")
    keywords: "theme themes install download remove delete git colors look"

    property var themes: []
    property var mine: []
    property string current: ""
    property string removing: ""
    property bool working: false
    readonly property var currentInfo: themes.find(t => t.id === current) || null
    readonly property bool anyGit: mine.some(t => t.git)
    // What `git clone` takes: https://, ssh:// or git@host:path.
    readonly property bool urlValid: /^(https?:\/\/|ssh:\/\/|git@)[^\s'"]+$/.test(urlField.text.trim())

    function refresh() {
        page.current = personal.currentTheme()
        page.mine = personal.userThemes()
        sys.run(["omarchy", "theme", "list", "--folders"], (code, out) => {
            if (code === 0)
                page.themes = personal.describeThemes(out.split("\n"))
        })
    }
    onShownChanged: if (shown) refresh()

    function install() {
        const url = urlField.text.trim()
        page.working = true
        sys.terminal(["omarchy", "theme", "install", url], () => {
            page.working = false
            urlField.text = ""
            page.refresh()
        })
    }
    function remove(item) {
        confirm.ask({
            title: qsTr("Remove %1?").arg(item.name),
            text: (item.overlay ? qsTr("Your changes to %1 are deleted from ~/.config/omarchy/themes. The theme as Omarchy ships it stays.")
                                : qsTr("%1 is deleted from ~/.config/omarchy/themes.")).arg(item.name)
                  + (item.id === page.current ? " " + qsTr("It stays on the screen until you pick another theme.") : ""),
            confirmText: qsTr("Remove"),
            accepted: () => {
                page.removing = item.id
                sys.run(["omarchy", "theme", "remove", item.id], () => {
                    page.removing = ""
                    page.refresh()
                })
            }
        })
    }

    ConfirmDialog { id: confirm }

    PageHero {
        pictureWidth: 176
        pictureHeight: 99
        picture: PzPictureTile {
            anchors.fill: parent
            showTitle: false
            hoverEnabled: false
            source: page.currentInfo ? page.currentInfo.preview : ""
        }
        title: page.currentInfo ? page.currentInfo.name : personal.nameOf(page.current)
        subtitle: qsTr("Current theme")
        detail: !page.currentInfo ? ""
              : (page.currentInfo.light ? qsTr("Light") : qsTr("Dark"))
                + (page.currentInfo.git ? " · " + qsTr("Installed from git") : page.currentInfo.user ? " · " + qsTr("With your changes") : "")
    }

    SectionHeader { text: qsTr("Choose a theme") }
    PzThemeGrid {
        themes: page.themes
        current: page.current
        onApplied: page.refresh()
    }

    SectionHeader { text: qsTr("Get more themes") }
    SettingsCard {
        iconPath: PIcons.git
        title: qsTr("Install a theme from git")
        description: qsTr("The address of a theme's repository. It is downloaded in a terminal and applied when it's done.")
        keywords: "install theme git github repository url download clone"
        below: RowLayout {
            Layout.fillWidth: true
            spacing: 8
            TextField {
                id: urlField
                Layout.fillWidth: true
                placeholderText: "https://github.com/…/omarchy-…-theme"
                enabled: !page.working
                onAccepted: if (page.urlValid) page.install()
            }
            Button {
                text: qsTr("Install")
                highlighted: true
                enabled: page.urlValid && !page.working
                onClicked: page.install()
            }
        }
    }
    LinkCard {
        external: true
        iconPath: PIcons.web
        title: qsTr("Find themes")
        description: qsTr("Themes people have made for Omarchy, on omarchy.org")
        keywords: "browse gallery community themes"
        onClicked: sys.openUrl("https://omarchy.org/themes/")
    }

    SectionHeader {
        visible: page.mine.length > 0
        text: qsTr("Your themes")
    }
    Repeater {
        model: page.mine
        SettingsCard {
            required property var modelData
            searchable: false
            iconPath: modelData.git ? PIcons.git : PIcons.themes
            iconDuo: modelData.git ? "" : PIcons.themesDuo
            title: modelData.name
            description: modelData.git ? qsTr("Installed from git")
                       : modelData.overlay ? qsTr("Your changes to a theme Omarchy comes with")
                       : qsTr("Made by you")
            BusyIndicator {
                visible: page.removing === modelData.id
                running: visible
                implicitWidth: 22
                implicitHeight: 22
            }
            Button {
                text: qsTr("Remove")
                enabled: page.removing === ""
                onClicked: page.remove(modelData)
            }
        }
    }
    SettingsCard {
        visible: page.anyGit
        iconPath: PIcons.update
        title: qsTr("Update themes from git")
        description: qsTr("Downloads what changed in the themes you installed from git")
        keywords: "update pull themes git"
        Button {
            text: qsTr("Update")
            enabled: !page.working
            onClicked: {
                page.working = true
                sys.terminal(["omarchy", "theme", "update"], () => {
                    page.working = false
                    page.refresh()
                })
            }
        }
    }
}
