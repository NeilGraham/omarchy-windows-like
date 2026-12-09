// The bar for each workspace layout, for WindowsLike.qml; free of QML so
// tests can run it in node (tests/layouts.test.js).
//
// A Windows workspace shows the taskbar, Omarchy's other layouts its own bar
// and dock. hypr/windows-like.lua tells the shell which one the focused
// workspace wants, and swap() works out the files that make it so:
// shell.json's bar and dock.visibility, and the taskbar's height and icon
// sizes in shell.toml. The bar going out is kept, so changes made to either
// one stay (bar-backup.json for Omarchy's, bar-windows.json for the taskbar).
.pragma library

var MARKS = ["# omarchy-windows-like taskbar height", "# omarchy-windows-like taskbar icons"]

function parse(text) {
    try {
        var value = JSON.parse(String(text || ""))
        return value && typeof value === "object" ? value : null
    } catch (e) {
        return null
    }
}

function isTaskbar(bar, pluginId) {
    var layout = bar && bar.layout
    if (!layout || typeof layout !== "object")
        return false
    for (var section in layout) {
        var entries = layout[section]
        if (!Array.isArray(entries))
            continue
        for (var i = 0; i < entries.length; i++) {
            var e = entries[i]
            if (e && e.id === pluginId && (e.part === "start" || e.part === "apps"))
                return true
        }
    }
    return false
}

function marked(line) {
    return line.endsWith(MARKS[0]) || line.endsWith(MARKS[1])
}

// shell.toml with the taskbar's lines ("key = value") in [bar], marked as
// ours, or none of ours with lines empty. A key the user set themselves in
// [bar] is left to them. As set_bar_toml in bin/omarchy-windows-like.
function tomlWith(text, lines) {
    text = String(text || "")
    var all = text.split("\n")
    if (all.length && all[all.length - 1] === "")
        all.pop()
    var kept = all.filter(function(l) { return !marked(l) })
    function own(key) {
        var section = null
        for (var i = 0; i < kept.length; i++) {
            var s = kept[i].trim()
            if (s.startsWith("["))
                section = s
            else if (section === "[bar]" && s.split("=")[0].trim() === key)
                return true
        }
        return false
    }
    var entries = []
    for (var j = 0; j < (lines || []).length; j++) {
        var key = String(lines[j]).split("=")[0].trim()
        if (key && !own(key))
            entries.push(lines[j] + " " + (key === "size-horizontal" ? MARKS[0] : MARKS[1]))
    }
    if (entries.length) {
        var at = kept.indexOf("[bar]")
        if (at >= 0)
            kept.splice.apply(kept, [at + 1, 0].concat(entries))
        else
            kept = kept.concat(kept.length && kept[kept.length - 1] !== "" ? [""] : [], ["[bar]"], entries)
    }
    // A [bar] table left empty by taking our lines out goes too.
    var out = []
    for (var k = 0; k < kept.length; k++) {
        if (kept[k] === "[bar]") {
            var next = ""
            for (var m = k + 1; m < kept.length; m++)
                if (kept[m].trim()) {
                    next = kept[m]
                    break
                }
            if (next === "" || next.startsWith("["))
                continue
        }
        out.push(kept[k])
    }
    var result = out.join("\n").replace(/^\n+|\n+$/g, "")
    return result ? result + "\n" : ""
}

function json(value) {
    return JSON.stringify(value, null, 2) + "\n"
}

// What to write for the focused workspace's look ("windows" or "omarchy"),
// from the files as they are now: null when they already show it (or can't).
// Each field is a file's new text, or null to leave it.
function swap(a) {
    var config = parse(a.config)
    if (!config)
        return null
    var showing = isTaskbar(config.bar, a.pluginId)
    var out = { config: null, toml: null, omarchyBar: null, windowsBar: null, dockVisibility: null }
    var dock = config.dock && typeof config.dock === "object" ? config.dock : null
    if (a.look === "windows") {
        var taskbar = parse(a.windowsBar)
        if (showing || !isTaskbar(taskbar, a.pluginId))
            return null
        out.omarchyBar = json(config.bar || {})
        if (dock && dock.visibility && dock.visibility !== "off")
            out.dockVisibility = dock.visibility + "\n"
        config.bar = taskbar
        config.dock = Object.assign({}, dock || {}, { visibility: "off" })
        var lines = String(a.tomlLines || "").split("\n").filter(function(l) { return l.trim() !== "" })
        out.toml = tomlWith(a.toml, lines)
    } else if (a.look === "omarchy") {
        if (!showing)
            return null
        out.windowsBar = json(config.bar)
        var own = parse(a.omarchyBar)
        if (own && !isTaskbar(own, a.pluginId)) {
            config.bar = own
        } else {
            // No Omarchy bar kept: the taskbar's widgets without the taskbar.
            var layout = {}
            for (var section in (config.bar.layout || {})) {
                var entries = config.bar.layout[section]
                layout[section] = Array.isArray(entries) ? entries.filter(function(e) { return !e || e.id !== a.pluginId }) : entries
            }
            config.bar = Object.assign({}, config.bar, { layout: layout, position: "top" })
        }
        if (dock && dock.visibility === "off")
            config.dock = Object.assign({}, dock, { visibility: String(a.dockVisibility || "").trim() || "first-app" })
        out.toml = tomlWith(a.toml, [])
    } else {
        return null
    }
    if (out.toml === String(a.toml || ""))
        out.toml = null
    out.config = json(config)
    return out
}
