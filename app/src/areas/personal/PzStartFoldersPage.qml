import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization > Start > Folders: which folders sit beside Power at the
// bottom of Start, a switch for each as on Windows. They're kept in
// start.folders, always in this page's order (Windows': the folders, then
// File Explorer and Settings, beside Power).
SettingsPage {
    id: page
    pageId: "personalization/start/folders"
    parentId: "personalization/start"
    title: qsTr("Folders")
    description: qsTr("Folders on Start next to the Power button")
    keywords: "start folders power button settings file explorer documents downloads music pictures videos"

    readonly property var chosen: { backend.settings; return backend.value("start.folders") || [] }
    readonly property var folders: [
        { id: "documents", title: qsTr("Documents"), icon: Icons.documents, duo: "" },
        { id: "downloads", title: qsTr("Downloads"), icon: Icons.downloads, duo: "" },
        { id: "music", title: qsTr("Music"), icon: Icons.music, duo: "" },
        { id: "pictures", title: qsTr("Pictures"), icon: Icons.pictures, duo: "" },
        { id: "videos", title: qsTr("Videos"), icon: Icons.videos, duo: "" },
        { id: "home", title: qsTr("Personal folder"), icon: PIcons.person, duo: "" },
        { id: "explorer", title: qsTr("File Explorer"), icon: PIcons.explorer, duo: PIcons.explorerDuo },
        { id: "settings", title: qsTr("Settings"), icon: PIcons.settingsGear, duo: "" }
    ]

    function set(id, on) {
        const ids = page.folders.map(f => f.id)
        const next = ids.filter(f => f === id ? on : page.chosen.indexOf(f) >= 0)
        backend.setValue("start.folders", next)
    }

    Repeater {
        model: page.folders
        SwitchCard {
            required property var modelData
            iconPath: modelData.icon
            iconDuo: modelData.duo
            title: modelData.title
            keywords: "start folder " + modelData.id
            isOn: page.chosen.indexOf(modelData.id) >= 0
            onSwitched: on => page.set(modelData.id, on)
        }
    }
}
