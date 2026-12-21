import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// File Explorer, as Windows 11 has it under System: what its right-click
// menu shows (the full menu at once, Delete permanently, the apps that open
// files and folders, commands of your own), and how files are shown. Kept
// in File Explorer's own file-explorer.ini, read each time a menu opens.
SettingsPage {
    id: page
    pageId: "system/file-explorer"
    parentId: "system"
    title: qsTr("File Explorer")
    description: qsTr("Right-click menu, Open with apps, file name extensions, hidden files")
    keywords: "file explorer context menu right click show more options open with code vscode extensions hidden files commands"

    property var tools: []
    property var commands: []
    property bool classic: false
    property bool permanent: true
    property bool extensions: true
    property bool hidden: false
    function refresh() {
        tools = fileActions.integrations().filter(t => !t.custom)
        commands = fileActions.customCommands()
        classic = fileActions.setting("classic", false)
        permanent = fileActions.setting("showDeletePermanently", true)
        extensions = fileActions.setting("view/showExtensions", true)
        hidden = fileActions.setting("view/showHidden", false)
    }
    Component.onCompleted: refresh()
    onShownChanged: if (shown) refresh()

    function setHidden(id, off) {
        const now = (fileActions.setting("hidden", []) || []).filter(x => x !== id)
        fileActions.setSetting("hidden", off ? now.concat([id]) : now)
        refresh()
    }

    SectionHeader { text: qsTr("Right-click menu") }

    SwitchCard {
        iconPath: SysIcons.contextMenu
        title: qsTr("Open the full menu at once")
        description: qsTr("The one \"Show more options\" opens, with Send to, Create shortcut and the rest. Shift + right-click opens it either way.")
        searchDescription: qsTr("The one Show more options opens")
        keywords: "classic old full context menu show more options windows 10"
        isOn: page.classic
        onSwitched: on => { fileActions.setSetting("classic", on); page.refresh() }
    }
    SwitchCard {
        iconPath: Icons.close
        title: qsTr("Delete permanently")
        description: qsTr("In the menu beside Delete: gone at once, not to the Trash (Shift + Delete does it either way).")
        searchDescription: qsTr("Delete without the Trash")
        keywords: "delete permanently trash recycle bin shift delete"
        isOn: page.permanent
        onSwitched: on => { fileActions.setSetting("showDeletePermanently", on); page.refresh() }
    }

    SectionHeader { text: qsTr("Open with") }

    Label {
        Layout.fillWidth: true
        Layout.leftMargin: 4
        Layout.bottomMargin: 4
        visible: page.tools.length === 0
        text: qsTr("None of the editors File Explorer knows is installed: VS Code, VSCodium, Cursor, Windsurf, Zed, Sublime Text or Kate. Add a command of your own below.")
        wrapMode: Text.WordWrap
        opacity: 0.7
    }
    Repeater {
        model: page.tools
        SwitchCard {
            required property var modelData
            searchable: false
            iconPath: SysIcons.command
            title: modelData.label
            description: qsTr("In the menu of files and folders")
            isOn: modelData.shown
            onSwitched: on => page.setHidden(modelData.id, !on)
        }
    }

    // Your own commands, with {path} for each one chosen.
    Repeater {
        model: page.commands
        SettingsCard {
            id: commandCard
            required property var modelData
            required property int index
            searchable: false
            iconPath: SysIcons.command
            title: modelData.name
            description: modelData.command + "  ·  " + (modelData.files && modelData.folders ? qsTr("files and folders")
                                                     : modelData.folders ? qsTr("folders") : qsTr("files"))
            Button {
                text: qsTr("Remove")
                onClicked: {
                    const list = page.commands.slice()
                    list.splice(commandCard.index, 1)
                    fileActions.setCustomCommands(list)
                    page.refresh()
                }
            }
        }
    }
    ExpanderCard {
        id: adder
        iconPath: Icons.plus
        title: qsTr("Add a command")
        description: qsTr("Your own line in the menu: a command run on what you right-clicked")
        keywords: "custom command script action context menu add"

        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 4
            columns: 2
            columnSpacing: 12
            rowSpacing: 8
            Label { text: qsTr("Name") }
            TextField {
                id: nameField
                Layout.fillWidth: true
                placeholderText: qsTr("Open in Neovim")
            }
            Label { text: qsTr("Command") }
            TextField {
                id: commandField
                Layout.fillWidth: true
                placeholderText: "foot -e nvim {path}"
            }
            Item { Layout.preferredWidth: 1 }
            Label {
                Layout.fillWidth: true
                text: qsTr("{path} is each file or folder, quoted; {paths} all of them at once. Without either, the path goes at the end.")
                wrapMode: Text.WordWrap
                font.pixelSize: 12
                opacity: 0.7
            }
            Item { Layout.preferredWidth: 1 }
            RowLayout {
                spacing: 16
                CheckBox { id: forFiles; text: qsTr("Files"); checked: true }
                CheckBox { id: forFolders; text: qsTr("Folders"); checked: true }
                Item { Layout.fillWidth: true }
                Button {
                    text: qsTr("Add")
                    highlighted: true
                    enabled: nameField.text.trim() !== "" && commandField.text.trim() !== "" && (forFiles.checked || forFolders.checked)
                    onClicked: {
                        fileActions.setCustomCommands(page.commands.concat([{ name: nameField.text.trim(), command: commandField.text.trim(),
                                                                              files: forFiles.checked, folders: forFolders.checked }]))
                        nameField.text = ""
                        commandField.text = ""
                        page.refresh()
                    }
                }
            }
        }
    }

    SectionHeader { text: qsTr("Files and folders") }

    SwitchCard {
        iconPath: SysIcons.fileExplorer
        title: qsTr("Show file extensions")
        description: qsTr("\"Report.pdf\" rather than \"Report\", in windows opened from now on")
        searchDescription: qsTr("Report.pdf rather than Report")
        keywords: "file name extensions suffix show"
        isOn: page.extensions
        onSwitched: on => { fileActions.setSetting("view/showExtensions", on); page.refresh() }
    }
    SwitchCard {
        iconPath: SysIcons.fileExplorer
        title: qsTr("Show hidden files")
        description: qsTr("Those whose names start with a dot, in windows opened from now on (Ctrl + H in a window)")
        searchDescription: qsTr("Those whose names start with a dot")
        keywords: "hidden files dot files show"
        isOn: page.hidden
        onSwitched: on => { fileActions.setSetting("view/showHidden", on); page.refresh() }
    }
    LinkCard {
        iconPath: Icons.apps
        title: qsTr("Default apps")
        description: qsTr("What opens each kind of file, and folders")
        onClicked: page.navigate("apps/defaults")
    }
}
