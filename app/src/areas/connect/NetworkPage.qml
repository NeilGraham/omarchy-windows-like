import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons
import "ConnectUtil.js" as Util

// Network & internet, as on Windows 11: the connection the internet goes
// through at the top (its properties and how much it has carried), then
// Wi-Fi, Ethernet, VPN, Airplane mode and the advanced settings. Omarchy
// runs NetworkManager; everything here goes through its `omarchy network`
// commands.
SettingsPage {
    id: page
    pageId: "network"
    title: qsTr("Network & internet")
    description: qsTr("Wi-Fi, Ethernet, VPN, DNS")
    keywords: "network internet wifi wireless ethernet wired vpn airplane connection online"

    function refresh() { net.refresh() }
    onShownChanged: if (shown) refresh()

    NetworkState { id: net }
    Timer {
        interval: 5000
        repeat: true
        running: page.shown && !net.wifiBusy && !net.airplaneBusy
        onTriggered: net.refresh()
    }

    readonly property var wired: net.wired
    readonly property string heroTitle: net.kind === "wifi" ? qsTr("Wi-Fi (%1)").arg(net.wifi.ssid || net.wifi.connection || "")
                                      : net.kind === "ethernet" ? qsTr("Ethernet")
                                      : qsTr("Not connected")
    readonly property string heroSubtitle: net.kind === "" ? (net.airplane ? qsTr("Airplane mode is on") : qsTr("You aren't connected to any network"))
                                         : net.link.iface === undefined ? qsTr("Connected")
                                         : net.online ? qsTr("Connected to the internet") : qsTr("Connected, no internet")

    PageHero {
        pictureWidth: 120
        pictureHeight: 96
        picture: Item {
            anchors.fill: parent
            WifiGlyph {
                anchors.centerIn: parent
                visible: net.kind !== "ethernet"
                size: 96
                lineWidth: 2.4
                bars: net.kind === "wifi" ? Math.max(1, Util.bars(net.wifi.signal)) : 0
                color: net.kind === "wifi" ? theme.accent : Material.foreground
                opacity: net.kind === "wifi" ? 1 : 0.6
            }
            Icon {
                anchors.centerIn: parent
                visible: net.kind === "ethernet"
                path: ConnectIcons.ethernet
                duo: ConnectIcons.ethernetDuo
                color: theme.accent
                size: 88
                lineWidth: 1.3
            }
        }
        title: page.heroTitle
        subtitle: net.loaded ? page.heroSubtitle : ""
        tiles: [
            HeroTile {
                visible: net.kind !== ""
                iconPath: ConnectIcons.info
                title: qsTr("Properties")
                subtitle: net.kind === "wifi"
                          ? [net.wifi.band ? qsTr("%1 GHz").arg(net.wifi.band) : "", net.wifi.ip || ""].filter(s => s !== "").join("\n")
                          : page.wired ? [Util.linkSpeed(page.wired.speed_mbps), page.wired.ip || ""].filter(s => s !== "").join("\n") : ""
                clickable: true
                onClicked: page.navigate(net.kind === "wifi" ? "network/wifi" : "network/ethernet")
            },
            HeroTile {
                visible: net.link.rx_bytes !== undefined
                iconPath: ConnectIcons.usage
                title: qsTr("Data usage")
                subtitle: qsTr("%1 received\n%2 sent, since start").arg(sys.formatBytes(Number(net.link.rx_bytes) || 0))
                                                                  .arg(sys.formatBytes(Number(net.link.tx_bytes) || 0))
                clickable: true
                onClicked: page.navigate("network/advanced")
            }
        ]
    }

    InfoBar {
        visible: net.error !== ""
        severity: "error"
        text: net.error
        closable: true
        onClosed: net.error = ""
    }

    SwitchLinkCard {
        visible: !net.loaded || net.wifiAvailable
        iconPath: ConnectIcons.wifi
        iconDuo: ConnectIcons.wifiDuo
        title: qsTr("Wi-Fi")
        description: qsTr("Connect, manage known networks, band")
        keywords: "wifi wi-fi wireless wlan ssid hotspot network password"
        isOn: net.wifiOn
        busy: net.wifiBusy
        switchEnabled: net.wifiAvailable
        onSwitched: value => net.setWifi(value)
        onClicked: page.navigate("network/wifi")
    }
    LinkCard {
        visible: !net.loaded || net.ethernet.length > 0
        iconPath: ConnectIcons.ethernet
        iconDuo: ConnectIcons.ethernetDuo
        title: qsTr("Ethernet")
        description: page.wired ? qsTr("Connected · %1").arg(Util.linkSpeed(page.wired.speed_mbps) || page.wired.device)
                   : net.ethernet.length > 0 ? qsTr("Not connected") : ""
        searchDescription: qsTr("IP assignment, DNS, connection details")
        keywords: "ethernet wired lan cable ip address static dhcp"
        onClicked: page.navigate("network/ethernet")
    }
    LinkCard {
        iconPath: ConnectIcons.vpn
        iconDuo: ConnectIcons.vpnDuo
        title: qsTr("VPN")
        description: qsTr("Tailscale, VPN connections")
        keywords: "vpn tailscale wireguard openvpn private network tunnel"
        onClicked: page.navigate("network/vpn")
    }
    SwitchCard {
        visible: net.hasWifiRadio || net.hasBluetoothRadio
        iconPath: ConnectIcons.airplane
        title: qsTr("Airplane mode")
        description: qsTr("Stop wireless communication: Wi-Fi and Bluetooth off")
        keywords: "airplane flight mode radio wireless off rfkill"
        isOn: net.airplane
        busy: net.airplaneBusy
        onSwitched: value => net.setAirplane(value)
    }
    LinkCard {
        iconPath: ConnectIcons.adapter
        iconDuo: ConnectIcons.adapterDuo
        title: qsTr("Advanced network settings")
        description: qsTr("Network adapters, DNS servers, speed test")
        keywords: "advanced adapters dns speed test hostname"
        onClicked: page.navigate("network/advanced")
    }
}
