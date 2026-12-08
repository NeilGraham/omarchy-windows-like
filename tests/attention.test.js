// node tests/attention.test.js
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const test = require("node:test")

// Without its QML-only first line.
const holder = { exports: {} }
new Function("module", fs.readFileSync(path.join(__dirname, "../Attention.js"), "utf8").replace(/^\.pragma library/, ""))(holder)
const A = holder.exports
const fresh = s => Object.fromEntries(Object.entries(A.pending(s)).map(([k, p]) => [k, p.count]))

test("unread messages want attention until the app is focused, read or not", () => {
  const s = A.create(0)
  A.update(s, { teams: 3 }, "other", 1000)
  assert.deepEqual(fresh(s), { teams: 3 })
  A.update(s, { teams: 3 }, "teams", 2000)
  assert.deepEqual(fresh(s), {})
  A.update(s, { teams: 3 }, "other", 3000)
  assert.deepEqual(fresh(s), {})
  // Only what is new since.
  A.update(s, { teams: 4 }, "other", 4000)
  assert.deepEqual(fresh(s), { teams: 1 })
  A.clear(s, "teams", 5000)
  assert.deepEqual(fresh(s), {})
})

test("a title that drops its count for a moment doesn't bring it up again; one read elsewhere does start over", () => {
  const s = A.create(0)
  A.update(s, { teams: 3 }, "teams", 1000)
  A.update(s, { teams: 3 }, "", 2000)
  A.update(s, { teams: 0 }, "", 3000)
  A.update(s, { teams: 3 }, "", 4000)
  assert.deepEqual(fresh(s), {})
  A.update(s, { teams: 0 }, "", 5000)
  A.update(s, { teams: 1 }, "", 60000)
  assert.deepEqual(fresh(s), { teams: 1 })
})

test("notifications count since the app was last focused, once with the title's count", () => {
  const s = A.create(1000)
  const owner = () => "teams"
  A.update(s, { teams: 0 }, "", 1500)
  // From before the shell started: not new.
  A.addNotices(s, [{ key: "old", ts: 0.5 }, { key: "a", ts: 2, senderPid: 7 }], owner)
  assert.deepEqual(A.pending(s), { teams: { count: 1, pids: [7] } })
  A.update(s, { teams: 1 }, "", 2500)
  assert.deepEqual(fresh(s), { teams: 1 })
  A.clear(s, "teams", 3000)
  // The card closes, and the same notification is read from the history.
  A.addNotices(s, [{ key: "a", ts: 2, senderPid: 7 }], owner)
  assert.deepEqual(fresh(s), {})
  // Arrived while the app was focused, read from the file after it lost focus.
  A.update(s, { teams: 1 }, "teams", 4000)
  A.update(s, { teams: 1 }, "", 5000)
  A.addNotices(s, [{ key: "b", ts: 4.9 }], owner)
  assert.deepEqual(fresh(s), {})
  A.addNotices(s, [{ key: "b", ts: 6 }], owner)
  assert.deepEqual(fresh(s), { teams: 1 })
})

test("whose notification it is", () => {
  const chrome = { key: "google-chrome", appId: "google-chrome", pid: 5 }
  const web = { key: "Microsoft Teams", appId: "chrome-teams.cloud.microsoft__-Default", pid: 5 }
  const foot = { key: "foot", appId: "foot", pid: 9 }
  const lookup = name => ({ "chrome-teams.cloud.microsoft__-Default": "Microsoft Teams", "teams-for-linux": "teams-for-linux" })[name] || ""
  const site = { app: "Google Chrome", source: "teams.cloud.microsoft" }
  assert.equal(A.ownerOf(site, [chrome, web], [], lookup), "Microsoft Teams")
  assert.equal(A.ownerOf(site, [chrome], ["Microsoft Teams"], lookup), "Microsoft Teams")
  assert.equal(A.ownerOf(site, [chrome], [], lookup), "google-chrome")
  assert.equal(A.ownerOf({ app: "notify-send", source: "notify-send", senderPid: 9 }, [chrome, { ...chrome, key: "t", members: [chrome, foot] }], [], lookup), "t")
  assert.equal(A.ownerOf({ app: "Teams for Linux", appIcon: "teams-for-linux", source: "Teams for Linux", senderPid: 1 }, [chrome], [], lookup), "teams-for-linux")
  assert.equal(A.ownerOf({ app: "notify-send", source: "notify-send" }, [chrome], [], lookup), "")
})
