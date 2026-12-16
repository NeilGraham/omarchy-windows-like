// node tests/bar_widgets.test.js
const assert = require("node:assert/strict")
const test = require("node:test")
const B = require("../BarWidgets.js")

const ID = "io.github.neilgraham.windows-like"
const layout = { left: [{ id: "omarchy.indicators" }], right: [{ id: ID, part: "tray" }, { id: "superwhisper.panel" },
  { id: "omarchy.agents" }, { id: "omarchy.bluetooth" }, { id: "omarchy.network" }, { id: "omarchy.audio" },
  { id: "omarchy.monitor" }, { id: "omarchy.power" }, { id: ID, part: "quick" }, { id: "omarchy.clock" }] }

test("quick settings: the right's widgets, without the clock and this plugin's parts", () => {
  assert.deepEqual(B.quickNames(layout, ID), ["superwhisper.panel", "omarchy.agents", "omarchy.bluetooth", "omarchy.network",
    "omarchy.audio", "omarchy.monitor", "omarchy.power"])
  assert.deepEqual(B.quickNames(null, ID), [])
})

test("quick settings: only widgets with a panel go behind the button", () => {
  assert.equal(B.canGather({ open() {}, close() {}, opened: false }), true)
  assert.equal(B.canGather({ moduleName: "omarchy.keyboard-layout" }), false)
  assert.equal(B.canGather(null), false)
})

test("tiles: network and Bluetooth first; sound and the battery have their own places", () => {
  assert.deepEqual(B.tileNames(B.quickNames(layout, ID)), ["omarchy.network", "omarchy.bluetooth", "superwhisper.panel",
    "omarchy.agents", "omarchy.monitor"])
})

test("tiles: what they say, and which have a switch", () => {
  const wifi = { kind: "wifi", info: { ssid: "Home" }, canToggleWifi: true }
  assert.deepEqual(B.tile("omarchy.network", wifi), { text: "Home", on: true, toggle: "toggleNetwork", shown: true })
  assert.deepEqual(B.tile("omarchy.network", { kind: "ethernet", canToggleWifi: true }), { text: "Ethernet", on: true, toggle: "", shown: true })
  assert.deepEqual(B.tile("omarchy.network", { kind: "disconnected", canToggleWifi: true }), { text: "Wi-Fi", on: false, toggle: "toggleNetwork", shown: true })
  assert.equal(B.tile("omarchy.bluetooth", { adapter: { enabled: true }, connectedDevices: [{ name: "AirPods" }] }).text, "AirPods")
  assert.equal(B.tile("omarchy.bluetooth", { adapter: { enabled: true }, connectedDevices: [{ name: "A" }, { name: "B" }] }).text, "2 devices")
  assert.equal(B.tile("omarchy.bluetooth", { adapter: null }).shown, false)
  assert.equal(B.tile("omarchy.agents", {}).text, "Agents")
  assert.equal(B.plainName("omarchy.local-models"), "Local models")
})

test("labels, and widgets found by name in the bar's window", () => {
  const audio = { moduleName: "omarchy.audio", bar: null, hasOutput: true, outputVolume: 0.45, children: [{ bar: null, tooltipText: "" }] }
  const top = { children: [{ children: [audio] }, { moduleName: "omarchy.clock", bar: null }] }
  const found = B.find(top, B.hasLabel)
  assert.deepEqual(found.map(f => f.name), ["omarchy.audio"])
  assert.equal(B.label("omarchy.audio", audio), "Volume: 45%")
  assert.equal(B.findButton(audio), audio.children[0])
  const slot = {}
  assert.equal(B.slotOf({ parent: { parent: { owner: slot, activeItem: null, pool: null } } }), slot)
})
