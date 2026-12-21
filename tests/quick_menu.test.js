// node --test tests/quick_menu.test.js
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const test = require("node:test")

const holder = { exports: {} }
new Function("module", fs.readFileSync(path.join(__dirname, "../QuickMenu.js"), "utf8").replace(/^\.pragma library/m, "") + "\nmodule.exports = { rows, command, step, withKey, underlined }")(holder)
const Q = holder.exports

test("every line has a letter of its own, in its text, and something behind it", () => {
  for (const app of [true, false]) {
    const rows = Q.rows(app)
    for (const list of [rows, rows.find(r => r.rows).rows]) {
      const lines = list.filter(r => !r.separator)
      assert.equal(new Set(lines.map(r => r.key)).size, lines.length)
      for (const r of lines) {
        assert.match(Q.underlined(r), /<u>.<\/u>/, r.text)
        assert.ok(r.rows || Q.command(r.id, app) || ["search", "desktop", "taskbar"].includes(r.id), r.id)
      }
    }
  }
})

test("without the Settings app, nothing that needs it", () => {
  for (const r of Q.rows(false).filter(r => r.id && !r.rows))
    assert.ok(!(Q.command(r.id, false) || []).includes("windows-like-settings"), r.id)
})

test("U, then U, shuts down", () => {
  const rows = Q.rows(true)
  const sub = rows[Q.withKey(rows, "U")].rows
  assert.deepEqual(Q.command(sub[Q.withKey(sub, "u")].id, true), ["omarchy-system", "shutdown"])
})

test("the arrows pass separators and go round", () => {
  const rows = [{ id: "a" }, { separator: true }, { id: "b" }]
  assert.equal(Q.step(rows, -1, 1), 0)
  assert.equal(Q.step(rows, 0, 1), 2)
  assert.equal(Q.step(rows, 2, 1), 0)
  assert.equal(Q.step(rows, 0, -1), 2)
  assert.equal(Q.step(rows, -1, -1), 2)
})
