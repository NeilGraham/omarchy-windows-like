// node tests/taskbar_model.test.js
const assert = require("node:assert/strict")
const test = require("node:test")
const M = require("../TaskbarModel.js")

const win = (key, over = {}) => ({ key, address: "0x" + Math.random().toString(16).slice(2, 8), workspaceId: 1, minimized: false, activated: false, ...over })

test("pinned apps come first, then running ones; windows of an app share a button", () => {
  const items = M.buildItems(["a.desktop", "b.desktop"], [win("c.desktop"), win("a.desktop"), win("c.desktop")], 1)
  assert.deepEqual(items.map(i => [i.key, i.pinned, i.windows.length]), [
    ["a.desktop", true, 1], ["b.desktop", true, 0], ["c.desktop", false, 2]])
})

test("windows on other workspaces are left out, minimized ones stay", () => {
  const items = M.buildItems([], [win("x", { workspaceId: 2 }), win("y", { workspaceId: -99, minimized: true })], 1)
  assert.deepEqual(items.map(i => i.key), ["y"])
})

test("a window stranded on a virtual display shows, and a click brings it here", () => {
  const items = M.buildItems([], [win("v", { workspaceId: 7, stranded: true }), win("x", { workspaceId: 2 })], 1)
  assert.deepEqual(items.map(i => i.key), ["v"])
  assert.deepEqual(M.clickAction(items[0], 1), { action: "bring", index: 0 })
})

test("dragged order: running apps anywhere, pins in their saved order, new ones placed", () => {
  const items = M.buildItems(["a", "b", "c"], [win("x"), win("y")], 1)
  const keys = order => M.arrange(items, order).map(i => i.key)
  assert.deepEqual(keys([]), ["a", "b", "c", "x", "y"])
  assert.deepEqual(keys(["x", "a", "y", "b", "c"]), ["x", "a", "y", "b", "c"])
  // The pins were reordered elsewhere (settings): their places keep, they follow the saved order.
  assert.deepEqual(keys(["x", "c", "y", "a", "b"]), ["x", "a", "y", "b", "c"])
  // A new pin goes after the last pin, a newly running app at the end.
  assert.deepEqual(keys(["x", "a", "b", "y"]), ["x", "a", "b", "c", "y"])
  assert.deepEqual(keys(["y", "a", "b", "c"]), ["y", "a", "b", "c", "x"])
  // Keys that are gone (closed, unpinned and not running) are skipped.
  assert.deepEqual(keys(["gone", "y", "a", "b", "c", "x"]), ["y", "a", "b", "c", "x"])
  assert.deepEqual(M.arrange(M.buildItems([], [win("x")], 1), ["a", "x"]).map(i => i.key), ["x"])
})

test("dragging a button: where it lands and who steps aside", () => {
  assert.deepEqual(M.move(["a", "b", "c", "d"], 0, 2), ["b", "c", "a", "d"])
  assert.deepEqual(M.move(["a", "b", "c", "d"], 3, 0), ["d", "a", "b", "c"])
  const centers = [5, 15, 25, 35]
  assert.equal(M.dropIndex(centers, 0, 9), 0)
  assert.equal(M.dropIndex(centers, 0, 16), 1)
  assert.equal(M.dropIndex(centers, 0, 99), 3)
  assert.equal(M.dropIndex(centers, 3, 14), 1)
  assert.deepEqual([0, 1, 2, 3].map(i => M.shiftFor(i, 0, 2, 10)), [0, -10, -10, 0])
  assert.deepEqual([0, 1, 2, 3].map(i => M.shiftFor(i, 3, 1, 10)), [0, 10, 10, 0])
  assert.deepEqual([0, 1, 2, 3].map(i => M.shiftFor(i, -1, 1, 10)), [0, 0, 0, 0])
})

test("a dragged order saves the pins' new order, keeping pins not shown in place", () => {
  assert.deepEqual(M.reorderPinned(["a", "b", "c"], ["x", "c", "a", "y", "b"]), ["c", "a", "b"])
  assert.deepEqual(M.reorderPinned(["a", "gone", "b"], ["b", "a"]), ["b", "gone", "a"])
})

test("buttons that don't fit go behind an overflow button", () => {
  assert.equal(M.fitCount([10, 10, 10], 2, 34, 6), 3)
  assert.equal(M.fitCount([10, 10, 10], 2, 33, 6), 2)
  assert.equal(M.fitCount([10, 10, 10], 2, 20, 6), 1)
  assert.equal(M.fitCount([10, 10, 10], 2, Infinity, 6), 3)
})

