import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "ConnectIcons.js" as ConnectIcons
import "ConnectUtil.js" as Util

// Bluetooth & devices > Printers & scanners. Omarchy prints through CUPS
// and sets printers up with system-config-printer, so: the printers CUPS
// knows (lpstat), which is the default (lpoptions -d, for this user, as
// Windows' default printer is), each one's queue, and Add device opening
// the printer setup. Without CUPS, how to put it back.
SettingsPage {
    id: page
    pageId: "devices/printers"
    parentId: "devices"
    title: qsTr("Printers & scanners")
    description: qsTr("Add printers, the default printer, print queues")
    keywords: "printer print cups scanner queue default add printer lpstat"

    property bool cups: true
    property bool loaded: false
    property var printers: []
    property string defaultPrinter: ""
    readonly property bool canSetUp: sys.which("system-config-printer") !== ""

    function refresh() {
        page.cups = sys.which("lpstat") !== ""
        if (!page.cups) {
            page.loaded = true
            return
        }
        sys.run(["lpstat", "-p"], (code, out) => {
            page.printers = Util.printers(out)
            page.loaded = true
        })
        sys.run(["lpstat", "-d"], (code, out) => {
            const m = /:\s*(\S+)\s*$/.exec(out.trim())
            page.defaultPrinter = code === 0 && m && !/no system default/.test(out) ? m[1] : ""
        })
    }
    onShownChanged: if (shown) refresh()

    function setDefault(name) {
        sys.run(["lpoptions", "-d", name], () => refresh())
    }

    InfoBar {
        visible: !page.cups
        severity: "warning"
        title: qsTr("Printing isn't installed")
        text: qsTr("Omarchy prints with CUPS, which isn't on this PC. Install it to add printers.")
        Button {
            text: qsTr("Install")
            flat: true
            // Omarchy's own packages for printing, and the socket it starts CUPS from.
            onClicked: sys.terminal(["bash", "-c", "omarchy pkg add cups cups-filters cups-pk-helper system-config-printer && sudo systemctl enable --now cups.socket"],
                                    () => page.refresh())
        }
    }

    SettingsCard {
        iconPath: Icons.plus
        title: qsTr("Add a printer or scanner")
        description: qsTr("Find a printer on the network or plugged in, and set it up")
        keywords: "add printer new network usb setup driver"
        enabled: page.cups
        Button {
            text: qsTr("Add device")
            highlighted: true
            enabled: page.canSetUp
            Material.roundedScale: theme.radius
            onClicked: sys.launch(["system-config-printer"])
        }
    }

    SectionHeader {
        visible: page.cups
        text: qsTr("Printers")
    }
    Label {
        visible: page.cups && page.loaded && page.printers.length === 0
        Layout.fillWidth: true
        Layout.leftMargin: 4
        text: qsTr("No printers are set up yet.")
        opacity: 0.7
    }
    Repeater {
        model: page.printers
        ExpanderCard {
            id: printerCard
            required property var modelData
            readonly property bool isDefault: modelData.name === page.defaultPrinter
            searchable: false
            iconPath: ConnectIcons.printer
            iconDuo: ConnectIcons.printerDuo
            title: modelData.name.replace(/_/g, " ")
            description: [isDefault ? qsTr("Default") : "",
                          modelData.state === "printing" ? qsTr("Printing") : modelData.state === "disabled" ? qsTr("Paused") : qsTr("Ready"),
                          modelData.detail].filter(s => s !== "").join(" · ")
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 38
                spacing: 8
                Button {
                    text: qsTr("Set as default")
                    enabled: !printerCard.isDefault
                    Material.roundedScale: theme.radius
                    onClicked: page.setDefault(printerCard.modelData.name)
                }
                Button {
                    text: qsTr("Open print queue")
                    flat: true
                    onClicked: sys.openUrl("http://localhost:631/printers/" + encodeURIComponent(printerCard.modelData.name))
                }
                Button {
                    text: qsTr("Printer properties")
                    flat: true
                    visible: page.canSetUp
                    onClicked: sys.launch(["system-config-printer"])
                }
                Item { Layout.fillWidth: true }
            }
        }
    }

    SectionHeader {
        visible: page.cups
        text: qsTr("Related settings")
    }
    LinkCard {
        visible: page.cups
        external: true
        iconPath: ConnectIcons.globe
        title: qsTr("Print server")
        description: qsTr("CUPS' own page in the browser: every printer, queue and option")
        keywords: "cups web interface localhost 631 server"
        onClicked: sys.openUrl("http://localhost:631/")
    }
}
