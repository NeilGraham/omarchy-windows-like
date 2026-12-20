import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons

// Bluetooth & devices, as on Windows 11: the paired devices as tiles at the
// top (connect, disconnect, remove), Bluetooth on or off, and the pages for
// each kind of device. Bluetooth is Omarchy's (omarchy bluetooth … --json).
SettingsPage {
    id: page
    pageId: "devices"
    title: qsTr("Bluetooth & devices")
    description: qsTr("Bluetooth, mouse, touchpad, keyboard, printers")
    keywords: "bluetooth devices peripherals headphones mouse keyboard printer"

    property bool hasTouchpad: false

    function refresh() {
        bt.refresh()
        sys.run(["omarchy", "hw", "touchpad"], (code, out) => page.hasTouchpad = code === 0 && out.trim() !== "")
    }
    onShownChanged: if (shown) refresh()

    BluetoothState { id: bt }
    // Devices connect and disconnect on their own: look again now and then.
    Timer {
        interval: 5000
        repeat: true
        running: page.shown && !bt.powerBusy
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

    // The tiles: up to three paired devices, then Add device.
    Flow {
        Layout.fillWidth: true
        spacing: 8
        visible: bt.available
        Repeater {
            model: bt.powered ? bt.sorted.slice(0, 3) : []
            DeviceTile {
                required property var modelData
                device: modelData
                busy: !!bt.busy[modelData.address]
                onConnectClicked: bt.act("connect", modelData.address)
                onDisconnectClicked: bt.act("disconnect", modelData.address)
                onRemoveClicked: page.remove(modelData)
            }
        }
        DeviceTile {
            adding: true
            onClicked: page.navigate("devices/bluetooth/add")
        }
    }
    SettingsCard {
        visible: bt.available
        searchable: false
        title: ""
        implicitHeight: 40
        clickable: true
        onClicked: page.navigate("devices/bluetooth")
        contentItem: Label {
            text: qsTr("View more devices")
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }
    Item { implicitHeight: 4 }

    InfoBar {
        visible: bt.error !== ""
        severity: "error"
        text: bt.error
        closable: true
        onClosed: bt.error = ""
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

    SwitchCard {
        iconPath: ConnectIcons.bluetooth
        title: qsTr("Bluetooth")
        description: !bt.loaded ? "" : bt.powered ? qsTr("Shown to devices paired with it as “%1”").arg(bt.alias) : qsTr("Off")
        searchDescription: qsTr("Turn Bluetooth on or off")
        keywords: "bluetooth wireless on off radio"
        enabled: bt.available
        isOn: bt.powered
        busy: bt.powerBusy
        onSwitched: on => bt.setPower(on)
    }

    Item { implicitHeight: 8 }
    SettingsCard {
        iconPath: ConnectIcons.devices
        iconDuo: ConnectIcons.devicesDuo
        title: qsTr("Devices")
        description: qsTr("Mouse, keyboard, headphones, speakers, controllers and other Bluetooth devices")
        keywords: "bluetooth pair connect disconnect forget remove add device"
        clickable: true
        onClicked: page.navigate("devices/bluetooth")
        Button {
            text: qsTr("Add device")
            highlighted: true
            enabled: bt.powered
            Material.roundedScale: theme.radius
            onClicked: page.navigate("devices/bluetooth/add")
        }
        Icon {
            path: Icons.chevron
            color: Material.foreground
            opacity: 0.7
            size: 16
            mirrorable: true
        }
    }
    LinkCard {
        iconPath: ConnectIcons.printer
        iconDuo: ConnectIcons.printerDuo
        title: qsTr("Printers & scanners")
        description: qsTr("Add printers, the default printer, print queues")
        keywords: "printer print cups scanner queue default"
        onClicked: page.navigate("devices/printers")
    }
    LinkCard {
        iconPath: ConnectIcons.mouse
        iconDuo: ConnectIcons.mouseDuo
        title: qsTr("Mouse")
        description: qsTr("Buttons, pointer speed, scrolling")
        keywords: "mouse pointer cursor speed sensitivity acceleration scroll left handed"
        onClicked: page.navigate("devices/mouse")
    }
    LinkCard {
        iconPath: ConnectIcons.touchpad
        iconDuo: ConnectIcons.touchpadDuo
        title: qsTr("Touchpad")
        description: page.hasTouchpad ? qsTr("Taps, gestures, scrolling") : qsTr("No touchpad found on this PC")
        searchDescription: qsTr("Taps, gestures, scrolling")
        keywords: "touchpad trackpad tap click gestures scroll natural"
        onClicked: page.navigate("devices/touchpad")
    }
    LinkCard {
        iconPath: ConnectIcons.keyboard
        iconDuo: ConnectIcons.keyboardDuo
        title: qsTr("Keyboard")
        description: qsTr("Repeat delay and rate, Num Lock, the top row of keys")
        keywords: "keyboard repeat delay rate numlock function keys fn media keys"
        onClicked: page.navigate("devices/keyboard")
    }
}
