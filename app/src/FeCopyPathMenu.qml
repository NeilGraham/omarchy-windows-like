import QtQuick
import QtQuick.Controls
import "FeIcons.js" as FeIcons

// "Copy path as", for what is on a network drive: its address, for scp, as it
// is on the server, and the long path programs here need. Not there for what
// is on a disk, which has one path.
FeSubMenu {
    id: menu
    plain: true // its lines have no icons
    property var paths: []
    readonly property var versions: paths.length > 0 && explorer.isRemote(paths[0]) ? explorer.pathVersions(paths) : []
    title: qsTr("Copy path as")
    iconPath: FeIcons.copyPath
    shown: versions.length > 1
    Instantiator {
        model: menu.versions
        delegate: FeMenuItem {
            required property var modelData
            text: modelData.label
            onTriggered: explorer.copyText(modelData.text)
        }
        onObjectAdded: (index, object) => menu.insertItem(index, object)
        onObjectRemoved: (index, object) => menu.removeItem(object)
    }
}
