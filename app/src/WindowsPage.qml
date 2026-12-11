import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

SettingsPage {
    pageId: "package/windows"
    parentId: "package"
    title: qsTr("Windows & tabs")

    SectionHeader { text: qsTr("Windows") }
    SettingChoice {
        path: "general.defaultLayout"
        title: qsTr("Default workspace layout")
        description: qsTr("For workspaces without one of their own. Windows has the taskbar and Start; the others are Omarchy's, with its bar and dock. Super + L switches one workspace.")
        keywords: "layout workspace windows tiling floating scrolling default super l mode"
        options: [{ value: "windows", label: qsTr("Windows") }, { value: "dwindle", label: qsTr("Tiling") },
                  { value: "floating", label: qsTr("Floating") }, { value: "scrolling", label: qsTr("Scrolling") }]
    }
    SettingSwitch {
        path: "resizing.sides"
        title: qsTr("Resize from any side")
        description: qsTr("Dragging a side resizes in that direction only, and the top edge above the title bar resizes too.")
    }
    SettingSwitch {
        path: "resizing.joint"
        title: qsTr("Resize snapped windows together")
        description: qsTr("Windows side by side (or one above another) share the edge between them: drag it and both resize. The cursor shows a split arrow there.")
    }

    SettingSwitch {
        path: "general.taskManager"
        title: qsTr("Ctrl + Shift + Esc opens Task Manager")
        description: qsTr("As on Windows: what is running, and how busy the processor, memory, disks, network and graphics cards are.")
        keywords: "task manager processes performance activity monitor shortcut key"
    }

    // Which file manager folders open in, from anywhere.
    SectionHeader { text: qsTr("Files") }
    SettingChoice {
        path: "files.fileManager"
        title: qsTr("Open folders with")
        description: qsTr("File Explorer, laid out like Windows', or Omarchy's Files. Folders opened from other apps, their Show in folder, and Super + E all go to the one picked.")
        keywords: "file explorer files folio file manager folders default open show in folder super e"
        options: [{ value: "explorer", label: qsTr("File Explorer") }, { value: "files", label: qsTr("Files") }]
    }

    SectionHeader { text: qsTr("Tabs") }
    SettingSwitch {
        path: "tabs.enabled"
        title: qsTr("Tabs")
        description: qsTr("Tabs in the title bar for any window, with close buttons, + and scrolling.")
    }
    SettingSwitch {
        path: "tabs.terminalShortcuts"
        title: qsTr("Mac Terminal shortcuts in foot")
        description: qsTr("Ctrl + T, Ctrl + W, Ctrl + 1 to 9 and Ctrl + Tab. Other apps keep these keys.")
    }
    SettingSwitch {
        path: "tabs.terminalNames"
        title: qsTr("Name terminal tabs after what runs in them")
        description: qsTr("The folder, or the program running, instead of the window title.")
    }

    // Where Windows has it: Accessibility > Visual effects.
    SectionHeader { text: qsTr("Visual effects") }
    SettingSwitch {
        path: "animations.enabled"
        title: qsTr("Animation effects")
        description: qsTr("Snapped windows glide into place, the snap preview and layouts fade in and out, and Start slides up from the taskbar. Off, they appear at once.")
        keywords: "animations motion movement fade slide reduce visual effects"
    }
}
