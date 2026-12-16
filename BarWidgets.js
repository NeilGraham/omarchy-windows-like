// Omarchy's own bar widgets, as the taskbar sees them: finding them in the
// bar's window, what their labels say (SystemTray.qml), and which of them sit
// behind the quick settings button (QuickSettings.qml). Free of QML, so tests
// can run it in node (tests/bar_widgets.test.js).

// Every widget under `start` (the bar window's content) that `accept(name)`
// says yes to, as [{ name, widget }]. Omarchy's bar hands a plugin only its own
// widgets, so the others are found by their moduleName.
function find(start, accept) {
  var found = []
  var queue = start ? [start] : []
  for (var at = 0; at < queue.length && at < 5000; at++) {
    var item = queue[at]
    if (!item)
      continue
    var name = "moduleName" in item ? String(item.moduleName || "") : ""
    if (name !== "" && "bar" in item && accept(name)) {
      found.push({ name: name, widget: item })
      continue
    }
    var kids = item.children || []
    for (var i = 0; i < kids.length; i++)
      queue.push(kids[i])
  }
  return found
}

// A widget's bar button: the first item down from it with a tooltipText
// (Omarchy's WidgetButton shows that on hover).
function findButton(item, depth) {
  depth = depth || 0
  if (!item || depth > 4)
    return null
  if ("tooltipText" in item && "bar" in item && typeof item.tooltipText === "string")
    return item
  var kids = item.children || []
  for (var i = 0; i < kids.length; i++) {
    var found = findButton(kids[i], depth + 1)
    if (found)
      return found
  }
  return null
}

// The bar's slot showing a widget: what it takes its room on the bar from.
function slotOf(widget) {
  for (var p = widget ? widget.parent : null; p; p = p.parent)
    if ("owner" in p && "activeItem" in p && "pool" in p)
      return p.owner || null
  return null
}

// ---------- Labels ----------

function wifiName(w) {
  return String((w.info && w.info.ssid) || (w.connectedWifiNetwork && w.connectedWifiNetwork.ssid) || "")
}

function bluetoothNames(w) {
  return (w.connectedDevices || []).map(function(d) {
    return d ? String(d.name || d.deviceName || d.alias || "") : ""
  }).filter(function(n) {
    return n !== ""
  })
}

function percent(fraction) {
  return Math.round((Number(fraction) || 0) * 100) + "%"
}

// What each widget's label says: label(name, widget, t), with Omarchy's
// translations as t; "" for a widget with none here.
var labelers = {
  "omarchy.audio": function(w) {
    if (!w.hasOutput)
      return "No audio output"
    return w.outputMuted ? "Volume: muted" : "Volume: " + percent(w.outputVolume)
  },
  "omarchy.network": function(w, t) {
    if (w.hasCaptivePortal)
      return t("network.signInToNetwork")
    if (w.restricted)
      return t("network.limitedAccess")
    if (w.kind === "wifi")
      return wifiName(w) !== "" ? "Wi-Fi: " + wifiName(w) : "Wi-Fi: connected"
    if (w.kind === "ethernet")
      return "Ethernet: connected"
    return "Network: not connected"
  },
  "omarchy.bluetooth": function(w) {
    if (!w.adapter)
      return "Bluetooth: no adapter"
    if (!w.adapter.enabled)
      return "Bluetooth: off"
    var names = bluetoothNames(w)
    return names.length ? "Bluetooth: " + names.join(", ") : "Bluetooth: on"
  },
  "omarchy.power": function(w) {
    if (!w.batteryPresent)
      return "Power"
    return "Battery: " + percent(w.batteryFraction) + (w.charging ? ", charging" : (w.batteryFull ? ", fully charged" : ""))
  },
  "omarchy.monitor": function(w) {
    return Number(w.currentBrightness) >= 0 ? "Brightness: " + w.currentBrightness + "%" : "Display"
  },
  "omarchy.agents": function() {
    return "Agents"
  }
}

