import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons

// Home, as on Windows 11: this PC at the top with how it's connected and
// whether it's up to date, then the settings people come for most.
SettingsPage {
    id: page
    pageId: "home"
    title: qsTr("Home")
    keywords: "start overview"

    property string model: ""
    property string network: ""
    property string themeName: ""
    property string update: ""

    function refresh() {
        const vendor = sys.readFile("/sys/class/dmi/id/sys_vendor").trim()
        const product = sys.readFile("/sys/class/dmi/id/product_name").trim()
        const generic = /^(To be filled|System Product Name|Default string|Not Applicable)/i
        // "Micro-Star International Co., Ltd." -> "MSI"; "LENOVO" -> "Lenovo".
        const short = { "Micro-Star International Co., Ltd.": "MSI", "ASUSTeK COMPUTER INC.": "ASUS", "LENOVO": "Lenovo",
                        "Dell Inc.": "Dell", "HP": "HP", "Hewlett-Packard": "HP", "Framework": "Framework", "Apple Inc.": "Apple" }
        const maker = short[vendor] || vendor.replace(/,? (Inc|Ltd|Co|Corp|Corporation|GmbH|LLC)\.?$/i, "").replace(/,? Co\.?$/i, "")
        page.model = [generic.test(maker) ? "" : maker, generic.test(product) ? "" : product].filter(s => s !== "").join(" ")
        desktop.reload()
        sys.run(["omarchy", "theme", "current"], (code, out) => { if (code === 0) page.themeName = out.trim() })
        // "wifi\twlan0\tHome 5G", "ethernet\tenp7s0", or nothing when offline.
        sys.run(["omarchy", "network", "status"], (code, out) => {
            const parts = out.trim().split("\t")
            page.network = code !== 0 || parts[0] === "" ? qsTr("Not connected")
                         : parts[0] === "wifi" ? (parts[2] || qsTr("Wi-Fi"))
                         : parts[0] === "ethernet" ? qsTr("Ethernet") : parts[0]
        })
        readUpdates()
    }

    // Whether updates are waiting: from what the Updates page found last
    // (~/.cache/windows-like-settings/updates.json), since asking means
    // downloading the package lists. Asked here only when that is missing or
    // older than six hours, and then once.
    readonly property string updatesFile: "~/.cache/windows-like-settings/updates.json"
    property bool askedForUpdates: false
    function readUpdates() {
        let last = null
        try { last = JSON.parse(sys.readFile(updatesFile)) } catch (e) {}
        if (last && typeof last.checked === "number") {
            const when = new Date(last.checked * 1000)
            page.update = last.available ? qsTr("Updates available") : qsTr("Up to date")
            if (Date.now() / 1000 - last.checked < 6 * 3600)
                return
            page.update += " · " + qsTr("checked %1").arg(when.toLocaleDateString(Qt.locale(), Locale.ShortFormat))
        }
        if (askedForUpdates)
            return
        askedForUpdates = true
        sys.run(["omarchy", "update", "available"], (code, out) => {
            const lines = out.trim().split("\n").filter(l => l !== "")
            const available = code === 0
            page.update = available ? qsTr("Updates available") : qsTr("Up to date")
            sys.writeFile(updatesFile, JSON.stringify({ checked: Math.floor(Date.now() / 1000), available: available, lines: available ? lines : [] }) + "\n")
        }, 60000)
    }
    onShownChanged: if (shown) refresh()

    PageHero {
        pictureWidth: 150
        pictureHeight: 104
        picture: DesktopPicture { id: desktop; anchors.fill: parent }
        title: sys.hostName
        subtitle: page.model
        detail: page.themeName !== "" ? qsTr("Theme: %1").arg(page.themeName) : ""
        actions: Button {
            text: qsTr("Rename")
            flat: true
            onClicked: page.navigate("system/about")
        }
        tiles: [
            HeroTile {
                iconPath: Icons.network
                iconDuo: Icons.networkDuo
                title: page.network !== "" ? page.network : qsTr("Network")
                subtitle: qsTr("Network & internet")
                clickable: true
                onClicked: page.navigate("network")
            },
            HeroTile {
                iconPath: Icons.updates
                iconDuo: Icons.updatesDuo
                title: qsTr("Updates")
                subtitle: page.update
                clickable: true
                onClicked: page.navigate("updates")
            }
        ]
    }

    SectionHeader { text: qsTr("Recommended settings") }
    LinkCard {
        searchable: false
        iconPath: Icons.display
        title: qsTr("Display")
        description: qsTr("Scale, resolution, refresh rate, night light")
        onClicked: page.navigate("display")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.personalization
        iconDuo: Icons.personalizationDuo
        title: qsTr("Personalize your desktop")
        description: qsTr("Theme, background, colors")
        onClicked: page.navigate("personalization")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.devices
        title: qsTr("Bluetooth & devices")
        description: qsTr("Connect headphones, a mouse or a keyboard")
        onClicked: page.navigate("devices")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.taskbar
        title: qsTr("Taskbar & Start")
        description: qsTr("Style, position, pinned apps")
        onClicked: page.navigate("package/taskbar")
    }
    LinkCard {
        searchable: false
        iconPath: Icons.updates
        title: qsTr("Updates")
        description: qsTr("Omarchy, system packages and firmware")
        onClicked: page.navigate("updates")
    }
}
