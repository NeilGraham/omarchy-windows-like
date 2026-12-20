import QtQuick
import "ConnectUtil.js" as Util

// The network as Omarchy's commands see it: Wi-Fi (omarchy network wifi
// status --json), the Ethernet adapters (omarchy network ethernet status
// --json), which connection the internet goes through and how much it has
// carried (omarchy network status --verbose), and the radios (rfkill).
// Each page that shows the network has one.
QtObject {
    id: net
    property var wifi: ({})
    property var ethernet: []
    // omarchy network status --verbose, as { key: value }: iface, ip, type,
    // rx_bytes, tx_bytes, internet_ping_ms, …
    property var link: ({})
    property var radios: []
    property bool loaded: false
    property bool wifiBusy: false
    property bool airplaneBusy: false
    property string error: ""

    readonly property bool wifiAvailable: wifi.available === true
    readonly property bool wifiOn: wifi.radio === "on"
    readonly property bool wifiConnected: wifi.connected === true
    readonly property var wired: ethernet.find(i => i.connected) || null
    // "wifi", "ethernet", or "" when there's no connection.
    readonly property string kind: link.type === "wifi" || link.type === "ethernet" ? link.type
                                 : wifiConnected ? "wifi" : wired ? "ethernet" : ""
    readonly property bool online: link.internet_ping_ms !== undefined
    readonly property bool hasBluetoothRadio: radios.some(r => r.type === "bluetooth")
    readonly property bool hasWifiRadio: radios.some(r => r.type === "wlan")
    // Airplane mode: every radio there is, off.
    readonly property bool airplane: (hasWifiRadio || hasBluetoothRadio)
                                     && (!hasWifiRadio || wifi.radio === "off")
                                     && radios.filter(r => r.type === "bluetooth").every(r => r.soft === "blocked")

    function message(err, fallback) {
        const text = String(err || "").trim().split("\n").filter(l => l !== "").pop() || ""
        return text.replace(/^omarchy-[a-z-]+:\s*/, "").replace(/^Error:\s*/, "") || fallback
    }

    function refresh() {
        sys.run(["omarchy", "network", "wifi", "status", "--json"], (code, out) => {
            const value = code === 0 ? Util.parse(out) : null
            net.wifi = value || {}
            net.loaded = true
        })
        sys.run(["omarchy", "network", "ethernet", "status", "--json"], (code, out) => {
            const value = code === 0 ? Util.parse(out) : null
            net.ethernet = value && Array.isArray(value.interfaces) ? value.interfaces : []
        })
        sys.run(["omarchy", "network", "status", "--verbose"], (code, out) => {
            const map = {}
            for (const line of out.split("\n")) {
                const tab = line.indexOf("\t")
                if (tab > 0)
                    map[line.slice(0, tab)] = line.slice(tab + 1)
            }
            net.link = map
        }, 15000)
        sys.run(["rfkill", "-J"], (code, out) => {
            const value = code === 0 ? Util.parse(out) : null
            net.radios = value && Array.isArray(value.rfkilldevices) ? value.rfkilldevices : []
        })
    }

    function setWifi(on) {
        if (wifiBusy)
            return
        wifiBusy = true
        error = ""
        sys.run(["omarchy", "network", "wifi", on ? "on" : "off", "--json"], (code, out, err) => {
            wifiBusy = false
            if (code !== 0)
                error = message(err, on ? qsTr("Wi-Fi didn't turn on.") : qsTr("Wi-Fi didn't turn off."))
            refresh()
        }, 20000)
    }

    // Every radio off, or back on: Wi-Fi and Bluetooth the way Omarchy turns
    // each off (Bluetooth's lasts across restarts, as Windows' does).
    function setAirplane(on) {
        if (airplaneBusy)
            return
        airplaneBusy = true
        error = ""
        let left = 0
        const done = (code, out, err) => {
            if (code !== 0)
                error = message(err, qsTr("Not every radio could be switched."))
            if (--left === 0) {
                airplaneBusy = false
                refresh()
            }
        }
        const state = on ? "off" : "on"
        if (hasWifiRadio) {
            left++
            sys.run(["omarchy", "network", "wifi", state], done, 20000)
        }
        if (hasBluetoothRadio) {
            left++
            sys.run(["omarchy", "bluetooth", state], done, 30000)
        }
        if (left === 0)
            airplaneBusy = false
    }
}
