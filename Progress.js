.pragma library

// Progress on the taskbar's buttons, as apps tell it: browsers' downloads,
// file managers' copies and others send com.canonical.Unity.LauncherEntry's
// Update signal, with their desktop entry and what changed: progress (0 to
// 1), progress-visible, urgent. Read from `busctl monitor --json=short`, a
// message on each line (TaskbarProgress.qml).
//
// Windows' other states: urgent with a progress showing is red (it went
// wrong), one with no amount known sweeps, and "progress-state" ("paused",
// "error", "indeterminate"), which is this package's own, says it outright.

// One bus listener for every screen's taskbar: the first of these runs it.
var shared = create()
var listeners = []

function create() {
  return { senders: {} }
}

function join(listener) {
  if (listeners.indexOf(listener) < 0)
    listeners.push(listener)
  elect()
}
function leave(listener) {
  listeners = listeners.filter(function(l) { return l !== listener })
  listener.leads = false
  elect()
}
function elect() {
  for (var i = 0; i < listeners.length; i++)
    listeners[i].leads = i === 0
}
function tell() {
  for (var i = 0; i < listeners.length; i++)
    listeners[i].show()
}

// A line from busctl: whether it changed anything.
function read(state, line) {
  var message
  try {
    message = JSON.parse(line)
  } catch (e) {
    return false
  }
  var data = message && message.payload ? message.payload.data : null
  if (!Array.isArray(data))
    return false
  // An app that has gone has nothing under way.
  if (message.member === "NameOwnerChanged") {
    if (data[2] !== "" || !state.senders[data[0]])
      return false
    delete state.senders[data[0]]
    return true
  }
  if (message.member !== "Update" || typeof data[0] !== "string" || !data[1] || typeof data[1] !== "object")
    return false
  var app = data[0].replace(/^application:\/\//, "").replace(/\.desktop$/, "")
  if (!app)
    return false
  var apps = state.senders[message.sender] || (state.senders[message.sender] = {})
  var entry = apps[app] || (apps[app] = {})
  // Only what changed is sent: the rest stays as it was.
  var changed = false
  var known = ["progress", "progress-visible", "urgent", "progress-state"]
  for (var i = 0; i < known.length; i++) {
    var given = data[1][known[i]]
    if (given === undefined)
      continue
    var value = given !== null && typeof given === "object" ? given.data : given
    if (entry[known[i]] !== value) {
      entry[known[i]] = value
      changed = true
    }
  }
  return changed
}

function stateOf(entry) {
  if (["paused", "error", "indeterminate"].indexOf(entry["progress-state"]) >= 0)
    return entry["progress-state"]
  if (entry.urgent === true)
    return "error"
  var p = entry.progress
  return typeof p === "number" && p >= 0 ? "normal" : "indeterminate"
}

// What each app's button shows: { key: { state, value } }. keyOf gives the
// button's key for a desktop entry's name ("" for none). An app with more
// than one thing under way shows them together, the worst state first.
function view(state, keyOf) {
  var order = ["indeterminate", "normal", "paused", "error"]
  var sums = {}
  for (var sender in state.senders)
    for (var app in state.senders[sender]) {
      var entry = state.senders[sender][app]
      if (entry["progress-visible"] !== true)
        continue
      var key = keyOf(app)
      if (!key)
        continue
      var s = sums[key] || (sums[key] = { rank: 0, sum: 0, n: 0 })
      var kind = stateOf(entry)
      s.rank = Math.max(s.rank, order.indexOf(kind))
      if (kind !== "indeterminate") {
        s.sum += typeof entry.progress === "number" ? Math.max(0, Math.min(1, entry.progress)) : 1
        s.n++
      }
    }
  var out = {}
  for (var k in sums)
    out[k] = { state: order[sums[k].rank], value: sums[k].n ? sums[k].sum / sums[k].n : 0 }
  return out
}

if (typeof module !== "undefined")
  module.exports = { create: create, read: read, view: view }
