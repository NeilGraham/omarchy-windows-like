import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization > Taskbar, in Windows 11's sections: what's on the
// taskbar, the system tray, how it behaves, and the apps pinned to it. Each
// is one of the plugin's settings (taskbar.*), which the taskbar follows live.
SettingsPage {
    id: page
    pageId: "personalization/taskbar"
    parentId: "personalization"
    title: qsTr("Taskbar")
    description: qsTr("Taskbar items, system tray, alignment, position, pinned apps")
    keywords: "taskbar bar panel dock"

    readonly property bool on: { backend.settings; return backend.value("taskbar.enabled") === true }

    SettingSwitch {
        path: "taskbar.enabled"
        iconPath: Icons.taskbar
        title: qsTr("Windows-style taskbar")
        description: qsTr("Omarchy's bar becomes a taskbar with a Start button and your apps. Off brings the original bar and the dock back.")
        keywords: "taskbar enable disable omarchy bar dock"
    }

    SectionHeader { text: qsTr("Taskbar items") }
    SettingSwitch {
        path: "taskbar.showDesktops"
        enabled: page.on
        iconPath: PIcons.workspaces
        iconDuo: PIcons.workspacesDuo
        title: qsTr("Desktops")
        description: qsTr("Next to Start: the number of the workspace you're on, like Windows' Task view. Rest the pointer on it, or click it, to switch workspaces, add or rename one, or drag windows between them.")
        keywords: "task view workspaces desktops button"
    }
    SettingSwitch {
        path: "taskbar.showWorkspaces"
        enabled: page.on
        iconPath: PIcons.grid
        title: qsTr("Omarchy's workspace row")
        description: qsTr("Omarchy's row of workspace numbers, at the left of the taskbar. Desktops, next to Start, does the same job.")
        keywords: "workspaces numbers row omarchy"
    }

    SectionHeader { text: qsTr("System tray") }
    SettingSwitch {
        path: "taskbar.quickSettings"
        enabled: page.on
        iconPath: PIcons.tray
        title: qsTr("Quick settings button")
        description: qsTr("The network, volume and battery as one button beside the clock, as on Windows 11. It opens Bluetooth, Display, Agents and the rest of Omarchy's icons. Off puts each icon on the taskbar.")
        keywords: "wifi wi-fi internet network sound volume audio bluetooth display agents tray icons"
    }
    SettingSwitch {
        path: "taskbar.notificationCentre"
        enabled: page.on
        iconPath: PIcons.tray
        title: qsTr("Notification center")
        description: qsTr("A click on the clock, or Super + N, opens your notifications and the calendar, as on Windows 11. New ones are counted on the clock. Off, the clock opens Omarchy's calendar.")
        keywords: "notifications clock calendar do not disturb bell super n"
    }

    SectionHeader { text: qsTr("Taskbar behaviors") }
    SettingChoice {
        path: "taskbar.style"
        enabled: page.on
        iconPath: PIcons.align
        title: qsTr("Taskbar alignment")
        description: qsTr("Windows 11 centers Start and the apps; Classic keeps them at the left, with the classic Start menu.")
        keywords: "alignment center left style classic windows 11 start"
        options: [{ value: "windows11", label: qsTr("Center (Windows 11)") }, { value: "classic", label: qsTr("Left (Classic)") }]
    }
    SettingChoice {
        path: "taskbar.position"
        enabled: page.on
        iconPath: PIcons.position
        title: qsTr("Taskbar position")
        keywords: "position top bottom"
        options: [{ value: "bottom", label: qsTr("Bottom") }, { value: "top", label: qsTr("Top") }]
    }
    SettingSlider {
        path: "taskbar.height"
        enabled: page.on
        iconPath: PIcons.height
        title: qsTr("Taskbar height")
        keywords: "height size bigger smaller"
        from: 32
        to: 64
        stepSize: 2
        fallback: 44
        unit: "px"
    }
    SettingSwitch {
        path: "taskbar.showLabels"
        enabled: page.on
        iconPath: PIcons.labels
        title: qsTr("Show window titles on taskbar buttons")
        description: qsTr("Off, each app is one icon, as Windows combines taskbar buttons and hides labels.")
        keywords: "labels titles combine buttons"
    }
    SettingSwitch {
        path: "taskbar.badges"
        enabled: page.on
        iconPath: PIcons.badge
        iconDuo: PIcons.badgeDuo
        title: qsTr("Show badges on taskbar apps")
        description: qsTr("A red highlight and the number of new messages on an app that got a notification or unread messages since you last used it. Clicking the app clears them. An app on another workspace shows on the taskbar too: click it to go there.")
        keywords: "badge unread count notifications messages teams slack"
    }

    SettingSwitch {
        path: "taskbar.progress"
        enabled: page.on
        iconPath: PIcons.badge
        iconDuo: PIcons.badgeDuo
        title: qsTr("Show progress on taskbar apps")
        description: qsTr("An app's button fills in green while it downloads or copies, yellow when that is paused, red when it went wrong.")
        keywords: "progress download copy green bar"
    }

    SectionHeader { text: qsTr("Pinned apps") }
    PinnedList {
        path: "taskbar.pinned"
        iconPath: PIcons.pin
        iconDuo: PIcons.pinDuo
        title: qsTr("Pinned to the taskbar")
        keywords: "pin unpin pinned apps taskbar"
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        searchable: false
        iconPath: PIcons.start
        iconDuo: PIcons.startDuo
        title: qsTr("Start")
        description: qsTr("Layout, recent items, folders, pinned apps")
        onClicked: page.navigate("personalization/start")
    }
    LinkCard {
        searchable: false
        iconPath: PIcons.bar
        iconDuo: PIcons.barDuo
        title: qsTr("Bar background")
        description: qsTr("Opaque, glassy or none, in Colors")
        onClicked: page.navigate("personalization/colors")
    }
}
