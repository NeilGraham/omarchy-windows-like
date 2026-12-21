// Progress on taskbar buttons: what busctl's lines say (Progress.js).
const test = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const holder = { exports: {} }
new Function("module", fs.readFileSync(path.join(__dirname, "../Progress.js"), "utf8").replace(/^\.pragma library/, ""))(holder)
const P = holder.exports

const typed = props => Object.fromEntries(Object.entries(props).map(([k, v]) => [k, { type: typeof v === "number" ? "d" : typeof v === "string" ? "s" : "b", data: v }]))
const update = (sender, app, props) => JSON.stringify({ type: "signal", sender, member: "Update", payload: { type: "sa{sv}", data: ["application://" + app + ".desktop", typed(props)] } })
const gone = name => JSON.stringify({ type: "signal", sender: "org.freedesktop.DBus", member: "NameOwnerChanged", payload: { type: "sss", data: [name, name, ""] } })
const same = app => app

test("a download fills its app's button until it is done", () => {
  const s = P.create()
  assert.equal(P.read(s, update(":1.5", "firefox", { progress: 0.25, "progress-visible": true })), true)
  assert.deepEqual(P.view(s, same), { firefox: { state: "normal", value: 0.25 } })
  // Only what changed is sent.
  P.read(s, update(":1.5", "firefox", { progress: 0.5 }))
  assert.deepEqual(P.view(s, same), { firefox: { state: "normal", value: 0.5 } })
  assert.equal(P.read(s, update(":1.5", "firefox", { progress: 0.5 })), false)
  P.read(s, update(":1.5", "firefox", { "progress-visible": false }))
  assert.deepEqual(P.view(s, same), {})
})

test("paused, wrong, and no amount known", () => {
  const s = P.create()
  const state = props => { P.read(s, update(":1.1", "a", props)); return P.view(s, same).a.state }
  assert.equal(state({ "progress-visible": true }), "indeterminate")
  assert.equal(state({ progress: 0.4 }), "normal")
  assert.equal(state({ urgent: true }), "error")
  assert.equal(state({ urgent: false, "progress-state": "paused" }), "paused")
  assert.equal(state({ "progress-state": "" }), "normal")
  assert.equal(state({ progress: -1 }), "indeterminate")
  P.read(s, update(":1.1", "a", { progress: 7 }))
  assert.equal(P.view(s, same).a.value, 1)
})

test("an app that leaves the bus takes its progress with it; others' stay", () => {
  const s = P.create()
  P.read(s, update(":1.1", "files", { progress: 0.2, "progress-visible": true }))
  P.read(s, update(":1.2", "files", { progress: 0.6, "progress-visible": true }))
  assert.equal(P.view(s, same).files.value.toFixed(2), "0.40") // two windows' together
  assert.equal(P.read(s, gone(":1.9")), false)
  assert.equal(P.read(s, gone(":1.1")), true)
  assert.equal(P.view(s, same).files.value, 0.6)
  P.read(s, gone(":1.2"))
  assert.deepEqual(P.view(s, same), {})
})

test("buttons go by the entry's own key; what isn't a message is let be", () => {
  const s = P.create()
  P.read(s, update(":1.1", "Google-chrome", { progress: 0.2, "progress-visible": true }))
  assert.deepEqual(Object.keys(P.view(s, app => app === "Google-chrome" ? "google-chrome" : "")), ["google-chrome"])
  assert.deepEqual(P.view(s, () => ""), {})
  for (const line of ["", "Monitoring bus message stream.", "{}", "null", '{"member":"Update","payload":{"data":[1]}}', '{"member":"Update","sender":":1.1","payload":{"data":["x",null]}}'])
    assert.equal(P.read(s, line), false, line)
})
