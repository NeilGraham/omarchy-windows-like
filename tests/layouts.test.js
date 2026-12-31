// node --test tests/layouts.test.js
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const test = require("node:test")
const { execFileSync } = require("node:child_process")
const os = require("node:os")

const holder = { exports: {} }
new Function("module", fs.readFileSync(path.join(__dirname, "../Layouts.js"), "utf8").replace(/^\.pragma library/m, "") + "\nmodule.exports = { swap, tomlWith, isTaskbar, backgroundPicked }")(holder)
const L = holder.exports

const ID = "io.github.neilgraham.windows-like"
const omarchyBar = { position: "top", layout: { left: [{ id: "omarchy.workspaces" }], center: [{ id: "omarchy.clock" }], right: [] } }
const taskbar = { position: "bottom", layout: { left: [], center: [{ id: ID, part: "start" }, { id: ID, part: "apps" }], right: [{ id: "omarchy.clock" }] } }
const config = (bar, dock = { visibility: "first-app", pinned: ["foot"] }) => JSON.stringify({ version: 1, bar, dock, plugins: [] }, null, 2) + "\n"
const TOML = "[font]\nbase-size = 12\n"
const LINES = "size-horizontal = 44\nicon-slot = 30\n"

test("a Windows workspace gets the taskbar, a hidden dock and the taskbar's height; Omarchy's bar is kept", () => {
  const out = L.swap({ look: "windows", pluginId: ID, config: config(omarchyBar), toml: TOML, windowsBar: JSON.stringify(taskbar), tomlLines: LINES, omarchyBar: "", dockVisibility: "" })
  const c = JSON.parse(out.config)
  assert.deepEqual(c.bar, taskbar)
  // Off to the dock, but not to omarchy-dock, which would reload Hyprland's configuration.
  assert.equal(c.dock.visibility, "Off")
  assert.deepEqual(c.dock.pinned, ["foot"])
  assert.equal(c.version, 1)
  assert.deepEqual(JSON.parse(out.omarchyBar), omarchyBar)
  assert.equal(out.dockVisibility, "first-app\n")
  assert.equal(out.toml, "[font]\nbase-size = 12\n\n[bar]\nsize-horizontal = 44 # omarchy-windows-like taskbar height\nicon-slot = 30 # omarchy-windows-like taskbar icons\n")
  assert.equal(out.windowsBar, null)
})

test("back on an Omarchy layout: its bar, dock and height come back, and the taskbar as it was is kept", () => {
  const shown = L.swap({ look: "windows", pluginId: ID, config: config(omarchyBar), toml: TOML, windowsBar: JSON.stringify(taskbar), tomlLines: LINES, omarchyBar: "", dockVisibility: "" })
  const edited = JSON.parse(shown.config)
  edited.bar.layout.right.push({ id: "omarchy.audio" }) // changed while it showed
  const out = L.swap({ look: "omarchy", pluginId: ID, config: JSON.stringify(edited), toml: shown.toml, windowsBar: JSON.stringify(taskbar), tomlLines: LINES, omarchyBar: shown.omarchyBar, dockVisibility: "always\n" })
  const c = JSON.parse(out.config)
  assert.deepEqual(c.bar, omarchyBar)
  assert.equal(c.dock.visibility, "always")
  assert.equal(out.toml, TOML)
  assert.deepEqual(JSON.parse(out.windowsBar).layout.right, [{ id: "omarchy.clock" }, { id: "omarchy.audio" }])
})

test("nothing to write when the bar already fits, or the taskbar isn't laid out", () => {
  assert.equal(L.swap({ look: "windows", pluginId: ID, config: config(taskbar), windowsBar: JSON.stringify(taskbar) }), null)
  assert.equal(L.swap({ look: "omarchy", pluginId: ID, config: config(omarchyBar) }), null)
  assert.equal(L.swap({ look: "windows", pluginId: ID, config: config(omarchyBar), windowsBar: "" }), null)
  assert.equal(L.swap({ look: "windows", pluginId: ID, config: "{ not json", windowsBar: JSON.stringify(taskbar) }), null)
})

test("without a kept Omarchy bar, the taskbar's widgets stay, at the top", () => {
  const out = L.swap({ look: "omarchy", pluginId: ID, config: config(taskbar), toml: "", omarchyBar: "" })
  const c = JSON.parse(out.config)
  assert.equal(c.bar.position, "top")
  assert.deepEqual(c.bar.layout.center, [])
  assert.deepEqual(c.bar.layout.right, [{ id: "omarchy.clock" }])
})

