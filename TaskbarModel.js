// Taskbar and start menu logic, free of QML so tests can run it in node.
// claimingEntryId and the minimized-workspace convention follow Omarchy's
// dock (plugins/dock/DockModel.js, MIT).

var MINIMIZED_WORKSPACE = "special:minimized"

function isMinimizedWorkspace(name) {
  return String(name || "") === MINIMIZED_WORKSPACE
}

// The desktop entry a window's app id belongs to when the usual lookup can't
// tell: a terminal app started with --app-id=<id>, or Omarchy's
// org.omarchy.<command> TUIs.
function claimingEntryId(appId, entries) {
  var id = String(appId || "")
  if (!id)
    return ""
  var list = entries || []
  var flag = "--app-id=" + id
  for (var i = 0; i < list.length; i++) {
    var words = String(list[i].execString || "").split(/\s+/)
    if (words.indexOf(flag) >= 0)
      return list[i].id
  }
  if (id.indexOf("org.omarchy.") !== 0)
    return ""
  var command = id.slice("org.omarchy.".length)
  for (var j = 0; j < list.length; j++) {
    var program = String((list[j].command || [])[0] || "")
    if (list[j].runInTerminal && program.slice(program.lastIndexOf("/") + 1) === command)
      return list[j].id
  }
  return ""
}

// Which windows a taskbar on a monitor shows: those on the workspace that
// monitor shows, those minimized from it (they wait on its taskbar), and
// stranded ones: on a virtual display (a headless output) that no screen
// shows, where they could otherwise never be reached. So is a minimized one
// that can't be told where it is from (minimizedFrom, the workspaces its tags
// name, is empty), or whose workspace belongs to a display that isn't there.
function visibleWindow(window, workspaceId) {
  if (!window)
    return false
  if (window.stranded)
    return true
  if (!window.minimized)
    return window.workspaceId === workspaceId
  var from = window.minimizedFrom || []
  return from.length === 0 || from.indexOf(workspaceId) >= 0
}

// The workspaces a minimized window came from, by its tags
// (omarchy-minimized-from-<id>), of those a display that is there has: each
// has a block of ten (1-10, 11-20...), told by one of its workspaces in
// `shown`.
function minimizedFrom(tags, shown) {
  var block = function(id) { return Math.floor((id - 1) / 10) }
  var out = []
  for (var i = 0; i < (tags || []).length; i++) {
    var m = /^omarchy-minimized-from-(\d+)\*?$/.exec(String(tags[i]))
    var id = m ? Number(m[1]) : 0
    if (id > 0 && (shown || []).some(function(s) { return s > 0 && block(s) === block(id) }))
      out.push(id)
  }
  return out
}

// Tabs are Hyprland groups: each tab is a window of its own to Hyprland, but
// one window to whoever uses it. Keeps one entry per group, the tab in front
// (the one focused last: picking a tab focuses it), which carries
//   tabs:    how many tabs the window has
//   members: every tab, in group order
// and is activated when any tab is. Hyprland's focusHistoryID counts up from
// the focused window (0); a window without one counts as never focused.
//   windows: [{ address, group: [addresses], focusHistoryID, activated }]
function collapseTabs(windows) {
  var list = windows || []
  var norm = function(a) {
    a = String(a || "")
    return a.indexOf("0x") === 0 ? a : "0x" + a
  }
  var byAddress = {}
  for (var i = 0; i < list.length; i++)
    byAddress[norm(list[i].address)] = list[i]
  var rank = function(w) {
    var id = Number(w.focusHistoryID)
    return isNaN(id) || id < 0 ? Infinity : id
  }
  var done = {}
  var out = []
  for (var j = 0; j < list.length; j++) {
    var w = list[j]
    var address = norm(w.address)
    if (done[address])
      continue
    var group = (w.group || []).map(norm).filter(function(a) { return !!byAddress[a] })
    if (group.indexOf(address) < 0)
      group = [address]
    var members = group.map(function(a) { return byAddress[a] })
    var front = members[0]
    var activated = false
    for (var k = 0; k < members.length; k++) {
      done[norm(members[k].address)] = true
      if (rank(members[k]) < rank(front))
        front = members[k]
      activated = activated || !!members[k].activated
    }
    out.push(Object.assign({}, front, { tabs: members.length, members: members, activated: activated }))
  }
  return out
}

// The desktop entry a window belongs to when its app id names none (some
// apps set none at all, as an X11 app with no class does), from the process
// behind it. In order:
//   1. it runs the entry's program;
//   2. it runs out of the folder the entry's program is in (its executable,
//      working folder, or a file it was started with) - a launcher script
//      that changes into its folder and starts the real program, as
//      Skraper's run.sh starts mono ./SkraperUI.exe;
//   3. its working folder is the entry's Path=;
//   4. its title starts with the entry's name, when only one entry's does.
// A folder of system programs (/usr/bin…) says nothing about which app, nor
// does home or /. Paths are compared as given (no symlinks resolved).
//   proc:    { exe, cwd, args: [argv0, ...] }
//   entries: [{ id, name, command: [program, args...], workingDirectory }]
// Returns the entry's id, or "".
var GENERIC_DIRS = ["/", "/bin", "/sbin", "/usr/bin", "/usr/sbin", "/usr/local/bin", "/usr/lib", "/usr/libexec", "/usr/share"]

function dirName(path) {
  var p = String(path || "")
  var at = p.lastIndexOf("/")
  return at > 0 ? p.slice(0, at) : (at === 0 ? "/" : "")
}

