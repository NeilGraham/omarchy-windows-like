import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// Multitasking, as Windows 11 groups it: snapping (the plugin's snapping
// settings, here as Windows has them), desktops and switching between
// windows, with what Omarchy's workspaces (the desktops) and keys do.
SettingsPage {
    id: page
    pageId: "system/multitasking"
    parentId: "system"
    title: qsTr("Multitasking")
    description: qsTr("Snap windows, desktops, task switching")
    keywords: "multitasking snap desktops workspaces alt tab task view switch windows"

    property int desktops: 0
    property string current: ""

    function refresh() {
        sys.runJson(["hyprctl", "workspaces", "-j"], (ok, list) => {
            // A list from C++, not quite a JS array: Array.from makes it one.
            page.desktops = ok && list ? Array.from(list).filter(w => w.id >= 1).length : 0
        })
        sys.runJson(["hyprctl", "activeworkspace", "-j"], (ok, w) => page.current = ok && w && w.id >= 1 ? String(w.name || w.id) : "")
    }
    onShownChanged: if (shown) refresh()

    component SnapSwitch: SettingSwitch {
        Layout.fillWidth: true
        Layout.leftMargin: 22
    }

    // The plugin's snapping (snapping.* and general.superZ), each kind its
    // own switch, as Windows lists them under Snap windows.
    ExpanderCard {
        id: snap
        expanded: true
        // Search finds each switch inside, too.
        property bool searchChildren: true
        iconPath: Icons.snapping
        title: qsTr("Snap windows")
        description: qsTr("Drag a window to an edge or corner, snap layouts, snap assist")
        keywords: "snap layouts assist edges corners maximize drag"

        SnapSwitch {
            path: "snapping.edges"
            title: qsTr("Snap to the left or right half")
            description: qsTr("Drag a window to the left or right edge of the screen.")
        }
        SnapSwitch {
            path: "snapping.corners"
            title: qsTr("Snap to a quarter")
            description: qsTr("Drag a window into a corner.")
        }
        SnapSwitch {
            path: "snapping.topMaximizes"
            title: qsTr("Maximize at the top")
            description: qsTr("Drag a window to the top edge of the screen.")
        }
        SnapSwitch {
            path: "snapping.fillSpace"
            title: qsTr("Fill the space beside other windows")
            description: qsTr("Snapped next to a window that stands the full height (snapped, or stretched top to bottom), a window fills the room beside it instead of exactly half.")
        }
        SnapSwitch {
            path: "snapping.stretch"
            title: qsTr("Stretch to full height")
            description: qsTr("Drag a window's top or bottom border to the edge of the screen.")
        }
        SnapSwitch {
            path: "snapping.gaps"
            title: qsTr("Leave gaps between snapped windows")
            description: qsTr("Off, snapped windows meet each other and the edges of the screen, as on Windows. On, they keep the gaps set in Hyprland.")
        }
        SnapSwitch {
            path: "snapping.restoreSize"
            title: qsTr("Restore the size when dragged away")
            description: qsTr("A snapped window dragged off its spot gets its old size back.")
        }
        SnapSwitch {
            path: "snapping.picker"
            title: qsTr("Snap layouts")
            description: qsTr("Drag a window to the top to pick a layout: halves, thirds, quarters and more.")
        }
        SnapSwitch {
            path: "general.superZ"
            title: qsTr("Super + Z opens snap layouts")
        }
        SnapSwitch {
            path: "snapping.assist"
            title: qsTr("Snap assist")
            description: qsTr("After a window snaps, pick windows for the rest of the layout.")
        }
    }

    SectionHeader { text: qsTr("Desktops") }

    SettingsCard {
        iconPath: SysIcons.desktops
        iconDuo: SysIcons.desktopsDuo
        title: qsTr("Desktops")
        description: page.desktops > 0
            ? qsTr("Each of Omarchy's workspaces is a desktop with its own windows. Desktops in use: %1. You're on desktop %2.").arg(page.desktops).arg(page.current)
            : qsTr("Each of Omarchy's workspaces is a desktop with its own windows.")
        searchDescription: qsTr("Each of Omarchy's workspaces is a desktop with its own windows")
        keywords: "virtual desktops workspaces task view"
    }

    LinkCard {
        iconPath: Icons.taskbar
        title: qsTr("Desktops on the taskbar")
        description: qsTr("The desktop button beside Start, to see, add and switch desktops")
        keywords: "task view button taskbar workspaces desktops"
        onClicked: page.navigate("personalization/taskbar")
    }

    SectionHeader { text: qsTr("Switching") }

    SettingsCard {
        iconPath: SysIcons.altTab
        title: qsTr("Alt + Tab")
        description: qsTr("On a Windows desktop, a picture of each open window to pick from. On Omarchy's layouts, the next window.")
        keywords: "alt tab switcher switch windows task switching"
    }

    ExpanderCard {
        iconPath: SysIcons.keyboard
        title: qsTr("Keyboard shortcuts")
        description: qsTr("Move between desktops and windows")
        keywords: "keys shortcuts workspace switch move window super number tab"

        Repeater {
            model: [
                [qsTr("Super + 1 to 9"), qsTr("Go to that desktop")],
                [qsTr("Super + Shift + 1 to 9"), qsTr("Move the window to that desktop")],
                [qsTr("Super + Tab"), qsTr("Next desktop")],
                [qsTr("Super + Shift + Tab"), qsTr("Previous desktop")],
                [qsTr("Super + Ctrl + Tab"), qsTr("The desktop you were on before")],
                [qsTr("Alt + Tab"), qsTr("Switch windows")],
                [qsTr("Super + L"), qsTr("Change how this desktop arranges its windows")],
                [qsTr("Super + S"), qsTr("Show or hide the scratchpad")],
                [qsTr("Ctrl + Alt + Tab"), qsTr("Next display")]
            ]
            RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Layout.leftMargin: 38
                spacing: 16
                Label { text: parent.modelData[0]; Layout.preferredWidth: 200; font.weight: Font.DemiBold }
                Label { text: parent.modelData[1]; Layout.fillWidth: true; opacity: 0.75; wrapMode: Text.WordWrap }
            }
        }
    }
}
