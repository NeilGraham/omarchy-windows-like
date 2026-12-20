import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "AppsIcons.js" as AppIcons
import "SystemIcons.js" as SysIcons
import "ConnectIcons.js" as ConnectIcons
import "PersonalIcons.js" as PersonalIcons

// Home, as on Windows 11: this PC at the top with how it's connected and
// whether it's up to date, then cards in two columns: the settings opened
// lately (or the ones people come for most), the themes to pick from, the
// Bluetooth devices, how full the system drive is, and the AI accounts
// (where Windows has OneDrive and Microsoft 365).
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
        readRecent()
        net.refresh()
        bt.refresh()
        themes.current = personal.currentTheme()
        themes.light = personal.currentThemeLight()
        sys.run(["omarchy", "theme", "list", "--folders"], (code, out) => {
            if (code === 0)
{
                const list = personal.describeThemes(out.split("\n"))
                // The ones used most first.
                themes.list = personal.favoriteThemes(list.map(t => t.id)).map(id => list.find(t => t.id === id))
            }
        })
        sys.run(["omarchy", "theme", "bg", "current"], (code, out) => page.wallpaper = code === 0 ? out.trim() : "")
        sys.run(["df", "-B1", "--output=used,size", "/"], (code, out) => {
            const n = out.trim().split("\n").pop().trim().split(/\s+/).map(Number)
            page.disk = code === 0 && n.length === 2 && n[1] > 0 ? { used: n[0], size: n[1] } : null
        })
        sys.runJson(["omarchy", "agent", "account", "list", "--json"], (ok, providers) => {
            const out = []
            if (ok && Array.isArray(providers))
                for (const p of providers)
                    for (const a of p.accounts || [])
                        if (a.signedIn)
                            out.push({ provider: p.name, label: a.label, plan: a.plan || "", inUse: a.active === true,
                                       limit: (a.limits || [])[0] || null })
            page.aiAccounts = out
        })
    }

    property string wallpaper: ""
    property var disk: null
    property var aiAccounts: []
    QtObject {
        id: themes
        property var list: []
        property string current: ""
        property bool light: false
    }
    NetworkState { id: net }
    BluetoothState { id: bt }
    // Devices come and go, and so does the network: look again now and then.
    Timer {
        interval: 5000
        repeat: true
        running: page.shown
        onTriggered: { bt.refresh(); net.refresh() }
    }

    // Recommended settings: the pages opened lately (Main.qml keeps them),
    // three of them, else the ones most people want first.
    property var recommended: []
    function readRecent() {
        let recent = []
        try { recent = JSON.parse(sys.readFile("~/.local/state/omarchy-windows-like/settings-recent.json")) } catch (e) {}
        const ids = (Array.isArray(recent) ? recent : []).concat(["display", "system/sound", "network/wifi", "system/storage"])
        const out = []
        for (const id of ids) {
            if (out.length === 3 || out.some(r => r.page === id))
                continue
            const row = searchIndex.find(r => r.page === id && r.setting === "")
            if (row)
                out.push(row)
        }
        page.recommended = out
    }
    // A page's own icon where Home knows it, else its category's.
    function iconFor(row, duo) {
        const own = {
            "display": [Icons.display, ""],
            "system/sound": [SysIcons.sound, SysIcons.soundDuo],
            "system/storage": [SysIcons.storage, SysIcons.storageDuo],
            "system/notifications": [SysIcons.notifications, SysIcons.notificationsDuo],
            "system/power": [SysIcons.power, ""],
            "network/wifi": [ConnectIcons.wifi || Icons.network, ConnectIcons.wifiDuo || ""],
            "devices/bluetooth": [ConnectIcons.bluetooth || Icons.devices, ""],
            "devices/mouse": [ConnectIcons.mouse, ConnectIcons.mouseDuo],
            "devices/keyboard": [ConnectIcons.keyboard, ConnectIcons.keyboardDuo],
            "personalization/background": [Icons.pictures, ""],
            "personalization/taskbar": [Icons.taskbar, ""],
            "personalization/start": [Icons.taskbar, ""],
            "system/multitasking": [Icons.snapping, ""],
            "compatibility": [Icons.compatibility, ""]
        }[row.page]
        if (own && own[0])
            return duo ? (own[1] || "") : own[0]
        const name = row.category + (duo ? "Duo" : "")
        return Icons[name] || (duo ? "" : Icons.chevron)
    }
    function untilText(iso) {
        const ms = new Date(iso).getTime() - Date.now()
        if (!(ms > 0))
            return ""
        const hours = Math.floor(ms / 3600000), minutes = Math.round((ms % 3600000) / 60000)
        return hours >= 24 ? qsTr("resets in %1 days").arg(Math.round(hours / 24))
             : hours > 0 ? qsTr("resets in %1 h %2 min").arg(hours).arg(minutes) : qsTr("resets in %1 min").arg(minutes)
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
                subtitle: net.online ? qsTr("Connected") : page.network === qsTr("Not connected") ? "" : qsTr("Network & internet")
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

    // Two columns of cards side by side, one under the other when narrow.
    Item {
        id: grid
        Layout.fillWidth: true
        readonly property bool wide: width >= 640
        readonly property real gap: 16
        readonly property real columnWidth: wide ? (width - gap) / 2 : width
        implicitHeight: wide ? Math.max(leftColumn.implicitHeight, rightColumn.implicitHeight)
                             : leftColumn.implicitHeight + gap + rightColumn.implicitHeight

        ColumnLayout {
            id: leftColumn
            width: grid.columnWidth
            spacing: 16

            HomeCard {
                title: qsTr("Recommended settings")
                subtitle: qsTr("Recent and commonly used settings")
                Repeater {
                    model: page.recommended
                    HomeRow {
                        id: rec
                        required property var modelData
                        readonly property bool wifi: modelData.page === "network/wifi" && net.wifiAvailable
                        iconPath: page.iconFor(modelData, false)
                        iconDuo: page.iconFor(modelData, true)
                        title: modelData.title
                        onClicked: page.navigate(modelData.page)
                        Label {
                            visible: rec.wifi
                            text: net.wifiOn ? qsTr("On") : qsTr("Off")
                            opacity: 0.8
                        }
                        Switch {
                            visible: rec.wifi
                            checked: net.wifiOn
                            enabled: !net.wifiBusy
                            focusPolicy: Qt.NoFocus
                            onToggled: {
                                const want = checked
                                checked = Qt.binding(() => net.wifiOn)
                                net.setWifi(want)
                            }
                        }
                    }
                }
            }

            HomeCard {
                title: qsTr("Personalize your device")
                PzThemeGrid {
                    Layout.fillWidth: true
                    Layout.leftMargin: 20
                    Layout.rightMargin: 20
                    Layout.bottomMargin: 16
                    themes: themes.list
                    current: themes.current
                    limit: 6
                    minimumTileWidth: 92
                    spacing: 10
                    onApplied: page.refresh()
                }
                HomeRow {
                    iconPath: Icons.pictures
                    title: qsTr("Background")
                    subtitle: page.wallpaper
                    onClicked: page.navigate("personalization/background")
                }
                HomeRow {
                    iconPath: Icons.personalization
                    iconDuo: Icons.personalizationDuo
                    title: qsTr("Color mode")
                    subtitle: qsTr("Each theme is light or dark")
                    onClicked: page.navigate("personalization/colors")
                    Label {
                        text: themes.light ? qsTr("Light") : qsTr("Dark")
                        opacity: 0.8
                    }
                }
                HomeRow {
                    iconPath: Icons.taskbar
                    title: qsTr("Taskbar")
                    onClicked: page.navigate("personalization/taskbar")
                }
            }
        }

        ColumnLayout {
            id: rightColumn
            x: grid.wide ? grid.columnWidth + grid.gap : 0
            y: grid.wide ? 0 : leftColumn.implicitHeight + grid.gap
            width: grid.columnWidth
            spacing: 16

            HomeCard {
                title: qsTr("Bluetooth devices")
                subtitle: bt.loaded && !bt.available ? qsTr("This PC has no Bluetooth, or its service isn't running")
                                                     : qsTr("Manage, add, and remove devices")
                HomeRow {
                    visible: bt.available
                    clickable: false
                    iconPath: Icons.devices
                    title: qsTr("Bluetooth")
                    subtitle: bt.powered ? qsTr("Discoverable as “%1”").arg(bt.alias) : qsTr("Off")
                    Label {
                        text: bt.powered ? qsTr("On") : qsTr("Off")
                        opacity: 0.8
                    }
                    Switch {
                        checked: bt.powered
                        enabled: !bt.powerBusy
                        focusPolicy: Qt.NoFocus
                        onToggled: {
                            const want = checked
                            checked = Qt.binding(() => bt.powered)
                            bt.setPower(want)
                        }
                    }
                }
                Repeater {
                    model: bt.powered ? bt.sorted.filter(d => d.connected).slice(0, 3) : []
                    HomeRow {
                        required property var modelData
                        iconPath: Icons.check
                        title: modelData.label || modelData.address
                        subtitle: qsTr("Connected")
                        onClicked: page.navigate("devices/bluetooth")
                    }
                }
                HomeRow {
                    title: qsTr("View all devices")
                    onClicked: page.navigate("devices")
                    Button {
                        visible: bt.available
                        text: qsTr("Add device")
                        enabled: bt.powered
                        onClicked: page.navigate("devices/bluetooth/add")
                    }
                }
            }

            HomeCard {
                iconPath: Icons.drive
                title: qsTr("Storage")
                subtitle: page.disk ? qsTr("%1 free on the system drive").arg(sys.formatBytes(page.disk.size - page.disk.used))
                                    : qsTr("How full the system drive is")
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 20
                    Layout.rightMargin: 20
                    Layout.bottomMargin: 20
                    spacing: 10
                    visible: page.disk !== null
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 6
                        radius: 3
                        color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
                        Rectangle {
                            readonly property real share: page.disk ? page.disk.used / page.disk.size : 0
                            width: parent.width * share
                            height: parent.height
                            radius: 3
                            color: share > 0.9 ? theme.danger : theme.accent
                        }
                    }
                    Label {
                        text: page.disk ? qsTr("%1 used of %2 (%3%)").arg(sys.formatBytes(page.disk.used)).arg(sys.formatBytes(page.disk.size))
                                                                       .arg(Math.round(100 * page.disk.used / page.disk.size)) : ""
                        opacity: 0.8
                    }
                    Button {
                        text: qsTr("View details")
                        onClicked: page.navigate("system/storage")
                    }
                }
            }

            HomeCard {
                iconPath: AppIcons.ai
                iconDuo: AppIcons.aiDuo
                title: qsTr("AI accounts")
                subtitle: page.aiAccounts.length > 0 ? qsTr("Your coding agents' subscriptions, and how much of each is used")
                                                     : qsTr("Sign in to Claude, Codex or Grok to see how much of your subscription is used")
                Repeater {
                    model: page.aiAccounts
                    ColumnLayout {
                        id: ai
                        required property var modelData
                        readonly property real used: ai.modelData.limit ? Math.max(0, Math.min(1, Number(ai.modelData.limit.percent) || 0)) : 0
                        Layout.fillWidth: true
                        Layout.leftMargin: 20
                        Layout.rightMargin: 20
                        Layout.bottomMargin: 14
                        spacing: 6
                        RowLayout {
                            Layout.fillWidth: true
                            Label {
                                Layout.fillWidth: true
                                text: ai.modelData.provider + (ai.modelData.plan !== "" ? " · " + ai.modelData.plan : "")
                                      + (ai.modelData.label !== "Main" ? " · " + ai.modelData.label : "")
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Label {
                                visible: ai.modelData.limit !== null
                                text: ai.modelData.limit ? qsTr("%1% of %2").arg(Math.round(ai.used * 100)).arg(String(ai.modelData.limit.label).toLowerCase()) : ""
                                opacity: 0.7
                                font.pixelSize: 12
                            }
                        }
                        Rectangle {
                            visible: ai.modelData.limit !== null
                            Layout.fillWidth: true
                            implicitHeight: 6
                            radius: 3
                            color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
                            Rectangle {
                                width: parent.width * ai.used
                                height: parent.height
                                radius: 3
                                color: ai.used > 0.9 ? theme.danger : theme.accent
                            }
                        }
                        Label {
                            visible: text !== ""
                            text: ai.modelData.limit ? page.untilText(ai.modelData.limit.resetsAt) : ""
                            opacity: 0.6
                            font.pixelSize: 12
                        }
                    }
                }
                HomeRow {
                    title: qsTr("Manage AI accounts")
                    onClicked: page.navigate("accounts/ai")
                }
            }
        }
    }
}