function baseName(path) {
  var p = String(path || "")
  return p.slice(p.lastIndexOf("/") + 1)
}

function within(path, dir) {
  return !!path && !!dir && (path === dir || path.indexOf(dir === "/" ? "/" : dir + "/") === 0)
}

function resolvePath(arg, cwd) {
  var a = String(arg || "")
  if (a === "" || a.charAt(0) === "-")
    return ""
  if (a.charAt(0) === "/")
    return a
  if (!cwd || a.indexOf("/") < 0)
    return ""
  var parts = (cwd + "/" + a).split("/")
  var out = []
  for (var i = 0; i < parts.length; i++) {
    if (parts[i] === "" || parts[i] === ".")
      continue
    if (parts[i] === "..")
      out.pop()
    else
      out.push(parts[i])
  }
  return "/" + out.join("/")
}

// What an entry's command runs: past env and its VAR=value settings, and
// past an interpreter to the script or program it is given. "" for a shell
// running a command line, which names no one program.
var RUNNERS = ["sh", "bash", "zsh", "dash", "python", "python3", "perl", "ruby", "node", "mono", "java", "wine", "wine64", "uwsm-app", "gtk-launch", "setsid", "nohup"]

function programOf(command) {
  var c = (command || []).map(String)
  var i = 0
  while (i < c.length && (baseName(c[i]) === "env" || /^[A-Za-z_][A-Za-z0-9_]*=/.test(c[i]) || (i > 0 && c[i].charAt(0) === "-" && baseName(c[i - 1]) === "env")))
    i++
  while (i < c.length && RUNNERS.indexOf(baseName(c[i])) >= 0) {
    i++
    while (i < c.length && c[i].charAt(0) === "-") {
      if (c[i] === "-c")
        return ""
      if (c[i] === "--")
        { i++; break }
      i++
    }
  }
  return i < c.length ? c[i] : ""
}

// Where an app's files are, for Open file location: paths worth trying, the
// likeliest first. A file the app is started on comes first (a Windows
// program's shortcut or .exe, a script), then the program itself; Omarchy's
// own launchers (a web app's, the Windows program runner) are left out, as
// they are not the app. Whoever asks takes the first that exists.
function fileLocations(command, home) {
  var c = (command || []).map(function(arg) {
    arg = String(arg)
    return home && (arg === "~" || arg.indexOf("~/") === 0) ? home + arg.slice(1) : arg
  })
  var out = []
  for (var i = c.length - 1; i > 0; i--)
    if (c[i].charAt(0) === "/" && out.indexOf(c[i]) < 0)
      out.push(c[i])
  var program = programOf(c)
  if (program && baseName(program).indexOf("omarchy-") !== 0 && out.indexOf(program) < 0)
    out.push(program)
  return out
}

function entryForProcess(proc, entries, title, home) {
  var list = (entries || []).map(function(e) {
    return { id: e.id, name: e.name, program: programOf(e.command), workingDirectory: e.workingDirectory }
  })
  if (!proc)
    proc = {}
  var exe = String(proc.exe || "").replace(/ \(deleted\)$/, "")
  var cwd = String(proc.cwd || "")
  var args = proc.args || []
  var homeDir = String(home || "")
  var specific = function(dir) {
    return !!dir && dir !== homeDir && GENERIC_DIRS.indexOf(dir) < 0
  }
  var paths = [exe, cwd]
  // An AppImage's program runs from its mount (/tmp/.mount_…), started by its
  // AppRun, which needn't pass on the AppImage's path: the runtime leaves it
  // in APPIMAGE.
  if (proc.appimage)
    paths.push(String(proc.appimage))
  for (var a = 0; a < args.length; a++) {
    var p = resolvePath(args[a], cwd)
    if (p)
      paths.push(p)
  }
  var names = [baseName(exe), baseName(args[0])].filter(function(n) { return !!n })

  // 1. Its program, by path or (for one on the PATH) by name.
  for (var i = 0; i < list.length; i++) {
    var program = String(list[i].program || "")
    if (!program)
      continue
    if (program.charAt(0) === "/" ? paths.indexOf(program) >= 0 : names.indexOf(program) >= 0)
      return list[i].id
  }
  // 2. Out of its program's folder. Not an AppImage's: it is the whole app
  // in one file, so the folder it sits in is a shelf other programs share
  // (~/Emulation/emulators holds rpcs3.AppImage and pcsx2/…), and its own
  // windows are found by rule 1 (it is started by its own path).
  for (var j = 0; j < list.length; j++) {
    var dir = dirName(list[j].program)
    if (String(list[j].program || "").charAt(0) === "/" && specific(dir) && !/\.appimage$/i.test(list[j].program))
      for (var k = 0; k < paths.length; k++)
        if (within(paths[k], dir))
          return list[j].id
  }
  // 3. In its Path=.
  for (var m = 0; m < list.length; m++) {
    var wd = String(list[m].workingDirectory || "").replace(/\/+$/, "")
    if (specific(wd) && within(cwd, wd))
      return list[m].id
  }
  // 4. Named in the title.
  var t = String(title || "").trim().toLowerCase()
  var found = ""
  for (var n = 0; n < list.length; n++) {
    var name = String(list[n].name || "").trim().toLowerCase()
    if (name.length < 3 || t.indexOf(name) !== 0 || /[a-z0-9]/.test(t.charAt(name.length)))
      continue
    if (found)
      return ""
    found = list[n].id
  }
  return found
}

