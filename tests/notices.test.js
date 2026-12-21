// The notification centre's list. Run: node tests/notices.test.js
const assert = require("assert")
const fs = require("fs")
const vm = require("vm")
const module_ = { exports: {} }
vm.runInNewContext(fs.readFileSync(__dirname + "/../Notices.js", "utf8"), { module: module_, JSON, Object, Array, Number, String, Math })
const N = module_.exports
const same = (a, b) => assert.deepStrictEqual(JSON.parse(JSON.stringify(a)), b)

const fresh = N.readState("")
same(fresh, { seen: 0, cleared: 0, dismissed: {}, calendar: true })
same(N.parse("nonsense"), [])
const live = [{ key: "a", ts: 100, app: "Slack", summary: "Ann" }]
const history = [
  { key: "b", ts: 90, app: "Signal", summary: "Bo", closed_reason: "expired" },
  { key: "c", ts: 80, app: "slack", summary: "Ann again", closed_reason: "dnd" },
  { key: "d", ts: 95, app: "Slack", closed_reason: "dismissed" },
  { key: "e", ts: 96, app: "Slack", closed_reason: "activated" },
  { key: "a", ts: 70, app: "Slack", summary: "old", closed_reason: "expired" }]
const list = N.rows(live, history, fresh)
same(list.map(r => r.key), ["a", "b", "c"]) // newest first; done with left out; the newer of one key
assert(list[0].live && !list[1].live)
same(N.groups(list).map(g => [g.name, g.rows.length]), [["Slack", 2], ["Signal", 1]])
assert.strictEqual(N.unread(list, { seen: 85 }), 2)

// Dismissed: gone, until it is updated; forgotten once Omarchy has.
let state = N.dismiss({ ...fresh, dismissed: { gone: 5, c: 80 } }, [list[0]], live.concat(history))
same(state.dismissed, { c: 80, a: 100 })
same(N.rows(live, history, state).map(r => r.key), ["b"])
same(N.rows([{ key: "a", ts: 120 }], history, state).map(r => r.key), ["a", "b"])
same(N.rows(live, history, { ...fresh, cleared: 90 }).map(r => r.key), ["a"])

assert(N.onlyOne(live, live[0]))
assert(!N.onlyOne([...live, { key: "z", summary: "Anna" }], live[0]))
assert(!N.onlyOne([{ key: "z", summary: "" }], { summary: "" }))
same([N.ago(100, 130, "x"), N.ago(100, 500, "x"), N.ago(0, 7300, "x"), N.ago(0, 90000, "9:41")], ["Now", "6m", "2h", "9:41"])
console.log("notices: ok")