test("clicking: launch, focus, minimize the active one, cycle between several", () => {
  assert.equal(M.clickAction({ windows: [] }, 1).action, "launch")
  assert.deepEqual(M.clickAction({ windows: [win("a")] }, 1), { action: "focus", index: 0 })
  assert.deepEqual(M.clickAction({ windows: [win("a", { activated: true })] }, 1), { action: "minimize", index: 0 })
  assert.deepEqual(M.clickAction({ windows: [win("a", { activated: true }), win("a")] }, 1), { action: "focus", index: 1 })
  assert.deepEqual(M.clickAction({ windows: [win("a"), win("a", { activated: true })] }, 1), { action: "focus", index: 0 })
})

test("clicking prefers a window on this workspace over a minimized one", () => {
  const item = { windows: [win("a", { minimized: true, workspaceId: -99 }), win("a")] }
  assert.deepEqual(M.clickAction(item, 1), { action: "focus", index: 1 })
  assert.deepEqual(M.clickAction({ windows: [win("a", { minimized: true, workspaceId: -99 })] }, 1), { action: "focus", index: 0 })
})

test("a minimized window that was focused is brought back, not minimized again", () => {
  assert.equal(M.clickAction({ windows: [win("a", { minimized: true, activated: true })] }, 1).action, "focus")
})

test("open file location: the file an app is started on, then its program; never Omarchy's launchers", () => {
  assert.deepEqual(M.fileLocations(["/repo/bin/omarchy-windows-like", "run", "--no-confirm", "/win/Start Menu/GOG GALAXY.lnk"]), ["/win/Start Menu/GOG GALAXY.lnk"])
  assert.deepEqual(M.fileLocations(["omarchy-launch-webapp", "https://teams.cloud.microsoft/"]), [])
  assert.deepEqual(M.fileLocations(["firefox"]), ["firefox"])
  assert.deepEqual(M.fileLocations(["env", "A=b", "/opt/app/run", "--flag"]), ["/opt/app/run"])
  assert.deepEqual(M.fileLocations(["python3", "~/tools/thing.py", "/data/file"], "/home/me"), ["/data/file", "/home/me/tools/thing.py"])
  assert.deepEqual(M.fileLocations([]), [])
})

test("the pointer is kept still around what is done to windows", () => {
  const lua = M.keepPointer("local w = hl.get_window('x'); if not w then return end; hl.dispatch(hl.dsp.focus({ window = w }))")
  // Warps off before, the work where an early return or an error can't skip the rest, and back after.
  const order = ["hl.get_config('cursor.no_warps')", "no_warps = true", "pcall(function() local w", "no_warps = c", "error(err)"].map(part => lua.indexOf(part))
  assert.ok(order.every((at, i) => at >= 0 && (i === 0 || at > order[i - 1])), lua)
  assert.match(M.holdPointer(), /__windows_like_warps == nil.*no_warps = true/)
  assert.match(M.releasePointer(), /__windows_like_warps = nil.*no_warps = w\[1\]/)
})

test("unread counts come from the start of a window's title", () => {
  assert.equal(M.unreadIn("(3) Chat | Irina | Microsoft Teams"), 3)
  assert.equal(M.unreadIn("(12) Inbox - Gmail"), 12)
  assert.equal(M.unreadIn("(99+) Slack"), 99)
  assert.equal(M.unreadIn("  (1)"), 1)
  for (const title of ["Chat | Microsoft Teams", "(Untitled) - Editor", "Report (3).pdf", "(3)rd draft", "(2024-12) Budget", "", undefined])
    assert.equal(M.unreadIn(title), 0, String(title))
  // A tabbed window counts every tab; an app all its windows.
  const tabbed = win("t", { title: "Docs", members: [{ title: "(2) Mail" }, { title: "Docs" }, { title: "(1) Chat" }] })
  assert.equal(M.unreadOf(tabbed), 3)
  assert.deepEqual(M.unreadByApp([tabbed, win("t", { title: "(4) More" }), win("u", { title: "Notes" })]), { t: 7, u: 0 })
  assert.deepEqual([0, 5, 99, 100].map(M.badgeText), ["", "5", "99", "99+"])
})