// Taskbar buttons: pinned apps first, in pin order, then other running apps
// in the order their first window appears. Windows of one app share a button.
//   pinned:  ["firefox.desktop", ...]  (desktop ids)
//   windows: [{ key, address, workspaceId, minimized, activated }]
// An app in `pending` (Attention.js) wants attention. Its button carries how
// much is new (`fresh`) on the workspaces its windows are on, and a click goes
// to the first window here that asks for it (`asking`, its index or -1). On
// other workspaces nothing tells of it; an app with no window anywhere (one
// that waits in the tray) has it on its pin.
function buildItems(pinned, windows, workspaceId, pending) {
  var items = []
  var byKey = {}
  var open = {}
  function itemFor(key, isPinned) {
    if (!byKey[key]) {
      byKey[key] = { key: key, pinned: isPinned, windows: [], fresh: 0, asking: -1 }
      items.push(byKey[key])
    }
    return byKey[key]
  }
  for (var i = 0; i < (pinned || []).length; i++)
    if (pinned[i])
      itemFor(pinned[i], true)
  for (var j = 0; j < (windows || []).length; j++) {
    var w = windows[j]
    if (!w || !w.key)
      continue
    open[w.key] = true
    if (!visibleWindow(w, workspaceId))
      continue
    var item = itemFor(w.key, false)
    if (item.asking < 0 && !!pending && asksAttention(w, pending[w.key]))
      item.asking = item.windows.length
    item.windows.push(w)
  }
  for (var k = 0; pending && k < items.length; k++)
    if (pending[items[k].key] && (items[k].windows.length > 0 || !open[items[k].key]))
      items[k].fresh = pending[items[k].key].count
  return items
}

// The buttons in the order they were dragged into this session (`order`,
// their keys). Pins keep their saved order among themselves: wherever the
// order has a pin, the next pin in saved order goes. A pin the order doesn't
// know yet goes after the last pin, a new running app at the end.
function arrange(items, order) {
  var list = (items || []).slice()
  if (!order || order.length === 0)
    return list
  var byKey = {}
  var pins = []
  for (var i = 0; i < list.length; i++) {
    byKey[list[i].key] = list[i]
    if (list[i].pinned)
      pins.push(list[i])
  }
  var out = []
  var placed = {}
  var nextPin = 0
  for (var j = 0; j < order.length; j++) {
    var item = byKey[order[j]]
    if (!item || placed[item.key])
      continue
    if (item.pinned)
      item = pins[nextPin++]
    placed[item.key] = true
    out.push(item)
  }
  var lastPin = -1
  for (var k = 0; k < out.length; k++)
    if (out[k].pinned)
      lastPin = k
  for (; nextPin < pins.length; nextPin++)
    out.splice(++lastPin, 0, pins[nextPin])
  for (var m = 0; m < list.length; m++)
    if (!list[m].pinned && !placed[list[m].key])
      out.push(list[m])
  return out
}

// `list` with the element at `from` moved to `to`.
function move(list, from, to) {
  var out = (list || []).slice()
  if (from < 0 || from >= out.length)
    return out
  var moved = out.splice(from, 1)[0]
  out.splice(Math.max(0, Math.min(to, out.length)), 0, moved)
  return out
}

// Where a dragged button lands: past every other button whose middle its
// middle has passed. centers are the buttons' middles where they stand.
function dropIndex(centers, from, center) {
  var to = 0
  for (var i = 0; i < (centers || []).length; i++)
    if (i !== from && centers[i] < center)
      to++
  return to
}

// How far the button at `index` steps aside while the one at `from` is held
// over `to`: by the dragged button's room (its width and the spacing).
function shiftFor(index, from, to, room) {
  if (from < 0 || index === from)
    return 0
  if (from < to && index > from && index <= to)
    return -room
  if (to < from && index >= to && index < from)
    return room
  return 0
}

// The saved pins with the ones in `keys` put in the order they have there;
// pins not shown (an app no longer installed) keep their places.
function reorderPinned(saved, keys) {
  var list = (saved || []).slice()
  var isPin = {}
  for (var i = 0; i < list.length; i++)
    isPin[list[i]] = true
  var shown = (keys || []).filter(function(k) {
    return isPin[k]
  })
  var isShown = {}
  for (var j = 0; j < shown.length; j++)
    isShown[shown[j]] = true
  var next = 0
  for (var k = 0; k < list.length; k++)
    if (isShown[list[k]])
      list[k] = shown[next++]
  return list
}

// How many buttons fit in `room`, with `spacing` between them. When not all
// do, as many as fit beside an overflow button `moreWidth` wide, as on
// Windows 11.
function fitCount(widths, spacing, room, moreWidth) {
  var n = (widths || []).length
  var total = 0
  for (var i = 0; i < n; i++)
    total += widths[i] + (i > 0 ? spacing : 0)
  if (!(room < total))
    return n
  var used = moreWidth
  var count = 0
  while (count < n && used + spacing + widths[count] <= room) {
    used += spacing + widths[count]
    count++
  }
  return count
}

