pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "TaskbarModel.js" as Model
import "Reach.js" as Reach
import "Attention.js" as Attention
import "Glyphs.js" as Glyphs

// The taskbar, as two widgets in Omarchy's bar (bar.layout entries with
// "part": "start" or "apps"; `omarchy-windows-like apply` places them):
//   start - the Omarchy mark; opens the start menu. Tapping Super (or
//           Super + Alt + Space for All apps) opens the one on the focused
//           monitor.
//   desktops - right of Start: the number of the workspace shown, which
//           opens the workspaces to switch to, rename or add one
//           (Workspaces.qml).
//   tray  - Windows' notification area, first on the right: ^ for the
//           background apps' icons not on the taskbar, and those that are
//           beside it; drag icons between the two (SystemTray.qml).
//   quick - left of the clock: the network, volume and battery as one button,
//           with the rest of Omarchy's widgets in its flyout
//           (QuickSettings.qml).
//   weather - Windows 11's weather at the left: the sky's icon, the
//           temperature and the conditions in words (Weather.qml); click
//           for Omarchy's forecast.
//   apps  - pinned and running apps, one button per app, with Windows 11's
//           running/active lines underneath. Click to launch, bring forward,
//           minimize, or step through an app's windows; right-click for
//           pin, new window and close.
//
// The bar holds each as a Taskbar.qml, which only has the place on the bar.
// What is here is kept (Parts.js) while Omarchy's bar is shown, and is put in
// its place again with the taskbar, rather than made anew at every step
// between a Windows workspace and one of Omarchy's.
Item {
  id: root
  property string moduleName: "io.github.neilgraham.windows-like"

  property string part: "apps"

  // The Taskbar.qml it is in, null while it is kept.
  property var widget: null
  readonly property bool docked: widget !== null

  // What the bar hands its widget (BarWidget).
  property QtObject bar: null
  property var settings: ({})
  property bool underFullscreen: false
  readonly property bool vertical: bar ? bar.vertical : false
  // The bar's height, once it has settled: the taskbar's comes a moment after
  // the taskbar (shell.toml, after shell.json), and going by Omarchy's until
  // then would draw every icon twice over.
  property int barSize: 0
  readonly property int offeredSize: widget ? widget.barSize : 0
  onOfferedSizeChanged: root.followSize()
  function followSize() {
    if (root.offeredSize <= 0 || root.offeredSize === root.barSize)
      sizeSettles.stop()
    else if (root.barSize <= 0)
      root.barSize = root.offeredSize
    else
      sizeSettles.restart()
  }
  Timer {
    id: sizeSettles
    interval: 250
    onTriggered: if (root.offeredSize > 0) root.barSize = root.offeredSize
  }

  // Into its place on the bar.
  function dock(widget) {
    root.parent = widget
    root.widget = widget
    root.widgetHost = root.findWidgetHost()
    root.followSize()
    Qt.callLater(root.takeBarContent)
    monitorReport.restart()
  }

  // Off the bar, with nothing of it left open or lying over the bar.
  function undock(shelf) {
    root.menuOpen = false
    root.quickOpen = false
    root.barMenuOpen = false
    root.overflowOpen = false
    root.contextOpen = false
    root.closePreview()
    if (quickLoader.item)
      quickLoader.item.release([])
    root.widgetHost = null
    root.widget = null
    root.barContent = null
    root.parent = shelf
  }

  readonly property string pluginDir: Quickshell.env("HOME") + "/.config/omarchy/plugins/io.github.neilgraham.windows-like"
  // Kept too: a bar takes back what it handed its widgets as they go, and
  // Start would lose its apps and list them all again.
  readonly property var offeredLibrary: bar && bar.shell ? bar.shell.appLibrary : null
  onOfferedLibraryChanged: if (root.offeredLibrary) root.appLibrary = root.offeredLibrary
  property var appLibrary: null
  readonly property bool classic: cfg.get("taskbar.style", "windows11") === "classic"
  readonly property int slot: Math.round(barSize * 0.9)
  readonly property int iconSize: Math.round(barSize * 0.56)
  // An app button's second tile, for more than one window: how far it shows
  // past the first, and the see-through gap between them.
  readonly property int stackOffset: Math.max(4, Math.round(slot * 0.13))
  readonly property int stackGap: Math.max(1, Math.round(slot * 0.05))

  Settings {
    id: cfg
  }

  implicitWidth: part === "start" || part === "desktops" ? slot : (part === "weather" ? (weatherLoader.item ? weatherLoader.item.implicitWidth : 0) : (part === "tray" ? (trayLoader.item ? trayLoader.item.implicitWidth : 0) : (part === "quick" ? (quickLoader.item ? quickLoader.item.implicitWidth : 0) : appsRow.implicitWidth)))
  implicitHeight: barSize

  // The bar window's content, for what covers the whole bar. Taken up only
  // once Qt is done putting the bar in its window: an item that joins the
  // content while Qt goes through it is counted in twice and out once, so it
  // keeps the window after that is deleted (its display went), and crashes the
  // shell when it goes itself. Kept when the window goes, for the same reason.
  readonly property Item windowContent: root.QsWindow.contentItem
  property Item barContent: null
  function takeBarContent() {
    if (root.docked && root.windowContent)
      root.barContent = root.windowContent
  }
  onWindowContentChanged: Qt.callLater(root.takeBarContent)

  // ---------- Which monitor, which workspace ----------

  // Found in the list, not with Hyprland.monitorFor(), which is asked once: the
  // bar of a display that comes back is there before Hyprland lists the display.
  readonly property var hyprMonitor: {
    var screen = QsWindow.window ? QsWindow.window.screen : null
    var monitors = Hyprland.monitors.values
    for (var i = 0; screen && i < monitors.length; i++)
      if (monitors[i].name === screen.name)
        return monitors[i]
    return null
  }
  // Quickshell's own idea of both, at once as they change; Hyprland's when
  // that is missing or was found wrong (below).
  readonly property int knownWorkspace: hyprMonitor && hyprMonitor.activeWorkspace ? hyprMonitor.activeWorkspace.id : -1
  readonly property bool knownFocused: !!hyprMonitor && !!Hyprland.focusedMonitor && Hyprland.focusedMonitor.name === hyprMonitor.name
  readonly property int workspaceId: knownWorkspace < 0 || reported.workspaceDiffers ? reported.workspace : knownWorkspace
  readonly property bool onFocusedMonitor: !!hyprMonitor && (!Hyprland.focusedMonitor || reported.focusDiffers ? reported.focused : knownFocused)

  // Which workspace this display shows, and whether it is focused, as
  // Hyprland itself says (hyprctl monitors). Quickshell can know a display yet
  // not what it shows: a virtual one a remote session made (RETRO-1, with no
  // make or model) came with no active workspace and no focus, and with
  // nothing to show, the taskbar showed no windows at all. Or it has the
  // wrong one: as a display drops off and comes back, Omarchy renumbers its
  // workspaces, and Quickshell, reading a list of windows from before that,
  // makes up a workspace (id -1) with the name of the one shown, and takes
  // that for it from then on. So Hyprland is asked whenever workspaces,
  // displays or focus change, and is believed where the two differ.
  QtObject {
    id: reported
    property int workspace: -1
    property bool focused: false
    property bool workspaceDiffers: false
    property bool focusDiffers: false
  }
  onHyprMonitorChanged: if (hyprMonitor) monitorReport.restart()
  Timer {
    id: monitorReport
    interval: 50
    onTriggered: {
      // One being read may be from before the last change: ask again after it.
      if (monitorReader.running)
        monitorReport.restart()
      else if (root.hyprMonitor)
        monitorReader.running = true
    }
  }
  // In every part of the taskbar (Start, the desktops, the apps).
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? event.name : ""
      if (name === "workspacev2" || name === "changeworkspaceid" || name === "focusedmonv2" || name === "createworkspacev2" || name === "destroyworkspacev2"
          || name === "moveworkspacev2" || name === "monitoraddedv2" || name === "monitorremovedv2")
        monitorReport.restart()
    }
  }
  Process {
    id: monitorReader
    command: ["hyprctl", "monitors", "-j"]
    stdout: StdioCollector {
      onStreamFinished: {
        var list = []
        try {
          list = JSON.parse(String(text))
        } catch (e) {
          return
        }
        for (var i = 0; i < list.length; i++) {
          if (!root.hyprMonitor || list[i].name !== root.hyprMonitor.name)
            continue
          reported.workspace = list[i].activeWorkspace && list[i].activeWorkspace.id !== undefined ? Number(list[i].activeWorkspace.id) : -1
          reported.focused = list[i].focused === true
          reported.workspaceDiffers = reported.workspace >= 0 && reported.workspace !== root.knownWorkspace
          reported.focusDiffers = reported.focused !== root.knownFocused
        }
      }
    }
  }

  // ---------- Apps and windows ----------

  readonly property var terminalEntries: {
    var values = DesktopEntries.applications.values
    var out = []
    for (var i = 0; i < values.length; i++) {
      var e = values[i]
      if (e.runInTerminal || String(e.execString || "").indexOf("--app-id=") >= 0)
        out.push({ id: e.id, execString: e.execString, command: e.command, runInTerminal: e.runInTerminal })
    }
    return out
  }

  function entryForAppId(appId) {
    if (!appId)
      return null
    var entry = DesktopEntries.heuristicLookup(appId)
    if (entry)
      return entry
    var id = Model.claimingEntryId(appId, root.terminalEntries)
    return id ? DesktopEntries.byId(id) : null
  }

  // ---------- Apps for windows that don't name theirs ----------

  // What each desktop entry runs, for matching processes to it.
  readonly property var entryCommands: {
    var values = DesktopEntries.applications.values
    var out = []
    for (var i = 0; i < values.length; i++)
      out.push({ id: values[i].id, name: values[i].name, command: values[i].command || [], workingDirectory: values[i].workingDirectory || "" })
    return out
  }

  // pid -> { exe, cwd, args }, read from /proc once per process.
  property var processInfo: ({})
  property var processWanted: []

  function entryForWindow(appId, pid, title) {
    var entry = appId ? root.entryForAppId(appId) : null
    if (entry || !(pid > 0))
      return entry
    var info = root.processInfo[pid]
    if (info === undefined) {
      Qt.callLater(root.wantProcess, pid)
      return null
    }
    var id = Model.entryForProcess(info, root.entryCommands, title, Quickshell.env("HOME"))
    return id ? DesktopEntries.byId(id) : null
  }

  function wantProcess(pid) {
    if (root.processInfo[pid] !== undefined || root.processWanted.indexOf(pid) >= 0)
      return
    root.processWanted = root.processWanted.concat([pid])
    processTimer.restart()
  }

  Timer {
    id: processTimer
    interval: 50
    onTriggered: {
      if (processReader.running || root.processWanted.length === 0)
        return
      processReader.pids = root.processWanted.map(String)
      root.processWanted = []
      processReader.running = true
    }
  }

  Process {
    id: processReader
    property var pids: []
    // pid, executable, working folder and the AppImage it runs from (its
    // APPIMAGE), then the arguments split by \x1f.
    command: ["sh", "-c", "for p in \"$@\"; do printf '%s\\t%s\\t%s\\t%s\\t' \"$p\" \"$(readlink /proc/$p/exe 2>/dev/null)\" \"$(readlink /proc/$p/cwd 2>/dev/null)\" \"$(tr '\\0' '\\n' < /proc/$p/environ 2>/dev/null | sed -n 's/^APPIMAGE=//p' | head -n 1)\"; tr '\\0' '\\037' < /proc/$p/cmdline 2>/dev/null; echo; done", "sh"].concat(pids)
    stdout: StdioCollector {
      onStreamFinished: {
        var next = Object.assign({}, root.processInfo)
        var lines = String(text).split("\n")
        for (var i = 0; i < lines.length; i++) {
          var f = lines[i].split("\t")
          if (f.length < 5 || !(Number(f[0]) > 0))
            continue
          next[Number(f[0])] = { exe: f[1], cwd: f[2], appimage: f[3], args: f.slice(4).join("\t").split("\x1f").filter(function(a) { return a !== "" }) }
        }
        // A process that has gone, or can't be read, is not asked about again.
        for (var j = 0; j < processReader.pids.length; j++)
          if (next[Number(processReader.pids[j])] === undefined)
            next[Number(processReader.pids[j])] = {}
        root.processInfo = next
        if (root.processWanted.length > 0)
          processTimer.restart()
      }
    }
  }

  function iconFor(entry, appId) {
    var name = entry && entry.icon ? entry.icon : String(appId || "") || "application-x-executable"
    if (name === "windows-like-settings")
      return root.settingsIcon
    if (name === "windows-like-task-manager")
      return root.taskManagerIcon
    if (name === "windows-like-file-explorer")
      return root.fileExplorerIcon
    if (name === "windows-like-this-pc")
      return root.thisPcIcon
    if (root.appLibrary)
      return root.appLibrary.iconSource(name)
    return Quickshell.iconPath(name, "application-x-executable")
  }

  // Looked up again when the desktop entries change (byId() is no binding
  // dependency), so an app installed after the shell started shows its pin.
  readonly property var pinned: {
    var revision = DesktopEntries.applications.values
    return (cfg.get("taskbar.pinned", []) || []).filter(function(id) {
      return !!DesktopEntries.byId(id)
    })
  }

  // The workspace each display shows.
  readonly property var shownWorkspaces: {
    var out = [root.workspaceId]
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++)
      if (monitors[i].activeWorkspace)
        out.push(monitors[i].activeWorkspace.id)
    return out
  }

  // Every window, wherever it is (one entry per tabbed window); the buttons
  // show those of this workspace, minimized from it and stranded.
  readonly property var allWindows: {
    if (root.part !== "apps")
      return []
    var revision = DesktopEntries.applications.values.length
    var windows = []
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      var t = toplevels[i].wayland
      if (!t || t.parent)
        continue
      // A window whose app id names no app (some X11 apps set no class) is
      // matched to its app by the process behind it; failing that it still
      // gets a button, as every window does on Windows: its own, with its
      // title and a generic icon.
      // Where it is: from what Hyprland said last (asked again after every
      // move, below), else Quickshell's own idea. That can go stale: a window
      // moved to a workspace made at that moment (a display gone, its windows
      // gathered onto another) can be left with no workspace, or the old
      // one, and would drop off every taskbar.
      var ipc = toplevels[i].lastIpcObject || {}
      var ws = toplevels[i].workspace
      var placed = root.placeOf(ipc, ws)
      var screen = placed.monitor
      var entry = root.entryForWindow(t.appId, ipc.pid, t.title)
      windows.push({
        // Its tabs (a Hyprland group), and which was focused last, for
        // showing a tabbed window once.
        group: ipc.grouped || [],
        focusHistoryID: ipc.focusHistoryID,
        pid: Number(ipc.pid) || 0,
        size: ipc.size || null,
        key: entry ? entry.id : (t.appId || "window:" + toplevels[i].address),
        appId: t.appId,
        address: toplevels[i].address,
        workspaceId: placed.id,
        minimized: placed.name !== "" && Model.isMinimizedWorkspace(placed.name),
        minimizedFrom: Model.minimizedFrom(ipc.tags, root.shownWorkspaces),
        activated: t.activated,
        title: t.title,
        toplevel: t,
        // On a virtual display (not this screen's) that no screen shows.
        stranded: root.isStrandedOn(screen)
      })
    }
    return Model.collapseTabs(windows)
  }

  // A window's workspace (id and name) and monitor, from Hyprland's own
  // report when there is one, else from Quickshell's workspace object.
  function placeOf(ipc, ws) {
    var reported = ipc && ipc.workspace && ipc.workspace.id !== undefined ? ipc.workspace : null
    if (!reported)
      return { id: ws ? ws.id : -1, name: ws ? String(ws.name || "") : "", monitor: ws ? ws.monitor : null }
    var monitor = null
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++)
      if (monitors[i].id === ipc.monitor)
        monitor = monitors[i]
    if (!monitor && ws && ws.id === reported.id)
      monitor = ws.monitor
    return { id: Number(reported.id), name: String(reported.name || ""), monitor: monitor }
  }

  // ---------- Apps that want attention (taskbar.badges) ----------

  // What arrived for each app since it was last focused: its button gets
  // Windows 11's red tile and the number, until it is clicked or focused.
  readonly property bool badges: cfg.get("taskbar.badges", true)
  property var pending: ({})
  readonly property var items: Model.buildItems(root.pinned, root.allWindows, root.workspaceId, root.badges ? root.pending : null)
  // Red in every theme, with white on it, as on Windows.
  readonly property color badgeColor: "#e81123"
  // The tile: Windows' alert red leans to pink, here a raspberry rose, so
  // it reads as wanting attention and the red badge still stands out on it.
  readonly property color attentionColor: "#c2306a"
  function attentionFill(pressed, hovered) {
    return Commons.Util.alpha(root.attentionColor, pressed ? 0.42 : hovered ? 0.68 : 0.55)
  }

  onAllWindowsChanged: root.updateAttention()
  function updateAttention() {
    if (root.part !== "apps")
      return
    var active = ""
    for (var i = 0; i < root.allWindows.length; i++)
      if (root.allWindows[i].activated && !root.allWindows[i].minimized)
        active = root.allWindows[i].key
    Attention.update(Attention.shared, Model.unreadByApp(root.allWindows), active, Date.now())
    root.showAttention()
  }
  // Set only when it differs: the buttons are rebuilt with it.
  function showAttention() {
    var next = Attention.pending(Attention.shared)
    if (JSON.stringify(next) !== JSON.stringify(root.pending))
      root.pending = next
  }
  function clearAttention(key) {
    Attention.clear(Attention.shared, key, Date.now())
    root.showAttention()
  }

  // Omarchy keeps its notifications from plugins, but writes them down: those
  // on screen, and those closed or silenced. Only who sent them is used.
  function readNotices(text) {
    var rows = []
    try {
      rows = JSON.parse(text)
    } catch (e) {
      // Empty until the first notification.
    }
    if (!Array.isArray(rows))
      return
    Attention.addNotices(Attention.shared, rows, function(row) {
      return Attention.ownerOf(row, root.allWindows, root.pinned, function(name) {
        var entry = root.entryForAppId(name)
        return entry ? entry.id : ""
      })
    })
    root.updateAttention()
  }
  readonly property string noticesDir: part === "apps" ? Quickshell.env("HOME") + "/.local/state/omarchy/notifications" : ""
  FileView {
    path: root.noticesDir ? root.noticesDir + "/live.json" : ""
    watchChanges: true
    printErrors: false
    onLoaded: root.readNotices(text())
    onFileChanged: reload()
  }
  FileView {
    path: root.noticesDir ? root.noticesDir + "/history.json" : ""
    watchChanges: true
    printErrors: false
    onLoaded: root.readNotices(text())
    onFileChanged: reload()
  }

  // ---------- Apps' progress (taskbar.progress) ----------

  // Downloads, copies: how far they are, filling the app's button.
  TaskbarProgress {
    id: progressFeed
    on: root.part === "apps" && cfg.get("taskbar.progress", true)
    keyOf: function(app) {
      var entry = root.entryForAppId(app)
      return entry ? entry.id : app
    }
  }

  // The number on a button's corner.
  component CountBadge: Rectangle {
    id: countBadge
    property int count: 0
    property int slot: 0
    visible: count > 0
    height: Math.max(12, Math.round(slot * 0.38))
    width: Math.max(height, countLabel.implicitWidth + Math.round(height * 0.5))
    radius: height / 2
    Text {
      id: countLabel
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: Model.badgeText(countBadge.count)
      color: "white"
      font.family: Style.font.family
      font.pixelSize: Math.round(countBadge.height * 0.68)
      font.bold: true
    }
  }

  // A virtual display other than this taskbar's own screen. A screen's make,
  // model and serial come with Hyprland's monitor list: until that is read,
  // only the name says (HEADLESS-n).
  function isStrandedOn(screen) {
    if (!screen || !root.hyprMonitor || screen.name === root.hyprMonitor.name)
      return false
    var ipc = screen.lastIpcObject || {}
    return ipc.make === undefined ? /^HEADLESS-/.test(String(screen.name)) : Reach.isVirtual(ipc)
  }

  // Hyprland reports a window's tabs and focus order only when asked, so ask
  // again when they change: a tab opened, moved in or out, or picked.
  Connections {
    target: root.part === "apps" ? Hyprland : null
    function onRawEvent(event) {
      var name = event ? event.name : ""
      if (name === "openwindow" || name === "closewindow" || name === "activewindowv2" || name === "moveintogroup"
          || name === "moveoutofgroup" || name === "togglegroup" || name === "movewindowv2"
          // Workspaces made, gone or moved to another display take windows with them.
          // One given another number changes that of the windows on it.
          || name === "createworkspacev2" || name === "destroyworkspacev2" || name === "moveworkspacev2" || name === "changeworkspaceid")
        toplevelRefresh.restart()
      // A display came or went: read the screens again (their make and model
      // tell a virtual display), and the windows that were on it.
      if (name === "monitoraddedv2" || name === "monitorremovedv2") {
        Hyprland.refreshMonitors()
        toplevelRefresh.restart()
      }
    }
  }
  Timer {
    id: toplevelRefresh
    interval: 60
    onTriggered: Hyprland.refreshToplevels()
  }

  // ---------- Order (drag a button to move it) ----------

  // The order buttons were dragged into. Pins also save theirs
  // (taskbar.pinned); running apps that aren't pinned keep theirs until the
  // shell restarts, as on Windows.
  property var order: []
  readonly property var arranged: Model.arrange(root.items, root.order)
  // What the buttons show: held still while a button is dragged, so a window
  // changing its title doesn't rebuild the row under the pointer.
  property var shownItems: []
  onArrangedChanged: if (root.dragFrom < 0) root.shownItems = root.arranged

  property int dragFrom: -1
  property int dragTo: -1
  property real dragDx: 0
  property real dragRoom: 0

  function beginDrag(index) {
    var held = appsRepeater.itemAt(index)
    if (!held)
      return
    root.dragRoom = held.width + appsRow.spacing
    root.dragDx = 0
    root.dragTo = index
    root.dragFrom = index
  }

  function moveDrag(dx) {
    var centers = []
    for (var i = 0; i < appsRepeater.count; i++) {
      var b = appsRepeater.itemAt(i)
      centers.push(b ? b.x + b.width / 2 : 0)
    }
    root.dragDx = dx
    root.dragTo = Model.dropIndex(centers, root.dragFrom, centers[root.dragFrom] + dx)
  }

  function endDrag(commit) {
    var from = root.dragFrom
    var to = root.dragTo
    var keys = root.shownItems.map(function(item) {
      return item.key
    })
    root.dragFrom = -1
    root.dragTo = -1
    root.dragDx = 0
    if (commit && from >= 0 && to >= 0 && to !== from) {
      var next = Model.move(keys, from, to)
      var saved = cfg.get("taskbar.pinned", []) || []
      var pins = Model.reorderPinned(saved, next)
      if (JSON.stringify(pins) !== JSON.stringify(saved))
        cfg.set("taskbar.pinned", pins)
      root.order = next
    }
    root.shownItems = root.arranged
  }

  // ---------- Room on the bar ----------

  // The bar's holder for this widget and the slot showing it; the bar hands
  // widgets no API for either, so they're found by their properties.
  property Item widgetHost: null
  readonly property Item barSlot: widgetHost && widgetHost.owner ? widgetHost.owner : null

  function findWidgetHost() {
    for (var p = root.parent; p; p = p.parent)
      if ("owner" in p && "activeItem" in p && "pool" in p)
        return p
    return null
  }

  // Omarchy's bar lays a pointer area over each widget that takes its left
  // presses (to drag the widget along the bar) and passes on only clicks.
  // The app buttons need the press to be dragged themselves, so the apps
  // widget's room in its slot is raised above that area.
  readonly property Item raisedRoom: (part === "apps" || part === "tray") && barSlot && barSlot.widgetRoom ? barSlot.widgetRoom : null
  property Item lastRaised: null
  onRaisedRoomChanged: {
    if (root.lastRaised)
      root.lastRaised.z = 0
    if (root.raisedRoom)
      root.raisedRoom.z = 1
    root.lastRaised = root.raisedRoom
  }

  Component.onCompleted: {
    root.writeLauncherIcons()
    root.shownItems = root.arranged
    if (root.part === "apps")
      Hyprland.refreshMonitors()
    monitorReport.restart()
  }
  Component.onDestruction: if (root.lastRaised) root.lastRaised.z = 0

  // A section of the bar ("left", "right") the slot's bar surface holds.
  function barList(region) {
    for (var p = root.barSlot; p; p = p.parent) {
      var kids = p.children
      for (var i = 0; i < kids.length; i++)
        if (kids[i] && kids[i].region === region && "keys" in kids[i])
          return kids[i]
    }
    return null
  }
  readonly property Item leftList: barSlot ? barList("left") : null
  readonly property Item rightList: barSlot ? barList("right") : null

  // How wide the buttons may grow before they reach the bar's right section:
  // in the middle, the center stays centered, so the nearer side limits it;
  // on the left (classic), the right section does.
  readonly property real appsRoom: {
    if (part !== "apps" || vertical || !barSlot || !rightList || !rightList.parent)
      return Infinity
    var surface = rightList.parent
    var gap = Style.space(12)
    if (barSlot.region === "center") {
      var leftEnd = leftList ? leftList.x + leftList.width : 0
      var half = Math.min(surface.width / 2 - leftEnd, rightList.x - surface.width / 2) - gap
      // The rest of the center (Start) shares it.
      var row = barSlot.parent
      var others = 0
      var kids = row ? row.children : []
      for (var i = 0; i < kids.length; i++)
        if (kids[i] !== barSlot && kids[i].visible && "widgetKey" in kids[i] && kids[i].implicitWidth > 0)
          others += kids[i].implicitWidth + (row.spacing || 0)
      return Math.max(0, 2 * half - others)
    }
    if (barSlot.region === "left") {
      // Read so the binding re-runs as the slot moves; mapToItem() isn't.
      var moved = barSlot.x + leftList.x
      return Math.max(0, rightList.x - gap - barSlot.mapToItem(surface, 0, 0).x)
    }
    return Infinity
  }

  FontMetrics {
    id: labelMetrics
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }

  function labelFor(item) {
    if (item.windows.length > 0)
      return String(item.windows[0].title || "")
    var entry = DesktopEntries.byId(item.key)
    return entry ? entry.name : item.key
  }

  readonly property bool labeled: cfg.get("taskbar.showLabels", false)

  function buttonWidth(item) {
    if (!root.labeled)
      return root.slot
    return Math.min(root.slot * 5, Math.ceil(root.slot * 1.4 + labelMetrics.advanceWidth(root.labelFor(item))))
  }

  // The buttons that fit; the rest wait behind an overflow button, as on
  // Windows 11.
  readonly property int fitted: Model.fitCount(root.shownItems.map(root.buttonWidth), appsRow.spacing, root.appsRoom, root.slot)
  readonly property var rowItems: root.shownItems.slice(0, root.fitted)
  readonly property var overflowItems: root.shownItems.slice(root.fitted)
  property bool overflowOpen: false
  onOverflowItemsChanged: if (root.overflowItems.length === 0) root.overflowOpen = false

  // Whatever is done to a window, the pointer stays where it was (keepPointer).
  function run(lua) {
    Quickshell.execDetached(["hyprctl", "eval", Model.keepPointer(lua)])
  }

  function addressOf(window) {
    var a = String(window.address || "")
    return a.indexOf("0x") === 0 ? a : "0x" + a
  }

  // Like Omarchy's dock: a minimized window comes back to this workspace
  // without animating in, then is focused and raised.
  // A tabbed window comes forward on the tab in front, whichever tab the
  // taskbar knew of: focusing another tab would switch to it.
  function bringForward(window) {
    var steps = ["local w = hl.get_window('address:" + root.addressOf(window) + "')",
                 "if not w then return end",
                 "if w.group and w.group.current then w = w.group.current end"]
    // After the window has the keyboard: Start closing first would hand it to
    // the fullscreen window it was opened over, for a moment.
    closeStartSoon.restart()
    if (window.minimized && root.workspaceId >= 1)
      steps.push("hl.dispatch(hl.dsp.window.move({ workspace = '" + root.workspaceId + "', window = w }))")
    steps.push("hl.dispatch(hl.dsp.focus({ window = w }))")
    steps.push("hl.dispatch(hl.dsp.window.alter_zorder({ mode = 'top', window = w }))")
    // A fullscreen window comes back over the windows brought forward over it
    // (hypr/windows-like.lua).
    steps.push("if __windows_like_fullscreen_front then __windows_like_fullscreen_front(w) end")
    root.run(steps.join("; "))
  }

  // Closes Start (or another panel of the bar) from the apps' buttons: the bar
  // has one open at a time, so asking for that place closes what has it.
  Timer {
    id: closeStartSoon
    interval: 50
    onTriggered: root.closeStart()
  }
  function closeStart() {
    if (root.part !== "apps" || !root.otherPopout)
      return
    root.bar.requestPopout(root.widget)
    root.bar.releasePopout(root.widget)
  }

  // Closing a window closes all its tabs, as closing a window does on Windows.
  // The previews let go of a window before it is asked to close: a picture
  // asked for as Hyprland closes it ends the shell's connection ("invalid
  // object"), and with it the whole taskbar, which then starts again.
  function closeWindow(window) {
    var members = window.members && window.members.length ? window.members : [window]
    var leaving = members.map(function(m) { return m.toplevel }).filter(function(t) { return !!t })
    root.closing = root.closing.concat(leaving)
    closingTimer.restart()
    if (root.previewOpen && root.shownWindows.every(root.isClosing))
      root.closePreview()
    // Once the previews have let go.
    Qt.callLater(function() {
      for (var i = 0; i < leaving.length; i++)
        if (leaving[i])
          leaving[i].close()
    })
  }

  // Windows asked to close. One that is still there after a while (it asks
  // whether to save) gets its preview back.
  property var closing: []
  function isClosing(window) {
    return !!window && !!window.toplevel && root.closing.indexOf(window.toplevel) >= 0
  }
  Timer {
    id: closingTimer
    interval: 3000
    onTriggered: root.closing = []
  }

  function launch(id) {
    root.closeStart()
    var entry = DesktopEntries.byId(id)
    if (root.appLibrary && entry)
      root.appLibrary.launch(entry.id, entry.name)
    else
      Quickshell.execDetached(["uwsm-app", "--", "gtk-launch", String(id)])
  }

  function activate(item) {
    var decision = Model.clickAction(item, root.workspaceId)
    root.clearAttention(item.key)
    // From Start, the button of the window it was opened over goes back to it.
    if (decision.action === "minimize" && root.otherPopout)
      decision.action = "focus"
    if (decision.action === "launch")
      root.launch(item.key)
    else if (decision.action === "minimize")
      // Omarchy's own minimize focuses the workspace after, which would carry
      // the pointer to the window left in front: held still around it.
      // Not Omarchy's own minimize: it does nothing while its dock is off, as
      // it is under the taskbar (bin/omarchy-windows-like minimize).
      Quickshell.execDetached(["sh", "-c", 'hyprctl eval "$1" >/dev/null; timeout 5 "$4" minimize "$3"; hyprctl eval "$2" >/dev/null',
                               "sh", Model.holdPointer(), Model.releasePointer(), root.addressOf(item.windows[decision.index]), root.pluginDir + "/bin/omarchy-windows-like"])
    else if (decision.action === "bring")
      root.moveToThisScreen([item.windows[decision.index]])
    else
      root.bringForward(item.windows[decision.index])
  }

  function closeAll(item) {
    for (var i = 0; i < item.windows.length; i++)
      root.closeWindow(item.windows[i])
  }

  function togglePin(listName, id) {
    var list = (cfg.get(listName, []) || []).slice()
    var at = list.indexOf(id)
    if (at >= 0)
      list.splice(at, 1)
    else
      list.push(id)
    cfg.set(listName, list)
  }

  // ---------- Recently used apps (for the start menu) ----------

  // One widget keeps the list: the apps part on the first screen.
  readonly property bool keepsRecents: part === "apps" && QsWindow.window && QsWindow.window.screen === Quickshell.screens[0]
  property var recents: []

  FileView {
    id: recentFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy-windows-like/recent.json"
    watchChanges: true
    printErrors: false
    atomicWrites: true
    onLoaded: {
      try {
        root.recents = JSON.parse(text()) || []
      } catch (e) {
        root.recents = []
      }
    }
    onFileChanged: reload()
  }

  property var appUsage: ({})
  FileView {
    id: usageFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy-windows-like/app-usage.json"
    printErrors: false
    atomicWrites: true
    onLoaded: {
      try {
        root.appUsage = JSON.parse(text()) || {}
      } catch (e) {
        root.appUsage = {}
      }
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event)
        return
      if (event.name === "openwindow" && root.keepsRecents) {
        var fields = String(event.data).split(",")
        var entry = fields.length >= 3 ? root.entryForAppId(fields[2]) : null
        if (entry && !entry.noDisplay) {
          root.recents = Model.pushRecent(root.recents, entry.id, 12)
          recentFile.setText(JSON.stringify(root.recents) + "\n")
          // And how often, for Start's Most used.
          root.appUsage = Model.countUse(root.appUsage, entry.id)
          usageFile.setText(JSON.stringify(root.appUsage) + "\n")
        }
      } else if (event.name === "custom" && root.docked && root.part === "start" && root.onFocusedMonitor) {
        if (event.data === "windows-like-start")
          root.toggleMenu("")
        else if (event.data === "windows-like-start-apps")
          root.toggleMenu("all")
        else if (event.data === "windows-like-quick")
          root.toggleQuick()
      } else if (event.name === "custom" && root.docked && root.part === "apps" && root.hyprMonitor && event.data === "windows-like-bar-menu:" + root.hyprMonitor.name) {
        // Taskbar options, from Start's quick menu.
        root.closePreview()
        barMenuAnchor.x = 0
        root.barMenuOpen = true
      }
    }
  }

  // ---------- Start ----------

  property bool menuOpen: false
  property string menuView: ""

  function toggleMenu(view) {
    if (root.menuOpen && (view === "" || view === root.menuView)) {
      root.menuOpen = false
      return
    }
    root.menuView = view
    root.menuOpen = true
  }

  // ---------- Start's right-click menu (Super + X) ----------

  property bool quickOpen: false
  function toggleQuick() {
    root.menuOpen = false
    root.quickOpen = !root.quickOpen
  }
  // What it leaves to the taskbar (QuickMenu.js).
  function quickChosen(id) {
    if (id === "search")
      root.toggleMenu("")
    else if (id === "desktop")
      Quickshell.execDetached(["hyprctl", "eval", "if __windows_like_show_desktop then __windows_like_show_desktop() end"])
    else if (id === "taskbar" && root.hyprMonitor)
      Quickshell.execDetached(["hyprctl", "eval", "hl.dispatch(hl.dsp.event('windows-like-bar-menu:" + root.hyprMonitor.name + "'))"])
  }
  QtObject {
    id: quickOwner
    function close() {
      root.quickOpen = false
    }
  }
  Loader {
    active: root.part === "start" && (root.quickOpen || item !== null)
    sourceComponent: QuickMenu {
      anchorItem: startButton
      bar: root.bar
      owner: quickOwner
      open: root.quickOpen
      host: root
    }
  }

  // The popup's owner: it closes through here. The weather part's popup
  // (Omarchy's weather panel) has this widget as its owner too, as the bar
  // knows panels by the widget in their slot: a click outside it closes it
  // through here.
  function close() {
    if (root.part === "weather") {
      if (weatherLoader.item)
        weatherLoader.item.closePanel()
      return
    }
    root.menuOpen = false
  }

  // What the bar and the popup read back off a popup's owner, for the
  // weather part as Omarchy's own weather widget gives them.
  readonly property bool opened: root.part === "weather" ? !!(weatherLoader.item && weatherLoader.item.panelOpened) : root.menuOpen
  readonly property bool popoutSwitchClosing: root.part === "weather" && !!(weatherLoader.item && weatherLoader.item.popoutSwitchClosing)
  function closeForPopoutSwitch() {
    if (root.part === "weather" && weatherLoader.item)
      weatherLoader.item.closeForPopoutSwitch()
    else
      root.close()
  }

  // ---------- Over a fullscreen window ----------

  // Omarchy's bar stays under a fullscreen window (a game, a video) and takes
  // no clicks there. As on Windows, it comes up over one with Start, and stays
  // while another window is in front of the fullscreen one; going back to
  // that puts it away. The start part does it for its screen's bar, on
  // Hyprland's overlay layer, only for as long as that lasts: a game with
  // nothing over it can go straight to the display.
  readonly property var barWindow: root.part === "start" ? root.QsWindow.window : null

  // The window focused last on the workspace shown, of those Hyprland draws
  // at all with a fullscreen window there, isn't the fullscreen one.
  readonly property bool windowInFront: {
    if (root.part !== "start" || !root.underFullscreen)
      return false
    var windows = []
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      if (root.placeOf(toplevels[i].lastIpcObject, toplevels[i].workspace).id === root.workspaceId)
        windows.push(toplevels[i].lastIpcObject)
    }
    return Model.inFrontOfFullscreen(windows)
  }

  property bool barRaised: false
  // A bar hidden under a fullscreen window gets no frames from Hyprland, so it
  // can't draw the one that moves it up: the native plugin sends it one.
  onBarRaisedChanged: {
    if (!root.hyprMonitor)
      return
    if (root.barRaised)
      Quickshell.execDetached(["hyprctl", "eval", "local p = hl.plugin.windows_like; if p and p.wake_layer then p.wake_layer('omarchy-bar', '" + root.hyprMonitor.name + "') end"])
    else if (root.underFullscreen)
      Quickshell.execDetached(["hyprctl", "eval", "if __windows_like_cover_bar then __windows_like_cover_bar('" + root.hyprMonitor.name + "') end"])
  }
  // Another of the bar's panels (the calendar, an app's menu) keeps the bar
  // up, but doesn't bring it up; a window preview does neither.
  readonly property bool wantsBar: root.part === "start" && root.underFullscreen
    && (root.menuOpen || root.windowInFront || (root.barRaised && !!root.bar && !!root.bar.activePopout && !root.bar.activePopout.passing))
  onWantsBarChanged: {
    if (root.wantsBar) {
      lowerBar.stop()
      root.barRaised = true
    } else if (root.underFullscreen) {
      lowerBar.restart()
    } else {
      lowerBar.stop()
      root.barRaised = false
    }
  }
  // From Start closing to the window picked coming forward, without the bar
  // going away in between.
  Timer {
    id: lowerBar
    interval: 250
    onTriggered: root.barRaised = false
  }

  // A click on the bar closes Start wherever it lands, as on Windows. It only
  // watches: the click goes on to what is under it, which comes first.
  Item {
    parent: root.part === "start" && root.barContent ? root.barContent : root
    anchors.fill: parent
    z: 1000
    PointHandler {
      enabled: root.barRaised && root.menuOpen
      acceptedButtons: Qt.AllButtons
      onActiveChanged: {
        if (active && !startMouse.containsMouse)
          closeFromBar.restart()
      }
    }
  }
  Timer {
    id: closeFromBar
    interval: 250
    onTriggered: root.menuOpen = false
  }

  Binding {
    target: root.barWindow ? root.barWindow.WlrLayershell : null
    property: "layer"
    value: WlrLayer.Overlay
    when: root.barRaised && !!root.barWindow
    restoreMode: Binding.RestoreBindingOrValue
  }
  Binding {
    target: root.barWindow
    property: "mask"
    value: null
    when: root.barRaised && !!root.barWindow
    restoreMode: Binding.RestoreBindingOrValue
  }

  Rectangle {
    id: startButton
    readonly property bool tooltipHovered: startMouse.containsMouse && !root.menuOpen
    visible: root.part === "start"
    anchors.centerIn: parent
    width: root.slot
    height: root.slot
    radius: Math.max(Style.cornerRadius, 4)
    color: startMouse.pressed ? Style.pressedFill : (startMouse.containsMouse || root.menuOpen ? Style.hoverFill : "transparent")

    Image {
      id: mark
      anchors.centerIn: parent
      width: Math.round(root.iconSize * 0.95)
      height: width
      source: root.part === "start" ? "file://" + root.pluginDir + "/assets/omarchy-mark.svg" : ""
      sourceSize.width: width * 2
      sourceSize.height: height * 2
      visible: false
    }

    MultiEffect {
      anchors.fill: mark
      source: mark
      colorization: 1.0
      // The accent, as what opens something is on the taskbar (what is only
      // read, the clock or the weather, is in the text color); nearer the
      // text color under the pointer, which stands out on light themes too.
      colorizationColor: startMouse.containsMouse || root.menuOpen ? Qt.tint(Commons.Color.accent, Commons.Util.alpha(root.bar ? root.bar.foreground : Commons.Color.foreground, 0.3)) : Commons.Color.accent
    }

    MouseArea {
      id: startMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      onClicked: function(mouse) {
        if (root.bar)
          root.bar.hideTooltip(startButton)
        if (mouse.button === Qt.RightButton)
          root.toggleQuick()
        else
          root.toggleMenu("")
      }
      onContainsMouseChanged: {
        if (!root.bar)
          return
        if (containsMouse && !root.menuOpen)
          Qt.callLater(root.bar.showTooltip, startButton, "Start")
        else
          root.bar.hideTooltip(startButton)
      }
    }
  }

  // Made with the shell and kept, so opening Start builds nothing and its
  // animation has every frame.
  Loader {
    active: root.part === "start"
    sourceComponent: StartMenu {
      anchorItem: startButton
      bar: root.bar
      owner: root.widget
      open: root.menuOpen
      barOnTop: root.barRaised
      settings: cfg
      host: root
      view: root.menuView
      recents: root.recents
    }
  }

  // ---------- The Settings app's icon, in the theme's colors ----------
  //
  // A flat gear in the Omarchy theme's accent color (Glyphs.js), drawn again
  // whenever the theme changes: for the taskbar and Start, and over the
  // package's own icon in the user's icon folder, for the app launcher and
  // everything else that shows the app.

  function hexOf(c) {
    var part = function(v) {
      var s = Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16)
      return s.length < 2 ? "0" + s : s
    }
    return "#" + part(c.r) + part(c.g) + part(c.b)
  }

  readonly property bool writesIcons: root.part === "start" || root.part === "apps"
  readonly property string themeAccent: root.hexOf(Commons.Color.accent)
  readonly property string themeText: root.hexOf(Commons.Color.foreground)
  readonly property string iconColors: root.themeAccent.slice(1) + root.themeText.slice(1)
  // What apps opened lately, for the jump lists on the buttons' menus
  // (Model.recentFiles).
  property string recentText: ""
  FileView {
    path: root.part === "apps" ? (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/recently-used.xbel" : ""
    watchChanges: true
    printErrors: false
    onLoaded: root.recentText = text()
    onFileChanged: reload()
  }

  // The drawing itself, not a file of it: several taskbars wrote the same
  // file, and when themes changed quickly a picture in the old colors could
  // be read, and kept, as the new one.
  function drawn(svg) {
    return "data:image/svg+xml," + encodeURIComponent(svg)
  }
  readonly property string settingsIcon: root.drawn(Glyphs.settingsSvg(root.themeAccent, root.themeText))
  // Task Manager's, File Explorer's and This PC's, the same way.
  readonly property string taskManagerIcon: root.drawn(Glyphs.taskManagerSvg(root.themeAccent, root.themeText))
  readonly property string fileExplorerIcon: root.drawn(Glyphs.fileExplorerSvg(root.themeAccent, root.themeText))
  readonly property string thisPcIcon: root.drawn(Glyphs.thisPcSvg(root.themeAccent, root.themeText))

  // The launcher's, in the icon folder: written once the colors have settled.
  readonly property string iconFolder: (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/icons/hicolor/scalable/apps/"
  FileView {
    id: launcherIconFile
    path: root.writesIcons ? root.iconFolder + "windows-like-settings.svg" : ""
    printErrors: false
    atomicWrites: true
  }
  FileView {
    id: taskManagerLauncherIconFile
    path: root.writesIcons ? root.iconFolder + "windows-like-task-manager.svg" : ""
    printErrors: false
    atomicWrites: true
  }
  FileView {
    id: fileExplorerLauncherIconFile
    path: root.writesIcons ? root.iconFolder + "windows-like-file-explorer.svg" : ""
    printErrors: false
    atomicWrites: true
  }
  FileView {
    id: thisPcLauncherIconFile
    path: root.writesIcons ? root.iconFolder + "windows-like-this-pc.svg" : ""
    printErrors: false
    atomicWrites: true
  }

  Timer {
    id: launcherIcons
    interval: 400
    onTriggered: {
      if (!root.writesIcons)
        return
      launcherIconFile.setText(Glyphs.settingsSvg(root.themeAccent, root.themeText))
      taskManagerLauncherIconFile.setText(Glyphs.taskManagerSvg(root.themeAccent, root.themeText))
      fileExplorerLauncherIconFile.setText(Glyphs.fileExplorerSvg(root.themeAccent, root.themeText))
      thisPcLauncherIconFile.setText(Glyphs.thisPcSvg(root.themeAccent, root.themeText))
    }
  }
  function writeLauncherIcons() {
    if (root.writesIcons)
      launcherIcons.restart()
  }
  onIconColorsChanged: root.writeLauncherIcons()

  // ---------- Right-click on the taskbar ----------
  //
  // Right-click empty space on the taskbar for what it shows, as Windows'
  // taskbar menu leads to its settings: ticked items show. Changing what is
  // laid out runs `omarchy-windows-like apply`, which lays the bar out again.
  // One per bar (the apps part's), under every widget of the bar, so only
  // a right-click no widget takes reaches it.

  property bool barMenuOpen: false

  MouseArea {
    id: barMenuArea
    parent: root.part === "apps" && root.barContent ? root.barContent : root
    anchors.fill: parent
    z: -1
    enabled: root.docked && root.part === "apps"
    acceptedButtons: Qt.RightButton
    onClicked: function(m) {
      barMenuAnchor.x = m.x
      root.closePreview()
      root.barMenuOpen = true
    }
    Item {
      id: barMenuAnchor
      width: 1
      height: parent.height
    }
  }

  function leftWidgetsWith(id, shown) {
    var list = (cfg.get("taskbar.leftWidgets", []) || []).slice()
    var at = list.indexOf(id)
    if (shown && at < 0) {
      // Weather first, as on Windows; the world clock after it.
      if (id === "omarchy.weather")
        list.unshift(id)
      else
        list.splice(list.indexOf("omarchy.weather") >= 0 ? 1 : 0, 0, id)
    } else if (!shown && at >= 0) {
      list.splice(at, 1)
    }
    return list
  }

  readonly property var barMenuRows: {
    var left = cfg.get("taskbar.leftWidgets", []) || []
    return [
      { id: "desktops", text: "Workspaces button", checked: cfg.get("taskbar.showDesktops", true) },
      { id: "workspaces", text: "Omarchy's workspace numbers", checked: cfg.get("taskbar.showWorkspaces", false) },
      { id: "labels", text: "App names on buttons", checked: cfg.get("taskbar.showLabels", false) },
      { id: "weather", text: "Weather", checked: left.indexOf("omarchy.weather") >= 0 },
      { id: "worldclock", text: "World clock", checked: left.indexOf("omarchy.elsewhen") >= 0 },
      { id: "classic", text: "Start and apps on the left", checked: cfg.get("taskbar.style", "windows11") === "classic" },
      { separator: true },
      { id: "taskmanager", text: "Task Manager" },
      { id: "settings", text: "Taskbar settings" }
    ]
  }

  function barMenuChoose(id, checked) {
    root.barMenuOpen = false
    var relayout = true
    if (id === "desktops")
      cfg.set("taskbar.showDesktops", !checked)
    else if (id === "workspaces")
      cfg.set("taskbar.showWorkspaces", !checked)
    else if (id === "labels") {
      cfg.set("taskbar.showLabels", !checked)
      relayout = false
    } else if (id === "weather")
      cfg.set("taskbar.leftWidgets", root.leftWidgetsWith("omarchy.weather", !checked))
    else if (id === "worldclock")
      cfg.set("taskbar.leftWidgets", root.leftWidgetsWith("omarchy.elsewhen", !checked))
    else if (id === "classic")
      cfg.set("taskbar.style", checked ? "windows11" : "classic")
    else if (id === "taskmanager") {
      // As Ctrl + Shift + Esc (hypr/windows-like.lua): Omarchy's Activity until the app has it.
      Quickshell.execDetached(["sh", "-c", "test -e /usr/share/applications/windows-like-task-manager.desktop && exec uwsm-app -- windows-like-settings --task-manager || exec omarchy-launch-tui btop"])
      relayout = false
    } else if (id === "settings") {
      Quickshell.execDetached(["sh", "-c", "command -v windows-like-settings >/dev/null && exec uwsm-app -- windows-like-settings || exec omarchy-menu toggle setup"])
      relayout = false
    }
    // Once the setting is written (Settings writes it as it is set).
    if (relayout)
      relayoutTimer.restart()
  }

  Timer {
    id: relayoutTimer
    interval: 250
    onTriggered: Quickshell.execDetached([root.pluginDir + "/bin/omarchy-windows-like", "apply"])
  }

  QtObject {
    id: barMenuOwner
    function close() {
      root.barMenuOpen = false
    }
  }

  Loader {
    active: root.part === "apps" && (root.barMenuOpen || item !== null)
    sourceComponent: KeyboardPanel {
      id: barMenu
      anchorItem: barMenuAnchor
      bar: root.bar
      owner: barMenuOwner
      open: root.barMenuOpen
      contentWidth: barMenu.fittedContentWidth(Style.space(330))
      contentHeight: barMenu.fittedContentHeight(barMenuColumn.implicitHeight)

      Column {
        id: barMenuColumn
        width: parent.width
        spacing: Style.spacing.xxs

        Repeater {
          model: root.barMenuRows

          Item {
            id: barRow
            required property var modelData
            width: barMenuColumn.width
            height: modelData.separator ? Style.space(9) : (Style.spacing.popupRowHeight || 32)

            Rectangle {
              visible: !!barRow.modelData.separator
              anchors.verticalCenter: parent.verticalCenter
              x: Style.spacing.rowPaddingX || 10
              width: parent.width - 2 * x
              height: 1
              color: Commons.Color.popups.border
              opacity: 0.45
            }

            Rectangle {
              visible: !barRow.modelData.separator
              anchors.fill: parent
              radius: Style.cornerRadius
              color: barRowMouse.containsMouse ? Style.hoverFill : "transparent"
            }

            // A tick where it shows.
            Text {
              visible: !barRow.modelData.separator && barRow.modelData.checked !== undefined
              anchors.verticalCenter: parent.verticalCenter
              x: Style.spacing.rowPaddingX || 10
              textFormat: Text.PlainText
              text: barRow.modelData.checked ? "\uf00c" : ""
              color: Commons.Color.accent
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.bodySmall
            }

            Text {
              visible: !barRow.modelData.separator
              anchors.verticalCenter: parent.verticalCenter
              x: (Style.spacing.rowPaddingX || 10) + Style.space(22)
              width: parent.width - x - (Style.spacing.rowPaddingX || 10)
              elide: Text.ElideRight
              textFormat: Text.PlainText
              text: barRow.modelData.text || ""
              color: Commons.Color.popups.text
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.body
            }

            MouseArea {
              id: barRowMouse
              anchors.fill: parent
              enabled: !barRow.modelData.separator
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.barMenuChoose(barRow.modelData.id, !!barRow.modelData.checked)
            }
          }
        }
      }
    }
  }

  // ---------- Notification area ----------

  Loader {
    id: trayLoader
    active: root.part === "tray"
    anchors.verticalCenter: parent.verticalCenter
    sourceComponent: SystemTray {
      host: root
      bar: root.bar
      settings: cfg
      entry: root.settings
      barSize: root.barSize
    }
  }

  // ---------- Quick settings ----------

  Loader {
    id: quickLoader
    active: root.part === "quick"
    anchors.verticalCenter: parent.verticalCenter
    sourceComponent: QuickSettings {
      host: root
      bar: root.bar
      barSize: root.barSize
    }
  }

  // ---------- Weather ----------

  Loader {
    id: weatherLoader
    active: root.part === "weather"
    anchors.verticalCenter: parent.verticalCenter
    sourceComponent: Weather {
      host: root
      bar: root.bar
      settings: root.settings
      barSize: root.barSize
    }
  }

  // ---------- Workspaces ----------

  // ---------- The notification centre ----------

  // Behind the clock (NotificationCentre.qml), one for each bar.
  Loader {
    active: root.docked && root.part === "apps" && cfg.get("taskbar.notificationCentre", true) !== false
    sourceComponent: NotificationCentre {
      host: root
      bar: root.bar
    }
  }

  Loader {
    active: root.part === "desktops"
    anchors.centerIn: parent
    sourceComponent: Workspaces {
      host: root
      settings: cfg
      slot: root.slot
    }
  }

  // ---------- App buttons ----------

  Row {
    id: appsRow
    visible: root.part === "apps"
    anchors.verticalCenter: parent.verticalCenter
    spacing: Math.round(root.barSize * 0.08)

    Repeater {
      id: appsRepeater
      model: root.rowItems
      onItemAdded: root.rowRevision++

      Rectangle {
        id: button
        required property var modelData
        required property int index
        readonly property var entry: DesktopEntries.byId(modelData.key)
        readonly property string indicator: Model.indicator(modelData)
        readonly property bool labeled: root.labeled
        readonly property string label: root.labelFor(modelData)
        readonly property bool held: root.dragFrom === index
        // Omarchy's bar shows a label only for an item that says it is hovered.
        readonly property bool tooltipHovered: buttonMouse.containsMouse && !held

        width: root.buttonWidth(modelData)
        height: root.slot
        z: held ? 1 : 0
        // Dragged, it follows the pointer and the others step aside.
        transform: Translate {
          x: button.held ? root.dragDx : Model.shiftFor(button.index, root.dragFrom, root.dragTo, root.dragRoom)
          Behavior on x {
            enabled: !button.held
            NumberAnimation {
              duration: Style.duration(150)
              easing.type: Easing.OutCubic
            }
          }
        }
        radius: Math.max(Style.cornerRadius, 4)
        color: "transparent"
        readonly property bool wantsAttention: modelData.fresh > 0
        readonly property color fill: wantsAttention ? root.attentionFill(buttonMouse.pressed, buttonMouse.containsMouse)
             : buttonMouse.pressed ? Style.pressedFill
             : buttonMouse.containsMouse ? Style.hoverFill
             : indicator === "active" ? Commons.Util.alpha(Commons.Color.foreground, 0.08) : "transparent"
        // More than one window (a tabbed one counts once): as on Windows 11,
        // the highlight is a tile with a second one behind it to the right,
        // in the room one tile takes.
        readonly property bool stacked: modelData.windows.length > 1

        // Drawn opaque in a layer, then faded as the highlight is. The tile
        // behind is the same as the one in front, cut away along the front
        // tile's edge with a see-through gap between them.
        Item {
          id: highlight
          anchors.fill: parent
          visible: button.fill.a > 0
          opacity: button.fill.a
          layer.enabled: visible
          readonly property color solid: Qt.rgba(button.fill.r, button.fill.g, button.fill.b, 1)
          readonly property real frontWidth: width - (button.stacked ? root.stackOffset : 0)

          Rectangle {
            id: backTile
            visible: false
            width: parent.width
            height: parent.height
            radius: button.radius
            color: highlight.solid
            layer.enabled: button.stacked
          }

          // The front tile grown by the gap all round (its corners' radius
          // too, so the gap is as wide around them as down the side): what
          // is cut from the one behind.
          Item {
            id: frontCut
            visible: false
            width: parent.width
            height: parent.height
            layer.enabled: button.stacked
            Rectangle {
              x: -root.stackGap
              y: -root.stackGap
              width: highlight.frontWidth + 2 * root.stackGap
              height: parent.height + 2 * root.stackGap
              radius: button.radius + root.stackGap
              color: "black"
            }
          }

          MultiEffect {
            visible: button.stacked
            anchors.fill: backTile
            source: backTile
            maskEnabled: true
            maskInverted: true
            maskSource: frontCut
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
          }

          Rectangle {
            width: highlight.frontWidth
            height: parent.height
            radius: button.radius
            color: highlight.solid
          }
        }

        ButtonProgress {
          width: highlight.frontWidth
          height: parent.height
          radius: button.radius
          progress: progressFeed.byKey[button.modelData.key] || null
        }

        Image {
          id: icon
          x: button.labeled ? Math.round(root.slot * 0.2) : Math.round((button.width - width) / 2)
          anchors.verticalCenter: parent.verticalCenter
          anchors.verticalCenterOffset: -Math.round(root.barSize * 0.03)
          width: root.iconSize
          height: root.iconSize
          sourceSize.width: width * 2
          sourceSize.height: height * 2
          source: root.iconFor(button.entry, button.modelData.windows.length ? button.modelData.windows[0].appId : button.modelData.key)
          // Only a file loads off the main thread: an image://icon/ URL makes
          // Quickshell draw a QIcon into a QPixmap, which Qt allows only on the
          // main thread, and the shell crashes when it happens off it.
          asynchronous: String(source).indexOf("file:") === 0
        }

        Text {
          id: labelText
          visible: button.labeled
          textFormat: Text.PlainText
          anchors.left: icon.right
          anchors.leftMargin: Math.round(root.slot * 0.15)
          anchors.right: parent.right
          anchors.rightMargin: Math.round(root.slot * 0.15)
          anchors.verticalCenter: icon.verticalCenter
          text: button.label
          elide: Text.ElideRight
          color: root.bar ? root.bar.foreground : Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        // How much is new, on the icon's corner, as Windows badges an app.
        CountBadge {
          count: button.modelData.fresh
          slot: root.slot
          color: root.badgeColor
          x: Math.min(button.width - width, Math.round(icon.x + icon.width - width * 0.55))
          y: Math.max(0, Math.round(icon.y - height * 0.3))
        }

        // Windows 11: a short line under a running app, a longer accent line
        // under the focused one, a red one under one that wants attention.
        Rectangle {
          anchors.horizontalCenter: button.labeled ? undefined : parent.horizontalCenter
          x: button.labeled ? Math.round((parent.width - width) / 2) : 0
          anchors.bottom: parent.bottom
          anchors.bottomMargin: 2
          visible: button.indicator !== "none"
          width: button.indicator === "active" ? Math.round(root.slot * 0.4) : Math.round(root.slot * 0.16)
          height: 3
          radius: 1.5
          color: button.wantsAttention ? "#f0558c" : button.indicator === "active" ? Commons.Color.accent : Commons.Util.alpha(root.bar ? root.bar.foreground : Commons.Color.foreground, 0.55)
          Behavior on width {
            NumberAnimation {
              duration: Style.duration(120)
              easing.type: Easing.OutCubic
            }
          }
        }

        MouseArea {
          id: buttonMouse
          // Where the press was along the row, which the button's own
          // movement doesn't shift.
          property real pressX: 0
          property bool suppressClick: false
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
          preventStealing: button.held
          onPressed: function(mouse) {
            suppressClick = false
            pressX = mapToItem(appsRow, mouse.x, 0).x
          }
          onPositionChanged: function(mouse) {
            if (!(mouse.buttons & Qt.LeftButton))
              return
            var dx = mapToItem(appsRow, mouse.x, 0).x - pressX
            if (!button.held) {
              if (root.dragFrom >= 0 || Math.abs(dx) < Style.space(8))
                return
              root.closePreview()
              root.beginDrag(button.index)
              if (root.bar)
                root.bar.hideTooltip(button)
            }
            root.moveDrag(dx)
          }
          // Settled after the click is swallowed: a new order rebuilds the row.
          onReleased: if (button.held) {
            suppressClick = true
            Qt.callLater(root.endDrag, true)
          }
          onCanceled: if (button.held) root.endDrag(false)
          onClicked: function(mouse) {
            if (suppressClick) {
              suppressClick = false
              return
            }
            root.closePreview()
            if (mouse.button === Qt.RightButton)
              root.openContextAskingShift(button, button.modelData, (mouse.modifiers & Qt.ShiftModifier) !== 0)
            else if (mouse.button === Qt.MiddleButton)
              root.launch(button.modelData.key)
            else
              root.activate(button.modelData)
          }
          onContainsMouseChanged: {
            if (root.dragFrom >= 0)
              return
            // A running app shows its windows; a pinned one its name.
            var previewed = root.hoverButton(button.modelData, containsMouse)
            if (!root.bar)
              return
            if (containsMouse && !previewed)
              Qt.callLater(root.bar.showTooltip, button, button.label)
            else
              root.bar.hideTooltip(button)
          }
        }
      }
    }

    // Windows 11's overflow button, for the apps that don't fit.
    Rectangle {
      id: moreButton
      visible: root.overflowItems.length > 0
      width: root.slot
      height: root.slot
      radius: Math.max(Style.cornerRadius, 4)
      color: moreBadge.count > 0 ? root.attentionFill(moreMouse.pressed, moreMouse.containsMouse || root.overflowOpen) : moreMouse.pressed ? Style.pressedFill : (moreMouse.containsMouse || root.overflowOpen ? Style.hoverFill : "transparent")

      Row {
        anchors.centerIn: parent
        spacing: Math.max(2, Math.round(root.slot * 0.07))
        Repeater {
          model: 3
          Rectangle {
            width: Math.max(3, Math.round(root.slot * 0.08))
            height: width
            radius: width / 2
            color: root.bar ? root.bar.foreground : Commons.Color.foreground
          }
        }
      }

      // Something new among the apps behind it.
      CountBadge {
        id: moreBadge
        count: root.overflowItems.reduce(function(n, item) { return n + item.fresh }, 0)
        slot: root.slot
        color: root.badgeColor
        anchors.right: parent.right
        anchors.top: parent.top
      }

      MouseArea {
        id: moreMouse
        anchors.fill: parent
        hoverEnabled: true
        onClicked: root.overflowOpen = !root.overflowOpen
      }
    }
  }

  // ---------- Window previews (Windows 11's thumbnails) ----------
  //
  // Resting on a running app's button shows its windows, each as it looks with
  // its title, even when there is just one: click one to bring it forward,
  // middle-click or × to close it. A tabbed window is one window here. The
  // previews follow the app's key, not a button, since the row is rebuilt as
  // windows change; moving along the bar switches app at once, as on Windows.

  property string previewKey: ""
  property string pendingKey: ""
  property string hoveredKey: ""
  property bool previewOpen: false
  property int rowRevision: 0

  function itemByKey(key) {
    for (var i = 0; i < root.rowItems.length; i++)
      if (root.rowItems[i].key === key)
        return root.rowItems[i]
    return null
  }

  readonly property var previewData: {
    var item = root.previewKey ? root.itemByKey(root.previewKey) : null
    return item && item.windows.length > 0 ? item : null
  }
  readonly property Item previewAnchor: {
    root.rowRevision
    for (var i = 0; i < root.rowItems.length; i++)
      if (root.rowItems[i].key === root.previewKey)
        return appsRepeater.itemAt(i)
    return null
  }
  onPreviewDataChanged: {
    if (root.previewOpen && !root.previewData)
      root.closePreview()
    // Once the list has settled. A window that closes by itself leaves it in
    // steps, and thumbnails made at the first would ask for a picture of a
    // window that is gone, which ends the shell's connection (closeWindow).
    if (!previewSettle.running)
      previewSettle.start()
  }
  // No window captures across a change of outputs (sleep and wake): Hyprland
  // 0.56 crashes capturing a window whose monitor has just gone.
  readonly property var outputState: [Quickshell.screens.length, Hyprland.monitors.values.length]
  onOutputStateChanged: if (root.previewOpen) root.closePreview()
  onPreviewOpenChanged: root.syncShownWindows()
  Timer {
    id: previewSettle
    interval: 40
    onTriggered: root.syncShownWindows()
  }
  // Whether the thumbnails hold their windows' pictures: from when the card
  // shows until it has been gone a moment. The card blinks out and back when
  // the buttons are rebuilt, as they are when a window closes, and taking the
  // pictures up again just then would ask for that window's.
  readonly property bool previewShowing: previewLoader.item ? previewLoader.item.visible : false
  property bool previewWarm: false
  onPreviewShowingChanged: {
    if (root.previewShowing) {
      previewCool.stop()
      root.previewWarm = true
    } else {
      previewCool.restart()
    }
  }
  Timer {
    id: previewCool
    interval: 200
    onTriggered: root.previewWarm = false
  }
  // New pictures ten times a second rather than with every frame: each one
  // asked for is a chance of asking as its window goes.
  property int previewRound: 0
  Timer {
    interval: 100
    repeat: true
    running: root.previewShowing
    onTriggered: root.previewRound++
  }
  // The windows the card shows, kept as they were while it fades out: a
  // click closes the card and brings a window forward, which rebuilds the
  // row, and fresh thumbnails would show icons until their captures came.
  property var shownWindows: []
  function syncShownWindows() {
    if (root.previewOpen)
      root.shownWindows = root.previewData ? root.previewData.windows : []
  }
  // The button the previews hang from, kept while the row is rebuilt.
  property Item shownAnchor: null
  onPreviewAnchorChanged: if (root.previewAnchor) root.shownAnchor = root.previewAnchor
  property bool previewUsed: false

  // Another popup of the bar's (Start, a menu) is open: leave it be. One open
  // only for the pointer resting there (the workspaces) gives way.
  readonly property bool otherPopout: !!root.bar && !!root.bar.activePopout && !root.bar.activePopout.passing

  // True when the button's windows show (so it needs no tooltip).
  function hoverButton(item, inside) {
    if (!inside) {
      if (root.hoveredKey === item.key)
        root.hoveredKey = ""
      previewOpenTimer.stop()
      previewCloseTimer.restart()
      return false
    }
    root.hoveredKey = item.key
    previewCloseTimer.stop()
    if (item.windows.length === 0 || root.contextOpen || root.otherPopout) {
      root.closePreview()
      return false
    }
    if (root.previewOpen) {
      // The card's place and its windows change together.
      root.previewKey = item.key
      root.syncShownWindows()
    } else {
      root.pendingKey = item.key
      previewOpenTimer.restart()
    }
    return true
  }

  function closePreview() {
    previewOpenTimer.stop()
    root.previewOpen = false
  }

  Timer {
    id: previewOpenTimer
    // Sooner from the workspaces, but not for crossing a button on the way
    // up to them.
    interval: root.bar && root.bar.activePopout && root.bar.activePopout.passing ? 150 : 400
    onTriggered: {
      if (root.hoveredKey !== root.pendingKey || root.otherPopout)
        return
      root.previewKey = root.pendingKey
      if (root.previewData && root.previewAnchor) {
        // Fresh tabs and sizes for the cards.
        Hyprland.refreshToplevels()
        root.shownAnchor = root.previewAnchor
        root.previewUsed = true
        root.previewOpen = true
      }
    }
  }
  Timer {
    id: previewCloseTimer
    interval: 300
    onTriggered: if (root.hoveredKey === "" && !root.previewHovered) root.closePreview()
  }

  QtObject {
    id: previewOwner
    // Open only for the pointer resting there: it doesn't keep the bar up over
    // a fullscreen window (wantsBar).
    readonly property bool passing: true
    function close() {
      root.closePreview()
    }
  }

  readonly property bool previewHovered: previewLoader.item ? previewLoader.item.containsMouse : false
  onPreviewHoveredChanged: {
    if (root.previewHovered)
      previewCloseTimer.stop()
    else
      previewCloseTimer.restart()
  }

  readonly property int previewThumbHeight: Style.space(120)
  readonly property int previewThumbMaxWidth: Style.space(220)
  readonly property int previewTitleHeight: Style.space(26)
  readonly property int previewSpacing: Style.space(8)

  function previewThumbWidth(window) {
    var size = window && window.size
    var aspect = size && size[0] > 0 && size[1] > 0 ? size[0] / size[1] : 16 / 10
    return Math.round(Math.max(root.previewThumbHeight * 0.6, Math.min(root.previewThumbMaxWidth, root.previewThumbHeight * aspect)))
  }

  Loader {
    id: previewLoader
    // Built the first time it opens, then kept.
    active: root.part === "apps" && root.previewUsed
    sourceComponent: HoverCard {
      surfaceAnchor: appsRow
      button: root.shownAnchor
      bar: root.bar
      owner: previewOwner
      open: root.previewOpen
      padding: Style.space(6)
      contentWidth: previewRow.implicitWidth
      contentHeight: root.previewTitleHeight + root.previewThumbHeight + Style.space(12)

      Row {
        id: previewRow
        spacing: root.previewSpacing

        Repeater {
          model: root.shownWindows

          Rectangle {
            id: thumb
            required property var modelData
            readonly property bool hovered: thumbMouse.containsMouse || closeMouse.containsMouse
            readonly property bool leaving: root.isClosing(thumb.modelData)
            // Gone at the click, as on Windows; the last one fades with the card.
            visible: !thumb.leaving || root.shownWindows.every(root.isClosing)
            width: root.previewThumbWidth(modelData) + Style.space(12)
            height: root.previewTitleHeight + root.previewThumbHeight + Style.space(12)
            radius: Math.max(Style.cornerRadius, 4)
            color: thumbMouse.pressed ? Style.pressedFill : (thumb.hovered || thumb.modelData.activated ? Style.hoverFill : "transparent")

            MouseArea {
              id: thumbMouse
              anchors.fill: parent
              hoverEnabled: true
              acceptedButtons: Qt.LeftButton | Qt.MiddleButton
              cursorShape: Qt.PointingHandCursor
              onClicked: function(mouse) {
                var window = thumb.modelData
                root.closePreview()
                if (mouse.button === Qt.MiddleButton)
                  root.closeWindow(window)
                else
                  root.bringForward(window)
              }
            }

            Image {
              id: thumbIcon
              x: Style.space(6)
              y: Style.space(6) + Math.round((root.previewTitleHeight - height) / 2)
              width: Style.space(16)
              height: Style.space(16)
              sourceSize.width: width * 2
              sourceSize.height: height * 2
              source: root.iconFor(root.entryForWindow(thumb.modelData.appId, thumb.modelData.pid, thumb.modelData.title), thumb.modelData.appId)
              asynchronous: String(source).indexOf("file:") === 0
            }

            Text {
              anchors.left: thumbIcon.right
              anchors.leftMargin: Style.space(6)
              anchors.right: closeButton.left
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: thumbIcon.verticalCenter
              textFormat: Text.PlainText
              elide: Text.ElideRight
              text: String(thumb.modelData.title || "")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }

            Rectangle {
              id: closeButton
              anchors.right: parent.right
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: thumbIcon.verticalCenter
              width: Style.space(22)
              height: Style.space(22)
              radius: Math.max(Style.cornerRadius, 4)
              visible: thumb.hovered
              color: closeMouse.containsMouse ? "#c42b1c" : "transparent"

              Text {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: "\u2715"
                color: closeMouse.containsMouse ? "white" : Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Math.round(Style.font.body * 0.9)
              }

              MouseArea {
                id: closeMouse
                anchors.fill: parent
                hoverEnabled: true
                onClicked: root.closeWindow(thumb.modelData)
              }
            }

            ScreencopyView {
              id: capture
              x: Style.space(6)
              y: Style.space(6) + root.previewTitleHeight
              width: root.previewThumbWidth(thumb.modelData)
              height: root.previewThumbHeight
              // Held until the card has faded out, not just until it closes:
              // dropped at the click, the icon would flash in its place.
              captureSource: root.previewWarm && !thumb.leaving && thumb.modelData.toplevel ? thumb.modelData.toplevel : null
              live: false
              Connections {
                target: root
                function onPreviewRoundChanged() { if (capture.captureSource && capture.hasContent) capture.captureFrame() }
              }
              paintCursor: false
            }

            // A tabbed window says how many tabs it has.
            Rectangle {
              visible: thumb.modelData.tabs > 1
              anchors.right: capture.right
              anchors.bottom: capture.bottom
              anchors.margins: Style.space(4)
              width: tabsText.implicitWidth + Style.space(12)
              height: tabsText.implicitHeight + Style.space(4)
              radius: height / 2
              color: Commons.Util.alpha(Commons.Color.popups.background, 0.85)
              border.width: 1
              border.color: Commons.Util.alpha(Commons.Color.popups.text, 0.25)

              Text {
                id: tabsText
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: thumb.modelData.tabs + " tabs"
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Math.round(Style.font.body * 0.85)
              }
            }

            // Until the capture arrives (or for a window that can't be
            // captured), the app's icon.
            Image {
              anchors.centerIn: capture
              visible: !capture.hasContent
              width: Style.space(40)
              height: Style.space(40)
              sourceSize.width: width * 2
              sourceSize.height: height * 2
              source: thumbIcon.source
              asynchronous: thumbIcon.asynchronous
            }
          }
        }
      }
    }
  }

  // ---------- Overflow flyout ----------

  QtObject {
    id: overflowOwner
    function close() {
      root.overflowOpen = false
    }
  }

  Loader {
    active: root.part === "apps" && (root.overflowOpen || item !== null)
    sourceComponent: KeyboardPanel {
      id: overflowPanel
      anchorItem: moreButton
      bar: root.bar
      owner: overflowOwner
      open: root.overflowOpen
      contentWidth: overflowPanel.fittedContentWidth(overflowGrid.implicitWidth)
      contentHeight: overflowPanel.fittedContentHeight(overflowGrid.implicitHeight)

      Grid {
        id: overflowGrid
        columns: Math.max(1, Math.min(5, root.overflowItems.length))
        spacing: Math.round(root.barSize * 0.08)

        Repeater {
          model: root.overflowItems

          Rectangle {
            id: cell
            required property var modelData
            readonly property var entry: DesktopEntries.byId(modelData.key)
            readonly property string indicator: Model.indicator(modelData)
            width: root.slot
            height: root.slot
            radius: Math.max(Style.cornerRadius, 4)
            color: modelData.fresh > 0 ? root.attentionFill(cellMouse.pressed, cellMouse.containsMouse) : cellMouse.pressed ? Style.pressedFill : (cellMouse.containsMouse ? Style.hoverFill : "transparent")

            ButtonProgress {
              anchors.fill: parent
              radius: cell.radius
              progress: progressFeed.byKey[cell.modelData.key] || null
            }

            Image {
              anchors.centerIn: parent
              width: root.iconSize
              height: root.iconSize
              sourceSize.width: width * 2
              sourceSize.height: height * 2
              source: root.iconFor(cell.entry, cell.modelData.windows.length ? cell.modelData.windows[0].appId : cell.modelData.key)
              asynchronous: String(source).indexOf("file:") === 0
            }

            Rectangle {
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.bottom: parent.bottom
              anchors.bottomMargin: 2
              visible: cell.indicator !== "none"
              width: cell.indicator === "active" ? Math.round(root.slot * 0.4) : Math.round(root.slot * 0.16)
              height: 3
              radius: 1.5
              color: cell.modelData.fresh > 0 ? "#f0558c" : cell.indicator === "active" ? Commons.Color.accent : Commons.Util.alpha(Commons.Color.popups.text, 0.55)
            }

            CountBadge {
              count: cell.modelData.fresh
              slot: root.slot
              color: root.badgeColor
              anchors.right: parent.right
              anchors.top: parent.top
            }

            MouseArea {
              id: cellMouse
              anchors.fill: parent
              hoverEnabled: true
              acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
              onClicked: function(mouse) {
                var item = cell.modelData
                root.overflowOpen = false
                if (mouse.button === Qt.RightButton)
                  root.openContextAskingShift(moreButton, item, (mouse.modifiers & Qt.ShiftModifier) !== 0)
                else if (mouse.button === Qt.MiddleButton)
                  root.launch(item.key)
                else
                  root.activate(item)
              }
            }
          }
        }
      }
    }
  }

  // ---------- Right-click menu on a taskbar button ----------

  property var contextItem: null
  property Item contextAnchor: null
  property bool contextOpen: false

  // Shift + right-click (`windowRows`): first, each of the app's windows,
  // wherever it is, to bring to this screen.
  property bool contextWindows: false

  function openContext(anchor, item, windowRows) {
    root.closePreview()
    root.contextAnchor = anchor
    root.contextItem = item
    root.contextWindows = !!windowRows
    root.contextOpen = true
  }

  // Whether Shift is held, Qt can't tell: the bar never has the keyboard, and
  // a Wayland client learns the modifiers only with it. Hyprland knows, and
  // the drag-events plugin says (hyprctl windowslike-mods); without it, only
  // what Qt saw counts.
  property var pendingContext: null

  function openContextAskingShift(anchor, item, shiftSeen) {
    if (shiftSeen) {
      root.openContext(anchor, item, true)
      return
    }
    root.pendingContext = { anchor: anchor, item: item }
    if (!modsProc.running)
      modsProc.running = true
  }

  Process {
    id: modsProc
    command: ["hyprctl", "-j", "windowslike-mods"]
    stdout: StdioCollector {
      onStreamFinished: {
        var shift = false
        try {
          shift = JSON.parse(String(text)).shift === true
        } catch (e) {
          shift = false
        }
        var pending = root.pendingContext
        root.pendingContext = null
        if (pending)
          root.openContext(pending.anchor, pending.item, shift)
      }
    }
  }

  // ---------- Move to this screen ----------
  //
  // Brings windows to this taskbar's screen, wherever they are: another
  // workspace, another screen, or a virtual display no screen shows. Each
  // comes to the middle of the screen (made smaller only if it doesn't fit),
  // a little apart when there are several, and the last comes to the front.
  // Windows' own Move only lets the window be moved with the arrow keys.

  function windowsOf(key) {
    return root.allWindows.filter(function(w) {
      return w.key === key
    })
  }

  property var movePending: []

  function moveToThisScreen(windows) {
    root.closePreview()
    root.movePending = (windows || []).map(function(w) {
      return root.addressOf(w)
    })
    if (root.movePending.length && !moveProc.running)
      moveProc.running = true
  }

  Process {
    id: moveProc
    command: ["sh", "-c", "hyprctl -j clients; printf '\\n@@OWL@@\\n'; hyprctl -j monitors; printf '\\n@@OWL@@\\n'; hyprctl -j windowslike-frames; printf '\\n@@OWL@@\\n'; hyprctl -j getoption general:border_size"]
    stdout: StdioCollector {
      onStreamFinished: root.finishMove(String(text))
    }
  }

  function finishMove(text) {
    var parts = text.split("\n@@OWL@@\n").map(function(p) {
      try {
        return JSON.parse(p)
      } catch (e) {
        return null
      }
    })
    var clients = parts[0] || []
    var here = null
    for (var i = 0; i < (parts[1] || []).length; i++)
      if (root.hyprMonitor && parts[1][i].name === root.hyprMonitor.name)
        here = parts[1][i]
    var frames = parts[2] || {}
    var border = parts[3] && typeof parts[3].int === "number" ? parts[3].int : 0
    var addresses = root.movePending
    root.movePending = []
    if (!here || !here.activeWorkspace)
      return
    var scale = Number(here.scale) || 1
    var rotated = Number(here.transform) % 2 === 1
    var screen = {
      x: Number(here.x),
      y: Number(here.y),
      w: (rotated ? here.height : here.width) / scale,
      h: (rotated ? here.width : here.height) / scale,
      reserved: here.reserved || [0, 0, 0, 0]
    }
    var wsId = Number(here.activeWorkspace.id)
    var steps = []
    var last = ""
    var n = 0
    for (var a = 0; a < addresses.length; a++) {
      var c = null
      for (var j = 0; j < clients.length; j++)
        if (clients[j].address === addresses[a])
          c = clients[j]
      if (!c)
        continue
      var sel = "'address:" + c.address + "'"
      if (!c.workspace || Number(c.workspace.id) !== wsId)
        steps.push("hl.dispatch(hl.dsp.window.move({ workspace = '" + wsId + "', follow = false, window = " + sel + " }))")
      if (c.floating === true && Number(c.fullscreen) === 0) {
        var bar = typeof frames[c.address] === "number" ? frames[c.address] : 0
        var f = Reach.fitOnScreen(c, screen, bar, border)
        if (f.w !== c.size[0] || f.h !== c.size[1])
          steps.push("hl.dispatch(hl.dsp.window.resize({ x = " + f.w + ", y = " + f.h + ", relative = false, window = " + sel + " }))")
        steps.push("hl.dispatch(hl.dsp.window.move({ x = " + (f.x + n * 28) + ", y = " + (f.y + n * 28) + ", window = " + sel + " }))")
        n++
      }
      last = sel
    }
    if (last !== "") {
      steps.push("hl.dispatch(hl.dsp.focus({ window = " + last + " }))")
      steps.push("hl.dispatch(hl.dsp.window.alter_zorder({ mode = 'top', window = " + last + " }))")
      root.run(steps.join("; "))
    }
  }

  QtObject {
    id: contextOwner
    function close() {
      root.contextOpen = false
    }
  }

  Loader {
    active: root.part === "apps" && root.contextAnchor !== null
    sourceComponent: KeyboardPanel {
      id: contextPanel
      anchorItem: root.contextAnchor
      bar: root.bar
      owner: contextOwner
      open: root.contextOpen
      // Both sizes are the card's, padding and border included: the
      // panel's helpers add those to the rows' own height.
      contentWidth: contextPanel.fittedContentWidth(Style.space(root.contextWindows ? 360 : 240))
      contentHeight: contextPanel.fittedContentHeight(contextColumn.implicitHeight)

      Column {
        id: contextColumn
        width: parent.width
        spacing: Style.spacing.xxs

        Repeater {
          model: {
            var item = root.contextItem
            if (!item)
              return []
            var rows = []
            // Shift + right-click: each of its windows, wherever it is, to
            // bring here. Otherwise only when one is stranded on a virtual
            // display.
            var everywhere = root.windowsOf(item.key)
            if (root.contextWindows && everywhere.length === 1) {
              rows.push({ id: "here", text: "Move to this screen", windows: everywhere })
            } else if (root.contextWindows && everywhere.length > 1) {
              for (var w = 0; w < everywhere.length; w++)
                rows.push({ id: "here", text: "Move to this screen: " + (everywhere[w].title || "window"), windows: [everywhere[w]] })
              rows.push({ id: "here", text: "Move all to this screen", windows: everywhere })
            } else {
              var stranded = item.windows.filter(function(x) {
                return x.stranded
              })
              if (stranded.length)
                rows.push({ id: "here", text: "Move to this screen", windows: stranded })
            }
            var entry = DesktopEntries.byId(item.key)
            // Its jump list: the files it opened lately.
            // Off with Start's "Show recommended files", as on Windows.
            var recent = entry && cfg.get("start.showRecentFiles", true) ? Model.recentFiles(root.recentText, { id: item.key, name: entry.name, command: entry.command || [] }, 6) : []
            if (recent.length) {
              rows.push({ id: "heading", text: "Recent" })
              for (var r = 0; r < recent.length; r++)
                rows.push({ id: "recent", text: recent[r].name, path: recent[r].path })
            }
            if (entry) {
              rows.push({ id: "new", text: entry.name })
              rows.push({ id: "pin", text: item.pinned ? "Unpin from taskbar" : "Pin to taskbar" })
            }
            if (item.windows.length > 0)
              rows.push({ id: "close", text: item.windows.length > 1 ? "Close all windows" : "Close window" })
            return rows
          }

          Rectangle {
            required property var modelData
            width: contextColumn.width
            height: Style.spacing.popupRowHeight || 32
            radius: Style.cornerRadius
            color: rowMouse.containsMouse ? Style.hoverFill : "transparent"

            Text {
              anchors.verticalCenter: parent.verticalCenter
              x: Style.spacing.rowPaddingX || 10
              width: parent.width - 2 * x
              elide: Text.ElideMiddle
              textFormat: Text.PlainText
              text: parent.modelData.text
              color: parent.modelData.id === "heading" ? Commons.Util.alpha(Commons.Color.popups.text, 0.6) : Commons.Color.popups.text
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.body
            }

            MouseArea {
              id: rowMouse
              anchors.fill: parent
              enabled: parent.modelData.id !== "heading"
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                var item = root.contextItem
                var id = parent.modelData.id
                var rowWindows = parent.modelData.windows || []
                root.contextOpen = false
                if (!item)
                  return
                if (id === "recent")
                  Quickshell.execDetached(["uwsm-app", "--", "gtk-launch", item.key, parent.modelData.path])
                else if (id === "here")
                  root.moveToThisScreen(rowWindows)
                else if (id === "new")
                  root.launch(item.key)
                else if (id === "pin")
                  root.togglePin("taskbar.pinned", item.key)
                else if (id === "close")
                  root.closeAll(item)
              }
            }
          }
        }
      }
    }
  }
}
