import QtQuick
import "ConnectUtil.js" as Util

// The clock as timedatectl and Omarchy see it: the time zone and its UTC
// offset, network time, the last sync, the taskbar clock's format, and the
// language and region formats. Each time page has one.
QtObject {
    id: time
    property string zone: ""
    property string offset: ""
    property bool ntp: false
    property bool canNtp: true
    property bool synced: false
    property string server: ""
    property string language: ""
    property string region: ""
    property var regions: []
    property var languages: []
    property string clockFormat: ""
    property string clockFormatAlt: ""
    property bool hasClock: false
    property date now: new Date()
    property bool busy: false
    property string error: ""

    readonly property string zoneText: zone === "" ? "" : (offset !== "" ? "(" + offset + ") " : "") + zone.replace(/_/g, " ")
    readonly property var regionRow: regions.find(r => r.code === region) || null
    readonly property var languageRow: languages.find(l => l.code === language) || null
    // What "follows the language" writes things like: the language's own
    // region, or English's, en-US.
    readonly property var languageRegion: regions.find(r => r.code === language) || regions.find(r => r.code.indexOf(language + "-") === 0) || null

    function refresh() {
        now = new Date()
        sys.run(["timedatectl", "show"], (code, out) => {
            const v = {}
            for (const line of out.split("\n")) {
                const at = line.indexOf("=")
                if (at > 0)
                    v[line.slice(0, at)] = line.slice(at + 1)
            }
            time.zone = v.Timezone || ""
            time.ntp = v.NTP === "yes"
            time.canNtp = v.CanNTP !== "no"
            time.synced = v.NTPSynchronized === "yes"
        })
        sys.run(["timedatectl", "status"], (code, out) => {
            const m = /Time zone:.*\(([^)]*)\)/.exec(out)
            time.offset = m ? Util.utcOffset(m[1]) : ""
        })
        sys.run(["timedatectl", "show-timesync", "-p", "ServerName", "--value"], (code, out) => time.server = code === 0 ? out.trim() : "")
        sys.run(["omarchy", "language"], (code, out) => time.language = code === 0 ? out.trim() : "")
        sys.run(["omarchy", "region", "formats"], (code, out) => time.region = code === 0 ? out.trim() : "")
        sys.run(["omarchy", "bar", "get", "omarchy.clock", "format"], (code, out) => {
            time.hasClock = code === 0 && out.trim() !== ""
            time.clockFormat = code === 0 ? out.replace(/\n$/, "") : ""
        })
        sys.run(["omarchy", "bar", "get", "omarchy.clock", "formatAlt"], (code, out) => time.clockFormatAlt = code === 0 ? out.replace(/\n$/, "") : "")
    }

    // The lists change only with Omarchy: read once.
    function loadLists() {
        if (regions.length === 0)
            sys.run(["omarchy", "region", "formats", "list"], (code, out) => {
                time.regions = out.split("\n").filter(l => l !== "").map(l => {
                    const f = l.split("\t")
                    return { code: f[0], name: f[1] || f[0], sample: f[2] || "" }
                })
            })
        if (languages.length === 0)
            sys.run(["omarchy", "language", "list"], (code, out) => {
                time.languages = out.split("\n").filter(l => l !== "").map(l => {
                    const f = l.split("\t")
                    return { native: f[0], code: f[1], english: f[2] || f[0] }
                })
            })
    }

    function message(err, fallback) {
        return String(err || "").trim().split("\n").filter(l => l !== "").pop() || fallback
    }

    // A command that needs root: through sudo when Omarchy's sudo rules let
    // it run without a password (they do for the time zone), else in the
    // terminal, where sudo can ask.
    function asRoot(command, done) {
        sys.run(["sudo", "-n"].concat(command), (code, out, err) => {
            if (code === 0)
                done(0, "")
            else if (/password is required|terminal is required/.test(err))
                sys.terminal(["sudo"].concat(command), c => done(c, ""))
            else
                done(code, err || out)
        }, 30000)
    }

    function setZone(zone) {
        busy = true
        error = ""
        asRoot(["timedatectl", "set-timezone", zone], (code, err) => {
            busy = false
            if (code !== 0)
                error = message(err, qsTr("The time zone didn't change."))
            else
                sys.run(["omarchy-shell", "-q", "omarchy.clock", "refresh"])
            refresh()
        })
    }

    // timedatectl asks polkit, which shows its own password prompt.
    function setNtp(on) {
        busy = true
        error = ""
        sys.run(["timedatectl", "set-ntp", on ? "true" : "false"], (code, out, err) => {
            busy = false
            if (code !== 0)
                error = message(err, qsTr("That didn't change."))
            refresh()
        }, 120000)
    }

    function setTime(text) {
        busy = true
        error = ""
        sys.run(["timedatectl", "set-time", text], (code, out, err) => {
            busy = false
            if (code !== 0)
                error = message(err, qsTr("The time didn't change."))
            else
                sys.run(["omarchy-shell", "-q", "omarchy.clock", "refresh"])
            refresh()
        }, 120000)
    }

    // Omarchy's way: restart systemd-timesyncd (omarchy update time).
    function syncNow() {
        busy = true
        error = ""
        asRoot(["systemctl", "restart", "systemd-timesyncd"], (code, err) => {
            busy = false
            if (code !== 0)
                error = message(err, qsTr("Couldn't sync the time."))
            refresh()
        })
    }

    // The taskbar clock (omarchy.clock): both of its formats, the one shown
    // and the one a click switches to.
    function setClock(change) {
        // One after the other: both write shell.json.
        const alt = clockFormatAlt
        const setAlt = () => alt === "" ? refresh()
                                        : sys.run(["omarchy", "bar", "set", "omarchy.clock", "formatAlt", change(alt)], () => refresh())
        if (clockFormat !== "")
            sys.run(["omarchy", "bar", "set", "omarchy.clock", "format", change(clockFormat)], setAlt)
        else
            setAlt()
    }
}
