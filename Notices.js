// The notification centre's list (NotificationCentre.qml), from what Omarchy's
// notification service writes down: live.json (on screen now) and
// history.json (closed or silenced, for a day). Free of QML, so tests run it
// in node (tests/notices.test.js).
//
// Omarchy has no way to take one out of its history, so what is dismissed
// here is remembered here:
//   state = { seen, cleared, dismissed: { key: ts } }   (ts in seconds)

function parse(text) {
  try {
    var rows = JSON.parse(text)
    return Array.isArray(rows) ? rows.filter(function(r) { return r && typeof r === "object" && typeof r.key === "string" }) : []
  } catch (e) {
    return []
  }
}

function readState(text) {
  var out = { seen: 0, cleared: 0, dismissed: {}, calendar: true }
  try {
    var s = JSON.parse(text) || {}
    out.seen = Number(s.seen) || 0
    out.cleared = Number(s.cleared) || 0
    out.dismissed = s.dismissed && typeof s.dismissed === "object" ? s.dismissed : {}
    out.calendar = s.calendar !== false
  } catch (e) {
    // None yet.
  }
  return out
}

// What is listed, newest first: as on Windows, one closed by hand or acted on
// as it popped up is done with, and one that timed out, or came while Do not
// disturb was on, waits here. One updated in place (the same key, a newer
// time) is there again.
function rows(live, history, state) {
  var byKey = {}
  function add(row, isLive) {
    var ts = Number(row.ts) || 0
    if (ts <= state.cleared || Number(state.dismissed[row.key]) >= ts)
      return
    if (!isLive && (row.closed_reason === "dismissed" || row.closed_reason === "activated"))
      return
    if (byKey[row.key] && (Number(byKey[row.key].ts) || 0) >= ts)
      return
    var copy = {}
    for (var k in row)
      copy[k] = row[k]
    copy.live = isLive
    byKey[row.key] = copy
  }
  live.forEach(function(r) { add(r, true) })
  history.forEach(function(r) { add(r, false) })
  return Object.keys(byKey).map(function(k) { return byKey[k] }).sort(function(a, b) { return b.ts - a.ts })
}

function sender(row) {
  return String(row.source || row.app || "")
}

// By app, the app with the newest first: [{ name, rows }].
function groups(list) {
  var out = [], byName = {}
  list.forEach(function(row) {
    var name = sender(row), key = "=" + name.toLowerCase()
    if (!byName[key]) {
      byName[key] = { name: name, rows: [] }
      out.push(byName[key])
    }
    byName[key].rows.push(row)
  })
  return out
}

function unread(list, state) {
  return list.filter(function(r) { return r.ts > state.seen }).length
}

// The state with these dismissed; what Omarchy has forgotten since is let go.
function dismiss(state, gone, all) {
  var kept = {}
  all.forEach(function(r) {
    if (state.dismissed[r.key] !== undefined)
      kept[r.key] = state.dismissed[r.key]
  })
  gone.forEach(function(r) { kept[r.key] = r.ts })
  return Object.assign({}, state, { dismissed: kept })
}

// Whether dismissing by this summary takes only this one off the screen: the
// service looks for the words in every card's.
function onlyOne(live, row) {
  var words = String(row.summary || "")
  return words !== "" && live.filter(function(r) { return String(r.summary || "").indexOf(words) >= 0 }).length === 1
}

// "Now", "5m", "3h", then the time of day it came.
function ago(ts, now, clock) {
  var s = Math.max(0, now - ts)
  if (s < 60) return "Now"
  if (s < 3600) return Math.floor(s / 60) + "m"
  if (s < 6 * 3600) return Math.floor(s / 3600) + "h"
  return clock
}

if (typeof module !== "undefined")
  module.exports = { parse: parse, readState: readState, rows: rows, groups: groups, unread: unread, dismiss: dismiss, onlyOne: onlyOne, ago: ago, sender: sender }
