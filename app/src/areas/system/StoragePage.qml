import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// Storage, as Windows 11 lays it out: how full the system drive is, what in
// the home folder takes the room, what can be cleaned up (the package cache
// with Omarchy's own prune, the trash), and every drive with its use, listed
// as This PC lists them (Drives::parseDrives over lsblk).
SettingsPage {
    id: page
    pageId: "system/storage"
    parentId: "system"
    title: qsTr("Storage")
    description: qsTr("Storage space, drives, cleanup")
    keywords: "disk space drive free full cleanup storage sense du"

    property var system: null           // { size, used, avail } of /
    property var drives: []
    property var sizes: ({})            // path -> bytes (-1 while counting)
    property int revision: 0

    readonly property string home: sys.home
    readonly property var folders: [
        { path: home + "/Downloads", title: qsTr("Downloads"), icon: Icons.downloads, open: true },
        { path: home + "/Documents", title: qsTr("Documents"), icon: Icons.documents, open: true },
        { path: home + "/Pictures", title: qsTr("Pictures"), icon: Icons.pictures, open: true },
        { path: home + "/Videos", title: qsTr("Videos"), icon: Icons.videos, open: true },
        { path: home + "/Music", title: qsTr("Music"), icon: Icons.music, open: true },
        { path: home + "/Desktop", title: qsTr("Desktop"), icon: Icons.display, open: true },
        { path: home + "/.cache", title: qsTr("Temporary files"), icon: SysIcons.cache, open: true,
          detail: qsTr("What apps keep to start faster; they make it again") }
    ]
    readonly property string trash: home + "/.local/share/Trash/files"
    readonly property string packageCache: "/var/cache/pacman/pkg"

    function refresh() {
        sys.run(["df", "-B1", "--output=size,used,avail", "/"], (code, out) => {
            const n = out.trim().split("\n").pop().trim().split(/\s+/).map(Number)
            page.system = code === 0 && n.length === 3 ? { size: n[0], used: n[1], avail: n[2] } : null
        })
        sys.run(["lsblk", "-J", "-b", "-o", systemConfig.lsblkColumns().join(",")], (code, out) => {
            page.drives = code === 0 ? systemConfig.parseDrives(out) : []
        })
        for (const f of folders)
            measure(f.path)
        measure(trash)
        measure(packageCache)
    }

    // du for one folder, its own drive only; -1 until it answers.
    function measure(path) {
        if (!sys.exists(path)) {
            setSize(path, 0)
            return
        }
        if (page.sizes[path] === undefined)
            setSize(path, -1)
        sys.run(["du", "-sb", "--one-file-system", path], (code, out) => {
            const bytes = Number(out.trim().split(/\s+/)[0])
            // du says 1 when a few files couldn't be read; the total stands.
            setSize(path, (code === 0 || code === 1) && !isNaN(bytes) ? bytes : 0)
        }, 120000)
    }

    function setSize(path, bytes) {
        const next = Object.assign({}, page.sizes)
        next[path] = bytes
        page.sizes = next
    }

    function sizeText(path) {
        const b = page.sizes[path]
        return b === undefined || b < 0 ? qsTr("Counting…") : sys.formatBytes(b)
    }

    onShownChanged: if (shown) refresh()

    // A bar of how full something is.
    component UsageBar: Rectangle {
        property real fraction: 0
        Layout.fillWidth: true
        implicitHeight: 6
        radius: 3
        color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
        Rectangle {
            width: parent.width * Math.max(0, Math.min(1, parent.fraction))
            height: parent.height
            radius: parent.radius
            color: parent.fraction > 0.9 ? theme.danger : theme.accent
        }
    }

    // ---------- The system drive ----------

    SettingsCard {
        iconPath: Icons.systemDrive
        title: qsTr("System drive")
        description: page.system ? qsTr("%1 used of %2 · %3 free").arg(sys.formatBytes(page.system.used))
                                       .arg(sys.formatBytes(page.system.size)).arg(sys.formatBytes(page.system.avail)) : ""
        searchDescription: qsTr("How full the drive Omarchy is on is")
        keywords: "c drive system disk used free capacity"
        below: UsageBar {
            Layout.leftMargin: 38
            Layout.topMargin: 2
            fraction: page.system && page.system.size > 0 ? page.system.used / page.system.size : 0
        }
    }

    InfoBar {
        visible: page.system !== null && page.system.size > 0 && page.system.avail / page.system.size < 0.1
        severity: "warning"
        title: qsTr("Your system drive is almost full")
        text: qsTr("Updates need room to install. Clean up the package cache or move some files.")
    }

    // ---------- Home ----------

    SectionHeader { text: qsTr("Your files") }

    Repeater {
        model: page.folders
        SettingsCard {
            id: folderCard
            required property var modelData
            searchable: false
            clickable: true
            iconPath: modelData.icon
            title: modelData.title
            description: modelData.detail || modelData.path.replace(page.home, "~")
            onClicked: sys.openUrl("file://" + modelData.path)
            Label {
                text: page.sizeText(folderCard.modelData.path)
                opacity: 0.8
            }
            Icon { path: Icons.chevron; color: Material.foreground; opacity: 0.7; size: 16; mirrorable: true }
            below: UsageBar {
                Layout.leftMargin: 38
                visible: page.system !== null && (page.sizes[folderCard.modelData.path] || 0) > 0
                fraction: page.system ? Math.max(0.005, (page.sizes[folderCard.modelData.path] || 0) / page.system.size) : 0
            }
        }
    }

    // ---------- Cleanup ----------

    SectionHeader { text: qsTr("Cleanup recommendations") }

    SettingsCard {
        iconPath: SysIcons.packages
        title: qsTr("Package cache")
        description: qsTr("Copies of every package Omarchy has installed or updated: %1. Cleaning up keeps the two newest of each, so you can still go back a version.").arg(page.sizeText(page.packageCache))
        searchDescription: qsTr("Old package downloads that updates leave behind")
        keywords: "pacman cache paccache prune clean packages downloads updates free space"
        Button {
            text: qsTr("Clean up")
            onClicked: confirm.ask({
                title: qsTr("Clean up the package cache?"),
                text: qsTr("Omarchy removes all but the two newest copies of each package. This runs in a terminal and asks for your password."),
                confirmText: qsTr("Clean up"),
                accepted: () => sys.terminal(["omarchy-update-pkg-prune"], () => page.measure(page.packageCache))
            })
        }
    }

    SettingsCard {
        iconPath: SysIcons.trash
        iconDuo: SysIcons.trashDuo
        title: qsTr("Trash")
        description: qsTr("Files you deleted, kept until you empty it: %1").arg(page.sizeText(page.trash))
        searchDescription: qsTr("Files you deleted, kept until you empty it")
        keywords: "trash recycle bin empty deleted files"
        Button {
            text: qsTr("Empty trash")
            enabled: (page.sizes[page.trash] || 0) > 0
            onClicked: confirm.ask({
                title: qsTr("Empty the trash?"),
                text: qsTr("Everything in the trash is deleted for good."),
                confirmText: qsTr("Empty trash"),
                accepted: () => sys.run(["gio", "trash", "--empty"], () => page.measure(page.trash))
            })
        }
    }

    // ---------- Drives ----------

    SectionHeader {
        visible: page.drives.length > 0
        text: qsTr("Drives")
    }

    Repeater {
        model: page.drives
        SettingsCard {
            id: driveCard
            required property var modelData
            readonly property bool measured: modelData.size > 0 && modelData.used >= 0
            searchable: false
            clickable: modelData.mounted === true
            iconPath: Icons.forItem(modelData)
            title: modelData.title
            description: [modelData.model || "",
                          measured ? qsTr("%1 free of %2").arg(sys.formatBytes(modelData.free)).arg(sys.formatBytes(modelData.size))
                                   : modelData.size > 0 ? sys.formatBytes(modelData.size) : "",
                          modelData.locked ? qsTr("Locked") : !modelData.mounted ? qsTr("Not mounted") : "",
                          modelData.fstype || ""].filter(s => s !== "").join(" · ")
            onClicked: sys.openUrl("file://" + modelData.mount)
            below: UsageBar {
                Layout.leftMargin: 38
                visible: driveCard.measured
                fraction: driveCard.measured ? driveCard.modelData.used / driveCard.modelData.size : 0
            }
        }
    }

    LinkCard {
        iconPath: SysIcons.snapshot
        title: qsTr("System snapshots")
        description: qsTr("Snapshots taken before each update, on the system drive")
        keywords: "snapshots snapper btrfs restore"
        onClicked: page.navigate("system/recovery")
    }

    ConfirmDialog { id: confirm }
}
