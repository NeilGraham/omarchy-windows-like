import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization > Start, laid out like Windows 11's: the three layouts
// as pictures, which Start to use, what it shows, the folders beside Power,
// and the pinned apps. Each is one of the plugin's settings (start.* in
// ~/.config/omarchy-windows-like/settings.json), which the Start menu
// follows live.
SettingsPage {
    id: page
    pageId: "personalization/start"
    parentId: "personalization"
    title: qsTr("Start")
    description: qsTr("Layout, recent and recommended items, folders, pinned apps")
    keywords: "start menu layout pinned recommended all apps folders"

    readonly property var settings: { backend.settings; return backend.value("start") || {} }
    readonly property bool windows11: { backend.settings; return backend.value("taskbar.style") !== "classic" }
    readonly property bool newStart: windows11 && settings.layout !== "original"
    readonly property var folderNames: ({
        settings: qsTr("Settings"), explorer: qsTr("File Explorer"), documents: qsTr("Documents"),
        downloads: qsTr("Downloads"), music: qsTr("Music"), pictures: qsTr("Pictures"),
        videos: qsTr("Videos"), home: qsTr("Personal folder")
    })

    InfoBar {
        visible: !page.windows11
        text: qsTr("The taskbar is in its Classic style, which has the classic Start menu: the layout and style here apply to the Windows 11 style.")
        Button {
            text: qsTr("Taskbar")
            flat: true
            onClicked: page.navigate("personalization/taskbar")
        }
    }

    SectionHeader {
        text: qsTr("Layout")
        Layout.topMargin: 4
    }
    RowLayout {
        Layout.fillWidth: true
        Layout.bottomMargin: 8
        spacing: 24
        enabled: page.windows11
        opacity: enabled ? 1 : 0.5
        Repeater {
            model: [
                { value: "morePins", label: qsTr("More pins") },
                { value: "default", label: qsTr("Default") },
                { value: "moreRecommendations", label: qsTr("More recommendations") }
            ]
            PzStartLayoutPicture {
                required property var modelData
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                kind: modelData.value
                label: modelData.label
                selected: (page.settings.pinnedLayout || "default") === modelData.value
                onPicked: backend.setValue("start.pinnedLayout", modelData.value)
            }
        }
    }
    // For search: the pictures above.
    SettingsCard {
        visible: false
        title: qsTr("Layout")
        description: qsTr("More pins, default, or more recommendations")
        keywords: "start layout more pins recommendations rows"
    }

    SettingChoice {
        path: "start.layout"
        iconPath: PIcons.startStyle
        iconDuo: PIcons.startStyleDuo
        title: qsTr("Start style")
        description: qsTr("New is Windows 11's Start since 2025: one menu that scrolls from your pinned apps to Recommended to all apps. Original is the first Windows 11 Start: pages of pinned apps over Recommended, with All apps a click away.")
        keywords: "start style new original classic windows 11 menu"
        enabled: page.windows11
        options: [{ value: "new", label: qsTr("New") }, { value: "original", label: qsTr("Original") }]
    }
    SettingChoice {
        path: "start.allView"
        iconPath: PIcons.grid
        title: qsTr("All apps view")
        description: page.newStart ? qsTr("How the new Start lists all apps: grouped in categories, as a grid, or as a list by name. You can switch it in Start, too.")
                                   : qsTr("How the new Start lists all apps. The Start in use now doesn't have this.")
        searchDescription: qsTr("How the new Start lists all apps: categories, a grid or a list")
        keywords: "all apps category grid list view"
        enabled: page.newStart
        options: [{ value: "category", label: qsTr("Category") }, { value: "grid", label: qsTr("Grid") }, { value: "list", label: qsTr("List") }]
    }

    SettingSwitch {
        path: "start.showRecentlyInstalled"
        iconPath: PIcons.recentlyAdded
        title: qsTr("Show recently added apps")
        keywords: "recently installed new apps"
    }
    SettingSwitch {
        path: "start.showRecent"
        iconPath: PIcons.star
        title: qsTr("Show most used apps")
        keywords: "most used frequent recent apps"
    }
    SettingSwitch {
        path: "start.showRecentFiles"
        iconPath: PIcons.recentFiles
        title: qsTr("Show recommended files in Start and recent files in jump lists")
        description: qsTr("The files you opened lately, from the list apps keep of them (~/.local/share/recently-used.xbel)")
        keywords: "recent files recommended documents jump list"
    }
    LinkCard {
        iconPath: Icons.folder
        title: qsTr("Folders")
        description: {
            const names = (page.settings.folders || []).map(id => page.folderNames[id]).filter(n => !!n)
            return names.length > 0 ? qsTr("Next to the Power button: %1").arg(names.join(", "))
                                    : qsTr("These folders appear on Start next to the Power button")
        }
        searchDescription: qsTr("These folders appear on Start next to the Power button")
        keywords: "folders settings file explorer documents downloads power button"
        onClicked: page.navigate("personalization/start/folders")
    }
    SettingSwitch {
        path: "start.superOpens"
        iconPath: PIcons.superKey
        title: qsTr("Super opens Start")
        description: qsTr("Tap Super on its own. Super with another key still does what it always did.")
        keywords: "windows key super key start"
    }

    SectionHeader { text: qsTr("Pinned apps") }
    PinnedList {
        path: "start.pinned"
        iconPath: PIcons.pin
        iconDuo: PIcons.pinDuo
        title: qsTr("Pinned to Start")
        keywords: "pin unpin pinned apps start"
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        searchable: false
        iconPath: Icons.taskbar
        title: qsTr("Taskbar")
        description: qsTr("Style, alignment, position, pinned apps")
        onClicked: page.navigate("personalization/taskbar")
    }
}
