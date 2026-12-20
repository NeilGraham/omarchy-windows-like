import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons
import "ConnectUtil.js" as Util

// Bluetooth & devices > Devices: every device paired with this PC, grouped
// the way Windows groups them (input, audio, other), each with connect or
// disconnect and more; and Add device, which looks for devices nearby and
// pairs one. All of it through `omarchy bluetooth … --json`.
SettingsPage {
    id: page
    pageId: "devices/bluetooth"
    parentId: "devices"
    title: qsTr("Devices")
    description: qsTr("Pair, connect and remove Bluetooth devices")
    keywords: "bluetooth pair connect disconnect forget remove add device headphones mouse keyboard controller speaker trust"

    // devices/bluetooth/add: start looking at once.
    function show(argument) {
        if (argument === "add")
            startScan = true
    }
    property bool startScan: false

    function refresh() {
        bt.refresh()
    }
    onShownChanged: if (shown) refresh()

    BluetoothState {
        id: bt
        onStatusChanged: if (page.startScan && bt.powered) { page.startScan = false; bt.scan() }
    }
    Timer {
        interval: 5000
        repeat: true
        running: page.shown && !bt.scanning && !bt.powerBusy
        onTriggered: bt.refresh()
    }
    ConfirmDialog { id: confirm }

    function remove(device) {
        confirm.ask({
            title: qsTr("Remove this device?"),
            text: qsTr("%1 is disconnected and forgotten. To use it again, pair it again.").arg(device.label || device.address),
            confirmText: qsTr("Remove"),
            accepted: () => bt.act("forget", device.address)
        })
    }

    // What a device's line under its name says.
    function stateOf(device) {
        const doing = bt.busy[device.address]
        if (doing)
            return { connect: qsTr("Connecting…"), disconnect: qsTr("Disconnecting…"), pair: qsTr("Pairing…"),
                     forget: qsTr("Removing…") }[doing] || qsTr("Working on it…")
        const parts = [device.connected ? qsTr("Connected") : device.paired ? qsTr("Paired") : qsTr("Not paired")]
        if (device.battery !== null && device.battery !== undefined)
            parts.push(qsTr("Battery %1%").arg(device.battery))
        return parts.join(" · ")
    }

    // One device: its icon, name and state, connect or disconnect, and "…".
    component DeviceCard: SettingsCard {
        id: deviceCard
        required property var modelData
        readonly property var art: ConnectIcons.forDevice(modelData.icon)
        readonly property bool working: !!bt.busy[modelData.address]
        searchable: false
        iconPath: art.path
        iconDuo: art.duo
        title: modelData.label || modelData.name || modelData.address
        description: page.stateOf(modelData)

        Button {
            text: deviceCard.modelData.connected ? qsTr("Disconnect") : qsTr("Connect")
            enabled: bt.powered && !deviceCard.working
            flat: true
            Material.roundedScale: theme.radius
            onClicked: bt.act(deviceCard.modelData.connected ? "disconnect" : "connect", deviceCard.modelData.address)
        }
        ToolButton {
            implicitWidth: 36
            implicitHeight: 36
            enabled: !deviceCard.working
            Accessible.name: qsTr("More options")
            onClicked: more.open()
            contentItem: Item {
                Icon { anchors.centerIn: parent; path: Icons.more; color: Material.foreground; size: 18; lineWidth: 2.4 }
            }
            Menu {
                id: more
                y: parent.height
                MenuItem {
                    text: qsTr("Trust this device")
                    checkable: true
                    checked: deviceCard.modelData.trusted === true
                    onTriggered: bt.act(deviceCard.modelData.trusted ? "untrust" : "trust", deviceCard.modelData.address)
                }
                MenuSeparator {}
                MenuItem {
                    text: qsTr("Remove device")
                    onTriggered: page.remove(deviceCard.modelData)
                }
            }
        }
    }

    InfoBar {
        visible: bt.loaded && !bt.available
        severity: "warning"
        title: qsTr("No Bluetooth")
        text: qsTr("This PC has no Bluetooth adapter, or its service isn't running.")
        Button {
            text: qsTr("Restart Bluetooth")
            flat: true
            onClicked: sys.terminal(["omarchy", "restart", "bluetooth"], () => bt.refresh())
        }
    }
    InfoBar {
        visible: bt.error !== ""
        severity: "error"
        text: bt.error
        closable: true
        onClosed: bt.error = ""
    }

    SwitchCard {
        iconPath: ConnectIcons.bluetooth
        title: qsTr("Bluetooth")
        description: bt.powered ? qsTr("Shown to devices paired with it as “%1”").arg(bt.alias) : ""
        searchDescription: qsTr("Turn Bluetooth on or off")
        keywords: "bluetooth wireless on off radio"
        enabled: bt.available
        isOn: bt.powered
        busy: bt.powerBusy
        onSwitched: value => bt.setPower(value)
    }

    SettingsCard {
        iconPath: Icons.plus
        title: qsTr("Add a device")
        description: bt.scanning ? qsTr("Looking for devices nearby… Make sure yours is on and in pairing mode.")
                   : !bt.powered ? qsTr("Turn on Bluetooth to add a device")
                   : qsTr("Put the device in pairing mode, then look for it here")
        searchDescription: qsTr("Pair headphones, a mouse, a keyboard or a controller")
        keywords: "pair add new device scan search discover pairing mode"
        BusyIndicator {
            visible: bt.scanning
            running: visible
            implicitWidth: 24
            implicitHeight: 24
        }
        Button {
            text: bt.scanned ? qsTr("Look again") : qsTr("Add device")
            highlighted: true
            enabled: bt.powered && !bt.scanning
            Material.roundedScale: theme.radius
            onClicked: bt.scan()
        }
    }

    // What the last look found.
    SectionHeader {
        visible: bt.scanned || bt.scanning
        text: qsTr("Nearby devices")
    }
    Label {
        visible: bt.scanned && !bt.scanning && bt.nearby.length === 0
        Layout.fillWidth: true
        Layout.leftMargin: 4
        text: qsTr("Nothing new was found. Make sure the device is on, close by and in pairing mode, then look again.")
        wrapMode: Text.WordWrap
        opacity: 0.7
    }
    Repeater {
        model: bt.nearby
        SettingsCard {
            id: nearbyCard
            required property var modelData
            readonly property var art: ConnectIcons.forDevice(modelData.icon)
            searchable: false
            iconPath: art.path
            iconDuo: art.duo
            title: modelData.label || modelData.name || modelData.address
            description: bt.busy[modelData.address] ? qsTr("Pairing… If the device shows a code, check it matches, then accept it there.")
                                                    : modelData.address
            BusyIndicator {
                visible: !!bt.busy[nearbyCard.modelData.address]
                running: visible
                implicitWidth: 22
                implicitHeight: 22
            }
            Button {
                text: qsTr("Pair")
                enabled: bt.powered && !bt.busy[nearbyCard.modelData.address]
                Material.roundedScale: theme.radius
                onClicked: bt.act("pair", nearbyCard.modelData.address)
            }
        }
    }

    // The paired devices, as Windows groups them.
    Repeater {
        model: [
            { key: "input", title: qsTr("Input") },
            { key: "audio", title: qsTr("Audio") },
            { key: "other", title: qsTr("Other devices") }
        ]
        ColumnLayout {
            id: group
            required property var modelData
            readonly property var members: bt.sorted.filter(d => Util.deviceGroup(d.icon) === modelData.key)
            Layout.fillWidth: true
            spacing: 4
            visible: members.length > 0
            SectionHeader { text: group.modelData.title }
            Repeater {
                model: group.members
                DeviceCard {}
            }
        }
    }
    Label {
        visible: bt.loaded && bt.available && bt.paired.length === 0
        Layout.fillWidth: true
        Layout.topMargin: 16
        Layout.leftMargin: 4
        text: qsTr("No devices are paired with this PC yet.")
        opacity: 0.7
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        iconPath: ConnectIcons.speaker
        title: qsTr("Sound")
        description: qsTr("Choose where sound plays, and the microphone")
        keywords: "sound audio output headphones speakers"
        onClicked: page.navigate("system/sound")
    }
}