test("an app that wants attention says so only where its windows are, and a click goes to the one that asks", () => {
  const windows = [win("teams", { workspaceId: 3, title: "(3) Chat | Microsoft Teams" }), win("quiet", { workspaceId: 3, title: "Notes" }), win("here")]
  const wanted = { teams: { count: 2, pids: [] } }
  const seen = items => items.map(i => [i.key, i.windows.length, i.fresh])
  assert.deepEqual(seen(M.buildItems([], windows, 1, wanted)), [["here", 1, 0]])
  // Its pin is on every workspace, without the badge where it has no window.
  assert.deepEqual(seen(M.buildItems(["teams"], windows, 1, wanted)), [["teams", 0, 0], ["here", 1, 0]])
  const there = M.buildItems(["teams"], windows, 3, wanted)
  assert.deepEqual(seen(there), [["teams", 1, 2], ["quiet", 1, 0]])
  assert.deepEqual(M.clickAction(there[0], 3), { action: "focus", index: 0 })
  // One with no window at all (in the tray) has it on its pin.
  assert.deepEqual(seen(M.buildItems(["mail"], [], 1, { mail: { count: 1, pids: [] } })), [["mail", 0, 1]])
  // A notification's process tells which window asks.
  const terminals = [win("foot", { pid: 10 }), win("foot", { pid: 12 }), win("foot", { pid: 11, workspaceId: 3 })]
  const foot = M.buildItems([], terminals, 1, { foot: { count: 1, pids: [12] } })[0]
  assert.deepEqual(foot.windows.map(w => w.pid), [10, 12])
  assert.deepEqual(M.clickAction(foot, 1), { action: "focus", index: 1 })
})

test("a minimized window waits on the taskbar of the workspace it was minimized from", () => {
  const on = (from, ws) => M.buildItems([], [win("a", { workspaceId: -99, minimized: true, minimizedFrom: from })], ws).length
  assert.deepEqual([on([1], 1), on([1], 2), on([1, 2], 2)], [1, 0, 1])
  // Not known, or its display is gone: on all, or it couldn't be reached.
  assert.deepEqual([on([], 1), on([], 2)], [1, 1])
  assert.deepEqual(M.minimizedFrom(["terminal*", "omarchy-minimized-from-3", "omarchy-minimized-from-12*"], [1]), [3])
  assert.deepEqual(M.minimizedFrom(["omarchy-minimized-from-12"], [1, 14]), [12])
  assert.deepEqual(M.minimizedFrom(undefined, [1]), [])
})

test("indicators", () => {
  assert.equal(M.indicator({ windows: [] }), "none")
  assert.equal(M.indicator({ windows: [win("a")] }), "running")
  assert.equal(M.indicator({ windows: [win("a"), win("a", { activated: true })] }), "active")
})

test("recent apps: newest first, no repeats, capped", () => {
  assert.deepEqual(M.pushRecent(["b", "a", "c"], "a", 3), ["a", "b", "c"])
  assert.deepEqual(M.pushRecent(["b", "c", "d"], "a", 3), ["a", "b", "c"])
})

test("recently installed keeps known apps in order, without repeats", () => {
  const lines = "1700000003.5 new.desktop\n1700000002 gone.desktop\n1700000001 old.desktop\n1700000000 new.desktop\n"
  assert.deepEqual(M.recentlyInstalled(lines, ["new", "old"], 5), ["new", "old"])
  assert.deepEqual(M.recentlyInstalled(lines, ["new", "old"], 1), ["new"])
})

test("recommended takes turns, skips Start's pins and lets the next ones fill in", () => {
  const known = { a: "a", b: "b", c: "c", d: "d", e: "e", "f.desktop": "f", f: "f" }
  const idOf = id => known[id] || ""
  const rows = (installed, recent, pinned, max) => M.recommendations(installed, recent, pinned, idOf, max).map(r => r.id + ":" + r.why)
  assert.deepEqual(rows(["a", "b"], ["c", "a", "d"], [], 8), ["a:installed", "c:used", "b:installed", "d:used"])
  assert.deepEqual(rows(["a", "b"], ["c", "a", "d"], ["a", "c"], 8), ["b:installed", "d:used"])
  assert.deepEqual(rows(["a", "b", "e"], ["c", "d"], ["b"], 3), ["a:installed", "c:used", "d:used"])
  // Pins and lists may name an entry with or without .desktop; unknown ids drop out.
  assert.deepEqual(rows(["f.desktop", "gone"], ["f", "e"], [], 8), ["f:installed", "e:used"])
  assert.deepEqual(rows(["f"], ["e"], ["f.desktop"], 8), ["e:used"])
})

