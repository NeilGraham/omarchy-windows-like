import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// Plugin > Configuration: the settings that are omarchy-windows-like's own
// and have no place in Windows' Settings. The rest are where Windows keeps
// them: the taskbar and Start in Personalization, snapping in System >
// Multitasking, animations in Accessibility > Visual effects.
SettingsPage {
    id: page
    pageId: "package"
    parentId: "plugin"
    title: qsTr("Configuration")
    description: qsTr("Windows and tabs, and where the rest moved")

    // The package itself, what it is and whether the last change took.
    SettingsCard {
        iconPath: Icons.package_
        title: "omarchy-windows-like"
        description: backend.error !== "" ? backend.error
                   : backend.status !== "" ? backend.status
                   : qsTr("Every change is saved and applied as you make it.")
        keywords: "reset defaults status"
        Button {
            text: qsTr("Reset to defaults")
            flat: true
            enabled: backend.installed
            Material.roundedScale: theme.radius
            onClicked: backend.resetToDefaults()
        }
    }

    // Search finds these pages themselves, so not their cards here too.
    SectionHeader { text: qsTr("Settings") }
    LinkCard {
        searchable: false
        iconPath: Icons.tabs
        title: qsTr("Windows & tabs")
        description: qsTr("Default workspace layout, resizing, Task Manager's shortcut, the file manager, tabs and their shortcuts")
        onClicked: page.navigate("package/windows")
    }

    SectionHeader { text: qsTr("Elsewhere in Settings") }
    InfoBar {
        text: qsTr("Taskbar and Start are in Personalization, snapping in System > Multitasking, and animations in Accessibility > Visual effects, where Windows has them.")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.taskbar
        title: qsTr("Taskbar")
        description: qsTr("Personalization > Taskbar")
        onClicked: page.navigate("personalization/taskbar")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.programs
        title: qsTr("Start")
        description: qsTr("Personalization > Start")
        onClicked: page.navigate("personalization/start")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.snapping
        title: qsTr("Snap windows")
        description: qsTr("System > Multitasking")
        onClicked: page.navigate("system/multitasking")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.refresh
        title: qsTr("Animation effects")
        description: qsTr("Accessibility > Visual effects")
        onClicked: page.navigate("accessibility/visual")
    }
}
