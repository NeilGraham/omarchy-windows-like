.pragma library

// Which apps want attention on the taskbar, as Windows 11 shows it: something
// new arrived since the app was last focused. Focusing the app clears it,
// whether or not anything was read. "Something new" is a higher unread count
// in its windows' titles, or a desktop notification.
//
// The state is shared by every screen's taskbar (a .pragma library has one
// copy of its variables), so one that is made anew, as when a display comes
// back, doesn't bring up again what was already cleared.
var shared = create(Date.now())

// A title's count that went down counts as read only after this long: a title
// that blinks, or a page that reloads, drops its count for a moment.
var SETTLE = 10000

function create(now) {
  return { start: now, active: "", apps: {}, notices: {} }
}

// seen: the unread count already cleared; low, lowSince: a lower one since.
function appOf(state, key) {
  if (!state.apps[key])
    state.apps[key] = { count: 0, seen: 0, low: 0, lowSince: 0, focusedAt: state.start }
  return state.apps[key]
}

function clear(state, key, now) {
  var a = appOf(state, key)
  a.seen = a.count
  a.lowSince = 0
  a.focusedAt = now
}

// counts: { key: the unread count in its titles }; active: the focused app's
// key, or "".
function update(state, counts, active, now) {
  // Focused until now: its notifications may be read from the file only later.
  if (state.active && state.active !== active)
    appOf(state, state.active).focusedAt = now
  state.active = active
  for (var key in counts)
    appOf(state, key)
  for (var k in state.apps) {
    var a = state.apps[k]
    a.count = counts[k] || 0
    if (k === active) {
      clear(state, k, now)
      continue
    }
    if (a.lowSince && now - a.lowSince >= SETTLE) {
      a.seen = a.low
      a.lowSince = 0
    }
    if (a.count >= a.seen) {
      a.lowSince = 0
    } else if (!a.lowSince || a.low !== a.count) {
      a.low = a.count
      a.lowSince = now
    }
  }
}

// Omarchy's stored notifications (its live.json and history.json), read again
// each time they change. ownerOf(row) gives the app's key, or "". One that is
// updated in place keeps its key and has a newer time: still one.
function addNotices(state, rows, ownerOf) {
  for (var i = 0; i < (rows || []).length; i++) {
    var row = rows[i]
    var at = row ? Number(row.ts) * 1000 : 0
    if (!row || !row.key || !(at > state.start))
      continue
    var known = state.notices[row.key]
    if (!known || known.at < at)
      state.notices[row.key] = { at: at, app: ownerOf(row), pid: Number(row.senderPid) || 0 }
  }
}

// { key: { count, pids } } for the apps that want attention: how much is new,
// and the processes that sent notifications. A message usually raises the
// title's count and sends a notification, so the higher of the two counts.
function pending(state) {
  var out = {}
  for (var id in state.notices) {
    var n = state.notices[id]
    if (!n.app || n.at <= appOf(state, n.app).focusedAt)
      continue
    if (!out[n.app])
      out[n.app] = { count: 0, pids: [] }
    out[n.app].count++
    if (n.pid && out[n.app].pids.indexOf(n.pid) < 0)
      out[n.app].pids.push(n.pid)
  }
  for (var key in state.apps) {
    var fresh = state.apps[key].count - state.apps[key].seen
    if (fresh > 0) {
      if (!out[key])
        out[key] = { count: 0, pids: [] }
      out[key].count = Math.max(out[key].count, fresh)
    }
  }
  return out
}

// The key of the app a stored notification is from, or "":
//   1. a site's web app: its window, or its pin;
//   2. the window of the process that sent it;
//   3. the app it names.
// windows are the taskbar's (a tabbed one with its members), pinned its pins;
// lookup(name) gives a desktop entry's id, or "".
function ownerOf(row, windows, pinned, lookup) {
  function find(matches) {
    for (var i = 0; i < windows.length; i++) {
      var tabs = windows[i].members && windows[i].members.length ? windows[i].members : [windows[i]]
      if (tabs.some(matches))
        return windows[i].key
    }
    return ""
  }
  var app = String(row.app || "")
  var host = String(row.source || "").toLowerCase()
  // Of a browser's notification, the site; of any other, the app's name.
  if (host.indexOf(".") > 0 && host !== app.toLowerCase()) {
    var site = find(function(w) { return String(w.appId || "").toLowerCase().indexOf("-" + host + "__") >= 0 })
    if (site)
      return site
    var webApp = lookup("chrome-" + host + "__-Default")
    if (webApp && pinned.indexOf(webApp) >= 0)
      return webApp
  }
  var pid = Number(row.senderPid) || 0
  var sender = pid ? find(function(w) { return w.pid === pid }) : ""
  if (sender)
    return sender
  var names = [String(row.appIcon || ""), app, app.toLowerCase().replace(/\s+/g, "-")]
  for (var i = 0; i < names.length; i++) {
    if (!names[i])
      continue
    var name = names[i].toLowerCase()
    var found = find(function(w) { return String(w.appId || "").toLowerCase() === name }) || lookup(names[i])
    if (found)
      return found
  }
  return ""
}

if (typeof module !== "undefined")
  module.exports = { create: create, update: update, clear: clear, addNotices: addNotices, pending: pending, ownerOf: ownerOf }
