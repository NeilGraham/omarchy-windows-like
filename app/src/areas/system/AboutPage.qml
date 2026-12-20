import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// About, as Windows 11 has it: the PC's name (renamed with Omarchy's
// omarchy-setup-hostname, which needs the password, so in a terminal), what
// it's made of (from /proc, /sys and lspci), and which Omarchy it runs
// (omarchy-version, its channel, the kernel and Hyprland), each to copy.
SettingsPage {
    id: page
    pageId: "system/about"
    parentId: "system"
    title: qsTr("About")
    description: qsTr("Device specifications, rename PC, Omarchy specifications")
    keywords: "about pc specs specifications computer name hostname rename version processor ram memory graphics"

    property string model: ""
    property string cpu: ""
    property string ram: ""
    property var gpus: []
    property string storage: ""
    property string arch: ""
    property string version: ""
    property string channel: ""
    property string kernel: ""
    property string hyprland: ""
    property string upgraded: ""
    property string copied: ""

    readonly property var deviceRows: [
        [qsTr("Device name"), sys.hostName],
        [qsTr("Model"), page.model],
        [qsTr("Processor"), page.cpu],
        [qsTr("Installed RAM"), page.ram],
        [qsTr("Graphics"), page.gpus.join("\n")],
        [qsTr("Storage"), page.storage],
        [qsTr("System type"), page.arch]
    ].filter(r => r[1] !== "")
    readonly property var omarchyRows: [
        [qsTr("Edition"), "Omarchy"],
        [qsTr("Version"), page.version],
        [qsTr("Channel"), page.channel],
        [qsTr("Kernel"), page.kernel],
        [qsTr("Hyprland"), page.hyprland],
        [qsTr("Packages updated"), page.upgraded]
    ].filter(r => r[1] !== "")

    function refresh() {
        // The maker as people say it: "MSI", not "Micro-Star International Co., Ltd.".
        const vendor = sys.readFile("/sys/class/dmi/id/sys_vendor").trim()
        const product = sys.readFile("/sys/class/dmi/id/product_name").trim()
        const generic = /^(To be filled|System Product Name|System manufacturer|Default string|O\.E\.M\.)/i
        const short = { "Micro-Star International Co., Ltd.": "MSI", "ASUSTeK COMPUTER INC.": "ASUS", "LENOVO": "Lenovo",
                        "Dell Inc.": "Dell", "HP": "HP", "Hewlett-Packard": "HP", "Gigabyte Technology Co., Ltd.": "Gigabyte",
                        "Framework": "Framework", "Apple Inc.": "Apple" }
        const maker = short[vendor] || vendor.replace(/,? (Inc|Ltd|Co|Corp|Corporation|GmbH|LLC)\.?$/i, "")
        page.model = [generic.test(maker) ? "" : maker, generic.test(product) ? "" : product].filter(s => s !== "").join(" ")

        const cpuinfo = sys.readFile("/proc/cpuinfo")
        const name = (cpuinfo.match(/^model name\s*:\s*(.+)$/m) || cpuinfo.match(/^Model\s*:\s*(.+)$/m) || [])[1] || ""
        const threads = (cpuinfo.match(/^processor\s*:/gm) || []).length
        page.cpu = name.trim().replace(/\s+/g, " ") + (threads > 0 ? qsTr(" · %1 threads").arg(threads) : "")

        // Installed: the memory the firmware maps (its blocks); usable: what's left for Omarchy.
        const total = Number((sys.readFile("/proc/meminfo").match(/^MemTotal:\s*(\d+)/m) || [])[1] || 0) * 1024
        const block = parseInt(sys.readFile("/sys/devices/system/memory/block_size_bytes").trim(), 16)
        const blocks = sys.list("/sys/devices/system/memory", ["memory*"]).length
        const installed = block > 0 && blocks > 0 && block * blocks >= total ? block * blocks : 0
        page.ram = installed > 0 ? qsTr("%1 (%2 usable)").arg(sys.formatBytes(installed)).arg(sys.formatBytes(total))
                                 : total > 0 ? sys.formatBytes(total) : ""

        sys.run(["lspci", "-mm"], (code, out) => {
            const makers = [[/nvidia/i, "NVIDIA"], [/advanced micro devices|amd/i, "AMD"], [/intel/i, "Intel"], [/apple/i, "Apple"]]
            page.gpus = code !== 0 ? [] : out.split("\n").filter(l => /"(VGA compatible controller|3D controller|Display controller)"/.test(l)).map(l => {
                const f = l.match(/"[^"]*"/g).map(s => s.slice(1, -1))
                const vendorName = (makers.find(m => m[0].test(f[1])) || [null, f[1]])[1]
                const device = (f[2].match(/\[([^\]]+)\]/) || [null, f[2]])[1]
                return vendorName + " " + device
            })
        })
        sys.run(["lsblk", "-d", "-b", "-n", "-o", "SIZE,TYPE,MODEL"], (code, out) => {
            const disks = code !== 0 ? [] : out.split("\n").map(l => l.trim().split(/\s+/)).filter(p => p[1] === "disk" && Number(p[0]) > 0)
            const sum = disks.reduce((a, p) => a + Number(p[0]), 0)
            page.storage = disks.length === 0 ? ""
                : disks.length === 1 ? sys.formatBytes(sum)
                : qsTr("%1 on %2 drives").arg(sys.formatBytes(sum)).arg(disks.length)
        })
        sys.run(["uname", "-m"], (code, out) => {
            const m = out.trim()
            page.arch = m === "x86_64" ? qsTr("64-bit, x86-64 processor") : m === "aarch64" ? qsTr("64-bit, ARM processor") : m
        })
        sys.run(["uname", "-r"], (code, out) => page.kernel = code === 0 ? out.trim() : "")
        sys.run(["omarchy-version"], (code, out) => page.version = code === 0 ? out.trim() : "")
        sys.run(["omarchy-version-channel"], (code, out) => {
            const names = { stable: qsTr("Stable"), rc: qsTr("Release candidate"), edge: qsTr("Edge") }
            page.channel = code === 0 ? (names[out.trim()] || out.trim()) : ""
        })
        sys.run(["omarchy-version-pkgs"], (code, out) => page.upgraded = code === 0 ? out.trim() : "")
        sys.runJson(["hyprctl", "version", "-j"], (ok, v) => page.hyprland = ok && v ? String(v.version || v.tag || "") : "")
    }
    onShownChanged: if (shown) { copied = ""; refresh() }

    function copy(which, rows) {
        const text = rows.map(r => r[0] + "\t" + r[1].replace(/\n/g, ", ")).join("\n")
        sys.run(["wl-copy", "--", text], code => page.copied = code === 0 ? which : "")
    }

    // ---------- The name ----------

    PageHero {
        pictureWidth: 120
        pictureHeight: 84
        picture: DesktopPicture { anchors.fill: parent; windows: false }
        title: sys.hostName
        subtitle: page.model
        actions: Button {
            text: qsTr("Rename this PC")
            onClicked: renameDialog.open()
        }
    }

    // ---------- Device specifications ----------

    ExpanderCard {
        iconPath: SysIcons.about
        iconDuo: SysIcons.aboutDuo
        title: qsTr("Device specifications")
        searchDescription: qsTr("Processor, memory, graphics, storage")
        keywords: "specs processor cpu ram memory graphics gpu storage model system type"
        expanded: true

        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 38
            columns: 2
            columnSpacing: 32
            rowSpacing: 8
            Repeater {
                model: page.deviceRows.reduce((all, r) => all.concat(r), [])
                Label {
                    required property var modelData
                    required property int index
                    text: modelData
                    opacity: index % 2 === 0 ? 0.65 : 1
                    Layout.alignment: Qt.AlignTop
                    Layout.fillWidth: index % 2 === 1
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }
            }
        }
        RowLayout {
            Layout.leftMargin: 30
            spacing: 8
            Button {
                text: qsTr("Copy")
                flat: true
                onClicked: page.copy("device", page.deviceRows)
            }
            Label {
                visible: page.copied === "device"
                text: qsTr("Copied")
                opacity: 0.7
            }
        }
    }

    // ---------- Omarchy specifications ----------

    ExpanderCard {
        iconPath: SysIcons.omarchy
        title: qsTr("Omarchy specifications")
        searchDescription: qsTr("Version, channel, kernel, Hyprland")
        keywords: "omarchy version channel kernel linux hyprland build edition"
        expanded: true

        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 38
            columns: 2
            columnSpacing: 32
            rowSpacing: 8
            Repeater {
                model: page.omarchyRows.reduce((all, r) => all.concat(r), [])
                Label {
                    required property var modelData
                    required property int index
                    text: modelData
                    opacity: index % 2 === 0 ? 0.65 : 1
                    Layout.fillWidth: index % 2 === 1
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                }
            }
        }
        RowLayout {
            Layout.leftMargin: 30
            spacing: 8
            Button {
                text: qsTr("Copy")
                flat: true
                onClicked: page.copy("omarchy", page.omarchyRows)
            }
            Label {
                visible: page.copied === "omarchy"
                text: qsTr("Copied")
                opacity: 0.7
            }
        }
    }

    SectionHeader { text: qsTr("Related") }

    LinkCard {
        external: true
        iconPath: SysIcons.terminal
        title: qsTr("System information")
        description: qsTr("Omarchy's About, with everything fastfetch knows about this PC")
        keywords: "fastfetch neofetch system information about omarchy"
        onClicked: sys.launch(["omarchy-launch-about"])
    }

    LinkCard {
        visible: sys.which("omarchy-launch-manual") !== ""
        external: true
        iconPath: Icons.documents
        title: qsTr("Omarchy manual")
        description: qsTr("How to use Omarchy, in your language")
        keywords: "manual help documentation guide"
        onClicked: sys.launch(["omarchy-launch-manual"])
    }

    LinkCard {
        iconPath: Icons.updates
        title: qsTr("Updates")
        description: qsTr("Update Omarchy, its packages and the firmware")
        keywords: "update upgrade"
        searchable: false
        onClicked: page.navigate("updates")
    }

    // ---------- Rename ----------

    Dialog {
        id: renameDialog
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        width: Math.min(460, parent ? parent.width - 32 : 460)
        title: qsTr("Rename your PC")
        // The rule Omarchy's installer and omarchy-setup-hostname hold names to.
        readonly property bool valid: /^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$/.test(nameField.text)
        onOpened: {
            nameField.text = sys.hostName
            nameField.selectAll()
            nameField.forceActiveFocus()
        }
        onAccepted: {
            if (!valid || nameField.text === sys.hostName)
                return
            sys.terminal(["omarchy-setup-hostname", nameField.text], () => sys.refreshUser())
        }

        ColumnLayout {
            width: parent.width
            spacing: 10
            Label {
                Layout.fillWidth: true
                text: qsTr("Current PC name: %1").arg(sys.hostName)
                opacity: 0.7
            }
            TextField {
                id: nameField
                Layout.fillWidth: true
                placeholderText: qsTr("New name")
                maximumLength: 63
                onAccepted: if (renameDialog.valid) renameDialog.accept()
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pixelSize: 13
                color: nameField.text !== "" && !renameDialog.valid ? theme.danger : Material.foreground
                opacity: nameField.text !== "" && !renameDialog.valid ? 1 : 0.65
                text: qsTr("Letters, numbers and hyphens, not starting or ending with a hyphen. Other devices on the network see this name. Renaming asks for your password in a terminal.")
            }
        }

        footer: DialogButtonBox {
            Button {
                text: qsTr("Rename")
                highlighted: true
                enabled: renameDialog.valid && nameField.text !== sys.hostName
                DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
            }
            Button {
                text: qsTr("Cancel")
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
            }
        }
    }
}