// What clicking a button does, like Windows:
//   no window            -> launch the app
//   its window is active -> minimize it (one window), or go to the next one
//   otherwise            -> bring forward the best window: the one asking
//                           for attention, else one on this workspace, else
//                           a minimized one
// Returns { action: "launch" | "focus" | "minimize", index }.
function clickAction(item, workspaceId) {
  var list = (item && item.windows) || []
  if (list.length === 0)
    return { action: "launch", index: -1 }
  var active = -1
  for (var i = 0; i < list.length; i++)
    if (list[i].activated && !list[i].minimized)
      active = i
  if (active >= 0)
    return list.length === 1 ? { action: "minimize", index: active } : { action: "focus", index: (active + 1) % list.length }
  var asking = item.asking >= 0 && item.asking < list.length ? item.asking : -1
  var best = Math.max(0, asking)
  for (var j = 0; asking < 0 && j < list.length; j++) {
    if (!list[j].minimized && list[j].workspaceId === workspaceId) {
      best = j
      break
    }
    if (list[j].minimized && list[best].minimized === false && list[best].workspaceId !== workspaceId)
      best = j
  }
  // A stranded window comes to this screen rather than taking the pointer and
  // keyboard to a display no one can see.
  return { action: list[best].stranded ? "bring" : "focus", index: best }
}

// ---------- The pointer stays where it is ----------

// Hyprland carries the pointer to a window (or workspace) it is told to
// focus, so a click on the taskbar would leave the pointer in the middle of
// the window, and jump back to the taskbar at the next touch of the mouse.
// Windows never moves the pointer: nor does anything here. This wraps Lua
// for `hyprctl eval` so nothing in it does: pointer warps are off while it
// runs, and as they were after, whatever it does (return early, fail).
function keepPointer(lua) {
  return "local c = hl.get_config('cursor.no_warps'); local s = hl.get_config('cursor.warp_on_change_workspace'); "
    + "hl.config({ cursor = { no_warps = true, warp_on_change_workspace = 0 } }); "
    + "local ok, err = pcall(function() " + lua + " end); "
    + "hl.config({ cursor = { no_warps = c, warp_on_change_workspace = s } }); "
    + "if not ok then error(err) end"
}

// Whether another window is in front of a workspace's fullscreen one, from
// Hyprland's descriptions of its windows: the one focused last, of those that
// are drawn over a fullscreen window, isn't itself fullscreen (2; 1 is
// maximized).
function inFrontOfFullscreen(windows) {
  var front = null
  var covered = false
  for (var i = 0; i < windows.length; i++) {
    var w = windows[i]
    if (!w || w.focusHistoryID === undefined)
      continue
    var full = (Number(w.fullscreen) & 2) !== 0
    covered = covered || full
    if ((full || w.allowedOverFullscreen) && w.focusHistoryID >= 0 && (!front || w.focusHistoryID < front.focusHistoryID))
      front = w
  }
  return covered && !!front && (Number(front.fullscreen) & 2) === 0
}

// The same for a program of Omarchy's that focuses something itself
// (minimizing a window): pointer warps off before it runs, with what they
// were kept by Hyprland, and back after. Two `hyprctl eval`s, either side.
function holdPointer() {
  return "if __windows_like_warps == nil then __windows_like_warps = { hl.get_config('cursor.no_warps'), hl.get_config('cursor.warp_on_change_workspace') } end; "
    + "hl.config({ cursor = { no_warps = true, warp_on_change_workspace = 0 } })"
}

function releasePointer() {
  return "local w = __windows_like_warps; __windows_like_warps = nil; "
    + "if w then hl.config({ cursor = { no_warps = w[1], warp_on_change_workspace = w[2] } }) end"
}

// ---------- Unread counts ----------

// How many messages a window says are unread, the way chat and mail apps
// (Teams, Slack, Gmail, WhatsApp, Discord, Outlook…) say it: a count in
// brackets at the start of the title, "(3) Chat | Microsoft Teams". Nothing
// else counts: not "(Untitled)", not a count further along.
function unreadIn(title) {
  var m = /^\s*\((\d{1,5})\+?\)(\s|$)/.exec(String(title || ""))
  return m ? parseInt(m[1], 10) : 0
}

// A window's count: every tab's, for a tabbed one.
function unreadOf(window) {
  if (!window)
    return 0
  var tabs = window.members && window.members.length ? window.members : [window]
  var n = 0
  for (var i = 0; i < tabs.length; i++)
    n += unreadIn(tabs[i].title)
  return n
}

// Whether a window is one its app wants attention for (`wanted`, its app's
// entry in Attention.js's pending): it says something is unread, or its
// process sent a notification.
function asksAttention(window, wanted) {
  if (!wanted)
    return false
  var tabs = window.members && window.members.length ? window.members : [window]
  return unreadOf(window) > 0 || tabs.some(function(t) { return t.pid > 0 && wanted.pids.indexOf(t.pid) >= 0 })
}

// Every app's count, by key.
function unreadByApp(windows) {
  var out = {}
  for (var i = 0; i < (windows || []).length; i++)
    if (windows[i].key)
      out[windows[i].key] = (out[windows[i].key] || 0) + unreadOf(windows[i])
  return out
}

// What the badge says: the count, "99+" past two figures, nothing for none.
function badgeText(count) {
  return count > 99 ? "99+" : count > 0 ? String(count) : ""
}

// Indicator under a button: "none", "running" (short line) or "active"
// (long accent line), as on Windows 11.
function indicator(item) {
  var list = (item && item.windows) || []
  for (var i = 0; i < list.length; i++)
    if (list[i].activated && !list[i].minimized)
      return "active"
  return list.length > 0 ? "running" : "none"
}

// Most recent first, no repeats, at most `max`.
function pushRecent(list, id, max) {
  var out = [String(id)]
  for (var i = 0; i < (list || []).length && out.length < (max || 12); i++)
    if (list[i] !== id)
      out.push(list[i])
  return out
}

