.pragma library

// What the connect pages work out from what Omarchy's commands say.

// A command's JSON output, or null. (sys.runJson's value doesn't reach
// QML here, so the pages parse what sys.run hands them.)
function parse(text) {
    try {
        return JSON.parse(text)
    } catch (e) {
        return null
    }
}

// 0 to 4 bars for a Wi-Fi signal in percent, as Windows draws them.
function bars(signal) {
    var s = Number(signal) || 0
    return s >= 75 ? 4 : s >= 50 ? 3 : s >= 25 ? 2 : s > 0 ? 1 : 0
}

// "2.5 Gbps", "100 Mbps".
function linkSpeed(mbps) {
    var n = Number(mbps) || 0
    if (n <= 0)
        return ""
    return n >= 1000 ? (Math.round(n / 100) / 10) + " Gbps" : n + " Mbps"
}

// Where a Bluetooth device goes on the Devices page, as Windows groups them.
function deviceGroup(icon) {
    var name = String(icon || "")
    if (/input|mouse|keyboard|tablet|gaming|joystick/.test(name))
        return "input"
    if (/audio|headset|headphone|speaker/.test(name))
        return "audio"
    return "other"
}

// A Wi-Fi network's security as NetworkManager says it ("WPA2 WPA3",
// "WPA2 802.1X", "open") -> what it asks for to join.
function needsPassword(security) {
    var s = String(security || "").toUpperCase()
    return s !== "" && s !== "OPEN" && s !== "OWE" && s !== "--"
}
function enterprise(security) {
    return /802\.1X|EAP/i.test(String(security || ""))
}

// "America/Denver" -> "Denver", "America/Argentina/Buenos_Aires" -> "Buenos Aires".
function zoneCity(zone) {
    var parts = String(zone || "").split("/")
    return parts[parts.length - 1].replace(/_/g, " ")
}

// timedatectl status's "(MST, -0700)" -> "UTC-07:00"
function utcOffset(text) {
    var m = /([+-])(\d\d)(\d\d)/.exec(String(text || ""))
    if (!m)
        return ""
    return "UTC" + (m[1] === "-" ? "\u2212" : "+") + m[2] + ":" + m[3]
}

// The taskbar clock's format (Qt's, as omarchy.clock takes it): its first
// line is the time, any line after it the date.
var amPm = /\s*\b(AP|ap|A|a)\b/
function is24Hour(format) {
    return !amPm.test(String(format || "").split("\n")[0])
}
function with24Hour(format, on) {
    var lines = String(format || "").split("\n")
    var time = lines[0]
    if (on) {
        time = time.replace(amPm, "").replace(/\bh{1,2}(?=[:.])/, "HH")
    } else if (!amPm.test(time)) {
        time = time.replace(/\bH{1,2}(?=[:.])/, "h").replace(/(\bh[:.]mm(?:[:.]ss)?)/, "$1 AP")
    }
    lines[0] = time
    return lines.join("\n")
}
function hasSeconds(format) {
    return /mm[:.]ss/.test(String(format || "").split("\n")[0])
}
function withSeconds(format, on) {
    var lines = String(format || "").split("\n")
    lines[0] = on ? (hasSeconds(lines[0]) ? lines[0] : lines[0].replace(/mm/, "mm:ss"))
                  : lines[0].replace(/([:.])ss/, "")
    return lines.join("\n")
}

// `lpstat -p` -> [{ name, state: "idle" | "printing" | "disabled", detail }].
function printers(text) {
    var out = []
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; ++i) {
        var m = /^printer (\S+) (.*)$/.exec(lines[i])
        if (!m)
            continue
        var rest = m[2]
        var state = /disabled/.test(rest) ? "disabled" : /now printing/.test(rest) ? "printing" : "idle"
        var detail = ""
        // An indented line after it says why (a paused or failing queue).
        if (i + 1 < lines.length && /^\s+\S/.test(lines[i + 1]))
            detail = lines[i + 1].trim()
        out.push({ name: m[1], state: state, detail: detail })
    }
    return out
}