test("terminal apps are claimed by --app-id or org.omarchy.<command>", () => {
  const entries = [{ id: "btop", execString: "foot --app-id=btop btop", command: ["foot"], runInTerminal: false },
                   { id: "lazygit", command: ["/usr/bin/lazygit"], runInTerminal: true }]
  assert.equal(M.claimingEntryId("btop", entries), "btop")
  assert.equal(M.claimingEntryId("org.omarchy.lazygit", entries), "lazygit")
  assert.equal(M.claimingEntryId("other", entries), "")
})

test("all apps get a letter header per letter", () => {
  const rows = M.withLetterHeaders([{ n: "beta" }, { n: "Alpha" }, { n: "1Password" }, { n: "apple" }], a => a.n)
  assert.deepEqual(rows.map(r => r.header || r.app.n), ["#", "1Password", "A", "Alpha", "apple", "B", "beta"])
})

test("a tab group is one window: the tab focused last, carrying all its tabs", () => {
  const ws = [
    { address: "0xa", group: ["0xa", "0xb", "0xc"], focusHistoryID: 4, activated: false },
    { address: "0xd", group: [], focusHistoryID: 1, activated: false },
    { address: "b", group: ["0xa", "0xb", "0xc"], focusHistoryID: 0, activated: true },
    { address: "0xc", group: ["0xa", "0xb", "0xc"], focusHistoryID: 2, activated: false },
  ]
  const out = M.collapseTabs(ws)
  assert.deepEqual(out.map(w => [w.address, w.tabs, w.activated]), [["b", 3, true], ["0xd", 1, false]])
  assert.deepEqual(out[0].members.map(w => w.address), ["0xa", "b", "0xc"])
})

test("a group member that is gone, or no focus history, leaves the rest in order", () => {
  const out = M.collapseTabs([
    { address: "0xa", group: ["0xa", "0xgone"] },
    { address: "0xe" },
  ])
  assert.deepEqual(out.map(w => [w.address, w.tabs]), [["0xa", 1], ["0xe", 1]])
})

const entries = [
  { id: "skraper", name: "Skraper", command: ["/home/u/tools/Skraper-1.4.2/run.sh"], workingDirectory: "/home/u/tools/Skraper-1.4.2" },
  { id: "gimp", name: "GNU Image Manipulation Program", command: ["gimp", "%U"], workingDirectory: "" },
  { id: "notes", name: "Notes", command: ["/usr/bin/notes"], workingDirectory: "/home/u" },
  { id: "game", name: "Game", command: ["env", "SDL_VIDEODRIVER=x11", "/opt/game/start"], workingDirectory: "" },
  { id: "pyapp", name: "Py App", command: ["python3", "-u", "/opt/pyapp/main.py"], workingDirectory: "" },
  { id: "shell", name: "Shell thing", command: ["bash", "-c", "cd /tmp && foo"], workingDirectory: "" },
]

test("a window naming no app finds its entry from the folder its launcher script starts it in", () => {
  // Skraper's run.sh: cd to its folder, exec mono ./SkraperUI.exe
  const proc = { exe: "/usr/bin/mono-sgen", cwd: "/home/u/tools/Skraper-1.4.2", args: ["mono", "./SkraperUI.exe"] }
  assert.equal(M.entryForProcess(proc, entries, " Skraper 1.4.9726", "/home/u"), "skraper")
})

test("an AppImage's folder is a shelf: another program under it is not that app", () => {
  const shelf = entries.concat([{ id: "rpcs3", name: "RPCS3", command: ["/home/u/Emulation/emulators/rpcs3.AppImage"], workingDirectory: "" }])
  // PCSX2's AppImage, run from its own folder under the same shelf.
  const pcsx2 = { exe: "/tmp/.mount_pcsx2AB/usr/bin/pcsx2-qt", cwd: "/home/u/Emulation/emulators/pcsx2/v2.8.2", args: ["/home/u/Emulation/emulators/pcsx2/v2.8.2/pcsx2.AppImage", "-batch", "--", "/games/007.iso"] }
  assert.equal(M.entryForProcess(pcsx2, shelf, "007 - From Russia with Love", "/home/u"), "")
  // RPCS3's own window is still RPCS3's: started by its path, or by its
  // AppRun, which leaves only APPIMAGE to say which AppImage it is.
  const rpcs3 = { exe: "/tmp/.mount_rpcs3CD/usr/bin/rpcs3", cwd: "/home/u", args: ["/home/u/Emulation/emulators/rpcs3.AppImage"] }
  assert.equal(M.entryForProcess(rpcs3, shelf, "RPCS3 0.0.38", "/home/u"), "rpcs3")
  const apprun = { exe: "/tmp/.mount_rpcs3CD/usr/bin/rpcs3", cwd: "/home/u/Emulation/emulators", args: ["/tmp/.mount_rpcs3CD/usr/bin/rpcs3"], appimage: "/home/u/Emulation/emulators/rpcs3.AppImage" }
  assert.equal(M.entryForProcess(apprun, shelf, "RPCS3 0.0.38", "/home/u"), "rpcs3")
})