// "1700000000.12 firefox.desktop" lines (newest first, from find -printf)
// into desktop ids, keeping only ids the start menu knows, at most `max`.
function recentlyInstalled(lines, knownIds, max) {
  var known = {}
  for (var i = 0; i < (knownIds || []).length; i++)
    known[knownIds[i]] = true
  var out = []
  var seen = {}
  var rows = String(lines || "").split("\n")
  for (var j = 0; j < rows.length && out.length < (max || 6); j++) {
    var m = rows[j].match(/^\s*[\d.]+\s+(\S+\.desktop)\s*$/)
    if (!m)
      continue
    var id = m[1].replace(/\.desktop$/, "")
    if ((known[id] || known[m[1]]) && !seen[id]) {
      seen[id] = true
      out.push(known[id] ? id : m[1])
    }
  }
  return out
}

// Start's Recommended: recently installed and recently used apps, taking
// turns so both kinds show, without repeats and without apps pinned to Start
// (the next ones move up instead). idOf(id) gives the id of the entry an id
// names, or "" to leave it out (gone, or hidden from menus).
// Returns [{ id, why: "installed" | "used" }], at most `max`.
function recommendations(installed, recent, pinned, idOf, max) {
  var skip = {}
  for (var i = 0; i < (pinned || []).length; i++) {
    var p = idOf(pinned[i])
    if (p)
      skip[p] = true
  }
  var out = []
  var n = installed || []
  var r = recent || []
  function add(id, why) {
    var entryId = idOf(id)
    if (entryId && !skip[entryId] && out.length < (max || 8)) {
      skip[entryId] = true
      out.push({ id: entryId, why: why })
    }
  }
  for (var j = 0; j < Math.max(n.length, r.length); j++) {
    if (j < n.length)
      add(n[j], "installed")
    if (j < r.length)
      add(r[j], "used")
  }
  return out
}

// The letter an app is filed under in "All apps": A-Z, or "#" for the rest.
function letterFor(name) {
  var c = String(name || "").trim().charAt(0).toUpperCase()
  return c >= "A" && c <= "Z" ? c : "#"
}

// Apps sorted by name, with a { header: "A" } row before each new letter.
function withLetterHeaders(apps, nameOf) {
  var sorted = (apps || []).slice().sort(function(a, b) {
    return String(nameOf(a)).localeCompare(String(nameOf(b)), undefined, { sensitivity: "base" })
  })
  var out = []
  var last = null
  for (var i = 0; i < sorted.length; i++) {
    var letter = letterFor(nameOf(sorted[i]))
    if (letter !== last) {
      out.push({ header: letter })
      last = letter
    }
    out.push({ app: sorted[i] })
  }
  return out
}

// ---------- The notification area (system tray) ----------
//
// Background apps' icons: those pinned to the taskbar (taskbar.trayPinned,
// in that order) sit beside ^; the rest wait in its flyout, in the order the
// apps put them up. Pins of apps not running now keep their place.

// { pinned: [ids], hidden: [ids] } for the icons `ids` showing now.
function traySplit(ids, pinnedIds) {
  var present = {}
  for (var i = 0; i < (ids || []).length; i++)
    present[ids[i]] = true
  var pinned = []
  var isPinned = {}
  for (var j = 0; j < (pinnedIds || []).length; j++) {
    var id = pinnedIds[j]
    if (present[id] && !isPinned[id]) {
      pinned.push(id)
      isPinned[id] = true
    }
  }
  var hidden = (ids || []).filter(function(id) {
    return !isPinned[id]
  })
  return { pinned: pinned, hidden: hidden }
}

// The pins after `id` is dropped at `index` among the pinned icons showing
// (`shown`, in order): from the flyout, or moved along the taskbar.
function pinTrayAt(saved, shown, id, index) {
  var list = (saved || []).filter(function(x) {
    return x !== id
  })
  var showing = (shown || []).filter(function(x) {
    return x !== id && list.indexOf(x) !== -1
  })
  var at = Math.max(0, Math.min(showing.length, index))
  if (at < showing.length)
    list.splice(list.indexOf(showing[at]), 0, id)
  else if (showing.length > 0)
    list.splice(list.indexOf(showing[showing.length - 1]) + 1, 0, id)
  else
    list.push(id)
  return list
}

// The pins after `id` goes back to the flyout.
function unpinTray(saved, id) {
  return (saved || []).filter(function(x) {
    return x !== id
  })
}

// Omarchy's tray leaves out icons one of its own bar widgets stands in for
// (Superwhisper's panel, Dropbox's) and LocalSend's, which only shows the
// same thing twice; so does this (as Omarchy's TrayModel.ownedByOmarchy).
function trayOwnedByOmarchy(item, layout) {
  var t = function(v) {
    return String(v || "").toLowerCase()
  }
  var named = function(name) {
    return !!item && (t(item.id).indexOf(name) !== -1 || t(item.title).indexOf(name) !== -1 || t(item.tooltipTitle).indexOf(name) !== -1)
  }
  var hasWidget = function(id) {
    var sections = ["left", "centerBegin", "center", "centerEnd", "right", "tray"]
    for (var s = 0; s < sections.length; s++) {
      var entries = layout && layout[sections[s]]
      if (!Array.isArray(entries))
        continue
      for (var i = 0; i < entries.length; i++) {
        var e = entries[i]
        if ((typeof e === "string" ? e : e && e.id) === id)
          return true
      }
    }
    return false
  }
  if (named("localsend"))
    return true
  return (named("dropbox") && hasWidget("omarchy.dropbox")) || (named("superwhisper") && hasWidget("superwhisper.panel"))
}

