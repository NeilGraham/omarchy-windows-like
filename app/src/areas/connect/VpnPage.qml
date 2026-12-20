import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons
import "ConnectUtil.js" as Util

// Network & internet > VPN. Omarchy's VPN is Tailscale (omarchy install
// service tailscale): whether it's there and connected, this PC's address on
// it, turning it on and off (tailscale up/down, which Omarchy lets this user
// do), and its admin console. Then any VPN connections NetworkManager has
// (WireGuard, OpenVPN, …), each to connect or disconnect.
SettingsPage {
    id: page
    pageId: "network/vpn"
    parentId: "network"
    title: qsTr("VPN")
    description: qsTr("Tailscale, VPN connections")
    keywords: "vpn tailscale tailnet wireguard openvpn private network tunnel exit node"

    property bool installed: false
    property bool loaded: false
    property var ts: ({})
    property bool tsBusy: false
    property string error: ""
    property var vpns: []
    property string vpnBusy: ""

    readonly property string tsState: ts.BackendState || ""
    readonly property bool running: tsState === "Running"
    readonly property var tsSelf: ts.Self || {}
    readonly property int peersOnline: ts.Peer ? Object.keys(ts.Peer).filter(k => ts.Peer[k].Online).length : 0
    readonly property var exitNode: ts.ExitNodeStatus || null

    function refresh() {
        page.installed = sys.which("tailscale") !== ""
        if (page.installed) {
            sys.run(["tailscale", "status", "--json"], (code, out) => {
                // It prints the status (with BackendState) even while stopped.
                page.ts = Util.parse(out) || {}
                page.loaded = true
            })
        } else {
            page.loaded = true
        }
        sys.run(["nmcli", "-t", "-f", "NAME,UUID,TYPE,ACTIVE", "connection", "show"], (code, out) => {
            const list = []
            for (const line of out.split("\n")) {
                // nmcli -t escapes a colon in a name as \:
                const fields = line.replace(/\\:/g, "\u0001").split(":").map(f => f.replace(/\u0001/g, ":"))
                if (fields.length >= 4 && /^(vpn|wireguard)$/.test(fields[2]))
                    list.push({ name: fields[0], uuid: fields[1], type: fields[2], active: fields[3] === "yes" })
            }
            page.vpns = list
        })
    }
    onShownChanged: if (shown) refresh()

    Timer {
        interval: 5000
        repeat: true
        running: page.shown && !page.tsBusy && page.vpnBusy === ""
        onTriggered: page.refresh()
    }
    ConfirmDialog { id: confirm }

    // Up or down. Omarchy makes this user Tailscale's operator, so no
    // password; without that, the terminal asks for one.
    function setTailscale(on) {
        tsBusy = true
        error = ""
        const command = on ? ["tailscale", "up"] : ["tailscale", "down"]
        sys.run(command, (code, out, err) => {
            if (code !== 0 && /access denied|permission|operator/i.test(err + out)) {
                sys.terminal(["sudo"].concat(command), () => { tsBusy = false; refresh() })
                return
            }
            tsBusy = false
            if (code !== 0)
                error = (err || out).trim().split("\n").pop() || qsTr("Tailscale didn't answer.")
            refresh()
        }, 30000)
    }

    function setVpn(vpn, up) {
        vpnBusy = vpn.uuid
        error = ""
        sys.run(["nmcli", "connection", up ? "up" : "down", "uuid", vpn.uuid], (code, out, err) => {
            vpnBusy = ""
            if (code !== 0)
                error = (err || out).trim().split("\n").pop() || qsTr("Couldn't connect.")
            refresh()
        }, 60000)
    }

    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    SectionHeader { text: qsTr("Tailscale") }
    SettingsCard {
        visible: page.loaded && !page.installed
        iconPath: ConnectIcons.tailscale
        iconDuo: ConnectIcons.tailscaleDuo
        title: qsTr("Tailscale")
        description: qsTr("A private network between your own devices, wherever they are. Omarchy sets it up, adds it to the bar, and receives files sent to this PC.")
        searchDescription: qsTr("Install Tailscale, Omarchy's VPN")
        keywords: "tailscale install vpn mesh tailnet"
        Button {
            text: qsTr("Install")
            highlighted: true
            Material.roundedScale: theme.radius
            onClicked: sys.terminal(["omarchy", "install", "service", "tailscale"], () => page.refresh())
        }
    }
    SwitchCard {
        visible: page.installed
        iconPath: ConnectIcons.tailscale
        iconDuo: ConnectIcons.tailscaleDuo
        title: qsTr("Tailscale")
        description: page.running ? [qsTr("Connected"), (page.tsSelf.TailscaleIPs || [])[0] || "",
                                     page.peersOnline === 1 ? qsTr("1 other device online") : qsTr("%1 other devices online").arg(page.peersOnline)]
                                    .filter(s => s !== "").join(" · ")
                   : page.tsState === "NeedsLogin" ? qsTr("Signed out")
                   : page.tsState === "Stopped" ? qsTr("Not connected")
                   : page.loaded ? qsTr("The Tailscale service isn't running") : ""
        searchDescription: qsTr("Connect to your tailnet")
        keywords: "tailscale connect disconnect up down tailnet"
        enabled: page.tsState === "Running" || page.tsState === "Stopped"
        isOn: page.running
        busy: page.tsBusy
        onSwitched: value => page.setTailscale(value)
    }
    SettingsCard {
        visible: page.installed && (page.tsState === "NeedsLogin" || page.tsState === "NoState" || (page.loaded && page.tsState === ""))
        searchable: false
        iconPath: ConnectIcons.key
        title: page.tsState === "NeedsLogin" ? qsTr("Sign in to Tailscale") : qsTr("Start Tailscale")
        description: qsTr("Opens a terminal: it asks for your password, then gives a link to sign in with")
        Button {
            text: qsTr("Sign in")
            highlighted: true
            Material.roundedScale: theme.radius
            onClicked: sys.terminal(["bash", "-c", "sudo systemctl enable --now tailscaled.service && sudo tailscale up --accept-routes && sudo tailscale set --operator=\"$USER\""],
                                    () => page.refresh())
        }
    }
    ExpanderCard {
        visible: page.installed && page.running
        searchable: false
        iconPath: ConnectIcons.info
        title: qsTr("This PC on your tailnet")
        description: page.tsSelf.DNSName ? String(page.tsSelf.DNSName).replace(/\.$/, "") : ""
        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 38
            columns: 2
            columnSpacing: 24
            rowSpacing: 6
            Repeater {
                model: [
                    [qsTr("Name"), page.tsSelf.HostName || ""],
                    [qsTr("Addresses"), (page.tsSelf.TailscaleIPs || []).join(", ")],
                    [qsTr("Exit node"), page.exitNode ? qsTr("In use") : qsTr("None")],
                    [qsTr("Tailnet"), page.ts.CurrentTailnet ? page.ts.CurrentTailnet.Name || "" : ""],
                    [qsTr("Version"), page.ts.Version || ""]
                ].filter(row => row[1] !== "")
                delegate: RowLayout {
                    required property var modelData
                    Layout.columnSpan: 2
                    Label { text: modelData[0]; Layout.preferredWidth: 160; opacity: 0.7 }
                    Label { text: modelData[1]; Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.WrapAnywhere }
                }
            }
        }
    }
    LinkCard {
        visible: page.installed
        external: true
        iconPath: ConnectIcons.globe
        title: qsTr("Tailscale admin console")
        description: qsTr("Your devices, who can reach them, exit nodes")
        keywords: "tailscale admin console machines web"
        onClicked: sys.openUrl("https://login.tailscale.com/admin/machines")
    }
    SettingsCard {
        visible: page.installed
        iconPath: ConnectIcons.trash
        title: qsTr("Remove Tailscale")
        description: qsTr("Disconnects, and removes it and its bar icon")
        keywords: "tailscale remove uninstall"
        Button {
            text: qsTr("Remove")
            flat: true
            onClicked: confirm.ask({
                title: qsTr("Remove Tailscale?"),
                text: qsTr("This PC leaves your tailnet and Tailscale is uninstalled. A terminal opens to ask for your password."),
                confirmText: qsTr("Remove"),
                accepted: () => sys.terminal(["omarchy", "remove", "service", "tailscale"], () => page.refresh())
            })
        }
    }

    SectionHeader { text: qsTr("VPN connections") }
    Label {
        visible: page.vpns.length === 0
        Layout.fillWidth: true
        Layout.leftMargin: 4
        text: qsTr("No other VPN connections are set up.")
        opacity: 0.7
    }
    Repeater {
        model: page.vpns
        SettingsCard {
            id: vpnCard
            required property var modelData
            searchable: false
            iconPath: ConnectIcons.vpn
            iconDuo: modelData.active ? ConnectIcons.vpnDuo : ""
            title: modelData.name
            description: (modelData.type === "wireguard" ? qsTr("WireGuard") : qsTr("VPN")) + " · "
                         + (modelData.active ? qsTr("Connected") : qsTr("Not connected"))
            BusyIndicator {
                visible: page.vpnBusy === vpnCard.modelData.uuid
                running: visible
                implicitWidth: 22
                implicitHeight: 22
            }
            Button {
                text: vpnCard.modelData.active ? qsTr("Disconnect") : qsTr("Connect")
                flat: true
                enabled: page.vpnBusy === ""
                onClicked: page.setVpn(vpnCard.modelData, !vpnCard.modelData.active)
            }
        }
    }
    SettingsCard {
        iconPath: Icons.plus
        title: qsTr("Add a VPN connection")
        description: qsTr("WireGuard, OpenVPN and others, in NetworkManager's editor")
        keywords: "add vpn wireguard openvpn nmtui connection"
        Button {
            text: qsTr("Add VPN")
            Material.roundedScale: theme.radius
            onClicked: sys.which("nm-connection-editor") !== "" ? sys.launch(["nm-connection-editor"])
                                                                 : sys.terminal(["nmtui", "edit"], () => page.refresh())
        }
    }
}
