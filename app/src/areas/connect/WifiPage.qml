import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons
import "ConnectUtil.js" as Util

// Network & internet > Wi-Fi, as on Windows 11: Wi-Fi on or off, the network
// it's on (its properties, password and a QR code to share it, the band),
// the networks nearby to connect to (asking for the password), a hidden
// network, and the known networks to forget. All through `omarchy network
// wifi`; a password goes to it on its standard input, never as an argument.
SettingsPage {
    id: page
    pageId: "network/wifi"
    parentId: "network"
    title: qsTr("Wi-Fi")
    description: qsTr("Connect, manage known networks, band")
    keywords: "wifi wi-fi wireless wlan ssid network password connect disconnect forget known networks band 5 ghz hidden qr share"

    property var networks: []
    property var known: []
    property bool scanning: false
    property string selected: ""
    property string connecting: ""
    property string connectError: ""
    property string password: ""
    property bool showPassword: false
    property bool bandBusy: false
    // The strongest few, until asked for all of them.
    property bool showAll: false
    readonly property int shortList: 8

    readonly property var wifi: net.wifi
    readonly property var current: networks.find(n => n.connected) || null

    function refresh() {
        net.refresh()
        sys.run(["omarchy", "network", "wifi", "list", "--json"], (code, out) => {
            const value = code === 0 ? Util.parse(out) : null
            if (Array.isArray(value))
                page.networks = value
        }, 20000)
        sys.run(["omarchy", "network", "wifi", "list", "--known", "--json"], (code, out) => {
            const value = code === 0 ? Util.parse(out) : null
            if (Array.isArray(value))
                page.known = value
        })
    }
    onShownChanged: if (shown) refresh()

    function rescan() {
        if (scanning || !net.wifiOn)
            return
        scanning = true
        sys.run(["omarchy", "network", "wifi", "scan", "--json"], (code, out) => {
            scanning = false
            const value = code === 0 ? Util.parse(out) : null
            if (Array.isArray(value))
                page.networks = value
        }, 30000)
    }

    // Joins a network: a known or open one as it is, any other with the
    // password (and the user name, for a work network) typed in.
    function join(ssid, secret, identity, hidden) {
        connecting = ssid
        connectError = ""
        const command = ["omarchy", "network", "wifi", "connect", ssid]
        if (hidden)
            command.push("--hidden")
        if (identity !== "")
            command.push("--identity", identity)
        const done = (code, out, err) => {
            connecting = ""
            if (code !== 0)
                connectError = net.message(err, qsTr("Couldn't connect to %1.").arg(ssid))
            else {
                selected = ""
                hiddenDialog.close()
            }
            page.password = ""
            refresh()
        }
        if (secret !== "")
            connectTools.runWithInput(command.concat(["--password-stdin", "--json"]), secret, done, 60000)
        else
            sys.run(command.concat(["--json"]), done, 60000)
    }

    function disconnect() {
        sys.run(["omarchy", "network", "wifi", "disconnect", "--json"], () => refresh())
    }

    function forget(profile) {
        confirm.ask({
            title: qsTr("Forget %1?").arg(profile.ssid || profile.name),
            text: qsTr("Its password is removed from this PC, and it won't connect to it on its own any more."),
            confirmText: qsTr("Forget"),
            accepted: () => sys.run(["omarchy", "network", "wifi", "forget", profile.uuid, "--json"], () => refresh())
        })
    }

    function setBand(band) {
        bandBusy = true
        sys.run(["omarchy", "network", "wifi", "band", band, "--json"], (code, out, err) => {
            bandBusy = false
            if (code !== 0)
                net.error = net.message(err, qsTr("Couldn't change the band."))
            refresh()
        }, 40000)
    }

    function revealPassword() {
        if (showPassword) {
            showPassword = false
            return
        }
        sys.run(["omarchy", "network", "wifi", "password"], (code, out, err) => {
            page.password = code === 0 ? out.trim() : ""
            page.showPassword = code === 0
            if (code !== 0)
                net.error = net.message(err, qsTr("This network's password can't be shown."))
        })
    }

    function showQr() {
        sys.run(["omarchy", "network", "qr", "--meta"], (code, out, err) => {
            if (code !== 0) {
                net.error = net.message(err, qsTr("A QR code can't be made for this network."))
                return
            }
            const rows = out.split("\n").filter(l => /^[01]+$/.test(l))
            qrDialog.rows = rows
            qrDialog.open()
        })
    }

    NetworkState { id: net }
    Timer {
        interval: 5000
        repeat: true
        running: page.shown && page.connecting === "" && !net.wifiBusy
        onTriggered: net.refresh()
    }
    ConfirmDialog { id: confirm }

    InfoBar {
        visible: net.loaded && !net.wifiAvailable
        severity: "warning"
        title: qsTr("No Wi-Fi")
        text: qsTr("This PC has no Wi-Fi adapter that's working.")
        Button {
            text: qsTr("Restart Wi-Fi")
            flat: true
            onClicked: sys.terminal(["omarchy", "restart", "wifi"], () => page.refresh())
        }
    }
    InfoBar {
        visible: net.error !== ""
        severity: "error"
        text: net.error
        closable: true
        onClosed: net.error = ""
    }

    SwitchCard {
        iconPath: ConnectIcons.wifi
        iconDuo: ConnectIcons.wifiDuo
        title: qsTr("Wi-Fi")
        searchDescription: qsTr("Turn Wi-Fi on or off")
        keywords: "wifi on off radio wireless"
        enabled: net.wifiAvailable
        isOn: net.wifiOn
        busy: net.wifiBusy
        onSwitched: value => net.setWifi(value)
    }

    // The network it's on.
    ExpanderCard {
        visible: net.wifiConnected
        searchable: false
        iconPath: ConnectIcons.wifi
        title: qsTr("%1 properties").arg(page.wifi.ssid || "")
        description: qsTr("Connected") + (page.current && Util.needsPassword(page.current.security) ? qsTr(", secured") : "")
        Button {
            text: qsTr("Disconnect")
            flat: true
            onClicked: page.disconnect()
        }
        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 38
            columns: 2
            columnSpacing: 24
            rowSpacing: 6
            Repeater {
                model: [
                    [qsTr("Network name (SSID)"), page.wifi.ssid || ""],
                    [qsTr("Security"), page.current ? page.current.security : ""],
                    [qsTr("Band"), page.wifi.band ? qsTr("%1 GHz").arg(page.wifi.band) : ""],
                    [qsTr("Signal"), page.wifi.signal !== null && page.wifi.signal !== undefined ? qsTr("%1%").arg(page.wifi.signal) : ""],
                    [qsTr("Link speed"), page.wifi.bitrate || ""],
                    [qsTr("IPv4 address"), page.wifi.ip ? page.wifi.ip + (page.wifi.prefix ? "/" + page.wifi.prefix : "") : ""],
                    [qsTr("Gateway"), page.wifi.gateway || ""],
                    [qsTr("DNS servers"), (page.wifi.dns || []).join(", ")],
                    [qsTr("Physical address (MAC)"), page.wifi.mac || ""],
                    [qsTr("Adapter"), page.wifi.device || ""]
                ].filter(row => row[1] !== "")
                delegate: RowLayout {
                    required property var modelData
                    Layout.columnSpan: 2
                    Label { text: modelData[0]; Layout.preferredWidth: 200; opacity: 0.7 }
                    Label { text: modelData[1]; Layout.fillWidth: true; textFormat: Text.PlainText; wrapMode: Text.WrapAnywhere }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 38
            Layout.topMargin: 6
            spacing: 8
            Label { text: qsTr("Password"); Layout.preferredWidth: 200; opacity: 0.7 }
            Label {
                text: page.showPassword ? page.password : "••••••••"
                textFormat: Text.PlainText
                font.family: page.showPassword ? "monospace" : Qt.application.font.family
            }
            Button {
                text: page.showPassword ? qsTr("Hide") : qsTr("Show")
                flat: true
                onClicked: page.revealPassword()
            }
            Button {
                text: qsTr("Share with a QR code")
                flat: true
                onClicked: page.showQr()
            }
            Item { Layout.fillWidth: true }
        }
    }
    ChoiceCard {
        visible: net.wifiConnected && (page.wifi.band_available || []).length > 1
        iconPath: ConnectIcons.wifi
        title: qsTr("Network band")
        description: qsTr("Keep to one band of this network, or let it choose")
        keywords: "band 2.4 5 6 ghz frequency"
        busy: page.bandBusy
        options: [{ value: "auto", label: qsTr("Any available") }].concat((page.wifi.band_available || []).map(b => ({ value: b, label: qsTr("%1 GHz").arg(b) })))
        value: page.wifi.band_selected || "auto"
        onActivated: v => page.setBand(v)
    }

    // Networks nearby.
    ExpanderCard {
        iconPath: ConnectIcons.wifi
        title: qsTr("Show available networks")
        description: !net.wifiOn ? qsTr("Turn on Wi-Fi to see networks") : page.scanning ? qsTr("Looking for networks…") : ""
        searchDescription: qsTr("Connect to a Wi-Fi network")
        keywords: "available networks nearby connect join ssid password scan"
        enabled: net.wifiOn
        expanded: true

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 38
            Label {
                Layout.fillWidth: true
                text: page.networks.length === 0 ? qsTr("No networks found.") : ""
                opacity: 0.7
            }
            BusyIndicator {
                visible: page.scanning
                running: visible
                implicitWidth: 22
                implicitHeight: 22
            }
            Button {
                text: qsTr("Refresh")
                flat: true
                enabled: !page.scanning
                onClicked: page.rescan()
            }
        }
        Repeater {
            model: page.showAll ? page.networks : page.networks.slice(0, page.shortList)
            delegate: ItemDelegate {
                id: row
                required property var modelData
                readonly property bool isSelected: page.selected === modelData.ssid
                readonly property bool secured: Util.needsPassword(modelData.security)
                readonly property bool needsSecret: secured && !modelData.known
                readonly property bool work: Util.enterprise(modelData.security)
                readonly property bool busy: page.connecting === modelData.ssid
                Layout.fillWidth: true
                padding: 8
                leftPadding: 38
                hoverEnabled: true
                onClicked: {
                    page.selected = isSelected ? "" : modelData.ssid
                    page.connectError = ""
                    secretField.text = ""
                    userField.text = ""
                }
                background: Rectangle {
                    radius: Math.min(6, theme.radius)
                    color: row.isSelected || row.hovered ? Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, row.isSelected ? 0.06 : 0.04) : "transparent"
                }
                contentItem: ColumnLayout {
                    spacing: 8
                    RowLayout {
                        spacing: 14
                        WifiGlyph {
                            size: 22
                            bars: Util.bars(row.modelData.signal)
                            secured: row.secured
                            color: Material.foreground
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Label { text: row.modelData.ssid; textFormat: Text.PlainText; elide: Text.ElideRight; Layout.fillWidth: true }
                            Label {
                                text: [row.modelData.connected ? qsTr("Connected") : row.modelData.known ? qsTr("Saved") : "",
                                       row.secured ? (row.work ? qsTr("Secured, work or school") : qsTr("Secured")) : qsTr("Open"),
                                       (row.modelData.bands || []).map(b => qsTr("%1 GHz").arg(b)).join(", ")].filter(s => s !== "").join(" · ")
                                opacity: 0.65
                                font.pixelSize: 12
                            }
                        }
                    }
                    // Under the one picked: what it takes to connect.
                    ColumnLayout {
                        visible: row.isSelected
                        Layout.leftMargin: 36
                        spacing: 8
                        TextField {
                            id: userField
                            visible: row.work && row.needsSecret
                            Layout.preferredWidth: 280
                            placeholderText: qsTr("User name")
                        }
                        TextField {
                            id: secretField
                            visible: row.needsSecret
                            Layout.preferredWidth: 280
                            placeholderText: qsTr("Enter the network security key")
                            echoMode: TextInput.Password
                            onAccepted: connectButton.clicked()
                        }
                        Label {
                            visible: page.connectError !== "" && row.isSelected
                            Layout.maximumWidth: 480
                            text: page.connectError
                            color: theme.danger
                            wrapMode: Text.WordWrap
                        }
                        RowLayout {
                            spacing: 8
                            BusyIndicator {
                                visible: row.busy
                                running: visible
                                implicitWidth: 22
                                implicitHeight: 22
                            }
                            Button {
                                id: connectButton
                                visible: !row.modelData.connected
                                text: row.busy ? qsTr("Connecting…") : qsTr("Connect")
                                highlighted: true
                                Material.roundedScale: theme.radius
                                enabled: !row.busy && page.connecting === "" && (!row.needsSecret || secretField.text !== "")
                                         && (!(row.work && row.needsSecret) || userField.text !== "")
                                onClicked: page.join(row.modelData.ssid, row.needsSecret ? secretField.text : "",
                                                     row.work && row.needsSecret ? userField.text : "", false)
                            }
                            Button {
                                visible: row.modelData.connected
                                text: qsTr("Disconnect")
                                Material.roundedScale: theme.radius
                                onClicked: page.disconnect()
                            }
                        }
                    }
                }
            }
        }
        Button {
            visible: page.networks.length > page.shortList
            Layout.leftMargin: 30
            text: page.showAll ? qsTr("Show fewer") : qsTr("Show all %1 networks").arg(page.networks.length)
            flat: true
            onClicked: page.showAll = !page.showAll
        }
    }
    SettingsCard {
        iconPath: ConnectIcons.hidden
        title: qsTr("Add a hidden network")
        description: qsTr("A network that doesn't show its name")
        keywords: "hidden network ssid add manual"
        enabled: net.wifiOn
        Button {
            text: qsTr("Add network")
            Material.roundedScale: theme.radius
            onClicked: {
                page.connectError = ""
                hiddenDialog.open()
            }
        }
    }

    // Known networks.
    ExpanderCard {
        iconPath: ConnectIcons.key
        title: qsTr("Manage known networks")
        description: page.known.length === 1 ? qsTr("1 saved network") : qsTr("Saved networks: %1").arg(page.known.length)
        searchDescription: qsTr("Saved networks and their passwords")
        keywords: "known networks saved forget remove profile"
        Label {
            visible: page.known.length === 0
            Layout.leftMargin: 38
            text: qsTr("No networks are saved.")
            opacity: 0.7
        }
        Repeater {
            model: page.known
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                Layout.leftMargin: 38
                spacing: 12
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Label { text: modelData.ssid || modelData.name; textFormat: Text.PlainText; elide: Text.ElideRight; Layout.fillWidth: true }
                    Label {
                        text: [modelData.active ? qsTr("Connected") : "",
                               modelData.autoconnect ? qsTr("Connects on its own") : qsTr("Connects when chosen")].filter(s => s !== "").join(" · ")
                        opacity: 0.65
                        font.pixelSize: 12
                    }
                }
                Button {
                    text: qsTr("Forget")
                    flat: true
                    onClicked: page.forget(modelData)
                }
            }
        }
    }

    Dialog {
        id: hiddenDialog
        title: qsTr("Add a hidden network")
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        background: Rectangle {
            color: theme.card
            radius: Math.max(8, theme.radius)
            border.color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
        }
        width: Math.min(440, parent ? parent.width - 32 : 440)
        onOpened: ssidField.forceActiveFocus()
        onClosed: { ssidField.text = ""; hiddenSecret.text = "" }
        ColumnLayout {
            width: parent.width
            spacing: 10
            Label { text: qsTr("Network name"); opacity: 0.8 }
            TextField { id: ssidField; Layout.fillWidth: true }
            Label { text: qsTr("Security key (leave empty for an open network)"); opacity: 0.8 }
            TextField { id: hiddenSecret; Layout.fillWidth: true; echoMode: TextInput.Password }
            Label {
                visible: page.connectError !== ""
                Layout.fillWidth: true
                text: page.connectError
                color: theme.danger
                wrapMode: Text.WordWrap
            }
        }
        footer: DialogButtonBox {
            Button {
                text: page.connecting !== "" ? qsTr("Connecting…") : qsTr("Connect")
                highlighted: true
                enabled: ssidField.text.trim() !== "" && page.connecting === ""
                onClicked: page.join(ssidField.text.trim(), hiddenSecret.text, "", true)
            }
            Button {
                text: qsTr("Cancel")
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
            }
        }
    }

    Dialog {
        id: qrDialog
        property var rows: []
        title: qsTr("Share %1").arg(page.wifi.ssid || "")
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        background: Rectangle {
            color: theme.card
            radius: Math.max(8, theme.radius)
            border.color: Qt.rgba(Material.foreground.r, Material.foreground.g, Material.foreground.b, 0.12)
        }
        standardButtons: Dialog.Close
        ColumnLayout {
            spacing: 12
            Label {
                Layout.maximumWidth: 300
                text: qsTr("Point a phone's camera at the code to join this network.")
                wrapMode: Text.WordWrap
            }
            // The code as Omarchy makes it: rows of 1s and 0s, quiet zone included.
            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                readonly property int count: qrDialog.rows.length
                readonly property real cell: count > 0 ? Math.floor(280 / count) : 0
                implicitWidth: cell * count
                implicitHeight: cell * count
                color: "white"
                Repeater {
                    model: qrDialog.rows.length
                    Repeater {
                        id: qrRow
                        required property int index
                        readonly property string bits: qrDialog.rows[index]
                        model: bits.length
                        Rectangle {
                            required property int index
                            visible: qrRow.bits[index] === "1"
                            x: index * parent.cell
                            y: qrRow.index * parent.cell
                            width: parent.cell
                            height: parent.cell
                            color: "black"
                        }
                    }
                }
            }
        }
    }
}
