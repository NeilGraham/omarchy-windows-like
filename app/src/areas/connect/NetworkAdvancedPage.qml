import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons
import "ConnectUtil.js" as Util

// Network & internet > Advanced network settings: the network adapters
// (NetworkManager's devices) with what each has carried, the DNS servers
// every connection uses (omarchy dns), Omarchy's speed test, and the
// computer's name on the network.
SettingsPage {
    id: page
    pageId: "network/advanced"
    parentId: "network"
    title: qsTr("Advanced network settings")
    description: qsTr("Network adapters, DNS servers, speed test")
    keywords: "advanced network adapters dns servers cloudflare google dhcp speed test hostname computer name restart wifi"

    property var adapters: []
    property string dns: ""
    property bool dnsBusy: false
    property bool wifiBusy: false
    property string error: ""
    property bool showVirtual: false

    function refresh() {
        sys.run(["nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device", "status"], (code, out) => {
            const list = []
            for (const line of out.split("\n")) {
                const f = line.replace(/\\:/g, "\u0001").split(":").map(s => s.replace(/\u0001/g, ":"))
                if (f.length < 4 || f[1] === "loopback")
                    continue
                const base = "/sys/class/net/" + f[0]
                list.push({
                    device: f[0], type: f[1], state: f[2], connection: f[3],
                    virtual: !sys.exists(base + "/device"),
                    mac: sys.readFile(base + "/address").trim(),
                    rx: Number(sys.readFile(base + "/statistics/rx_bytes").trim()) || 0,
                    tx: Number(sys.readFile(base + "/statistics/tx_bytes").trim()) || 0
                })
            }
            page.adapters = list
        })
        sys.run(["omarchy", "dns"], (code, out) => page.dns = code === 0 ? out.trim() : "")
    }
    onShownChanged: if (shown) refresh()

    function setDns(provider) {
        error = ""
        if (provider === "Custom") {
            // It asks for the servers in the terminal.
            sys.terminal(["omarchy", "dns", "Custom"], () => refresh())
            return
        }
        dnsBusy = true
        // Root's: Omarchy's sudo rule lets it through, else polkit asks.
        sys.run(["omarchy", "dns", provider], (code, out, err) => {
            dnsBusy = false
            if (code !== 0)
                error = (err || out).trim().split("\n").pop() || qsTr("The DNS servers didn't change.")
            refresh()
        }, 120000)
    }

    function typeName(type) {
        return { ethernet: qsTr("Ethernet"), wifi: qsTr("Wi-Fi"), "wifi-p2p": qsTr("Wi-Fi Direct"), wireguard: qsTr("WireGuard"),
                 tun: qsTr("Tunnel"), bridge: qsTr("Bridge"), bond: qsTr("Bond"), vlan: qsTr("VLAN"), loopback: qsTr("Loopback") }[type] || type
    }
    function stateName(state) {
        if (state.indexOf("connected") === 0)
            return qsTr("Connected")
        return { disconnected: qsTr("Disconnected"), unavailable: qsTr("Unavailable"), unmanaged: qsTr("Not managed"),
                 connecting: qsTr("Connecting") }[state] || state
    }

    Timer {
        interval: 5000
        repeat: true
        running: page.shown
        onTriggered: page.refresh()
    }

    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    SectionHeader { text: qsTr("Network adapters") }
    Repeater {
        model: page.adapters.filter(a => page.showVirtual || !a.virtual)
        ExpanderCard {
            id: adapterCard
            required property var modelData
            searchable: false
            iconPath: modelData.type === "wifi" ? ConnectIcons.wifi : modelData.type === "ethernet" ? ConnectIcons.ethernet : ConnectIcons.adapter
            iconDuo: modelData.state.indexOf("connected") === 0
                     ? (modelData.type === "wifi" ? ConnectIcons.wifiDuo : modelData.type === "ethernet" ? ConnectIcons.ethernetDuo : ConnectIcons.adapterDuo) : ""
            title: page.typeName(modelData.type) + " · " + modelData.device
            description: [page.stateName(modelData.state), modelData.connection].filter(s => s !== "").join(" · ")
            GridLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 38
                columns: 2
                columnSpacing: 24
                rowSpacing: 6
                Repeater {
                    model: [
                        [qsTr("Received since start"), sys.formatBytes(adapterCard.modelData.rx)],
                        [qsTr("Sent since start"), sys.formatBytes(adapterCard.modelData.tx)],
                        [qsTr("Physical address (MAC)"), adapterCard.modelData.mac],
                        [qsTr("Kind"), adapterCard.modelData.virtual ? qsTr("Virtual") : qsTr("Hardware")]
                    ].filter(row => row[1] !== "")
                    delegate: RowLayout {
                        required property var modelData
                        Layout.columnSpan: 2
                        Label { text: modelData[0]; Layout.preferredWidth: 200; opacity: 0.7 }
                        Label { text: modelData[1]; Layout.fillWidth: true; textFormat: Text.PlainText }
                    }
                }
            }
            Button {
                visible: adapterCard.modelData.type === "wifi" || adapterCard.modelData.type === "ethernet"
                Layout.leftMargin: 38
                text: qsTr("Settings")
                flat: true
                onClicked: page.navigate(adapterCard.modelData.type === "wifi" ? "network/wifi" : "network/ethernet")
            }
        }
    }
    CheckBox {
        visible: page.adapters.some(a => a.virtual)
        text: qsTr("Show virtual adapters (Docker, VPNs, bridges)")
        checked: page.showVirtual
        onToggled: page.showVirtual = checked
    }

    SectionHeader { text: qsTr("More settings") }
    ChoiceCard {
        iconPath: ConnectIcons.dns
        title: qsTr("DNS servers")
        description: qsTr("Who looks up website names, for every connection. Asks for your password.")
        keywords: "dns server cloudflare google dhcp custom resolver 1.1.1.1 8.8.8.8 dot"
        busy: page.dnsBusy
        comboWidth: 220
        options: [
            { value: "DHCP", label: qsTr("Automatic (DHCP)") },
            { value: "Cloudflare", label: qsTr("Cloudflare (1.1.1.1)") },
            { value: "Google", label: qsTr("Google (8.8.8.8)") },
            { value: "AliDNS", label: qsTr("AliDNS (223.5.5.5)") },
            { value: "Custom", label: qsTr("Custom…") }
        ]
        value: page.dns
        onActivated: v => page.setDns(v)
    }
    SettingsCard {
        iconPath: ConnectIcons.speed
        title: qsTr("Speed test")
        description: qsTr("How fast this connection downloads and uploads right now")
        keywords: "speed test bandwidth download upload internet fast"
        Button {
            text: qsTr("Run")
            Material.roundedScale: theme.radius
            onClicked: sys.run(["omarchy-shell", "shell", "summon", "omarchy.speedtest", "{}"])
        }
    }
    SettingsCard {
        visible: page.adapters.some(a => a.type === "wifi")
        iconPath: ConnectIcons.sync
        title: qsTr("Restart Wi-Fi")
        description: qsTr("When Wi-Fi is stuck: unblocks it, turns it back on and looks for networks again")
        keywords: "restart reset wifi stuck unblock troubleshoot"
        BusyIndicator {
            visible: page.wifiBusy
            running: visible
            implicitWidth: 22
            implicitHeight: 22
        }
        Button {
            text: qsTr("Restart")
            flat: true
            enabled: !page.wifiBusy
            onClicked: {
                page.wifiBusy = true
                sys.run(["omarchy", "restart", "wifi"], (code, out, err) => {
                    page.wifiBusy = false
                    if (code !== 0)
                        page.error = (err || out).trim().split("\n").pop()
                    page.refresh()
                }, 30000)
            }
        }
    }
    LinkCard {
        iconPath: ConnectIcons.computerName
        title: qsTr("Computer name")
        description: sys.hostName
        searchDescription: qsTr("How this PC shows up on the network")
        keywords: "hostname computer name rename pc name"
        onClicked: page.navigate("system/about")
    }
}
