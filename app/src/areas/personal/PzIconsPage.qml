import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization > App icons. Omarchy draws the icons of the apps it knows
// in the current theme's colors, from an icon set picked apart from the
// theme (`omarchy icons set`); Original leaves every app its own icon. Sets
// can come from a git repository too (`omarchy icons install`, in a
// terminal), and be removed or pulled again.
SettingsPage {
    id: page
    pageId: "personalization/icons"
    parentId: "personalization"
    title: qsTr("App icons")
    description: qsTr("The icon set for apps in the launcher and dock")
    keywords: "icons icon set papercraft arcade original app icons"

    property var sets: []
    property string current: ""
    property string applying: ""
    property string removing: ""
    property bool working: false
    property string error: ""
    readonly property var mine: sets.filter(s => s.user)
    readonly property bool anyGit: sets.some(s => s.git)
    readonly property bool urlValid: /^(https?:\/\/|ssh:\/\/|git@)[^\s'"]+$/.test(urlField.text.trim())

    function refresh() {
        page.current = personal.currentIconSet()
        sys.run(["omarchy", "icons", "list"], (code, out) => {
            if (code === 0)
                page.sets = personal.describeIconSets(out.split("\n"))
        })
    }
    onShownChanged: if (shown) refresh()

    function apply(id) {
        if (page.applying !== "" || id === page.current)
            return
        page.applying = id
        page.error = ""
        sys.run(["omarchy", "icons", "set", id], (code, out, err) => {
            page.applying = ""
            if (code !== 0)
                page.error = (out || err).trim() || qsTr("The icon set couldn't be applied.")
            page.refresh()
        }, 60000)
    }
    function install() {
        page.working = true
        sys.terminal(["omarchy", "icons", "install", urlField.text.trim()], () => {
            page.working = false
            urlField.text = ""
            page.refresh()
        })
    }
    function remove(item) {
        confirm.ask({
            title: qsTr("Remove %1?").arg(item.name),
            text: qsTr("The icon set is deleted from ~/.config/omarchy/icons.")
                  + (item.id === page.current ? " " + qsTr("Apps go back to the default set.") : ""),
            confirmText: qsTr("Remove"),
            accepted: () => {
                page.removing = item.id
                sys.run(["omarchy", "icons", "remove", item.id], () => {
                    page.removing = ""
                    page.refresh()
                }, 60000)
            }
        })
    }

    ConfirmDialog { id: confirm }

    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    SettingsCard {
        iconPath: PIcons.appIcons
        iconDuo: PIcons.appIconsDuo
        title: qsTr("Icon set")
        description: qsTr("Icons for the apps Omarchy knows, drawn in your theme's colors. Original keeps each app's own icon.")
        searchDescription: qsTr("Icons for apps, drawn in your theme's colors")
        keywords: "icon set theme icons dock launcher"
        below: Item {
          Layout.fillWidth: true
          Layout.topMargin: 4
          implicitHeight: flow.implicitHeight
          Flow {
            id: flow
            width: parent.width
            spacing: 12
            readonly property int columns: Math.max(2, Math.floor((width + spacing) / (200 + spacing)))
            readonly property real tileWidth: (width - (columns - 1) * spacing) / columns
            Repeater {
                model: page.sets
                PzPictureTile {
                    required property var modelData
                    width: flow.tileWidth
                    source: modelData.preview
                    title: modelData.name
                    selected: modelData.id === page.current
                    busy: page.applying === modelData.id
                    enabled: page.applying === ""
                    onClicked: page.apply(modelData.id)
                }
            }
          }
        }
    }

    SectionHeader { text: qsTr("Get more icon sets") }
    SettingsCard {
        iconPath: PIcons.git
        title: qsTr("Install an icon set from git")
        description: qsTr("The address of an icon set's repository. It is downloaded in a terminal and applied when it's done.")
        keywords: "install icons git github repository url download"
        below: RowLayout {
            Layout.fillWidth: true
            spacing: 8
            TextField {
                id: urlField
                Layout.fillWidth: true
                placeholderText: "https://github.com/…/omarchy-…-icons"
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

    SectionHeader {
        visible: page.mine.length > 0
        text: qsTr("Your icon sets")
    }
    Repeater {
        model: page.mine
        SettingsCard {
            required property var modelData
            searchable: false
            iconPath: modelData.git ? PIcons.git : PIcons.appIcons
            title: modelData.name
            description: modelData.git ? qsTr("Installed from git") : qsTr("Made by you")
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
        title: qsTr("Update icon sets from git")
        description: qsTr("Downloads what changed in the icon sets you installed from git")
        keywords: "update pull icons git"
        Button {
            text: qsTr("Update")
            enabled: !page.working
            onClicked: {
                page.working = true
                sys.terminal(["omarchy", "icons", "update"], () => {
                    page.working = false
                    page.refresh()
                })
            }
        }
    }
}
