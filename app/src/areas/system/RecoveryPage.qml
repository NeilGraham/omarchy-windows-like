import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// Recovery, as Windows 11 has it, with Omarchy's own ways back: the system
// snapshots it takes before every update (omarchy-snapshot, which needs the
// password, so in a terminal), restarting into the firmware settings
// (omarchy-system firmware), and the factory reset (omarchy-system-factory-
// reset, which asks for "reset" to be typed as well). Each asks first.
SettingsPage {
    id: page
    pageId: "system/recovery"
    parentId: "system"
    title: qsTr("Recovery")
    description: qsTr("Snapshots, advanced startup, reset")
    keywords: "recovery restore snapshot rollback undo update firmware bios uefi reset factory"

    readonly property bool snapper: sys.which("snapper") !== ""
    property bool firmware: false
    property string backend: ""
    // The snapshot the PC was started from, if it was: its number.
    property string booted: ""

    function refresh() {
        const cmdline = sys.readFile("/proc/cmdline")
        const m = cmdline.match(/subvol=[^ ,]*\/\.snapshots\/(\d+)\/snapshot/)
        page.booted = m ? m[1] : ""
        sys.run(["omarchy-boot-backend"], (code, out) => page.backend = code === 0 ? out.trim() : "")
        sys.run(["busctl", "call", "org.freedesktop.login1", "/org/freedesktop/login1",
                 "org.freedesktop.login1.Manager", "CanRebootToFirmwareSetup"],
                (code, out) => page.firmware = code === 0 && out.trim() === "s \"yes\"")
    }
    onShownChanged: if (shown) refresh()

    InfoBar {
        text: qsTr("If something isn't working, a snapshot from before the last update can put the system back as it was.")
    }

    SectionHeader { text: qsTr("Recovery options") }

    SettingsCard {
        visible: page.snapper
        searchable: page.snapper
        iconPath: SysIcons.snapshot
        iconDuo: SysIcons.snapshotDuo
        title: qsTr("System snapshots")
        description: qsTr("Omarchy saves the system before every update. Your home folder isn't in them, so going back keeps your files.")
        keywords: "snapshot snapper btrfs backup list create"
        Button {
            text: qsTr("See snapshots")
            flat: true
            onClicked: sys.terminal(["omarchy-snapshot", "list"])
        }
        Button {
            text: qsTr("Create")
            onClicked: confirm.ask({
                title: qsTr("Create a snapshot?"),
                text: qsTr("Omarchy saves the system as it is now, to go back to later. This runs in a terminal and asks for your password."),
                confirmText: qsTr("Create"),
                accepted: () => sys.terminal(["omarchy-snapshot", "create"])
            })
        }
    }

    SettingsCard {
        visible: page.snapper
        searchable: page.snapper
        iconPath: SysIcons.recovery
        title: qsTr("Go back")
        description: page.booted !== "" ? qsTr("You started from snapshot %1. Restore it to keep the system as it is in it.").arg(page.booted)
                   : page.backend === "systemd-boot" ? qsTr("Pick a snapshot to put the system back as it was then.")
                   : qsTr("Restart, pick a snapshot under Snapshots in the boot menu, then come back here to keep it.")
        searchDescription: qsTr("Put the system back as it was before an update")
        keywords: "go back rollback restore snapshot previous version undo update"
        Button {
            text: qsTr("Restore")
            enabled: page.booted !== "" || page.backend === "systemd-boot"
            onClicked: confirm.ask({
                title: qsTr("Restore a snapshot?"),
                text: qsTr("The system goes back to the snapshot, and everything installed or changed outside your home folder since then is undone. Omarchy restarts the PC to finish. This runs in a terminal and asks for your password."),
                confirmText: qsTr("Restore"),
                optionText: qsTr("I understand what's installed since then is undone"),
                accepted: checked => { if (checked) sys.terminal(["omarchy-snapshot", "restore"]) }
            })
        }
    }

    SettingsCard {
        iconPath: SysIcons.firmware
        iconDuo: SysIcons.firmwareDuo
        title: qsTr("Advanced startup")
        description: page.firmware ? qsTr("Restart into the firmware settings (UEFI/BIOS) to change how the PC starts")
                                   : qsTr("This PC can't be asked to restart into its firmware settings. Press its setup key (often Del or F2) while it starts.")
        searchDescription: qsTr("Restart into the firmware settings (UEFI/BIOS)")
        keywords: "advanced startup uefi bios firmware setup boot restart secure boot"
        Button {
            text: qsTr("Restart now")
            enabled: page.firmware
            onClicked: confirm.ask({
                title: qsTr("Restart into the firmware settings?"),
                text: qsTr("Your apps are closed and the PC restarts into its UEFI settings. Save your work first."),
                confirmText: qsTr("Restart now"),
                accepted: () => sys.run(["omarchy-system", "firmware"])
            })
        }
    }

    SettingsCard {
        iconPath: SysIcons.reset
        title: qsTr("Reset this PC")
        description: qsTr("Erase everything and return to a fresh Omarchy, as installed, before handing the PC on. Only for a PC installed from the Omarchy ISO.")
        keywords: "reset factory erase wipe reinstall fresh start sell"
        Button {
            text: qsTr("Reset PC")
            onClicked: confirm.ask({
                title: qsTr("Reset this PC?"),
                text: qsTr("Every user, file, app and setting on this PC is erased, and it starts again as freshly installed, with no account. This can't be undone. Omarchy explains each step in a terminal and asks you to type \"reset\" before anything is erased."),
                confirmText: qsTr("Continue"),
                optionText: qsTr("I've copied everything I want to keep somewhere else"),
                accepted: checked => { if (checked) sys.terminal(["sudo", "omarchy-system-factory-reset"]) }
            })
        }
    }

    ConfirmDialog { id: confirm }
}
