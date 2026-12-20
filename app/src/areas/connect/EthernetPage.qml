import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons
import "ConnectUtil.js" as Util

// Network & internet > Ethernet, as on Windows 11: for each wired adapter,
// whether it's connected and how fast, its IP assignment (automatic, or a
// manual address), and its properties. Through `omarchy network ethernet`
// (NetworkManager profiles).
SettingsPage {
    id: page
    pageId: "network/ethernet"
    parentId: "network"
    title: qsTr("Ethernet")
    description: qsTr("IP assignment, DNS, connection details")
    keywords: "ethernet wired lan cable ip address static manual dhcp automatic gateway dns mac"

    property var profiles: []
    property string busy: ""
    property string error: ""

    function refresh() {
        net.refresh()
        sys.run(["omarchy", "network", "ethernet", "list", "--json"], (code, out) => {
            const value = code === 0 ? Util.parse(out) : null
            if (Array.isArray(value))
                page.profiles = value
        })
    }
    onShownChanged: if (shown) refresh()

    // The profile an adapter uses: the active one, else the first for it.
    function profileOf(adapter) {
        return profiles.find(p => p.uuid === adapter.uuid) || profiles.find(p => p.interface === adapter.device) || null
    }

    function act(adapter, command) {
        busy = adapter.device
        error = ""
        sys.run(command, (code, out, err) => {
            busy = ""
            if (code !== 0)
                error = net.message(err, qsTr("That didn't work."))
            refresh()
        }, 40000)
    }

    NetworkState { id: net }
    Timer {
        interval: 5000
        repeat: true
        running: page.shown && page.busy === ""
        onTriggered: net.refresh()
    }

    InfoBar {
        visible: net.loaded && net.ethernet.length === 0
        text: qsTr("This PC has no Ethernet adapter.")
    }
    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    Repeater {
        model: net.ethernet
        ColumnLayout {
            id: adapterView
            required property var modelData
            required property int index
            readonly property var adapter: modelData
            readonly property var profile: page.profileOf(modelData)
            readonly property bool manual: profile !== null && profile.method === "manual"
            Layout.fillWidth: true
            spacing: 4

            SectionHeader {
                visible: net.ethernet.length > 1
                Layout.topMargin: adapterView.index === 0 ? 0 : 20
                text: adapterView.adapter.device
            }
            SettingsCard {
                searchable: false
                iconPath: ConnectIcons.ethernet
                iconDuo: adapterView.adapter.connected ? ConnectIcons.ethernetDuo : ""
                title: adapterView.adapter.connection || adapterView.adapter.device
                description: adapterView.adapter.connected ? qsTr("Connected · %1").arg(Util.linkSpeed(adapterView.adapter.speed_mbps) || adapterView.adapter.device)
                           : !adapterView.adapter.carrier ? qsTr("Cable unplugged")
                           : qsTr("Not connected")
                BusyIndicator {
                    visible: page.busy === adapterView.adapter.device
                    running: visible
                    implicitWidth: 22
                    implicitHeight: 22
                }
                Button {
                    text: adapterView.adapter.connected ? qsTr("Disconnect") : qsTr("Connect")
                    flat: true
                    enabled: page.busy === "" && (adapterView.adapter.connected || adapterView.adapter.carrier)
                    onClicked: page.act(adapterView.adapter, ["omarchy", "network", "ethernet",
                                        adapterView.adapter.connected ? "disconnect" : "connect", adapterView.adapter.device, "--json"])
                }
            }
            SettingsCard {
                iconPath: ConnectIcons.adapter
                title: qsTr("IP assignment")
                description: adapterView.profile === null ? qsTr("No saved settings for this adapter yet")
                           : adapterView.manual ? qsTr("Manual") : qsTr("Automatic (DHCP)")
                searchDescription: qsTr("Automatic (DHCP) or a manual address")
                keywords: "ip address static manual dhcp automatic gateway subnet"
                enabled: adapterView.profile !== null
                Button {
                    text: qsTr("Edit")
                    Material.roundedScale: theme.radius
                    onClicked: ipDialog.edit(adapterView.adapter, adapterView.profile)
                }
            }
            SettingsCard {
                searchable: false
                title: qsTr("Properties")
                below: GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 24
                    rowSpacing: 6
                    Repeater {
                        model: [
                            [qsTr("Link speed"), Util.linkSpeed(adapterView.adapter.speed_mbps) + (adapterView.adapter.duplex ? qsTr(", %1 duplex").arg(adapterView.adapter.duplex) : "")],
                            [qsTr("IPv4 address"), adapterView.adapter.ip ? adapterView.adapter.ip + (adapterView.adapter.prefix ? "/" + adapterView.adapter.prefix : "") : ""],
                            [qsTr("Gateway"), adapterView.adapter.gateway || ""],
                            [qsTr("DNS servers"), (adapterView.adapter.dns || []).join(", ")],
                            [qsTr("Physical address (MAC)"), adapterView.adapter.mac || ""],
                            [qsTr("Adapter"), adapterView.adapter.device],
                            [qsTr("Internet goes through it"), adapterView.adapter.default_route ? qsTr("Yes") : ""]
                        ].filter(row => row[1] !== "")
                        delegate: RowLayout {
                            required property var modelData
                            Layout.columnSpan: 2
                            Label { text: modelData[0]; Layout.preferredWidth: 200; opacity: 0.7 }
                            Label { text: modelData[1]; Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.WrapAnywhere }
                        }
                    }
                }
            }
        }
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        iconPath: ConnectIcons.dns
        title: qsTr("DNS servers")
        description: qsTr("For every connection: automatic, Cloudflare, Google or your own")
        searchable: false
        onClicked: page.navigate("network/advanced")
    }

    // Edit IP settings, as Windows asks: automatic, or an address, its
    // prefix, the gateway and DNS servers.
    Dialog {
        id: ipDialog
        property var adapter: ({})
        property var profile: ({})
        property string error: ""
        function edit(adapter, profile) {
            ipDialog.adapter = adapter
            ipDialog.profile = profile
            error = ""
            methodBox.currentIndex = profile.method === "manual" ? 1 : 0
            addressField.text = adapter.ip || ""
            prefixField.text = adapter.prefix ? String(adapter.prefix) : "24"
            gatewayField.text = adapter.gateway || ""
            dnsField.text = profile.method === "manual" ? (adapter.dns || []).join(", ") : ""
            open()
        }
        readonly property bool manual: methodBox.currentIndex === 1
        readonly property var ipv4: /^(25[0-5]|2[0-4]\d|1?\d?\d)(\.(25[0-5]|2[0-4]\d|1?\d?\d)){3}$/
        readonly property var dnsList: dnsField.text.split(/[\s,]+/).filter(s => s !== "")
        readonly property bool valid: !manual || (ipv4.test(addressField.text.trim()) && Number(prefixField.text) >= 1
                                      && Number(prefixField.text) <= 32 && ipv4.test(gatewayField.text.trim())
                                      && dnsList.every(s => ipv4.test(s)))

        title: qsTr("Edit IP settings")
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        background: Rectangle {
            color: theme.card
            radius: Math.max(8, theme.radius)
            border.color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
        }
        width: Math.min(460, parent ? parent.width - 32 : 460)
        ColumnLayout {
            width: parent.width
            spacing: 8
            ComboBox {
                id: methodBox
                Layout.fillWidth: true
                model: [qsTr("Automatic (DHCP)"), qsTr("Manual")]
            }
            GridLayout {
                visible: ipDialog.manual
                Layout.fillWidth: true
                columns: 2
                columnSpacing: 12
                Label { text: qsTr("IP address") }
                TextField { id: addressField; Layout.fillWidth: true; placeholderText: "192.168.1.50" }
                Label { text: qsTr("Subnet prefix length") }
                TextField { id: prefixField; Layout.fillWidth: true; placeholderText: "24"; inputMethodHints: Qt.ImhDigitsOnly }
                Label { text: qsTr("Gateway") }
                TextField { id: gatewayField; Layout.fillWidth: true; placeholderText: "192.168.1.1" }
                Label { text: qsTr("DNS servers") }
                TextField { id: dnsField; Layout.fillWidth: true; placeholderText: qsTr("Optional: 1.1.1.1, 8.8.8.8") }
            }
            Label {
                Layout.fillWidth: true
                text: ipDialog.manual ? qsTr("The connection restarts with the new address.")
                                      : qsTr("The address, gateway and DNS servers come from the network's router.")
                opacity: 0.65
                wrapMode: Text.WordWrap
            }
        }
        footer: DialogButtonBox {
            Button {
                text: qsTr("Save")
                highlighted: true
                enabled: ipDialog.valid
                onClicked: {
                    const target = ipDialog.profile.uuid || ipDialog.adapter.device
                    const command = ipDialog.manual
                        ? ["omarchy", "network", "ethernet", "static", addressField.text.trim() + "/" + Number(prefixField.text),
                           "--gateway", gatewayField.text.trim()].concat(ipDialog.dnsList.length > 0 ? ["--dns", ipDialog.dnsList.join(",")] : [])
                                                                 .concat([target])
                        : ["omarchy", "network", "ethernet", "dhcp", target, "--json"]
                    page.act(ipDialog.adapter, command)
                    ipDialog.close()
                }
            }
            Button {
                text: qsTr("Cancel")
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
            }
        }
    }
}