test("by its program, by path or by name", () => {
  assert.equal(M.entryForProcess({ exe: "/usr/bin/gimp-3.0", cwd: "/home/u", args: ["gimp"] }, entries, "", "/home/u"), "gimp")
  assert.equal(M.entryForProcess({ exe: "/opt/game/bin/game.x86_64", cwd: "/home/u", args: ["/opt/game/bin/game.x86_64"] }, entries, "", "/home/u"), "game")
})

test("home, / and system folders match nothing; the title only when one name fits", () => {
  const anyApp = { exe: "/usr/bin/python3", cwd: "/home/u", args: ["python3", "x.py"] }
  assert.equal(M.entryForProcess(anyApp, entries, "Something else", "/home/u"), "")
  assert.equal(M.entryForProcess(anyApp, entries, "Notes - today", "/home/u"), "notes")
  assert.equal(M.entryForProcess(anyApp, entries, "Notebook", "/home/u"), "")
  assert.equal(M.entryForProcess(anyApp, entries.concat([{ id: "notes2", name: "Notes", program: "x" }]), "Notes", "/home/u"), "")
})

test("an entry's program: past env and interpreters; a shell command line names none", () => {
  assert.equal(M.programOf(["env", "A=1", "/opt/x/run"]), "/opt/x/run")
  assert.equal(M.programOf(["python3", "-u", "/opt/pyapp/main.py"]), "/opt/pyapp/main.py")
  assert.equal(M.programOf(["bash", "-c", "foo"]), "")
  // Any python window isn't Py App, but one running its script is.
  assert.equal(M.entryForProcess({ exe: "/usr/bin/python3.14", cwd: "/home/u", args: ["python3", "other.py"] }, entries, "", "/home/u"), "")
  assert.equal(M.entryForProcess({ exe: "/usr/bin/python3.14", cwd: "/home/u", args: ["python3", "-u", "/opt/pyapp/main.py"] }, entries, "", "/home/u"), "pyapp")
})

test("the taskbar comes up over a fullscreen window while another is in front of it", () => {
  const game = { fullscreen: 2, focusHistoryID: 1, allowedOverFullscreen: true }
  const app = { fullscreen: 0, focusHistoryID: 0, allowedOverFullscreen: true }
  assert.equal(M.inFrontOfFullscreen([game, app]), true)
  assert.equal(M.inFrontOfFullscreen([{ ...game, focusHistoryID: 0 }, { ...app, focusHistoryID: 1 }]), false)
  // Focused last, but under the fullscreen window.
  assert.equal(M.inFrontOfFullscreen([game, { ...app, allowedOverFullscreen: false }]), false)
  // Nothing fullscreen, or only maximized; windows Hyprland hasn't described yet.
  assert.equal(M.inFrontOfFullscreen([{ ...game, fullscreen: 1 }, app]), false)
  assert.equal(M.inFrontOfFullscreen([{}, null, game]), false)
})

test("tray: pinned icons in their pinned order beside ^, the rest in the flyout", () => {
  assert.deepEqual(M.traySplit(["a", "b", "c", "d"], ["c", "gone", "a"]), { pinned: ["c", "a"], hidden: ["b", "d"] })
  assert.deepEqual(M.traySplit(["a"], []), { pinned: [], hidden: ["a"] })
  assert.deepEqual(M.traySplit(["a", "b"], ["a", "b", "a"]), { pinned: ["a", "b"], hidden: [] })
})

