import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// Separate Windows: a Windows system of its own for a program that needs a
// different layer, or a setting that would break the others. Each has its
// own registry and Program Files; your documents and saves are shared.
SettingsPage {
    id: page
    pageId: "compatibility/environments"
    parentId: "compatibility"
    title: qsTr("Separate Windows")

    ConfirmDialog { id: confirmDialog }

    // File Explorer's Open dialog (sys.chooseFile), as every dialog here.
    function chooseInstaller() {
        sys.chooseFile({ title: qsTr("Install into its own separate Windows"),
                         filters: [{ name: qsTr("Installers"), patterns: ["*.exe", "*.msi"] }, { name: qsTr("All files"), patterns: ["*"] }] },
                       paths => { if (paths && paths.length > 0) compat.runSeparate(paths[0], "") })
    }

    SettingsCard {
        iconPath: Icons.systemDrive
        title: qsTr("A Windows of its own")
        description: qsTr("Most programs share one Windows. One that needs another layer, or changes that would upset the rest, can be installed into a Windows of its own, named after its installer.")
        keywords: "separate windows environment prefix own isolated install bottle"
        Button {
            text: qsTr("Install a program…")
            flat: true
            enabled: compat.available
            Material.roundedScale: theme.radius
            onClicked: page.chooseInstaller()
        }
    }
    Repeater {
        model: compat.environments
        EnvironmentCard {
            required property var modelData
            environment: modelData
            confirm: confirmDialog
        }
    }
    Label {
        visible: compat.environments.length === 0
        Layout.topMargin: 8
        text: qsTr("No separate Windows yet.")
        opacity: 0.6
    }
}
