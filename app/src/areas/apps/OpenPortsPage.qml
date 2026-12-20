import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "AppsIcons.js" as AppIcons

// Open ports: every program listening for connections (ss -tulpn), split
// into what other computers can try to reach and what only this computer
// can, and for the first whether the firewall's rules let them in. ss names
// only your own programs; the system's are named in a terminal as root.
SettingsPage {
    id: page
    pageId: "privacy/ports"
    parentId: "privacy"
    title: qsTr("Open ports")
    description: qsTr("Programs listening for connections, and whether the network can reach them")
    keywords: "ports listening open ss netstat network server socket"

    property var sockets: []
    property var fw: ({})

    function refresh() {
        page.fw = appsData.firewall()
        sys.run(["ss", "-tulpnH"], (code, out) => {
            // One row per program and port: IPv4 and IPv6 together, the widest reach kept.
            const rank = { local: 0, some: 1, all: 2 }
            const merged = {}
            for (const s of appsData.sockets(out)) {
                const key = s.protocol + "|" + s.port + "|" + s.process + "|" + (s.scope === "local" ? "local" : "net")
                if (!merged[key] || rank[s.scope] > rank[merged[key].scope])
                    merged[key] = s
            }
            page.sockets = Object.values(merged).sort((a, b) => a.port - b.port || a.protocol.localeCompare(b.protocol))
        })
    }
    onShownChanged: if (shown) refresh()
    Timer { interval: 10000; repeat: true; running: page.shown; onTriggered: page.refresh() }

    readonly property var network: sockets.filter(s => s.scope !== "local")
    readonly property var local: sockets.filter(s => s.scope === "local")

    // Whether a rule lets a port in: "22", "47998:48000", "47984,47989".
    function allowed(socket) {
        if (fw.enabled !== true)
            return true
        for (const r of fw.rules || []) {
            if (r.action !== "allow" && r.action !== "limit")
                continue
            if (r.protocol !== "" && r.protocol !== socket.protocol)
                continue
            if (r.port === "")
                return true
            for (const part of r.port.split(",")) {
                const [a, b] = part.split(":").map(Number)
                if (socket.port >= a && socket.port <= (b || a))
                    return true
            }
        }
        return false
    }
    function ruleNote(socket) {
        if (fw.enabled !== true)
            return qsTr("Reachable (firewall off)")
        return allowed(socket) ? qsTr("Let in by a rule") : qsTr("Blocked by the firewall")
    }
    function where(socket) {
        return socket.scope === "all" ? qsTr("every network") : socket.address
    }

    SectionHeader { text: qsTr("Open to the network") }
    Label {
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        wrapMode: Text.WordWrap
        opacity: 0.65
        text: qsTr("Other computers can try to connect to these. The firewall decides who gets through.")
    }
    Repeater {
        model: page.network
        delegate: AppEntryCard {
            required property var modelData
            appIcon: modelData.process
            kind: "app"
            title: modelData.process !== "" ? modelData.process : qsTr("A system service")
            description: qsTr("Port %1/%2 on %3").arg(modelData.port).arg(modelData.protocol.toUpperCase()).arg(page.where(modelData))
            Label {
                text: page.ruleNote(modelData)
                color: page.allowed(modelData) ? Material.foreground : (theme.color("green") || "#3fb950")
                opacity: page.allowed(modelData) ? 0.75 : 1
            }
        }
    }
    Label {
        visible: page.network.length === 0
        text: qsTr("Nothing listens to the network.")
        opacity: 0.6
    }

    SectionHeader { text: qsTr("This computer only") }
    Label {
        Layout.fillWidth: true
        Layout.bottomMargin: 4
        wrapMode: Text.WordWrap
        opacity: 0.65
        text: qsTr("Only programs on this computer can reach these.")
    }
    Repeater {
        model: page.local
        delegate: AppEntryCard {
            required property var modelData
            appIcon: modelData.process
            title: modelData.process !== "" ? modelData.process : qsTr("A system service")
            description: qsTr("Port %1/%2 on %3").arg(modelData.port).arg(modelData.protocol.toUpperCase()).arg(modelData.address)
        }
    }

    InfoBar {
        Layout.topMargin: 12
        text: qsTr("Programs that aren't yours (the system's, other users') are named only to an administrator.")
        Button {
            text: qsTr("Show all")
            onClicked: sys.terminal(["sudo", "ss", "-tulpn"])
        }
    }
    LinkCard {
        iconPath: AppIcons.firewall
        iconDuo: AppIcons.firewallDuo
        title: qsTr("Firewall rules")
        description: qsTr("Allow or block ports")
        searchable: false
        onClicked: page.navigate("privacy/firewall")
    }
}