test("tray: dropping an icon among the pinned ones puts it there, other pins keep their place", () => {
  // "x" is pinned but not running: it stays between c and a.
  const saved = ["c", "x", "a"]
  assert.deepEqual(M.pinTrayAt(saved, ["c", "a"], "b", 0), ["b", "c", "x", "a"])
  assert.deepEqual(M.pinTrayAt(saved, ["c", "a"], "b", 1), ["c", "x", "b", "a"])
  assert.deepEqual(M.pinTrayAt(saved, ["c", "a"], "b", 2), ["c", "x", "a", "b"])
  assert.deepEqual(M.pinTrayAt([], [], "b", 0), ["b"])
  // Moved along the taskbar: a pinned icon dropped further on.
  assert.deepEqual(M.pinTrayAt(["c", "a", "d"], ["c", "a", "d"], "c", 2), ["a", "d", "c"])
  assert.deepEqual(M.pinTrayAt(["c", "a", "d"], ["c", "a", "d"], "d", 0), ["d", "c", "a"])
  assert.deepEqual(M.unpinTray(["c", "a"], "c"), ["a"])
})

test("tray: icons Omarchy's own widgets stand in for are left out", () => {
  const layout = { right: [{ id: "superwhisper.panel" }] }
  assert.equal(M.trayOwnedByOmarchy({ id: "superwhisper" }, layout), true)
  assert.equal(M.trayOwnedByOmarchy({ id: "superwhisper" }, { right: [] }), false)
  assert.equal(M.trayOwnedByOmarchy({ id: "org.localsend" }, null), true)
  assert.equal(M.trayOwnedByOmarchy({ id: "steam" }, layout), false)
})

const XBEL = `<?xml version="1.0" encoding="UTF-8"?>
<xbel version="1.0" xmlns:bookmark="http://www.freedesktop.org/standards/desktop-bookmarks">
  <bookmark href="file:///home/u/Downloads/report%20final.pdf" added="2026-11-02T03:28:14Z" modified="2026-11-02T03:28:19Z">
    <info><metadata owner="http://freedesktop.org"><bookmark:applications>
      <bookmark:application name="Firefox" exec="&apos;firefox %u&apos;" modified="2026-11-02T03:28:19Z" count="2"/>
      <bookmark:application name="Document Viewer" exec="&apos;org.gnome.Evince %u&apos;" modified="2026-12-01T10:00:00Z" count="1"/>
    </bookmark:applications></metadata></info>
  </bookmark>
  <bookmark href="file:///home/u/notes.txt" modified="2026-12-02T09:00:00Z">
    <info><metadata owner="http://freedesktop.org"><bookmark:applications>
      <bookmark:application name="Firefox" exec="&apos;firefox %u&apos;" modified="2026-12-02T09:00:00Z" count="1"/>
    </bookmark:applications></metadata></info>
  </bookmark>
  <bookmark href="https://example.com/" modified="2026-12-03T09:00:00Z">
    <info><metadata owner="http://freedesktop.org"><bookmark:applications>
      <bookmark:application name="Firefox" exec="&apos;firefox %u&apos;" modified="2026-12-03T09:00:00Z" count="1"/>
    </bookmark:applications></metadata></info>
  </bookmark>
  <bookmark href="file:///home/u/Pictures" modified="2026-11-02T03:13:56Z">
    <info><metadata owner="http://freedesktop.org"><bookmark:applications>
      <bookmark:application name="org.gnome.Nautilus" exec="&apos;org.gnome.Nautilus %u&apos;" modified="2026-11-02T03:13:56Z" count="1"/>
    </bookmark:applications></metadata></info>
  </bookmark>
</xbel>`

test("jump lists: an app's recent files, newest first, local ones only", () => {
  const firefox = { id: "firefox.desktop", name: "Firefox", command: ["/usr/lib/firefox/firefox", "%u"] }
  assert.deepEqual(M.recentFiles(XBEL, firefox, 6), [
    { path: "/home/u/notes.txt", name: "notes.txt" },
    { path: "/home/u/Downloads/report final.pdf", name: "report final.pdf" }
  ])
  // By the program its command runs, under another name.
  const evince = { id: "org.gnome.Evince.desktop", name: "Papers", command: ["org.gnome.Evince", "%U"] }
  assert.deepEqual(M.recentFiles(XBEL, evince, 6).map((f) => f.name), ["report final.pdf"])
  // By its desktop id.
  const files = { id: "org.gnome.Nautilus.desktop", name: "Files", command: ["nautilus", "--new-window"] }
  assert.deepEqual(M.recentFiles(XBEL, files, 6).map((f) => f.path), ["/home/u/Pictures"])
  assert.deepEqual(M.recentFiles(XBEL, { id: "gimp.desktop", name: "GIMP", command: ["gimp"] }, 6), [])
  assert.equal(M.recentFiles(XBEL, firefox, 1).length, 1)
  assert.deepEqual(M.recentFiles("", firefox, 6), [])
})

