import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// What one Windows program created, folder by folder, with sizes: its
// program folder, its data, its saves, and what it wrote to the registry.
// Opened from Installed programs, and from Files' right-click menu on a file
// a Windows program made (`--page compatibility/files/<program>`).
SettingsPage {
    id: page
    pageId: "compatibility/files"
    parentId: "compatibility/programs"
    // The programs may arrive after the page was asked for by an id.
    title: {
        compat.programs
        return compat.programName(program) || (program !== "" ? program : qsTr("Files"))
    }

    // Which program; the window sets it when it opens the page.
    property string program: ""
    readonly property var groups: compat.files.groups || []
    readonly property var registry: compat.files.registry || []
    // More than this in one folder is counted rather than listed.
    readonly property int listed: 200

    function show(argument) {
        program = argument
        compat.loadFiles(argument)
    }

    SettingsCard {
        iconPath: Icons.documents
        title: qsTr("What it created")
        description: page.program === "" ? qsTr("Choose a program under Installed programs.")
                   : compat.filesLoading && page.groups.length === 0 ? qsTr("Looking…")
                   : page.groups.length === 0 && page.registry.length === 0 ? qsTr("Nothing is recorded for this program.")
                   : qsTr("%1 in all, in the folders below.").arg(compat.formatSize(page.groups.reduce((sum, g) => sum + (g.size || 0), 0)))
        keywords: "files created folders registry record journal"
    }

    Repeater {
        model: page.groups
        SettingsCard {
            id: groupCard
            required property var modelData
            readonly property var entries: modelData.files || []
            property bool expanded: false
            searchable: false
            iconPath: Icons.folder
            title: modelData.label || modelData.key || ""
            description: [modelData.path || "",
                          qsTr("%n file(s)", "", modelData.count !== undefined ? modelData.count : entries.length),
                          modelData.sizeText || ""].filter(t => t !== "").join("  ·  ")
            Button {
                text: groupCard.expanded ? qsTr("Hide") : qsTr("Show")
                flat: true
                visible: groupCard.entries.length > 0
                Material.roundedScale: theme.radius
                Accessible.name: (groupCard.expanded ? qsTr("Hide the files in %1") : qsTr("Show the files in %1")).arg(groupCard.title)
                onClicked: groupCard.expanded = !groupCard.expanded
            }
            Button {
                text: qsTr("Open")
                flat: true
                visible: !!groupCard.modelData.path
                Material.roundedScale: theme.radius
                Accessible.name: qsTr("Open %1").arg(groupCard.title)
                onClicked: compat.open(groupCard.modelData.path)
            }
            below: ColumnLayout {
                Layout.fillWidth: true
                visible: groupCard.expanded
                spacing: 2
                Repeater {
                    model: groupCard.expanded ? groupCard.entries.slice(0, page.listed) : []
                    RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 12
                        Label {
                            Layout.fillWidth: true
                            text: modelData.path || ""
                            font.pixelSize: 12
                            elide: Text.ElideMiddle
                        }
                        Label {
                            text: modelData.sizeText || ""
                            font.pixelSize: 12
                            opacity: 0.65
                        }
                    }
                }
                Label {
                    visible: groupCard.entries.length > page.listed
                    text: qsTr("and %1 more").arg(groupCard.entries.length - page.listed)
                    font.pixelSize: 12
                    opacity: 0.65
                }
            }
        }
    }

    SettingsCard {
        id: registryCard
        property bool expanded: false
        visible: page.registry.length > 0
        searchable: false
        title: qsTr("Registry")
        description: qsTr("%n key(s) added", "", page.registry.length)
        Button {
            text: registryCard.expanded ? qsTr("Hide") : qsTr("Show")
            flat: true
            Material.roundedScale: theme.radius
            Accessible.name: registryCard.expanded ? qsTr("Hide the registry keys") : qsTr("Show the registry keys")
            onClicked: registryCard.expanded = !registryCard.expanded
        }
        below: ColumnLayout {
            Layout.fillWidth: true
            visible: registryCard.expanded
            spacing: 2
            Repeater {
                model: registryCard.expanded ? page.registry.slice(0, page.listed) : []
                Label {
                    required property var modelData
                    Layout.fillWidth: true
                    text: modelData
                    font.pixelSize: 12
                    elide: Text.ElideMiddle
                }
            }
            Label {
                visible: page.registry.length > page.listed
                text: qsTr("and %1 more").arg(page.registry.length - page.listed)
                font.pixelSize: 12
                opacity: 0.65
            }
        }
    }
}