// ---------- Jump lists ----------

// The files an app opened lately, for its taskbar button's menu, as Windows'
// jump lists have them: from the record freedesktop apps keep
// (~/.local/share/recently-used.xbel), the newest first, each once. An app
// is the one the record names (by its name or desktop id), or whose command
// runs the same program as the entry's. Only local files: { path, name }.
function xmlText(s) {
  return String(s || "").replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
    .replace(/&#(\d+);/g, function(m, n) { return String.fromCharCode(Number(n)) }).replace(/&amp;/g, "&")
}

function xmlAttr(tag, name) {
  var m = new RegExp("\\s" + name + "=\"([^\"]*)\"").exec(tag)
  return m ? xmlText(m[1]) : ""
}

function recentFiles(xbel, entry, limit) {
  if (!xbel || !entry)
    return []
  var id = String(entry.id || "").replace(/\.desktop$/, "").toLowerCase()
  var name = String(entry.name || "").toLowerCase()
  var program = baseName(programOf(entry.command || []))
  var found = []
  var bookmark = /<bookmark\s[^>]*>[\s\S]*?<\/bookmark>/g
  var m
  while ((m = bookmark.exec(String(xbel))) !== null) {
    var open = /<bookmark\s[^>]*>/.exec(m[0])[0]
    var href = xmlAttr(open, "href")
    if (href.indexOf("file://") !== 0)
      continue
    var apps = m[0].match(/<bookmark:application\s[^>]*>/g) || []
    var when = ""
    for (var a = 0; a < apps.length; a++) {
      var appName = xmlAttr(apps[a], "name").toLowerCase()
      var exec = xmlAttr(apps[a], "exec").replace(/^'|'$/g, "").trim()
      var runs = baseName(exec.split(/\s+/)[0].replace(/^['"]|['"]$/g, ""))
      if ((appName && (appName === name || appName === id)) || (program && runs === program)) {
        var t = xmlAttr(apps[a], "modified") || xmlAttr(open, "modified")
        if (t > when)
          when = t
      }
    }
    if (!when)
      continue
    var path
    try {
      path = decodeURIComponent(href.slice("file://".length))
    } catch (e) {
      continue
    }
    found.push({ path: path, name: baseName(path) || path, when: when })
  }
  found.sort(function(x, y) { return x.when < y.when ? 1 : (x.when > y.when ? -1 : 0) })
  var out = []
  for (var i = 0; i < found.length && out.length < (limit || 6); i++) {
    if (out.some(function(o) { return o.path === found[i].path }))
      continue
    out.push({ path: found[i].path, name: found[i].name })
  }
  return out
}

// ---------- Start's search ----------

// Text as people type it: "Wi-Fi" is found as "wifi" too.
function searchWords(text) {
  return String(text || "").toLowerCase().replace(/([a-z0-9])-(?=[a-z0-9])/g, "$1").split(/[^\p{L}\p{N}+#.]+/u).filter(function(w) {
    return w !== ""
  })
}

function oneOf(words) {
  return words.length > 3 ? words.replace(/s$/, "") : words
}

// How well a name answers what was typed: 0 it is that, 1 it starts with those
// words, 2 with the start of them, 3 has them further on, 4 has them within
// its words; 9 not at all.
function nameTier(name, query) {
  var typed = searchWords(query), words = searchWords(name)
  if (typed.length === 0 || words.length === 0)
    return 9
  var q = typed.join(" "), n = words.join(" ")
  // ("update" is Updates.)
  if (n === q || oneOf(n) === oneOf(q))
    return 0
  if (n.indexOf(q + " ") === 0)
    return 1
  if (n.indexOf(q) === 0)
    return 2
  if (typed.every(function(t) { return words.some(function(w) { return w.indexOf(t) === 0 }) }))
    return 3
  return typed.every(function(t) { return n.indexOf(t) >= 0 }) ? 4 : 9
}

function anyWordStarts(text, query) {
  var words = searchWords(text)
  return searchWords(query).every(function(t) {
    return words.some(function(w) { return w.indexOf(t) === 0 })
  })
}

// A setting's: its title as above, then 5 for its keywords, 6 for the rest.
function settingTier(row, query) {
  var tier = nameTier(row.title, query)
  if (tier < 9)
    return tier
  if (anyWordStarts(String(row.title) + " " + String(row.keywords || ""), query))
    return 5
  var text = [row.title, row.description, row.keywords].join(" ").toLowerCase()
  return String(query || "").toLowerCase().split(/\s+/).every(function(w) { return text.indexOf(w) >= 0 }) ? 6 : 9
}

// The settings Start's search finds: rows of Settings' settings-index.json
// ({ page, setting, title, description, keywords, path }) that have every
// word typed in their title, description or keywords. The better the title
// answers it the higher (settingTier), then pages before the settings on
// them, then the index's own order; at most `max`.
function settingsMatches(index, query, max) {
  if (String(query || "").trim() === "" || !index || !index.length)
    return []
  var found = []
  for (var i = 0; i < index.length; i++) {
    var r = index[i]
    if (!r || !r.title)
      continue
    var tier = settingTier(r, String(query).trim())
    if (tier < 9)
      found.push({ row: r, tier: tier, at: i })
  }
  found.sort(function(a, b) {
    return a.tier - b.tier || (a.row.setting ? 1 : 0) - (b.row.setting ? 1 : 0) || a.at - b.at
  })
  return found.slice(0, max > 0 ? max : found.length).map(function(f) {
    return f.row
  })
}

// An app's, to weigh it against a setting: 0 its name is that, 1 its name
// starts with it, 2 has it, 3 it says that is what it is or does (its generic
// name, its keywords), 4 only its description has it, 5 it is Settings itself,
// whose keywords are what its pages are called.
function appTier(entry, query) {
  var name = nameTier(entry.name, query)
  if (name === 0)
    return 0
  if (name <= 2)
    return 1
  if (name <= 4)
    return 2
  if (String(entry.id || "").replace(/\.desktop$/, "") === "windows-like-settings")
    return 5
  var keywords = entry.keywords && typeof entry.keywords.join === "function" ? entry.keywords.join(" ") : ""
  return anyWordStarts(entry.genericName, query) || anyWordStarts(keywords, query) ? 3 : 4
}

// Settings that are only called after something else, a folder or a kind of
// app: "music" is for the player, not for which app plays it.
var NAMES_OF_OTHERS = ["apps/defaults", "personalization/start/folders"]

// Whether the first setting found is what was meant, rather than the first
// app: a page of Settings or a setting on one by its name, unless an app goes
// by that name too; by the start of it, only where no app is as good.
function settingComesFirst(apps, row, query) {
  if (!row || !apps || apps.length === 0 || String(query || "").trim().length < 2)
    return false
  var app = Math.min.apply(null, apps.map(function(a) { return appTier(a, query) }))
  var setting = settingTier(row, String(query).trim())
  if (app === 5)
    return setting <= 6
  if (setting > 2 || NAMES_OF_OTHERS.indexOf(String(row.page)) >= 0 && row.setting)
    return false
  return app >= (row.setting ? (setting === 0 ? 3 : 4) : setting === 0 ? 2 : 3)
}

// ---------- Start, the 2025 layout and the original's ----------

// Start's All apps by category, as Windows 11 groups them: each app under
// the first group its desktop entry's Categories put it in (freedesktop's
// names), else Other. Group ids, in the order they show when no app count
// decides it.
var START_GROUPS = [
  { id: "productivity", title: "Productivity", cats: ["Office", "WordProcessor", "Spreadsheet", "Presentation", "Calendar", "ContactManagement", "Email", "Finance", "ProjectManagement", "TextEditor", "Dictionary"] },
  { id: "social", title: "Social", cats: ["Chat", "InstantMessaging", "IRCClient", "VideoConference", "Telephony", "News", "Feed"] },
  { id: "creativity", title: "Creativity", cats: ["Graphics", "2DGraphics", "3DGraphics", "RasterGraphics", "VectorGraphics", "Photography", "Publishing", "AudioVideoEditing", "Music", "Recorder", "Sequencer"] },
  { id: "entertainment", title: "Entertainment", cats: ["AudioVideo", "Audio", "Video", "Player", "TV", "Viewer"] },
  { id: "games", title: "Games", cats: ["Game", "ActionGame", "AdventureGame", "ArcadeGame", "BoardGame", "BlocksGame", "CardGame", "Emulator", "KidsGame", "LogicGame", "RolePlaying", "Shooter", "Simulation", "SportsGame", "StrategyGame"] },
  { id: "development", title: "Development", cats: ["Development", "IDE", "Debugger", "RevisionControl", "WebDevelopment", "Building", "GUIDesigner", "Profiling", "Translation"] },
  { id: "internet", title: "Internet", cats: ["Network", "WebBrowser", "FileTransfer", "P2P", "RemoteAccess"] },
  { id: "education", title: "Education", cats: ["Education", "Science", "Math", "Astronomy", "Biology", "Chemistry", "Geography", "Languages"] },
  { id: "utilities", title: "Utilities & Tools", cats: ["Utility", "System", "Settings", "Accessories", "FileManager", "FileTools", "TerminalEmulator", "Monitor", "Security", "Archiving", "Compression", "Calculator", "Clock", "PackageManager", "HardwareSettings", "DesktopSettings"] }
]

function startCategory(categories) {
  var list = categories || []
  for (var g = 0; g < START_GROUPS.length; g++)
    for (var i = 0; i < list.length; i++)
      if (START_GROUPS[g].cats.indexOf(String(list[i])) >= 0)
        return START_GROUPS[g].id
  return "other"
}

// [{ id, title, apps }] with apps in the given order; the biggest groups
// first, as Windows fills the grid, Other last.
function groupByCategory(entries, categoriesOf) {
  var by = {}
  for (var i = 0; i < (entries || []).length; i++) {
    var id = startCategory(categoriesOf(entries[i]))
    if (!by[id])
      by[id] = []
    by[id].push(entries[i])
  }
  var out = []
  var order = START_GROUPS.map(function(g) { return g.id }).concat(["other"])
  for (var j = 0; j < order.length; j++) {
    if (!by[order[j]])
      continue
    var group = START_GROUPS.filter(function(g) { return g.id === order[j] })[0]
    out.push({ id: order[j], title: group ? group.title : "Other", apps: by[order[j]], at: j })
  }
  out.sort(function(a, b) {
    if ((a.id === "other") !== (b.id === "other"))
      return a.id === "other" ? 1 : -1
    return b.apps.length - a.apps.length || a.at - b.at
  })
  return out
}

// The files opened lately, from recently-used.xbel, newest first:
// [{ path, name, mime, modified }]. Only local files; folders are left out.
function recentDocuments(xbel, limit) {
  var found = []
  var seen = {}
  var bookmark = /<bookmark\s[^>]*>[\s\S]*?<\/bookmark>/g
  var m
  while ((m = bookmark.exec(String(xbel || ""))) !== null) {
    var open = /<bookmark\s[^>]*>/.exec(m[0])[0]
    var href = xmlAttr(open, "href")
    if (href.indexOf("file://") !== 0)
      continue
    var mimeTag = /<mime:mime-type\s[^>]*>/.exec(m[0])
    var mime = mimeTag ? xmlAttr(mimeTag[0], "type") : ""
    if (mime === "inode/directory")
      continue
    var path
    try {
      path = decodeURIComponent(href.slice("file://".length))
    } catch (e) {
      continue
    }
    if (seen[path])
      continue
    seen[path] = true
    var when = xmlAttr(open, "modified") || xmlAttr(open, "visited") || xmlAttr(open, "added")
    found.push({ path: path, name: path.slice(path.lastIndexOf("/") + 1), mime: mime, modified: when })
  }
  found.sort(function(a, b) {
    return a.modified < b.modified ? 1 : a.modified > b.modified ? -1 : 0
  })
  return found.slice(0, limit || 12)
}

// How long ago, as Start says it: "Just now", "14m ago", "3h ago",
// "Yesterday at 4:23 PM", then the date ("Apr 23"). `now` is a Date.
function timeAgo(iso, now) {
  var t = new Date(iso)
  if (isNaN(t.getTime()))
    return ""
  var n = now || new Date()
  var minutes = Math.floor((n.getTime() - t.getTime()) / 60000)
  if (minutes < 1)
    return "Just now"
  if (minutes < 60)
    return minutes + "m ago"
  var hours = Math.floor(minutes / 60)
  var startOfToday = new Date(n.getFullYear(), n.getMonth(), n.getDate()).getTime()
  if (t.getTime() >= startOfToday)
    return hours + "h ago"
  var h = t.getHours(), mm = t.getMinutes()
  var clock = ((h + 11) % 12 + 1) + ":" + (mm < 10 ? "0" : "") + mm + (h < 12 ? " AM" : " PM")
  if (t.getTime() >= startOfToday - 86400000)
    return "Yesterday at " + clock
  var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
  return months[t.getMonth()] + " " + t.getDate() + (t.getFullYear() !== n.getFullYear() ? ", " + t.getFullYear() : "")
}

// How many rows of pins and of recommendations each Start shows, for
// Windows' three layouts (More pins, Default, More recommendations). The
// original Start pages its pins, six across; the 2025 one scrolls, with
// eight across and "Show all" for the rest.
function startRows(style, pinnedLayout) {
  var original = style === "original"
  var rows = {
    morePins: original ? { pins: 4, recs: 1 } : { pins: 3, recs: 1 },
    moreRecommendations: original ? { pins: 2, recs: 4 } : { pins: 1, recs: 3 },
    "default": original ? { pins: 3, recs: 3 } : { pins: 2, recs: 2 }
  }[pinnedLayout] || (original ? { pins: 3, recs: 3 } : { pins: 2, recs: 2 })
  return { pins: rows.pins, recs: rows.recs, pinColumns: original ? 6 : 8, recColumns: original ? 2 : 3 }
}

// Counts of how often each app was opened, one more for `id`.
function countUse(usage, id) {
  var next = {}
  for (var k in (usage || {}))
    next[k] = usage[k]
  if (id)
    next[id] = (next[id] || 0) + 1
  return next
}

// The apps opened most, most first, at most `max`; idOf as in
// recommendations (gone or hidden apps left out).
function mostUsed(usage, idOf, max) {
  var ids = Object.keys(usage || {}).filter(function(id) {
    return !!idOf(id)
  })
  ids.sort(function(a, b) {
    return usage[b] - usage[a] || (a < b ? -1 : 1)
  })
  return ids.slice(0, max || 6).map(idOf)
}

if (typeof module !== "undefined")
  module.exports = {
    recentFiles: recentFiles,
    isMinimizedWorkspace: isMinimizedWorkspace,
    collapseTabs: collapseTabs,
    entryForProcess: entryForProcess,
    programOf: programOf,
    fileLocations: fileLocations,
    claimingEntryId: claimingEntryId,
    visibleWindow: visibleWindow,
    minimizedFrom: minimizedFrom,
    buildItems: buildItems,
    arrange: arrange,
    move: move,
    dropIndex: dropIndex,
    shiftFor: shiftFor,
    reorderPinned: reorderPinned,
    traySplit: traySplit,
    pinTrayAt: pinTrayAt,
    unpinTray: unpinTray,
    trayOwnedByOmarchy: trayOwnedByOmarchy,
    fitCount: fitCount,
    clickAction: clickAction,
    indicator: indicator,
    keepPointer: keepPointer,
    inFrontOfFullscreen: inFrontOfFullscreen,
    holdPointer: holdPointer,
    releasePointer: releasePointer,
    unreadIn: unreadIn,
    unreadOf: unreadOf,
    unreadByApp: unreadByApp,
    badgeText: badgeText,
    pushRecent: pushRecent,
    recentlyInstalled: recentlyInstalled,
    recommendations: recommendations,
    letterFor: letterFor,
    withLetterHeaders: withLetterHeaders,
    settingsMatches: settingsMatches,
    settingComesFirst: settingComesFirst,
    appTier: appTier,
    startCategory: startCategory,
    groupByCategory: groupByCategory,
    recentDocuments: recentDocuments,
    timeAgo: timeAgo,
    startRows: startRows,
    countUse: countUse,
    mostUsed: mostUsed
  }