test("Start's search finds Settings' pages and settings: titles first, pages before their settings", () => {
  const index = [
    { page: "system/sound", setting: "", title: "Sound", description: "Volume, output, input", keywords: "audio speakers", path: ["System"] },
    { page: "system/sound", setting: "Volume", title: "Volume", description: "How loud the output is", keywords: "sound", path: ["System", "Sound"] },
    { page: "network/wifi", setting: "", title: "Wi-Fi", description: "Networks nearby", keywords: "wireless ssid", path: ["Network & internet"] },
    { page: "devices/mouse", setting: "Scroll", title: "Mouse scroll speed", description: "", keywords: "wheel", path: ["Bluetooth & devices", "Mouse"] }
  ]
  assert.deepEqual(M.settingsMatches(index, "so", 5).map(r => r.title), ["Sound", "Volume"])
  assert.deepEqual(M.settingsMatches(index, "sound", 5).map(r => r.title), ["Sound", "Volume"])
  assert.deepEqual(M.settingsMatches(index, "wireless", 5).map(r => r.page), ["network/wifi"])
  assert.deepEqual(M.settingsMatches(index, "SCROLL mouse", 5).map(r => r.title), ["Mouse scroll speed"])
  assert.deepEqual(M.settingsMatches(index, "speed", 5).map(r => r.title), ["Mouse scroll speed"])
  assert.deepEqual(M.settingsMatches(index, "", 5), [])
  assert.deepEqual(M.settingsMatches(index, "nothing like it", 5), [])
  assert.deepEqual(M.settingsMatches(index, "s", 2).length, 2)
  // As people type them, and what was typed before what only starts with it.
  assert.equal(M.settingsMatches(index, "wifi", 5)[0].title, "Wi-Fi")
  const starts = [{ page: "apps/startup", title: "Startup" }, { page: "personalization/start", title: "Start" }, { page: "updates/history", title: "Update history" }, { page: "updates", title: "Updates" }]
  assert.equal(M.settingsMatches(starts, "start", 5)[0].title, "Start")
  assert.equal(M.settingsMatches(starts, "update", 5)[0].title, "Updates")
})

test("Start's best match is a setting by its name over apps that only mention it", () => {
  const settings = { id: "windows-like-settings", name: "Settings", comment: "Display, the taskbar", keywords: ["settings", "display", "taskbar"] }
  const thisPc = { id: "windows-like-this-pc", name: "This PC", comment: "", keywords: ["storage"] }
  const disks = { id: "disks", name: "Disks", genericName: "", comment: "Manage volumes", keywords: ["volume"] }
  const impress = { id: "impress", name: "LibreOffice Impress", comment: "Power of slides", keywords: ["slideshow"] }
  const firefox = { id: "firefox", name: "Firefox", genericName: "Web Browser", keywords: ["internet"] }
  const player = { id: "player", name: "cliamp", genericName: "Music player", keywords: ["music"] }
  const terminal = { id: "foot", name: "Terminal", keywords: [] }
  const onePassword = { id: "1password", name: "1Password", keywords: [] }
  const page = (title, at) => ({ page: at || title.toLowerCase(), setting: "", title: title })
  const row = (title, at) => ({ page: at, setting: title, title: title })
  const first = (apps, setting, typed) => M.settingComesFirst(apps, setting, typed)
  assert.equal(first([settings], page("Display"), "display"), true)
  assert.equal(first([settings], page("Display"), "disp"), true)
  assert.equal(first([thisPc], page("Storage"), "storage"), true)
  assert.equal(first([impress], page("Power"), "power"), true)
  assert.equal(first([disks], row("Volume", "system/sound"), "volume"), true)
  assert.equal(first([thisPc], page("Network & internet"), "Network"), true)
  // An app by its name, whole or begun, stays first.
  assert.equal(first([terminal], row("Terminal", "apps/defaults"), "terminal"), false)
  assert.equal(first([disks], page("Disk encryption"), "disk"), false)
  assert.equal(first([settings], page("Settings backup"), "settings"), false)
  assert.equal(first([onePassword], row("Password", "accounts/signin"), "password"), false)
  // What is called after an app or a folder is theirs.
  assert.equal(first([firefox], row("Web browser", "apps/defaults"), "web browser"), false)
  assert.equal(first([player], row("Music", "personalization/start/folders"), "music"), false)
  // One letter says too little, and with no app there is nothing to come before.
  assert.equal(first([impress], page("Power"), "p"), false)
  assert.equal(first([], page("Power"), "power"), false)
})