test("shell.toml: the user's own [bar] keys stay theirs, and an emptied [bar] goes", () => {
  const own = "[bar]\nsize-horizontal = 30\n"
  assert.equal(L.tomlWith(own, ["size-horizontal = 44", "icon-slot = 30"]), "[bar]\nicon-slot = 30 # omarchy-windows-like taskbar icons\nsize-horizontal = 30\n")
  const ours = L.tomlWith("", ["size-horizontal = 44"])
  assert.equal(ours, "[bar]\nsize-horizontal = 44 # omarchy-windows-like taskbar height\n")
  assert.equal(L.tomlWith(ours, []), "")
  assert.equal(L.tomlWith(TOML + "\n" + ours.trim() + "\n", []), TOML)
})

test("shell.toml comes out the same as the command line's set_bar_toml", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "owl-layouts-"))
  const script = fs.readFileSync(path.join(__dirname, "../bin/omarchy-windows-like"), "utf8")
  const fn = script.slice(script.indexOf("set_bar_toml() {"), script.indexOf("\n}\n", script.indexOf("set_bar_toml() {")) + 3)
  for (const [start, lines] of [[TOML, LINES], ["[bar]\nsize-horizontal = 30\n\n[font]\nx = 1\n", LINES], ["", ""], [TOML + "\n[bar]\nsize-horizontal = 44 # omarchy-windows-like taskbar height\n", ""]]) {
    const toml = path.join(dir, "shell.toml"), linesFile = path.join(dir, "lines")
    if (start) fs.writeFileSync(toml, start); else fs.rmSync(toml, { force: true })
    fs.writeFileSync(linesFile, lines)
    execFileSync("bash", ["-c", fn + '\nSHELL_TOML="$1"; set_bar_toml "$2"', "x", toml, lines ? linesFile : ""])
    const bash = fs.existsSync(toml) ? fs.readFileSync(toml, "utf8") : ""
    assert.equal(L.tomlWith(start, lines.split("\n").filter(Boolean)), bash, JSON.stringify([start, lines]))
  }
  fs.rmSync(dir, { recursive: true })
})

test("a Glassy taskbar beside an opaque Omarchy bar never changes Omarchy's own background setting", () => {
  const glassy = { ...taskbar, background: "glassy" }, opaque = { ...omarchyBar, background: "opaque" }
  const shown = L.swap({ look: "windows", pluginId: ID, config: config(opaque), toml: TOML, windowsBar: JSON.stringify(glassy), tomlLines: LINES })
  const bar = JSON.parse(shown.config).bar
  assert.equal(bar.background, "opaque")
  assert.match(shown.toml, /\[bar\][^[]*background-alpha = 0\.35 # omarchy-windows-like taskbar glass/)
  const back = L.swap({ look: "omarchy", pluginId: ID, config: shown.config, toml: shown.toml, omarchyBar: shown.omarchyBar })
  assert.deepEqual(JSON.parse(back.windowsBar), glassy)
  assert.deepEqual(JSON.parse(back.config).bar, opaque)
  assert.equal(back.toml, TOML)
  // Both Glassy: Omarchy's own.
  const both = L.swap({ look: "windows", pluginId: ID, config: config({ ...omarchyBar, background: "glassy" }), toml: TOML, windowsBar: JSON.stringify(glassy), tomlLines: LINES })
  assert.deepEqual(JSON.parse(both.config).bar, glassy)
  // Another background picked while it shows.
  assert.equal(L.backgroundPicked(shown.config, shown.toml), null)
  const c = JSON.parse(shown.config)
  c.bar.background = "none"
  const picked = L.backgroundPicked(JSON.stringify(c), shown.toml)
  assert.deepEqual(JSON.parse(picked.config).bar, { ...taskbar, background: "none" })
  assert.ok(!picked.toml.includes("background-alpha") && picked.toml.includes("size-horizontal"))
})

test("a taskbar shown Glassy by Omarchy's own setting is taken over once, where it is", () => {
  const glassy = { ...taskbar, background: "glassy" }
  const a = { look: "windows", pluginId: ID, toml: TOML, windowsBar: JSON.stringify(taskbar), tomlLines: LINES, omarchyBar: JSON.stringify({ ...omarchyBar, background: "opaque" }) }
  const out = L.swap({ ...a, config: config(glassy, { visibility: "off" }) })
  const c = JSON.parse(out.config)
  assert.deepEqual(c.bar, { ...taskbar, background: "opaque", glass: true })
  assert.equal(c.dock.visibility, "Off")
  assert.match(out.toml, /background-alpha/)
  assert.deepEqual(JSON.parse(out.windowsBar), glassy)
  assert.equal(L.swap({ ...a, config: out.config, toml: out.toml, windowsBar: out.windowsBar }), null)
})
