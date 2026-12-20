import QtQuick
import "ConnectUtil.js" as Util

// Bluetooth as Omarchy's own command sees it (omarchy bluetooth … --json):
// whether it's on, the devices paired with this PC, the ones found nearby,
// and doing things to them. Each page that shows Bluetooth has one.
QtObject {
    id: bt
    property var status: ({})
    property var devices: []
    property var nearby: []
    property bool loaded: false
    property bool powerBusy: false
    property bool scanning: false
    property bool scanned: false
    // address -> what is being done to it ("connect", "pair", …)
    property var busy: ({})
    property string error: ""

    readonly property bool available: status.available === true
    readonly property bool powered: status.powered === true
    readonly property string alias: (status.controller && (status.controller.alias || status.controller.name)) || sys.hostName
    readonly property var paired: devices.filter(d => d.paired)
    // Connected first, then by name, as Windows lists them.
    readonly property var sorted: paired.slice().sort((a, b) => (b.connected - a.connected)
                                                      || String(a.label).localeCompare(String(b.label)))

    signal finished(string action, string address, bool ok)

    function message(err, fallback) {
        const text = String(err || "").trim().split("\n").filter(l => l !== "").pop() || ""
        return text.replace(/^omarchy-bluetooth:\s*/, "") || fallback
    }

    function refresh() {
        sys.run(["omarchy", "bluetooth", "status", "--json"], (code, out) => {
            const value = code === 0 ? Util.parse(out) : null
            if (value)
                bt.status = value
            bt.loaded = true
        })
        sys.run(["omarchy", "bluetooth", "list", "--json"], (code, out) => {
            const value = code === 0 ? Util.parse(out) : null
            if (Array.isArray(value))
                bt.devices = value
        })
    }

    // On or off, the way Omarchy does it (an rfkill block that lasts).
    function setPower(on) {
        if (powerBusy)
            return
        powerBusy = true
        error = ""
        sys.run(["omarchy", "bluetooth", on ? "on" : "off", "--json"], (code, out, err) => {
            powerBusy = false
            if (code !== 0)
                error = message(err, on ? qsTr("Bluetooth didn't turn on.") : qsTr("Bluetooth didn't turn off."))
            if (on && code === 0)
                nearby = []
            refresh()
        }, 30000)
    }

    // connect, disconnect, pair (pairs, trusts and connects), forget, trust, untrust.
    function act(action, address) {
        if (busy[address])
            return
        const next = Object.assign({}, busy)
        next[address] = action
        busy = next
        error = ""
        sys.run(["omarchy", "bluetooth", action, address, "--json"], (code, out, err) => {
            const after = Object.assign({}, busy)
            delete after[address]
            busy = after
            if (code !== 0) {
                const what = { connect: qsTr("Couldn't connect."), disconnect: qsTr("Couldn't disconnect."),
                               pair: qsTr("Couldn't pair. Make sure the device is in pairing mode, then try again."),
                               forget: qsTr("Couldn't remove the device.") }[action] || qsTr("That didn't work.")
                error = message(err, what)
            }
            if (action === "pair" && code === 0)
                nearby = nearby.filter(d => d.address !== address)
            finished(action, address, code === 0)
            refresh()
        }, action === "pair" ? 90000 : 40000)
    }

    // Looks for devices nearby for a few seconds; `nearby` is what it found
    // that isn't paired yet.
    function scan() {
        if (scanning || !powered)
            return
        scanning = true
        error = ""
        sys.run(["omarchy", "bluetooth", "scan", "--timeout", "8", "--json"], (code, out) => {
            const value = code === 0 ? Util.parse(out) : null
            scanning = false
            scanned = true
            if (Array.isArray(value))
                nearby = value.filter(d => !d.paired)
            else
                error = qsTr("Couldn't look for devices.")
            refresh()
        }, 30000)
    }
}