function hasLabel(name) {
  return Object.prototype.hasOwnProperty.call(labelers, name)
}

function label(name, widget, t) {
  return widget && hasLabel(name) ? labelers[name](widget, t) : ""
}

// ---------- Quick settings ----------

// Widgets that stay on the taskbar: the clocks and the weather are read there
// rather than opened, and the last two only come up while a device is in use.
var stay = ["omarchy.clock", "omarchy.elsewhen", "omarchy.weather", "omarchy.tray", "omarchy.camera", "omarchy.mv7plus"]

// The widgets on the right of the taskbar that quick settings may take in, in
// the bar's order. Only those that turn out to have a panel are (canGather).
function quickNames(layout, pluginId) {
  var entries = layout && layout.right
  var out = []
  for (var i = 0; i < (entries && entries.length || 0); i++) {
    var e = entries[i]
    var id = String((typeof e === "string" ? e : e && e.id) || "")
    if (id !== "" && id !== pluginId && stay.indexOf(id) === -1 && out.indexOf(id) === -1)
      out.push(id)
  }
  return out
}

function canGather(widget) {
  return !!widget && typeof widget.open === "function" && typeof widget.close === "function" && widget.opened !== undefined
}

// The tiles, as Windows has them: the network and Bluetooth first, then the
// rest in the bar's order. Sound is the slider under them, the battery is at
// the foot.
function tileNames(names) {
  var first = ["omarchy.network", "omarchy.bluetooth"].filter(function(n) {
    return names.indexOf(n) !== -1
  })
  return first.concat(names.filter(function(n) {
    return first.indexOf(n) === -1 && n !== "omarchy.audio" && n !== "omarchy.power"
  }))
}

// "superwhisper.panel" -> "Superwhisper", "omarchy.local-models" -> "Local models"
function plainName(name) {
  var parts = String(name || "").split(".").filter(function(p) {
    return p !== "" && p !== "omarchy" && p !== "panel" && p !== "io" && p !== "com" && p !== "github"
  })
  var last = (parts.length ? parts[parts.length - 1] : String(name || "")).replace(/[-_]+/g, " ")
  return last.charAt(0).toUpperCase() + last.slice(1)
}

// What a tile shows: { text, on, toggle, shown }. `toggle` names the widget's
// function that turns it on and off, for a tile in two halves (the switch, and
// > for its panel); "" when the whole tile opens the panel.
function tile(name, w) {
  if (name === "omarchy.network") {
    var wired = w.kind === "ethernet"
    return {
      text: wired ? "Ethernet" : (w.kind === "wifi" && wifiName(w) !== "" ? wifiName(w) : "Wi-Fi"),
      on: wired || w.kind === "wifi",
      // With a cable in, the tile is the cable's: Wi-Fi's switch is in its panel.
      toggle: !wired && w.canToggleWifi ? "toggleNetwork" : "",
      shown: true
    }
  }
  if (name === "omarchy.bluetooth") {
    var names = w.adapter && w.adapter.enabled ? bluetoothNames(w) : []
    return {
      text: names.length > 1 ? names.length + " devices" : (names[0] || "Bluetooth"),
      on: !!(w.adapter && w.adapter.enabled),
      toggle: "toggleBluetooth",
      shown: !!w.adapter
    }
  }
  if (name === "omarchy.monitor")
    return { text: "Display", on: false, toggle: "", shown: true }
  if (name === "superwhisper.panel")
    return { text: "Superwhisper", on: w.serviceOn === true, toggle: "", shown: true }
  return { text: plainName(name), on: false, toggle: "", shown: true }
}

if (typeof module !== "undefined") {
  module.exports = {
    find: find,
    findButton: findButton,
    slotOf: slotOf,
    hasLabel: hasLabel,
    label: label,
    quickNames: quickNames,
    canGather: canGather,
    tileNames: tileNames,
    plainName: plainName,
    tile: tile
  }
}
