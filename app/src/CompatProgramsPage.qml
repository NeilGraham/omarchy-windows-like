import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// Installed programs: each Windows program with what it takes up across
// every folder, which Windows it is in when not the shared one, what it
// created (Files), its own settings and Undo install (Options), and Uninstall: its own
// uninstaller runs, then what it left behind is listed to tick from.
SettingsPage {
    id: page
    pageId: "compatibility/programs"
    parentId: "compatibility"
    title: qsTr("Installed programs")

    // Names by id, as they were when asked about: a program that is gone
    // from the list still has one for the dialog about what it left.
    property var names: ({})
    property alias leftoversDialog: leftoversDialog

    component ActionButton: Button {
        flat: true
        Material.roundedScale: theme.radius
    }

    ConfirmDialog { id: confirm }
    LeftoversDialog { id: leftoversDialog }

    function remember(program) {
        const known = Object.assign({}, names)
        known[program.id] = program.name || program.id
        names = known
    }

    function uninstall(program) {
        remember(program)
        confirm.ask({
            title: qsTr("Uninstall %1?").arg(program.name || program.id),
            text: qsTr("Its own uninstaller runs. Afterwards you choose which of what it left behind goes; saves and documents you made with it are kept."),
            confirmText: qsTr("Uninstall"),
            accepted: () => compat.uninstall(program.id, false)
        })
    }

    // For one already uninstalled: straight to what it left.
    function showLeftovers(program) {
        remember(program)
        compat.loadLeftovers(program.id)
    }

    Connections {
        target: compat
        // The uninstaller has finished: what did it leave?
        function onFinished(args, ok) {
            if (ok && args.length >= 3 && args[0] === "compat" && args[1] === "uninstall" && !args.includes("--leftovers"))
                compat.loadLeftovers(args[2])
        }
        function onLeftoversLoaded(program) {
            if ((compat.leftovers.groups || []).length > 0)
                leftoversDialog.show(program, page.names[program] || "")
        }
    }

    SettingsCard {
        iconPath: Icons.programs
        title: qsTr("Windows programs")
        description: compat.programs.length === 0
                     ? qsTr("None yet. Double-click an installer in Files, and what it installs shows up here and in Start.")
                     : qsTr("Each with what it takes up across all its folders. Files shows what it created and where.")
        keywords: "installed programs uninstall remove leftovers undo files size options"
    }
    Repeater {
        model: compat.programs
        SettingsCard {
            id: programCard
            required property var modelData
            readonly property string name: modelData.name || modelData.id || ""
            searchable: false
            title: name
            description: [modelData.installed === false ? qsTr("Uninstalled, with files left behind") : "",
                          modelData.environment ? qsTr("In its own Windows: %1").arg(modelData.environment) : "",
                          modelData.publisher || "", modelData.version || "", modelData.sizeText || ""]
                             .filter(t => t !== "").join("  ·  ")
            ActionButton {
                text: qsTr("Files")
                Accessible.name: qsTr("Files of %1").arg(programCard.name)
                onClicked: page.navigate("compatibility/files/" + programCard.modelData.id)
            }
            ActionButton {
                text: qsTr("Options")
                Accessible.name: qsTr("Options of %1").arg(programCard.name)
                onClicked: page.navigate("compatibility/program/" + programCard.modelData.id)
            }
            ActionButton {
                visible: programCard.modelData.installed !== false && programCard.modelData.canUninstall !== false
                text: qsTr("Uninstall")
                enabled: !compat.busy
                Accessible.name: qsTr("Uninstall %1").arg(programCard.name)
                onClicked: page.uninstall(programCard.modelData)
            }
            ActionButton {
                visible: programCard.modelData.installed === false
                text: qsTr("Remove leftovers")
                enabled: !compat.busy && !compat.leftoversLoading
                Accessible.name: qsTr("Remove what %1 left behind").arg(programCard.name)
                onClicked: page.showLeftovers(programCard.modelData)
            }
        }
    }

    SectionHeader { text: qsTr("Separate Windows") }
    LinkCard {
        searchable: false
        iconPath: Icons.systemDrive
        title: qsTr("Separate Windows")
        description: compat.environments.length === 0 ? qsTr("For a program that needs a Windows of its own")
                                                      : compat.environments.map(e => e.name).join(", ")
        onClicked: page.navigate("compatibility/environments")
    }
}