test("Start groups apps by category, as Windows 11 does: biggest first, Other last", () => {
  const apps = [
    { id: "chrome", c: ["Network", "WebBrowser"] }, { id: "gimp", c: ["Graphics", "2DGraphics"] },
    { id: "steam", c: ["Game"] }, { id: "foot", c: ["System", "TerminalEmulator"] }, { id: "calc", c: ["Utility", "Calculator"] },
    { id: "odd", c: [] }, { id: "mpv", c: ["AudioVideo", "Video", "Player"] }]
  const groups = M.groupByCategory(apps, a => a.c)
  assert.deepEqual(groups.map(g => [g.id, g.apps.map(a => a.id).join()]), [
    ["utilities", "foot,calc"], ["creativity", "gimp"], ["entertainment", "mpv"], ["games", "steam"],
    ["internet", "chrome"], ["other", "odd"]])
  assert.equal(M.startCategory(["Office", "Utility"]), "productivity")
  assert.equal(groups[0].title, "Utilities & Tools")
})

test("Start's recommended files: newest first, no folders, each once", () => {
  const xbel = `<xbel>
<bookmark href="file:///home/u/Report%20Q4.pdf" added="2026-12-01T10:00:00Z" modified="2026-12-19T10:00:00Z" visited="2026-12-19T10:00:00Z">
 <info><metadata owner="http://freedesktop.org"><mime:mime-type type="application/pdf"/></metadata></info></bookmark>
<bookmark href="file:///home/u/Pictures" modified="2026-12-19T12:00:00Z"><info><metadata><mime:mime-type type="inode/directory"/></metadata></info></bookmark>
<bookmark href="file:///home/u/notes.md" modified="2026-12-19T11:00:00Z"><info><metadata><mime:mime-type type="text/markdown"/></metadata></info></bookmark>
<bookmark href="https://example.com/x" modified="2026-12-19T13:00:00Z"></bookmark>
</xbel>`
  const docs = M.recentDocuments(xbel, 5)
  assert.deepEqual(docs.map(d => [d.name, d.mime]), [["notes.md", "text/markdown"], ["Report Q4.pdf", "application/pdf"]])
  assert.equal(docs[1].path, "/home/u/Report Q4.pdf")
})

test("Start says how long ago a file was opened, as Windows does", () => {
  const now = new Date(2026, 11, 19, 16, 0)
  assert.equal(M.timeAgo(new Date(2026, 11, 19, 15, 59, 40).toISOString(), now), "Just now")
  assert.equal(M.timeAgo(new Date(2026, 11, 19, 15, 46).toISOString(), now), "14m ago")
  assert.equal(M.timeAgo(new Date(2026, 11, 19, 9, 0).toISOString(), now), "7h ago")
  assert.equal(M.timeAgo(new Date(2026, 11, 18, 16, 23).toISOString(), now), "Yesterday at 4:23 PM")
  assert.equal(M.timeAgo(new Date(2026, 3, 23, 9, 0).toISOString(), now), "Apr 23")
  assert.equal(M.timeAgo(new Date(2025, 3, 23, 9, 0).toISOString(), now), "Apr 23, 2025")
  assert.equal(M.timeAgo("nonsense", now), "")
})

test("Start's three layouts: more pins, default, more recommendations", () => {
  assert.deepEqual(M.startRows("original", "default"), { pins: 3, recs: 3, pinColumns: 6, recColumns: 2 })
  assert.deepEqual(M.startRows("original", "morePins"), { pins: 4, recs: 1, pinColumns: 6, recColumns: 2 })
  assert.deepEqual(M.startRows("new", "moreRecommendations"), { pins: 1, recs: 3, pinColumns: 8, recColumns: 3 })
  assert.deepEqual(M.startRows("new", "whatever"), { pins: 2, recs: 2, pinColumns: 8, recColumns: 3 })
})

test("most used apps: by how often they were opened, gone ones left out", () => {
  let use = {}
  for (const id of ["a", "b", "a", "c", "a", "b", "gone"])
    use = M.countUse(use, id)
  assert.deepEqual(use, { a: 3, b: 2, c: 1, gone: 1 })
  assert.deepEqual(M.mostUsed(use, id => id === "gone" ? "" : id + ".desktop", 2), ["a.desktop", "b.desktop"])
})
