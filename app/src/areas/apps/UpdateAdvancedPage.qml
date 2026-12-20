import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Advanced update options: the parts omarchy update does along the way,
// each on its own: AUR packages, firmware (fwupd), mise's dev tools, shell
// plugins from git, snapshots, and cleaning up (packages nothing needs, old
// package versions kept in the cache). Each runs in the floating terminal.
SettingsPage {
    id: page
    pageId: "updates/advanced"
    parentId: "updates"
    title: qsTr("Advanced options")
    description: qsTr("AUR, firmware, dev tools, plugins, snapshots, cleaning up")
    keywords: "advanced update aur firmware fwupd mise plugins orphans cache snapshot"

    property int aurInstalled: -1
    property int aurPending: -1
    property bool aurChecking: false
    property int orphans: -1
    property double cacheBytes: -1
    property bool hasMise: false
    property bool hasFwupd: false
    property bool hasSnapper: false
    property int gitPlugins: 0

    function refresh() {
        page.hasMise = sys.which("mise") !== ""
        page.hasFwupd = sys.which("fwupdmgr") !== ""
        page.hasSnapper = sys.which("snapper") !== ""
        sys.run(["pacman", "-Qmq"], (code, out) => page.aurInstalled = out.split("\n").filter(l => l.trim() !== "").length)
        sys.run(["pacman", "-Qdtq"], (code, out) => page.orphans = out.split("\n").filter(l => l.trim() !== "").length)
        sys.run(["du", "-sb", "/var/cache/pacman/pkg"], (code, out) => page.cacheBytes = Number(out.split(/\s/)[0]) || 0, 60000)
        page.gitPlugins = sys.list("~/.config/omarchy/plugins").filter(p => sys.exists("~/.config/omarchy/plugins/" + p + "/.git")).length
    }
    onShownChanged: if (shown) refresh()

    function inTerminal(command) { sys.terminal(command, () => page.refresh()) }

    SectionHeader { text: qsTr("More to update") }
    SettingsCard {
        iconPath: AppIcons.community
        title: qsTr("AUR packages")
        searchDescription: qsTr("Packages from the Arch User Repository, built on this computer")
        description: page.aurInstalled < 0 ? qsTr("Packages from the Arch User Repository, built on this computer")
                   : (page.aurInstalled === 1 ? qsTr("1 installed") : qsTr("%1 installed").arg(page.aurInstalled))
                     + (page.aurPending >= 0 ? "  ·  " + (page.aurPending === 0 ? qsTr("all up to date") : qsTr("updates: %1").arg(page.aurPending)) : "")
        keywords: "aur yay arch user repository update"
        BusyIndicator { visible: page.aurChecking; running: visible; implicitWidth: 22; implicitHeight: 22 }
        Button {
            text: qsTr("Check")
            flat: true
            enabled: !page.aurChecking && sys.which("yay") !== ""
            onClicked: {
                page.aurChecking = true
                sys.run(["yay", "-Qua"], (code, out) => {
                    page.aurPending = out.split("\n").filter(l => / -> /.test(l)).length
                    page.aurChecking = false
                }, 120000)
            }
        }
        Button {
            text: qsTr("Update")
            onClicked: page.inTerminal(["omarchy", "update", "aur", "pkgs"])
        }
    }
    SettingsCard {
        iconPath: AppIcons.chip
        iconDuo: AppIcons.chipDuo
        title: qsTr("Firmware")
        searchDescription: qsTr("Updates for the computer's own firmware and devices, from fwupd")
        description: page.hasFwupd ? qsTr("Updates for the computer's own firmware and devices, from fwupd")
                                   : qsTr("Updates for the computer's firmware. fwupd is installed the first time.")
        keywords: "firmware bios uefi fwupd lvfs"
        Button {
            text: qsTr("Check and update")
            onClicked: page.inTerminal(["omarchy", "update", "firmware"])
        }
    }
    SettingsCard {
        iconPath: AppIcons.tools
        title: qsTr("Development tools")
        searchDescription: qsTr("Languages and tools installed with mise: Node, Ruby, Python…")
        description: page.hasMise ? qsTr("Languages and tools installed with mise: Node, Ruby, Python…") : qsTr("mise isn't installed")
        keywords: "mise dev tools node ruby python go update"
        enabled: page.hasMise
        Button {
            text: qsTr("Update")
            onClicked: page.inTerminal(["omarchy", "update", "mise"])
        }
    }
    SettingsCard {
        iconPath: AppIcons.puzzle
        title: qsTr("Shell plugins")
        searchDescription: qsTr("Bar widgets and panels added from git")
        description: page.gitPlugins === 0 ? qsTr("No plugins from git: Omarchy's own update with it")
                   : page.gitPlugins === 1 ? qsTr("1 plugin from git") : qsTr("%1 plugins from git").arg(page.gitPlugins)
        keywords: "plugins shell bar widgets update git"
        Button {
            text: qsTr("Update")
            enabled: page.gitPlugins > 0
            onClicked: page.inTerminal(["omarchy", "plugin", "update"])
        }
    }

    SectionHeader { text: qsTr("Snapshots") }
    SettingsCard {
        iconPath: AppIcons.snapshot
        title: qsTr("System snapshots")
        searchDescription: qsTr("omarchy update takes one before it changes anything, to go back to")
        description: page.hasSnapper ? qsTr("omarchy update takes one before it changes anything. Each can be booted from the boot menu, or restored.")
                                     : qsTr("Snapshots need snapper, which this computer doesn't have")
        keywords: "snapshot snapper restore rollback btrfs backup"
        enabled: page.hasSnapper
        Button {
            text: qsTr("Show")
            flat: true
            onClicked: page.inTerminal(["omarchy", "snapshot", "list"])
        }
        Button {
            text: qsTr("Take one now")
            onClicked: page.inTerminal(["omarchy", "snapshot", "create"])
        }
    }

    SectionHeader { text: qsTr("Clean up") }
    SettingsCard {
        iconPath: AppIcons.broom
        title: qsTr("Packages nothing needs")
        searchDescription: qsTr("Packages installed for something since removed")
        description: page.orphans < 0 ? qsTr("Packages installed for something since removed")
                   : page.orphans === 0 ? qsTr("None") : page.orphans === 1 ? qsTr("1 package") : qsTr("%1 packages").arg(page.orphans)
        keywords: "orphans unused packages remove clean"
        Button {
            text: qsTr("Review and remove")
            enabled: page.orphans !== 0
            onClicked: page.inTerminal(["omarchy", "update", "orphan", "pkgs"])
        }
    }
    SettingsCard {
        iconPath: AppIcons.box
        title: qsTr("Package cache")
        searchDescription: qsTr("Old versions of packages kept to go back to")
        description: page.cacheBytes < 0 ? qsTr("Old versions of packages kept to go back to")
                   : qsTr("%1 of downloaded packages").arg(sys.formatBytes(page.cacheBytes))
        keywords: "package cache pacman clean prune disk space paccache"
        Button {
            text: qsTr("Remove old versions")
            onClicked: page.inTerminal(["omarchy", "update", "pkg", "prune"])
        }
    }
}
