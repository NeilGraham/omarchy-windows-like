import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "SystemIcons.js" as SysIcons

// System, as Windows 11 has it: this PC at the top (its name, to rename on
// About, and what it is), then a card for each of System's pages in
// Windows' order, leaving out what Omarchy has no counterpart for.
SettingsPage {
    id: page
    pageId: "system"
    title: qsTr("System")
    description: qsTr("Display, sound, notifications, power, storage")
    keywords: "pc computer device settings"

    property string model: ""
    property string storageFree: ""
    property string powerMode: ""

    function refresh() {
        const vendor = sys.readFile("/sys/class/dmi/id/sys_vendor").trim()
        const product = sys.readFile("/sys/class/dmi/id/product_name").trim()
        const generic = /^(To be filled|System Product Name|System manufacturer|Default string|O\.E\.M\.)/i
        // The maker as people say it: "MSI", not "Micro-Star International Co., Ltd.".
        const short = { "Micro-Star International Co., Ltd.": "MSI", "ASUSTeK COMPUTER INC.": "ASUS", "LENOVO": "Lenovo",
                        "Dell Inc.": "Dell", "Hewlett-Packard": "HP", "Gigabyte Technology Co., Ltd.": "Gigabyte", "Apple Inc.": "Apple" }
        const maker = short[vendor] || vendor.replace(/,? (Inc|Ltd|Co|Corp|Corporation|GmbH|LLC)\.?$/i, "")
        page.model = [generic.test(maker) ? "" : maker, generic.test(product) ? "" : product].filter(s => s !== "").join(" ")
        desktop.reload()
        // The system drive's room, as the Storage tile says it.
        sys.run(["df", "-B1", "--output=avail,size", "/"], (code, out) => {
            const numbers = out.trim().split("\n").pop().trim().split(/\s+/).map(Number)
            page.storageFree = code === 0 && numbers.length === 2 && numbers[1] > 0
                ? qsTr("%1 free of %2").arg(sys.formatBytes(numbers[0])).arg(sys.formatBytes(numbers[1])) : ""
        })
        sys.run(["powerprofilesctl", "get"], (code, out) => {
            const names = { "power-saver": qsTr("Best power efficiency"), "balanced": qsTr("Balanced"), "performance": qsTr("Best performance") }
            page.powerMode = code === 0 ? (names[out.trim()] || out.trim()) : ""
        })
    }
    onShownChanged: if (shown) refresh()

    PageHero {
        pictureWidth: 150
        pictureHeight: 104
        picture: DesktopPicture { id: desktop; anchors.fill: parent }
        title: sys.hostName
        subtitle: page.model
        actions: Button {
            text: qsTr("Rename")
            flat: true
            onClicked: page.navigate("system/about")
        }
        tiles: [
            HeroTile {
                iconPath: SysIcons.storage
                iconDuo: SysIcons.storageDuo
                title: qsTr("Storage")
                subtitle: page.storageFree
                clickable: true
                onClicked: page.navigate("system/storage")
            },
            HeroTile {
                iconPath: SysIcons.powerMode
                title: qsTr("Power mode")
                subtitle: page.powerMode
                visible: page.powerMode !== ""
                clickable: true
                onClicked: page.navigate("system/power")
            }
        ]
    }

    LinkCard {
        searchable: false
        iconPath: Icons.display
        title: qsTr("Display")
        description: qsTr("Monitors, brightness, night light, scale")
        onClicked: page.navigate("display")
    }
    LinkCard {
        searchable: false
        iconPath: SysIcons.sound
        iconDuo: SysIcons.soundDuo
        title: qsTr("Sound")
        description: qsTr("Volume levels, output, input, sound devices")
        onClicked: page.navigate("system/sound")
    }
    LinkCard {
        searchable: false
        iconPath: SysIcons.notifications
        iconDuo: SysIcons.notificationsDuo
        title: qsTr("Notifications")
        description: qsTr("Alerts from apps and system, do not disturb")
        onClicked: page.navigate("system/notifications")
    }
    LinkCard {
        searchable: false
        iconPath: SysIcons.power
        title: sys.laptop ? qsTr("Power & battery") : qsTr("Power")
        description: sys.laptop ? qsTr("Screen and sleep, battery usage, power mode")
                                : qsTr("Screen and sleep, power mode")
        onClicked: page.navigate("system/power")
    }
    LinkCard {
        searchable: false
        iconPath: SysIcons.storage
        iconDuo: SysIcons.storageDuo
        title: qsTr("Storage")
        description: qsTr("Storage space, drives, cleanup")
        onClicked: page.navigate("system/storage")
    }
    LinkCard {
        searchable: false
        iconPath: SysIcons.multitasking
        iconDuo: SysIcons.multitaskingDuo
        title: qsTr("Multitasking")
        description: qsTr("Snap windows, desktops, task switching")
        onClicked: page.navigate("system/multitasking")
    }
    LinkCard {
        searchable: false
        iconPath: SysIcons.recovery
        title: qsTr("Recovery")
        description: qsTr("Snapshots, advanced startup, reset")
        onClicked: page.navigate("system/recovery")
    }
    LinkCard {
        searchable: false
        iconPath: SysIcons.clipboard
        iconDuo: SysIcons.clipboardDuo
        title: qsTr("Clipboard")
        description: qsTr("Cut and copy history, clear")
        onClicked: page.navigate("system/clipboard")
    }
    LinkCard {
        searchable: false
        iconPath: SysIcons.fileExplorer
        iconDuo: SysIcons.fileExplorerDuo
        title: qsTr("File Explorer")
        description: qsTr("Right-click menu, Open with apps, file name extensions, hidden files")
        onClicked: page.navigate("system/file-explorer")
    }
    LinkCard {
        searchable: false
        iconPath: SysIcons.about
        title: qsTr("About")
        description: qsTr("Device specifications, rename PC, Omarchy specifications")
        onClicked: page.navigate("system/about")
    }
}
