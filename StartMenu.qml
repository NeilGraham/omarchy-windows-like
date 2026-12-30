pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "TaskbarModel.js" as Model

// The start menu, opened from the taskbar's start button (Taskbar.qml).
//
// Windows 11 (centered over the taskbar): search; then pinned apps (or All
// apps), and Recommended: recently used and recently installed apps; your
// name and power along the bottom.
// Classic (from the bottom-left): power, settings and you down the left;
// every app, A-Z with letter headings; pinned tiles on the right.
//
// Typing searches. Arrows and Enter pick, Esc closes; right-click an app to
// pin or unpin it.
KeyboardPanel {
  id: root

  property var settings: null
  property var host: null
  property string view: ""
  property var recents: []

  readonly property bool classic: settings && settings.get("taskbar.style", "windows11") === "classic"
  readonly property var appLibrary: host ? host.appLibrary : null

  contentWidth: Style.space(classic ? 600 : newStart ? 720 : 640)
  contentHeight: Math.min(Style.space(classic ? 560 : newStart ? 740 : 660), roomOnScreen)
  centerOnBar: !classic
  focusTarget: search

  // Over a fullscreen window the taskbar is up beside Start (Taskbar.qml), and
  // takes its own clicks, so one click on an app brings it forward. The panel
  // otherwise covers the whole screen, the bar too.
  property bool barOnTop: false
  readonly property real barStrip: barOnTop ? barThickness : 0
  mask: Region {
    x: root.barPos === "left" ? root.barStrip : 0
    y: root.barPos === "top" ? root.barStrip : 0
    width: root.screenW - (root.barPos === "left" || root.barPos === "right" ? root.barStrip : 0)
    height: root.screenH - (root.barPos === "top" || root.barPos === "bottom" ? root.barStrip : 0)
  }

  // ---------- Data ----------

  property string query: ""
  property string page: view === "all" ? "all" : "home"
  property int selected: 0
  property bool powerOpen: false

  // The taskbar makes the menu when the shell starts and keeps it, so opening
  // it builds nothing: this only resets what the last opening left.
  function prepare() {
    query = ""
    search.text = ""
    pageMotion = false
    pinPage = 0
    pinScroll = 0
    pinScrolled = 0
    page = (view === "all" || classic) && !newStart ? "all" : "home"
    pageMotion = true
    selected = 0
    powerOpen = false
    accountOpen = false
    viewMenuOpen = false
    openGroup = null
    showAllPins = false
    appMenu.close()
    pinDragFrom = -1
    pinDragTo = -1
    installedProc.running = true
  }
  onOpenChanged: {
    if (open)
      prepare()
    slideOnOpen()
  }
  Component.onCompleted: {
    moveWithSlide()
    installedProc.running = true
    if (open)
      prepare()
  }

  // ---------- Motion ----------

  // Start slides up from the taskbar (down from a bar at the top) as it fades
  // in, as on Windows 11, and goes back quicker than it came. Only a
  // transform on the window's content moves, so nothing is laid out again,
  // and the slide starts once the surface is on screen, so none of its frames
  // go to mapping it. Durations go through Style.duration, which Omarchy's
  // "animations off" makes 0; animations.enabled turns the slide off.
  readonly property bool animated: !settings || settings.get("animations.enabled", true)
  readonly property real slideDistance: animated ? Style.space(48) * (barPos === "top" ? -1 : 1) : 0
  // 1 while away (below the bar), 0 in place.
  property real slide: 0

  property NumberAnimation slideIn: NumberAnimation {
    id: slideIn
    target: root
    property: "slide"
    to: 0
    duration: Style.duration(250)
    easing.type: Easing.Bezier
    // Windows' "decelerate" curve.
    easing.bezierCurve: [0.1, 0.9, 0.2, 1, 1, 1]
  }
  property NumberAnimation slideOut: NumberAnimation {
    id: slideOut
    target: root
    property: "slide"
    to: 1
    // Done before the panel's own 120 ms fade-out unmaps it.
    duration: Style.duration(110)
    easing.type: Easing.InCubic
  }

  function slideOnOpen() {
    slideIn.stop()
    slideOut.stop()
    if (!open)
      slideOut.start()
    else if (backingWindowVisible)
      slideIn.start()
    else
      slide = 1
  }
  onBackingWindowVisibleChanged: if (backingWindowVisible && open && !slideIn.running) slideIn.start()

  property Translate slideShift: Translate {
    y: root.slide * root.slideDistance
  }
  // The window's own content item: the top of the card's parents.
  function moveWithSlide() {
    var top = card
    while (top.parent)
      top = top.parent
    top.transform = [root.slideShift]
  }
  Component.onDestruction: slideIn.stop()

  // Home and All apps slide across and cross-fade as they swap; not when
  // opening resets the page.
  property bool pageMotion: true

  // Never taller than the room above (or below) the bar.
  readonly property int roomOnScreen: screen ? screen.height - (bar ? bar.barSize : 0) - 4 * Style.gapsOut : 900

  // The app library ranks entries as { entry, score, ... } rows.
  function entriesOf(rows) {
    return (rows || []).map(function(r) {
      return r && r.entry ? r.entry : r
    })
  }

  function allApps() {
    if (root.appLibrary)
      return entriesOf(root.appLibrary.sortedEntries(""))
    return DesktopEntries.applications.values.filter(function(e) {
      return !e.noDisplay
    })
  }

  function nameOf(entry) {
    if (!entry)
      return ""
    return root.appLibrary ? root.appLibrary.entryName(entry) : String(entry.name || entry.id)
  }

  function iconOf(entry) {
    if (!entry)
      return ""
    return root.host ? root.host.iconFor(entry, entry.id) : Quickshell.iconPath(entry.icon, "application-x-executable")
  }

  readonly property var results: {
    if (query === "")
      return []
    var apps = root.appLibrary ? entriesOf(root.appLibrary.sortedEntries(query)) : allApps().filter(function(e) {
      return String(e.name).toLowerCase().indexOf(query.toLowerCase()) >= 0
    })
    // Settings itself, found by what its pages are called, only says again
    // what they do.
    if (foundSettings.length > 0)
      apps = apps.filter(function(e) { return Model.appTier(e, query) !== 5 })
    return apps.slice(0, foundSettings.length > 0 ? 6 : 9)
  }

  // Settings' pages and settings, as Windows' Start finds them: from the
  // index the Settings app is built with (config/settings-index.json, beside
  // the plugin's defaults), each opening Settings on its page and pointing
  // at the setting. Only with the Settings app there to open them.
  readonly property bool settingsAppThere: {
    var revision = DesktopEntries.applications.values
    return !!DesktopEntries.byId("windows-like-settings")
  }
  property var settingsIndex: []
  property FileView settingsIndexFile: FileView {
    path: root.settings ? String(root.settings.defaultsPath).replace(/defaults\.json$/, "settings-index.json") : ""
    watchChanges: true
    printErrors: false
    onLoaded: {
      try {
        root.settingsIndex = JSON.parse(text())
      } catch (e) {
        root.settingsIndex = []
      }
    }
    onFileChanged: reload()
  }
  readonly property var foundSettings: query === "" || !settingsAppThere ? [] : Model.settingsMatches(settingsIndex, query, 5)
  // A setting that is what was typed ("display") is the best match, over apps
  // that only mention it; else the first app is.
  readonly property var bestSetting: Model.settingComesFirst(results, foundSettings[0], query) || (results.length === 0 && foundSettings.length > 0) ? foundSettings[0] : null
  readonly property var settingResults: bestSetting ? foundSettings.slice(1) : foundSettings
  readonly property int bestCount: bestSetting ? 1 : 0
  // That, the apps, the other settings, documents: what the arrows step through.
  // The files opened lately whose names have what was typed.
  readonly property var docResults: {
    var q = query.trim().toLowerCase()
    if (q === "")
      return []
    return root.recentDocs.filter(function(d) { return d.name.toLowerCase().indexOf(q) >= 0 }).slice(0, 4)
  }
  readonly property int resultCount: bestCount + results.length + settingResults.length + docResults.length

  function openSetting(row) {
    if (!row)
      return
    root.close()
    Quickshell.execDetached(["sh", "-c", "exec uwsm-app -- windows-like-settings --page \"$1\" --setting \"$2\"", "sh", String(row.page), String(row.setting || "")])
  }

  function activateResult(i) {
    if (i < bestCount)
      return root.openSetting(bestSetting)
    i -= bestCount
    if (i < results.length)
      root.launch(results[i])
    else if (i < results.length + settingResults.length)
      root.openSetting(settingResults[i - results.length])
    else
      root.openFile(docResults[i - results.length - settingResults.length].path)
  }

  // DesktopEntries.byId() is no binding dependency, and a rescan (any
  // .desktop file changing) replaces the object of an id that is in more than
  // one data dir (foot: ~/.local/share and /usr/share), leaving a held one
  // null. Reading applications.values looks the ids up again after each.
  readonly property var pinnedApps: {
    var revision = DesktopEntries.applications.values
    return ((settings ? settings.get("start.pinned", []) : []) || []).map(function(id) {
      return DesktopEntries.byId(id)
    }).filter(function(e) {
      return !!e
    })
  }

  readonly property var allRows: Model.withLetterHeaders(allApps(), nameOf)

  property var installed: []
  property Process installedProc: Process {
    id: installedProc
    command: ["sh", "-c", "find /usr/share/applications \"$HOME/.local/share/applications\" -maxdepth 1 -name '*.desktop' -printf '%C@ %f\\n' 2>/dev/null | sort -rn | head -60"]
    stdout: StdioCollector {
      // Plenty: Recommended skips apps pinned to Start, and the next fill in.
      // Set only when it changed, so Recommended isn't rebuilt as Start opens.
      onStreamFinished: {
        var next = Model.recentlyInstalled(text, root.allApps().map(function(e) {
          return e.id
        }), 20)
        if (JSON.stringify(next) !== JSON.stringify(root.installed))
          root.installed = next
      }
    }
  }

  // At most 8; the grid shows as many rows of them as fit.
  readonly property var recommended: {
    var revision = DesktopEntries.applications.values
    var recent = settings ? settings.get("start.showRecent", true) : true
    var fresh = settings ? settings.get("start.showRecentlyInstalled", true) : true
    var pinned = (settings ? settings.get("start.pinned", []) : []) || []
    var rows = Model.recommendations(fresh ? root.installed : [], recent ? (root.recents || []) : [], pinned, function(id) {
      var entry = DesktopEntries.byId(id)
      return entry && !entry.noDisplay ? String(entry.id) : ""
    }, 20)
    return rows.map(function(r) {
      return { entry: DesktopEntries.byId(r.id), why: r.why === "installed" ? "Recently installed" : "Recently used" }
    })
  }

  // ---------- Windows 11's two Starts ----------
  //
  // start.layout: "new" (2025: one scrolling page, Pinned, Recommended and
  // All) or "original" (pinned pages, Recommended, All apps behind a
  // button); start.pinnedLayout gives pins or recommendations more rows.

  readonly property bool newStart: !classic && (!settings || settings.get("start.layout", "new") !== "original")
  readonly property var rows: Model.startRows(newStart ? "new" : "original", settings ? settings.get("start.pinnedLayout", "default") : "default")
  readonly property string allView: { var v = settings ? settings.get("start.allView", "category") : "category"; return ["category", "grid", "list"].indexOf(v) >= 0 ? v : "category" }
  property bool showAllPins: false
  property bool accountOpen: false
  property bool viewMenuOpen: false
  property var openGroup: null
  // The original Start's pages of pins.
  property int pinPage: 0
  readonly property int pinsPerPage: rows.pins * rows.pinColumns
  readonly property int pinPages: Math.max(1, Math.ceil(pinnedApps.length / pinsPerPage))
  readonly property int pinOffset: newStart || classic ? 0 : pinPage * pinsPerPage
  onPinPagesChanged: if (pinPage >= pinPages) pinPage = pinPages - 1

  // Each notch of a wheel (120) turns a page. A touchpad sends many small
  // steps: they add up to one page a swipe, until the fingers rest or turn
  // back, which turns the page back at once.
  property real pinScroll: 0
  // The way the swipe under way turned a page (the sign of its steps), or 0.
  property int pinScrolled: 0
  property Timer pinScrollRest: Timer {
    id: pinScrollRest
    interval: 100
    onTriggered: {
      root.pinScroll = 0
      root.pinScrolled = 0
    }
  }
  function scrollPins(delta) {
    if (delta === 0 || pinDragFrom >= 0)
      return
    var notch = delta % 120 === 0
    pinScrollRest.restart()
    if (!notch && pinScrolled * delta > 0) {
      pinScroll = 0
      return
    }
    pinScroll = notch ? delta : pinScroll * delta < 0 ? delta : pinScroll + delta
    if (Math.abs(pinScroll) < 120)
      return
    var step = pinScroll < 0 ? 1 : -1
    pinScroll = 0
    pinScrolled = notch ? 0 : -step
    pinPage = Math.max(0, Math.min(pinPages - 1, pinPage + step))
  }

  function closeMenus() {
    appMenu.close()
    root.powerOpen = false
    root.accountOpen = false
    root.viewMenuOpen = false
    root.openGroup = null
  }

  // The files opened lately (recently-used.xbel), for Recommended.
  readonly property bool showFiles: !settings || settings.get("start.showRecentFiles", true)
  property string recentXbel: ""
  property FileView recentXbelFile: FileView {
    path: root.showFiles ? (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/recently-used.xbel" : ""
    watchChanges: true
    printErrors: false
    onLoaded: root.recentXbel = text()
    onFileChanged: reload()
  }
  readonly property var recentDocs: showFiles ? Model.recentDocuments(recentXbel, 18) : []

  // Recommended, as Windows mixes it: recently added apps first, then the
  // files opened lately taking turns with the apps used lately.
  readonly property var recommendedAll: {
    var now = new Date()
    var apps = root.recommended.map(function(r) { return { kind: "app", entry: r.entry, subtitle: r.why } })
    var added = apps.filter(function(a) { return a.subtitle === "Recently installed" })
    var used = apps.filter(function(a) { return a.subtitle !== "Recently installed" })
    var files = root.recentDocs.map(function(d) {
      return { kind: "file", path: d.path, name: d.name, mime: d.mime, subtitle: Model.timeAgo(d.modified, now) }
    })
    added.forEach(function(a) { a.subtitle = "Recently added" })
    var out = added.slice(0, 2)
    var rest = added.slice(2)
    for (var i = 0; i < Math.max(files.length, used.length, rest.length); i++) {
      if (i < files.length) out.push(files[i])
      if (i < used.length) out.push(used[i])
      if (i < rest.length) out.push(rest[i])
    }
    // Then the apps opened most that aren't pinned or listed yet.
    var listed = {}
    out.forEach(function(r) { if (r.kind === "app" && r.entry) listed[r.entry.id] = true })
    var pinned = (settings ? settings.get("start.pinned", []) : []) || []
    root.frequentApps.forEach(function(e) {
      if (!listed[e.id] && pinned.indexOf(e.id) < 0)
        out.push({ kind: "app", entry: e, subtitle: "Frequently used" })
    })
    return out.slice(0, 30)
  }

  // How often each app is opened (the taskbar counts, app-usage.json), for
  // Most used at the top of All as a list.
  property var usage: ({})
  property FileView usageFile: FileView {
    path: Quickshell.env("HOME") + "/.local/state/omarchy-windows-like/app-usage.json"
    watchChanges: true
    printErrors: false
    onLoaded: {
      try { root.usage = JSON.parse(text()) || {} } catch (e) { root.usage = {} }
    }
    onFileChanged: reload()
  }
  readonly property var frequentApps: {
    var revision = DesktopEntries.applications.values
    if (settings && !settings.get("start.showRecent", true))
      return []
    return Model.mostUsed(root.usage, function(id) {
      var e = DesktopEntries.byId(id)
      return e && !e.noDisplay ? String(e.id) : ""
    }, 12).map(function(id) { return DesktopEntries.byId(id) }).filter(function(e) { return !!e })
  }
  readonly property var mostUsedApps: {
    var revision = DesktopEntries.applications.values
    if (settings && !settings.get("start.showRecent", true))
      return []
    return Model.mostUsed(root.usage, function(id) {
      var e = DesktopEntries.byId(id)
      return e && !e.noDisplay ? String(e.id) : ""
    }, 5).map(function(id) { return DesktopEntries.byId(id) }).filter(function(e) { return !!e })
  }

  // Your picture (~/.face), when there is one.
  property string faceUrl: ""
  property FileView faceFile: FileView {
    path: Quickshell.env("HOME") + "/.face"
    printErrors: false
    blockLoading: false
    onLoaded: root.faceUrl = "file://" + path
    onLoadFailed: root.faceUrl = ""
  }

  readonly property var appGroups: Model.groupByCategory(allApps(), function(e) { return e && e.categories ? e.categories : [] })

  // The folders beside Power (start.folders), in Windows' order: the
  // folders, then File Explorer and Settings.
  readonly property var folderChoices: [
    { id: "documents", tip: "Documents", dir: "DOCUMENTS", path: "M6 3h8l4 4v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z M14 3v4h4 M8.5 12h7 M8.5 15h7 M8.5 18h4" },
    { id: "downloads", tip: "Downloads", dir: "DOWNLOAD", path: "M12 3v12 M7 10l5 5 5-5 M4 17v3h16v-3" },
    { id: "music", tip: "Music", dir: "MUSIC", path: "M9 18V5l11-2v13 M9 18a3 3 0 1 1-6 0a3 3 0 1 1 6 0z M20 16a3 3 0 1 1-6 0a3 3 0 1 1 6 0z" },
    { id: "pictures", tip: "Pictures", dir: "PICTURES", path: "M4 4h16a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z M3 16l5-5 5 5 3-3 5 5 M15.5 8.5h.01" },
    { id: "videos", tip: "Videos", dir: "VIDEOS", path: "M4 5h16a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z M10 9v6l5-3z" },
    { id: "home", tip: "Personal folder", path: "M12 3.5a4 4 0 1 1 0 8a4 4 0 1 1 0-8z M4.5 20.5a7.5 7.5 0 0 1 15 0z" },
    { id: "explorer", tip: "File Explorer" },
    { id: "settings", tip: "Settings" }
  ]
  readonly property var footerFolders: {
    var fallback = ["documents", "downloads", "settings"]
    var chosen = (settings ? settings.get("start.folders", fallback) : fallback) || []
    return folderChoices.filter(function(f) { return chosen.indexOf(f.id) >= 0 })
  }

  function folderAppIcon(id) {
    if (id === "explorer")
      return root.host ? root.host.iconFor({ icon: "windows-like-file-explorer" }, "windows-like-file-explorer") : Quickshell.iconPath("windows-like-file-explorer", "system-file-manager")
    return root.footerIcon({ act: "settings" })
  }

  function openFolder(id) {
    if (id === "settings")
      return root.openSettings()
    root.close()
    if (id === "explorer") {
      Quickshell.execDetached(["sh", "-c", "command -v windows-like-settings >/dev/null && exec uwsm-app -- windows-like-settings --file-explorer || exec xdg-open \"$HOME\""])
      return
    }
    var f = root.folderChoices.filter(function(c) { return c.id === id })[0]
    // xdg-user-dir says where each one is (Downloads in another language…).
    Quickshell.execDetached(["sh", "-c", "d=$HOME; [ -n \"$1\" ] && d=$(xdg-user-dir \"$1\" 2>/dev/null || echo \"$HOME\"); exec xdg-open \"$d\"", "sh", f && f.dir ? f.dir : ""])
  }

  function openFile(path) {
    root.close()
    Quickshell.execDetached(["xdg-open", path])
  }

  // A file's icon from the icon theme, by its type.
  function fileIcon(mime) {
    var name = String(mime || "").replace("/", "-")
    return Quickshell.iconPath(name !== "" ? name : "text-x-generic", "text-x-generic")
  }

  // ---------- Actions ----------

  function launch(entry) {
    if (!entry)
      return
    if (root.host)
      root.host.launch(entry.id)
    root.close()
  }

  function togglePin(listName, entry) {
    if (root.host && entry)
      root.host.togglePin(listName, entry.id)
  }

  function power(action) {
    var commands = {
      lock: ["omarchy-system-lock"],
      suspend: ["systemctl", "suspend"],
      logout: ["omarchy-system", "logout"],
      reboot: ["omarchy-system", "reboot"],
      shutdown: ["omarchy-system", "shutdown"]
    }
    root.close()
    Quickshell.execDetached(commands[action])
  }

  function openSettings() {
    root.close()
    Quickshell.execDetached(["sh", "-c", "command -v windows-like-settings >/dev/null && exec uwsm-app -- windows-like-settings || exec omarchy-menu toggle setup"])
  }

  // ---------- App menu (right-click on an app) ----------
  //
  // As on Windows 11: Open, pin or unpin from Start and the taskbar, Open
  // file location, and for a Windows program Uninstall, which opens
  // Settings on the installed programs.

  function appMenuRows(e) {
    if (!e || !root.settings)
      return []
    var start = (root.settings.get("start.pinned", []) || []).indexOf(e.id) >= 0
    var bar = (root.settings.get("taskbar.pinned", []) || []).indexOf(e.id) >= 0
    var rows = [
      { id: "open", text: "Open", icon: root.menuIcons.open },
      { separator: true },
      { id: "pin", list: "start.pinned", text: start ? "Unpin from Start" : "Pin to Start", icon: root.menuIcons.start },
      { id: "pin", list: "taskbar.pinned", text: bar ? "Unpin from taskbar" : "Pin to taskbar", icon: root.menuIcons.pin },
      { separator: true },
      { id: "location", text: "Open file location", icon: root.menuIcons.folder }
    ]
    if (String(e.id).indexOf("windows-like-app-") === 0)
      rows.push({ id: "uninstall", text: "Uninstall", icon: root.menuIcons.remove })
    return rows
  }

  function appMenuChoose(row, entry) {
    if (!entry)
      return
    if (row.id === "open")
      root.launch(entry)
    else if (row.id === "pin")
      root.togglePin(row.list, entry)
    else if (row.id === "location")
      root.openFileLocation(entry)
    else if (row.id === "uninstall") {
      root.close()
      Quickshell.execDetached(["sh", "-c", "command -v windows-like-settings >/dev/null && exec uwsm-app -- windows-like-settings --page compatibility/programs"])
    }
  }

  // The folder the app's program is in (a Windows program's shortcut, a
  // script, the program itself), in Files; for an app that is only a
  // launcher's entry (a web app), the folder its desktop entry is in.
  function openFileLocation(entry) {
    var home = Quickshell.env("HOME")
    var script = 'id=$1; shift\n'
      + 'for c in "$@"; do\n'
      + '  case $c in /*) p=$c ;; *) p=$(command -v -- "$c") || continue ;; esac\n'
      + '  [ -e "$p" ] || continue\n'
      + '  p=$(readlink -f -- "$p")\n'
      + '  [ -d "$p" ] || p=$(dirname -- "$p")\n'
      + '  exec xdg-open "$p"\n'
      + 'done\n'
      + 'for d in "${XDG_DATA_HOME:-$HOME/.local/share}/applications" /usr/local/share/applications /usr/share/applications; do\n'
      + '  [ -e "$d/$id.desktop" ] && exec xdg-open "$d"\n'
      + 'done\n'
    root.close()
    Quickshell.execDetached(["sh", "-c", script, "sh", String(entry.id)].concat(Model.fileLocations(entry.command || [], home)))
  }

  // What the right-click menu is of: an app, or a recommended file's path.
  property var menuOf: null

  function openPinMenu(entry, item, mouse) {
    if (!entry)
      return
    root.menuOf = { entry: entry }
    appMenu.show(root.appMenuRows(entry), item, mouse.x, mouse.y)
  }
  function openFileMenu(path, item, mouse) {
    root.menuOf = { path: path }
    appMenu.show([
      { id: "open", text: "Open", icon: root.menuIcons.open },
      { id: "location", text: "Open file location", icon: root.menuIcons.folder }
    ], item, mouse.x, mouse.y)
  }
  // Line icons, as File Explorer's menus have them (app/src/FeIcons.js).
  readonly property var menuIcons: ({
    open: "M4 6h6l2 2h8v10a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1z M12 12h5 M15 9.5l2.5 2.5-2.5 2.5",
    start: "M4 4h7v7H4z M13 4h7v7h-7z M4 13h7v7H4z M16.5 13v7 M13 16.5h7",
    pin: "M9.5 3.5h5 M10.5 3.5v5L7.5 12h9l-3-3.5v-5 M12 12v8.5",
    folder: "M2.5 6.5a1 1 0 0 1 1-1h5.6l2 2.2h9.4a1 1 0 0 1 1 1v10.3a1 1 0 0 1-1 1h-17a1 1 0 0 1-1-1z",
    remove: "M4 7h16 M10 11v6 M14 11v6 M6 7l1 13a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1l1-13 M9 7V4h6v3"
  })
  function menuChosen(row) {
    var of = root.menuOf
    if (of && of.path && row.id === "open")
      root.openFile(of.path)
    else if (of && of.path) {
      // In File Explorer, with the file selected.
      root.close()
      Quickshell.execDetached(["sh", "-c", "command -v windows-like-settings >/dev/null && exec uwsm-app -- windows-like-settings --file-explorer \"$1\"; exec xdg-open \"$(dirname -- \"$1\")\"", "sh", of.path])
    } else if (of)
      root.appMenuChoose(row, of.entry)
  }

  // ---------- Dragging pinned apps into a new order ----------

  // The pinned tile being dragged (its index in pinnedApps), where it would
  // drop, and how far it has been carried. The other tiles step aside.
  property int pinDragFrom: -1
  property int pinDragTo: -1
  property point pinDragDelta: Qt.point(0, 0)

  // Where a tile at `index` sits in a grid of `columns`, cells `pitchX` by
  // `pitchY` apart.
  function pinCellAt(index, columns, pitchX, pitchY) {
    var i = index - root.pinOffset
    return Qt.point((i % columns) * pitchX, Math.floor(i / columns) * pitchY)
  }

  function movePinDrag(from, dx, dy, columns, pitchX, pitchY) {
    var n = root.pinnedApps.length
    var start = pinCellAt(from, columns, pitchX, pitchY)
    var col = Math.max(0, Math.min(columns - 1, Math.floor((start.x + dx + pitchX / 2) / pitchX)))
    var row = Math.max(0, Math.floor((start.y + dy + pitchY / 2) / pitchY))
    root.pinDragFrom = from
    root.pinDragDelta = Qt.point(dx, dy)
    root.pinDragTo = Math.max(root.pinOffset, Math.min(n - 1, root.pinOffset + row * columns + col))
  }

  function endPinDrag(commit) {
    var from = root.pinDragFrom
    var to = root.pinDragTo
    root.pinDragFrom = -1
    root.pinDragTo = -1
    root.pinDragDelta = Qt.point(0, 0)
    if (!commit || from < 0 || to < 0 || from === to || !root.settings)
      return
    var next = Model.move(root.pinnedApps.map(function(e) {
      return e.id
    }), from, to)
    var saved = root.settings.get("start.pinned", []) || []
    var pins = Model.reorderPinned(saved, next)
    if (JSON.stringify(pins) !== JSON.stringify(saved))
      root.settings.set("start.pinned", pins)
  }

  // Where a pinned tile shows while another is dragged: one cell along,
  // toward the gap the dragged tile left.
  function pinShift(index, columns, pitchX, pitchY) {
    var from = root.pinDragFrom
    var to = root.pinDragTo
    if (from < 0 || index === from)
      return Qt.point(0, 0)
    var shown = index
    if (from < to && index > from && index <= to)
      shown = index - 1
    else if (to < from && index >= to && index < from)
      shown = index + 1
    var a = pinCellAt(index, columns, pitchX, pitchY)
    var b = pinCellAt(shown, columns, pitchX, pitchY)
    return Qt.point(b.x - a.x, b.y - a.y)
  }

  // ---------- Pieces ----------

  // Settings is the Settings app's own gear, in the theme's colors (the
  // taskbar draws it); other icons come from the icon theme.
  function footerIcon(item) {
    if (item.act === "settings")
      return root.host ? root.host.iconFor({ icon: "windows-like-settings" }, "windows-like-settings") : Quickshell.iconPath("windows-like-settings", "preferences-system")
    return Quickshell.iconPath(item.icon, "application-x-executable")
  }

  // The power symbol, drawn in the theme's accent as Settings' gear and the
  // folders beside it are: the icon theme's is dark, and all but disappears
  // on a dark theme.
  component PowerGlyph: Canvas {
    id: power
    readonly property color ink: Commons.Color.accent
    readonly property real stroke: Math.max(1.6, width / 11)
    onInkChanged: requestPaint()
    onWidthChanged: requestPaint()
    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      ctx.strokeStyle = ink
      ctx.lineWidth = stroke
      ctx.lineCap = "round"
      var c = width / 2
      var r = width / 2 - stroke
      // The ring, open at the top, and the line through the opening.
      ctx.beginPath()
      ctx.arc(c, c + stroke * 0.3, r, -Math.PI / 2 + 0.75, -Math.PI / 2 - 0.75 + 2 * Math.PI, false)
      ctx.stroke()
      ctx.beginPath()
      ctx.moveTo(c, stroke / 2)
      ctx.lineTo(c, c)
      ctx.stroke()
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.menuFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component AppTile: Rectangle {
    id: tile
    required property var entry
    property string subtitle: ""
    property bool wide: false
    property bool current: false
    // A pinned tile (its index in pinnedApps) can be dragged to a new place
    // in its grid of `gridColumns`, cells `pitchX` by `pitchY` apart.
    property int pinIndex: -1
    property int gridColumns: 1
    property real pitchX: width
    property real pitchY: height
    readonly property bool held: pinIndex >= 0 && root.pinDragFrom === pinIndex
    readonly property point shift: held ? root.pinDragDelta : root.pinShift(pinIndex, gridColumns, pitchX, pitchY)
    signal activated()

    z: held ? 5 : 0
    opacity: held ? 0.85 : 1
    transform: Translate {
      x: tile.shift.x
      y: tile.shift.y
      Behavior on x {
        enabled: !tile.held && root.pinDragFrom >= 0
        NumberAnimation {
          duration: Style.duration(140)
          easing.type: Easing.OutCubic
        }
      }
      Behavior on y {
        enabled: !tile.held && root.pinDragFrom >= 0
        NumberAnimation {
          duration: Style.duration(140)
          easing.type: Easing.OutCubic
        }
      }
    }

    radius: Math.max(Style.cornerRadius, 6)
    color: tileMouse.pressed ? Style.pressedFill : (tileMouse.containsMouse || current ? Style.hoverFill : "transparent")

    Image {
      id: tileIcon
      width: tile.wide ? Style.space(28) : Style.space(32)
      height: width
      sourceSize.width: width * 2
      sourceSize.height: height * 2
      x: tile.wide ? Style.space(10) : Math.round((tile.width - width) / 2)
      y: tile.wide ? Math.round((tile.height - height) / 2) : Style.space(12)
      source: root.iconOf(tile.entry)
      // Only a file loads off the main thread: an image://icon/ URL makes
      // Quickshell draw a QIcon into a QPixmap, which Qt allows only on the
      // main thread, and the shell crashes when it happens off it.
      asynchronous: String(source).indexOf("file:") === 0
    }

    Column {
      visible: tile.wide
      anchors.left: tileIcon.right
      anchors.leftMargin: Style.space(10)
      anchors.right: parent.right
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      Label {
        width: parent.width
        text: root.nameOf(tile.entry)
      }
      Label {
        width: parent.width
        visible: tile.subtitle !== ""
        text: tile.subtitle
        opacity: 0.6
        font.pixelSize: Style.font.caption
      }
    }

    Label {
      visible: !tile.wide
      anchors.top: tileIcon.bottom
      anchors.topMargin: Style.space(6)
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.leftMargin: Style.space(4)
      anchors.rightMargin: Style.space(4)
      horizontalAlignment: Text.AlignHCenter
      text: root.nameOf(tile.entry)
      font.pixelSize: Style.font.caption
    }

    MouseArea {
      id: tileMouse
      // Where the press was, in the grid: the tile's own movement while
      // dragged doesn't shift it.
      property point pressAt: Qt.point(0, 0)
      property bool suppressClick: false
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      cursorShape: tile.held ? Qt.ClosedHandCursor : Qt.PointingHandCursor
      preventStealing: tile.held
      onPressed: function(mouse) {
        suppressClick = false
        pressAt = mapToItem(tile.parent, mouse.x, mouse.y)
      }
      onPositionChanged: function(mouse) {
        if (tile.pinIndex < 0 || !(mouse.buttons & Qt.LeftButton))
          return
        var p = mapToItem(tile.parent, mouse.x, mouse.y)
        var dx = p.x - pressAt.x
        var dy = p.y - pressAt.y
        if (!tile.held && (root.pinDragFrom >= 0 || Math.abs(dx) + Math.abs(dy) < Style.space(8)))
          return
        appMenu.close()
        root.movePinDrag(tile.pinIndex, dx, dy, tile.gridColumns, tile.pitchX, tile.pitchY)
      }
      // Settled after the click is swallowed: a new order rebuilds the grid.
      onReleased: if (tile.held) {
        suppressClick = true
        Qt.callLater(root.endPinDrag, true)
      }
      onCanceled: if (tile.held) root.endPinDrag(false)
      onClicked: function(mouse) {
        if (suppressClick) {
          suppressClick = false
          return
        }
        if (mouse.button === Qt.RightButton)
          root.openPinMenu(tile.entry, tile, mouse)
        else
          tile.activated()
      }
    }
  }

  // A setting found by search: Settings' gear, its name, and where it is
  // ("System › Display").
  component SettingTile: Rectangle {
    id: setting
    required property var row
    property bool current: false
    signal activated()

    radius: Math.max(Style.cornerRadius, 6)
    color: settingMouse.pressed ? Style.pressedFill : (settingMouse.containsMouse || current ? Style.hoverFill : "transparent")

    Image {
      id: settingIcon
      width: Style.space(28)
      height: width
      sourceSize.width: width * 2
      sourceSize.height: height * 2
      x: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      source: root.footerIcon({ act: "settings" })
      asynchronous: String(source).indexOf("file:") === 0
    }
    Column {
      anchors.left: settingIcon.right
      anchors.leftMargin: Style.space(10)
      anchors.right: parent.right
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      Label {
        width: parent.width
        text: setting.row.title
      }
      Label {
        width: parent.width
        visible: text !== ""
        text: (setting.row.path || []).join(" › ")
        opacity: 0.6
        font.pixelSize: Style.font.caption
      }
    }
    MouseArea {
      id: settingMouse
      anchors.fill: parent
      hoverEnabled: true
      onClicked: setting.activated()
    }
  }

  // A recommended app or file: its icon, its name, and why (Recently
  // added, 14m ago).
  component RecTile: Rectangle {
    id: rec
    required property var item
    radius: Math.max(Style.cornerRadius, 6)
    color: recMouse.pressed ? Style.pressedFill : (recMouse.containsMouse ? Style.hoverFill : "transparent")
    Image {
      id: recIcon
      x: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(28)
      height: width
      sourceSize.width: width * 2
      sourceSize.height: height * 2
      source: rec.item.kind === "file" ? root.fileIcon(rec.item.mime) : root.iconOf(rec.item.entry)
      asynchronous: String(source).indexOf("file:") === 0
    }
    Column {
      anchors.left: recIcon.right
      anchors.leftMargin: Style.space(10)
      anchors.right: parent.right
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      Label {
        width: parent.width
        text: rec.item.kind === "file" ? rec.item.name : root.nameOf(rec.item.entry)
      }
      Label {
        width: parent.width
        visible: text !== ""
        text: rec.item.subtitle || ""
        opacity: 0.6
        font.pixelSize: Style.font.caption
      }
    }
    MouseArea {
      id: recMouse
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      cursorShape: Qt.PointingHandCursor
      onClicked: function(mouse) {
        if (mouse.button === Qt.RightButton && rec.item.kind === "file")
          root.openFileMenu(rec.item.path, rec, mouse)
        else if (mouse.button === Qt.RightButton)
          root.openPinMenu(rec.item.entry, rec, mouse)
        else if (rec.item.kind === "file")
          root.openFile(rec.item.path)
        else
          root.launch(rec.item.entry)
      }
    }
  }

  // A category of All: four of its apps in a square, its name under it.
  // The first three open with a click; the fourth corner shows how many
  // more there are, and anywhere else opens the whole group.
  component CategoryTile: Column {
    id: cat
    required property var group
    spacing: Style.space(6)
    Rectangle {
      id: catFace
      width: parent.width
      height: width
      radius: Math.max(Style.cornerRadius, 8)
      color: catMouse.containsMouse ? Style.hoverFill : Style.normalFill
      border.color: Style.normalBorderColor
      MouseArea {
        id: catMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.openGroup = cat.group
      }
      Grid {
        anchors.centerIn: parent
        columns: 2
        spacing: catFace.width * 0.12
        Repeater {
          model: cat.group.apps.slice(0, cat.group.apps.length > 4 ? 3 : 4)
          Image {
            required property var modelData
            width: catFace.width * 0.26
            height: width
            sourceSize.width: width * 2
            sourceSize.height: height * 2
            source: root.iconOf(modelData)
            asynchronous: String(source).indexOf("file:") === 0
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              acceptedButtons: Qt.LeftButton | Qt.RightButton
              onClicked: mouse => mouse.button === Qt.RightButton ? root.openPinMenu(parent.modelData, parent, mouse) : root.launch(parent.modelData)
            }
          }
        }
        // The rest, as four small icons, like Windows' folder corner.
        Grid {
          visible: cat.group.apps.length > 4
          columns: 2
          spacing: 2
          width: catFace.width * 0.26
          Repeater {
            model: cat.group.apps.length > 4 ? cat.group.apps.slice(3, 7) : []
            Image {
              required property var modelData
              width: (catFace.width * 0.26 - 2) / 2
              height: width
              sourceSize.width: width * 2
              sourceSize.height: height * 2
              source: root.iconOf(modelData)
              asynchronous: String(source).indexOf("file:") === 0
            }
          }
        }
      }
    }
    Label {
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      text: cat.group.title
      font.pixelSize: Style.font.caption
    }
  }

  // A small arrow to turn the pinned page.
  component PageArrow: Rectangle {
    id: arrow
    property bool up: true
    signal clicked()
    anchors.horizontalCenter: parent ? parent.horizontalCenter : undefined
    width: Style.space(18)
    height: Style.space(18)
    radius: Math.max(Style.cornerRadius, 4)
    color: arrowMouse.containsMouse ? Style.hoverFill : "transparent"
    Behavior on opacity { NumberAnimation { duration: Style.duration(120) } }
    LineIcon {
      anchors.centerIn: parent
      size: Style.space(14)
      path: arrow.up ? "M6 15l6-6 6 6" : "M6 9l6 6 6-6"
    }
    MouseArea {
      id: arrowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: arrow.clicked()
    }
  }

  // A line icon from SVG path data on a 24 grid, in the menu's text color.
  component LineIcon: Shape {
    id: line
    property string path
    property real size: 20
    property color color: Commons.Color.popups.text
    width: size
    height: size
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
      strokeColor: line.color
      strokeWidth: 1.6 * 24 / line.size
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap
      joinStyle: ShapePath.RoundJoin
      scale: Qt.size(line.size / 24, line.size / 24)
      PathSvg { path: line.path }
    }
  }

  // A small menu of rows (power, your account, the view of All); a row
  // `checked` gets a tick.
  component PopupList: Rectangle {
    id: popup
    property var rows: []
    property string checked: ""
    signal chosen(var row)
    z: 10
    width: Style.space(220)
    height: popupColumn.implicitHeight + Style.space(12)
    radius: Math.max(Style.cornerRadius, 6)
    color: Commons.Color.popups.background
    border.color: Commons.Color.popups.border
    border.width: 1
    Column {
      id: popupColumn
      anchors.centerIn: parent
      width: parent.width - Style.space(12)
      Repeater {
        model: popup.rows
        Rectangle {
          required property var modelData
          readonly property bool separator: modelData.separator === true
          width: popupColumn.width
          height: separator ? Style.space(9) : Style.space(34)
          radius: Math.max(Style.cornerRadius, 4)
          color: !separator && rowMouse.containsMouse ? Style.hoverFill : "transparent"
          Rectangle {
            visible: parent.separator
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: 1
            color: Commons.Color.popups.text
            opacity: 0.15
          }
          Label {
            visible: !parent.separator
            anchors.verticalCenter: parent.verticalCenter
            x: Style.space(10)
            text: parent.modelData.text || ""
          }
          Label {
            visible: !parent.separator && popup.checked !== "" && parent.modelData.id === popup.checked
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: Style.space(10)
            text: "✓"
            color: Commons.Color.accent
          }
          MouseArea {
            id: rowMouse
            anchors.fill: parent
            enabled: !parent.separator
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: popup.chosen(parent.modelData)
          }
        }
      }
    }
  }

  component SectionTitle: Item {
    property alias text: title.text
    property string action: ""
    signal actionClicked()
    height: Style.space(30)
    Label {
      id: title
      anchors.verticalCenter: parent.verticalCenter
      font.bold: true
    }
    Rectangle {
      visible: parent.action !== ""
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: actionLabel.implicitWidth + Style.space(20)
      height: Style.space(24)
      radius: Math.max(Style.cornerRadius, 4)
      color: actionMouse.containsMouse ? Style.hoverFill : Style.normalFill
      Label {
        id: actionLabel
        anchors.centerIn: parent
        text: parent.parent.action
        font.pixelSize: Style.font.caption
      }
      MouseArea {
        id: actionMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: parent.parent.actionClicked()
      }
    }
  }

  component AllAppsList: ListView {
    id: list
    clip: true
    model: root.allRows
    boundsBehavior: Flickable.StopAtBounds
    Connections {
      target: root
      function onOpenChanged() {
        if (root.open)
          list.positionViewAtBeginning()
      }
    }
    delegate: Item {
      id: row
      required property var modelData
      width: list.width
      height: row.modelData.header !== undefined ? Style.space(30) : Style.space(40)
      Label {
        visible: row.modelData.header !== undefined
        anchors.verticalCenter: parent.verticalCenter
        x: Style.space(10)
        text: row.modelData.header || ""
        color: Commons.Color.accent
        font.bold: true
      }
      AppTile {
        visible: row.modelData.app !== undefined
        anchors.fill: parent
        entry: row.modelData.app || null
        wide: true
        onActivated: root.launch(row.modelData.app)
      }
    }
  }

  // ---------- Layout ----------

  Item {
    id: card
    anchors.fill: parent

    Keys.onPressed: function(event) {
      if (appMenu.key(event)) {
        event.accepted = true
      } else if (event.key === Qt.Key_Escape) {
        if (root.powerOpen || root.accountOpen || root.viewMenuOpen || root.openGroup) {
          root.closeMenus()
        } else if (root.query === "" && root.page !== "home" && !root.classic && (root.view !== "all" || root.page === "recommended"))
          root.page = "home"
        else
          root.close()
        event.accepted = true
      } else if (root.query !== "" && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
        var n = root.resultCount
        if (n > 0)
          root.selected = (root.selected + (event.key === Qt.Key_Down ? 1 : n - 1)) % n
        event.accepted = true
      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
        if (root.query !== "" && root.resultCount > 0)
          root.activateResult(Math.min(root.selected, root.resultCount - 1))
        event.accepted = true
      }
    }

    // Search
    Rectangle {
      id: searchBox
      x: root.classic ? Style.space(56) : 0
      width: parent.width - x
      height: Style.space(38)
      radius: Math.max(Style.cornerRadius, 6)
      color: Style.normalFill
      border.color: search.activeFocus ? Commons.Color.accent : Style.normalBorderColor
      border.width: 1

      Label {
        anchors.verticalCenter: parent.verticalCenter
        x: Style.space(14)
        visible: search.text === ""
        text: root.settingsAppThere ? (root.showFiles ? "Search for apps, settings, and documents" : "Search for apps and settings") : "Search for apps"
        opacity: 0.55
      }
      FilterInput {
        id: search
        keyHandler: card
        anchors.verticalCenter: parent.verticalCenter
        x: Style.space(14)
        width: parent.width - Style.space(28)
        color: Commons.Color.popups.text
        font.family: Style.font.menuFamily
        font.pixelSize: Style.font.body
        onTextChanged: {
          root.query = text
          root.selected = 0
        }
      }
    }

    // Search results (either style): as many as there is room for above the
    // footer, the rest by scrolling or with the arrows.
    Flickable {
      id: resultsView
      visible: root.query !== ""
      anchors.top: searchBox.bottom
      anchors.topMargin: Style.space(14)
      anchors.bottom: root.classic ? parent.bottom : footer.top
      anchors.bottomMargin: Style.space(6)
      x: searchBox.x
      width: searchBox.width
      clip: true
      contentHeight: resultsColumn.implicitHeight
      boundsBehavior: Flickable.StopAtBounds
      // The one the arrows are on in view; the first with the title over it.
      function showSelected() {
        if (root.selected === 0) {
          contentY = 0
          return
        }
        for (var i = 0; i < resultsColumn.children.length; i++) {
          var row = resultsColumn.children[i]
          if (row.current !== true)
            continue
          if (row.y < contentY)
            contentY = row.y
          else if (row.y + row.height > contentY + height)
            contentY = row.y + row.height - height
          return
        }
      }
      Connections {
        target: root
        function onSelectedChanged() { Qt.callLater(resultsView.showSelected) }
        function onQueryChanged() { resultsView.contentY = 0 }
      }
      Column {
        id: resultsColumn
        width: parent.width
        spacing: Style.space(2)
        SectionTitle {
          width: parent.width
          visible: root.bestCount + root.results.length > 0 || root.docResults.length === 0
          text: root.bestCount + root.results.length === 1 ? "Best match" : root.bestCount + root.results.length ? "Best matches" : root.settingsAppThere ? "Nothing matches" : "No apps match"
        }
        Repeater {
          model: root.bestSetting ? [root.bestSetting] : []
          SettingTile {
            required property var modelData
            width: parent.width
            height: Style.space(42)
            row: modelData
            current: root.selected === 0
            onActivated: root.openSetting(modelData)
          }
        }
        Repeater {
          model: root.results
          AppTile {
            required property var modelData
            required property int index
            width: parent.width
            height: Style.space(42)
            wide: true
            entry: modelData
            current: root.bestCount + index === root.selected
            onActivated: root.launch(modelData)
          }
        }
        SectionTitle {
          width: parent.width
          visible: root.settingResults.length > 0
          text: "Settings"
        }
        Repeater {
          model: root.settingResults
          SettingTile {
            required property var modelData
            required property int index
            width: parent.width
            height: Style.space(42)
            row: modelData
            current: root.bestCount + root.results.length + index === root.selected
            onActivated: root.openSetting(modelData)
          }
        }
        SectionTitle {
          width: parent.width
          visible: root.docResults.length > 0
          text: "Documents"
        }
        Repeater {
          model: root.docResults
          Rectangle {
            required property var modelData
            required property int index
            readonly property bool current: root.bestCount + root.results.length + root.settingResults.length + index === root.selected
            width: parent.width
            height: Style.space(42)
            radius: Math.max(Style.cornerRadius, 6)
            color: docMouse.containsMouse || current ? Style.hoverFill : "transparent"
            Image {
              id: docIcon
              x: Style.space(10)
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(28)
              height: width
              sourceSize.width: width * 2
              sourceSize.height: height * 2
              source: root.fileIcon(parent.modelData.mime)
            }
            Column {
              anchors.left: docIcon.right
              anchors.leftMargin: Style.space(10)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              Label { width: parent.width; text: parent.parent.modelData.name }
              Label {
                width: parent.width
                text: parent.parent.modelData.path.replace(Quickshell.env("HOME"), "~")
                opacity: 0.6
                font.pixelSize: Style.font.caption
                elide: Text.ElideMiddle
              }
            }
            MouseArea {
              id: docMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.openFile(parent.modelData.path)
            }
          }
        }
      }
    }

    // ----- Windows 11: the original Start (pinned pages, then Recommended) -----
    Item {
      id: home
      visible: !root.classic && !root.newStart && root.query === ""
      anchors.top: searchBox.bottom
      anchors.topMargin: Style.space(14)
      anchors.bottom: footer.top
      anchors.bottomMargin: Style.space(10)
      width: parent.width
      clip: true

      // Pinned, then Recommended
      Column {
        id: homePage
        visible: opacity > 0
        opacity: root.page === "home" ? 1 : 0
        Behavior on opacity {
          enabled: root.pageMotion
          NumberAnimation {
            duration: Style.duration(root.animated ? 200 : 0)
            easing.type: Easing.OutCubic
          }
        }
        transform: Translate {
          x: (1 - homePage.opacity) * -Style.space(40)
        }
        width: parent.width
        spacing: Style.space(6)

        SectionTitle {
          width: parent.width
          text: "Pinned"
          action: "All apps  ›"
          onActionClicked: root.page = "all"
        }
        // A page of pins at a time, the dots beside it saying which; the
        // wheel turns the page, as on Windows.
        Item {
          width: parent.width
          height: pinnedPages.height
          // The pages one under another; turning slides them, as Windows does.
          Item {
            id: pinnedPages
            readonly property int columns: root.rows.pinColumns
            readonly property real cell: width / columns
            readonly property real pitch: Style.space(84)
            readonly property int rowsShown: Math.max(1, Math.min(root.rows.pins, Math.ceil(root.pinnedApps.length / columns)))
            readonly property bool turning: Math.abs(pinnedStrip.y + root.pinPage * height) > 0.5
            width: parent.width - Style.space(20)
            height: rowsShown * pitch
            // Only while a page turns, so a tile can be dragged past the edge.
            clip: turning
            Item {
              id: pinnedStrip
              width: parent.width
              y: -root.pinPage * pinnedPages.height
              Behavior on y {
                enabled: root.pageMotion
                NumberAnimation {
                  duration: Style.duration(root.animated ? 250 : 0)
                  easing.type: Easing.OutCubic
                }
              }
              Repeater {
                model: root.pinPages
                Grid {
                  id: pinnedGrid
                  required property int index
                  readonly property int firstPin: index * root.pinsPerPage
                  y: index * pinnedPages.height
                  width: parent.width
                  columns: pinnedPages.columns
                  visible: index === root.pinPage || pinnedPages.turning
                  Repeater {
                    model: root.pinnedApps.slice(pinnedGrid.firstPin, pinnedGrid.firstPin + root.pinsPerPage)
                    AppTile {
                      required property var modelData
                      required property int index
                      width: pinnedPages.cell
                      height: pinnedPages.pitch
                      entry: modelData
                      pinIndex: pinnedGrid.firstPin + index
                      gridColumns: pinnedPages.columns
                      pitchX: pinnedPages.cell
                      pitchY: pinnedPages.pitch
                      onActivated: root.launch(modelData)
                    }
                  }
                }
              }
            }
          }
          HoverHandler { id: pinsHover }
          // Up and down beside the dots while the pointer is over the pins,
          // as Windows shows them, to turn the page.
          Column {
            visible: root.pinPages > 1
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)
            PageArrow {
              up: true
              opacity: pinsHover.hovered && root.pinPage > 0 ? 1 : 0
              enabled: root.pinPage > 0
              onClicked: root.pinPage--
            }
            Item { width: 1; height: Style.space(2) }
            Column {
              anchors.horizontalCenter: parent.horizontalCenter
              spacing: Style.space(6)
              Repeater {
              model: root.pinPages
              Rectangle {
                required property int index
                width: Style.space(5)
                height: width
                radius: width / 2
                color: Commons.Color.popups.text
                opacity: index === root.pinPage ? 0.9 : 0.3
                MouseArea {
                  anchors.fill: parent
                  anchors.margins: -Style.space(4)
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.pinPage = parent.index
                }
              }
            }
            }
            Item { width: 1; height: Style.space(2) }
            PageArrow {
              up: false
              opacity: pinsHover.hovered && root.pinPage < root.pinPages - 1 ? 1 : 0
              enabled: root.pinPage < root.pinPages - 1
              onClicked: root.pinPage++
            }
          }
          WheelHandler {
            enabled: root.pinPages > 1
            // A mouse alone unless told otherwise.
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: function(event) { root.scrollPins(event.angleDelta.y) }
          }
        }
        Label {
          visible: root.pinnedApps.length === 0
          width: parent.width
          wrapMode: Text.WordWrap
          opacity: 0.6
          text: "Right-click an app in All apps to pin it here."
        }

        Item {
          width: 1
          height: Style.space(10)
        }

        SectionTitle {
          visible: root.recommendedAll.length > 0
          width: parent.width
          text: "Recommended"
          action: root.recommendedAll.length > recGrid.shown ? "More  ›" : ""
          onActionClicked: root.page = "recommended"
        }
        Grid {
          id: recGrid
          columns: root.rows.recColumns
          width: parent.width
          // As many rows as the layout gives Recommended, whole rows only,
          // in the room left above the footer.
          readonly property int rowHeight: Style.space(52)
          readonly property int room: Math.max(0, Math.floor((home.height - y) / rowHeight))
          readonly property int shown: Math.min(room, root.rows.recs) * columns
          Repeater {
            model: root.recommendedAll.slice(0, recGrid.shown)
            RecTile {
              required property var modelData
              width: recGrid.width / recGrid.columns
              height: recGrid.rowHeight
              item: modelData
            }
          }
        }
      }

      // All apps
      Item {
        id: allPage
        visible: opacity > 0
        opacity: root.page === "all" ? 1 : 0
        Behavior on opacity {
          enabled: root.pageMotion
          NumberAnimation {
            duration: Style.duration(root.animated ? 200 : 0)
            easing.type: Easing.OutCubic
          }
        }
        transform: Translate {
          x: (1 - allPage.opacity) * Style.space(40)
        }
        anchors.fill: parent
        SectionTitle {
          id: allTitle
          width: parent.width
          text: "All apps"
          action: "‹  Back"
          onActionClicked: root.page = "home"
        }
        AllAppsList {
          anchors.top: allTitle.bottom
          anchors.bottom: parent.bottom
          width: parent.width
        }
      }
    }

    // ----- Windows 11, the 2025 Start: one scrolling page -----
    //
    // Pinned (its first rows, or all with Show all), Recommended (Show all
    // for the rest), then All apps by category, in a grid, or as a list.
    Flickable {
      id: newHome
      visible: root.newStart && root.query === "" && root.page !== "recommended"
      anchors.top: searchBox.bottom
      anchors.topMargin: Style.space(10)
      anchors.bottom: footer.top
      anchors.bottomMargin: Style.space(6)
      width: parent.width
      clip: true
      contentHeight: newColumn.implicitHeight + Style.space(10)
      boundsBehavior: Flickable.StopAtBounds
      Connections {
        target: root
        function onOpenChanged() {
          if (root.open)
            newHome.contentY = 0
        }
      }

      Column {
        id: newColumn
        width: parent.width
        spacing: Style.space(4)

        SectionTitle {
          width: parent.width
          text: "Pinned"
          action: root.pinnedApps.length > root.rows.pins * root.rows.pinColumns ? (root.showAllPins ? "Show less  ⌃" : "Show all  ⌄") : ""
          onActionClicked: root.showAllPins = !root.showAllPins
        }
        Grid {
          id: newPins
          columns: root.rows.pinColumns
          width: parent.width
          readonly property real cell: width / columns
          readonly property real pitch: Style.space(80)
          Repeater {
            model: root.showAllPins ? root.pinnedApps : root.pinnedApps.slice(0, root.rows.pins * root.rows.pinColumns)
            AppTile {
              required property var modelData
              required property int index
              width: newPins.cell
              height: newPins.pitch
              entry: modelData
              pinIndex: index
              gridColumns: newPins.columns
              pitchX: newPins.cell
              pitchY: newPins.pitch
              onActivated: root.launch(modelData)
            }
          }
        }
        Label {
          visible: root.pinnedApps.length === 0
          width: parent.width
          wrapMode: Text.WordWrap
          opacity: 0.6
          text: "Right-click an app below to pin it here."
        }

        Item { width: 1; height: Style.space(8) }
        SectionTitle {
          visible: root.recommendedAll.length > 0
          width: parent.width
          text: "Recommended"
          action: root.recommendedAll.length > root.rows.recs * root.rows.recColumns ? "Show all  ›" : ""
          onActionClicked: root.page = "recommended"
        }
        Grid {
          id: newRecs
          visible: root.recommendedAll.length > 0
          columns: root.rows.recColumns
          width: parent.width
          Repeater {
            model: root.recommendedAll.slice(0, root.rows.recs * root.rows.recColumns)
            RecTile {
              required property var modelData
              width: newRecs.width / newRecs.columns
              height: Style.space(52)
              item: modelData
            }
          }
        }

        Item { width: 1; height: Style.space(8) }
        SectionTitle {
          id: allHeading
          width: parent.width
          text: "All"
          action: "View: " + ({ category: "Category", grid: "Grid", list: "List" })[root.allView] + "  ⌄"
          onActionClicked: root.viewMenuOpen = !root.viewMenuOpen
        }

        // Category: a tile of four icons for each group; a click on one of
        // the first three opens that app, anywhere else the whole group.
        Grid {
          id: catGrid
          visible: root.allView === "category"
          columns: 4
          width: parent.width
          spacing: Style.space(12)
          readonly property real cell: (width - spacing * (columns - 1)) / columns
          Repeater {
            model: root.allView === "category" ? root.appGroups : []
            CategoryTile {
              required property var modelData
              width: catGrid.cell
              group: modelData
            }
          }
        }

        // Grid: every app, A to Z.
        Flow {
          id: letterGrid
          visible: root.allView === "grid"
          width: parent.width
          readonly property real cell: width / 6
          Repeater {
            model: root.allView === "grid" ? root.allRows.filter(function(r) { return r.app !== undefined }) : []
            AppTile {
              required property var modelData
              width: letterGrid.cell
              height: Style.space(80)
              entry: modelData.app
              onActivated: root.launch(modelData.app)
            }
          }
        }

        // List: the most used first (with it on), then A to Z.
        Column {
          visible: root.allView === "list"
          width: parent.width
          SectionTitle {
            visible: root.mostUsedApps.length > 0
            width: parent.width
            text: "Most used"
          }
          Repeater {
            model: root.allView === "list" ? root.mostUsedApps : []
            AppTile {
              required property var modelData
              width: parent.width
              height: Style.space(40)
              wide: true
              entry: modelData
              onActivated: root.launch(modelData)
            }
          }
          Repeater {
            model: root.allView === "list" ? root.allRows : []
            Item {
              required property var modelData
              width: parent.width
              height: modelData.header !== undefined ? Style.space(30) : Style.space(40)
              Label {
                visible: parent.modelData.header !== undefined
                anchors.verticalCenter: parent.verticalCenter
                x: Style.space(10)
                text: parent.modelData.header || ""
                color: Commons.Color.accent
                font.bold: true
              }
              AppTile {
                visible: parent.modelData.app !== undefined
                anchors.fill: parent
                entry: parent.modelData.app || null
                wide: true
                onActivated: root.launch(parent.modelData.app)
              }
            }
          }
        }
      }
    }

    // Recommended in full (More, or Show all), for either Windows 11 Start.
    Item {
      visible: !root.classic && root.query === "" && root.page === "recommended"
      anchors.top: searchBox.bottom
      anchors.topMargin: Style.space(14)
      anchors.bottom: footer.top
      anchors.bottomMargin: Style.space(10)
      width: parent.width
      SectionTitle {
        id: recTitle
        width: parent.width
        text: "Recommended"
        action: "‹  Back"
        onActionClicked: root.page = "home"
      }
      Flickable {
        anchors.top: recTitle.bottom
        anchors.bottom: parent.bottom
        width: parent.width
        clip: true
        contentHeight: allRecs.height
        boundsBehavior: Flickable.StopAtBounds
        Grid {
          id: allRecs
          columns: root.newStart ? 3 : 2
          width: parent.width
          Repeater {
            model: root.recommendedAll
            RecTile {
              required property var modelData
              width: allRecs.width / allRecs.columns
              height: Style.space(52)
              item: modelData
            }
          }
        }
      }
    }

    // ----- Classic -----
    Item {
      visible: root.classic && root.query === ""
      anchors.top: searchBox.bottom
      anchors.topMargin: Style.space(10)
      anchors.bottom: parent.bottom
      x: Style.space(56)
      width: parent.width - x

      AllAppsList {
        id: classicList
        width: Math.round(parent.width * 0.55)
        height: parent.height
      }

      Column {
        anchors.left: classicList.right
        anchors.leftMargin: Style.space(10)
        anchors.right: parent.right
        spacing: Style.space(6)
        SectionTitle {
          width: parent.width
          text: "Pinned"
        }
        Grid {
          id: tiles
          columns: 3
          width: parent.width
          spacing: Style.space(4)
          readonly property real cell: (width - spacing * (columns - 1)) / columns
          Repeater {
            model: root.pinnedApps
            AppTile {
              required property var modelData
              required property int index
              width: tiles.cell
              height: tiles.cell
              color: Commons.Util.alpha(Commons.Color.accent, 0.18)
              entry: modelData
              pinIndex: index
              gridColumns: tiles.columns
              pitchX: tiles.cell + tiles.spacing
              pitchY: tiles.cell + tiles.spacing
              onActivated: root.launch(modelData)
            }
          }
        }
      }
    }

    // Classic: user, settings and power down the left.
    Column {
      visible: root.classic
      anchors.bottom: parent.bottom
      width: Style.space(44)
      spacing: Style.space(4)
      Repeater {
        model: [
          { icon: "system-users", tip: Quickshell.env("USER") || "You", act: "" },
          { icon: "preferences-system", tip: "Settings", act: "settings" },
          { icon: "system-shutdown", tip: "Power", act: "power" }
        ]
        Rectangle {
          required property var modelData
          width: Style.space(44)
          height: width
          radius: Math.max(Style.cornerRadius, 4)
          color: sideMouse.containsMouse ? Style.hoverFill : "transparent"
          Image {
            visible: parent.modelData.act !== "power"
            anchors.centerIn: parent
            width: Style.space(22)
            height: width
            sourceSize.width: width * 2
            sourceSize.height: height * 2
            source: root.footerIcon(parent.modelData)
          }
          PowerGlyph {
            visible: parent.modelData.act === "power"
            anchors.centerIn: parent
            width: Style.space(20)
            height: width
          }
          MouseArea {
            id: sideMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (parent.modelData.act === "settings")
                root.openSettings()
              else if (parent.modelData.act === "power")
                root.powerOpen = !root.powerOpen
            }
          }
        }
      }
    }

    // Windows 11 footer: you on the left (Lock, Sign out, your account),
    // the folders chosen in Settings and power on the right.
    Rectangle {
      id: footer
      visible: !root.classic
      anchors.bottom: parent.bottom
      width: parent.width
      height: Style.space(52)
      color: "transparent"
      Rectangle {
        anchors.top: parent.top
        width: parent.width
        height: 1
        color: Commons.Color.popups.border
        opacity: 0.4
      }
      Rectangle {
        id: userButton
        anchors.verticalCenter: parent.verticalCenter
        x: -Style.space(6)
        width: userRow.implicitWidth + Style.space(16)
        height: Style.space(40)
        radius: Math.max(Style.cornerRadius, 4)
        color: userMouse.containsMouse || root.accountOpen ? Style.hoverFill : "transparent"
        Row {
          id: userRow
          anchors.verticalCenter: parent.verticalCenter
          x: Style.space(8)
          spacing: Style.space(10)
          ClippingRectangle {
            width: Style.space(30)
            height: width
            radius: width / 2
            color: Commons.Util.alpha(Commons.Color.accent, 0.25)
            Label {
              anchors.centerIn: parent
              visible: face.status !== Image.Ready
              text: String(Quickshell.env("USER") || "?").charAt(0).toUpperCase()
              font.bold: true
            }
            Image {
              id: face
              anchors.fill: parent
              source: root.faceUrl
              sourceSize.width: width * 2
              sourceSize.height: height * 2
              fillMode: Image.PreserveAspectCrop
              asynchronous: true
              visible: status === Image.Ready
            }
          }
          Label {
            anchors.verticalCenter: parent.verticalCenter
            text: Quickshell.env("USER") || ""
          }
        }
        MouseArea {
          id: userMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            root.powerOpen = false
            root.accountOpen = !root.accountOpen
          }
        }
      }
      Row {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(4)
        Repeater {
          model: root.footerFolders.concat([{ id: "power", tip: "Power" }])
          Rectangle {
            required property var modelData
            width: Style.space(36)
            height: width
            radius: Math.max(Style.cornerRadius, 4)
            color: footMouse.containsMouse || (modelData.id === "power" && root.powerOpen) ? Style.hoverFill : "transparent"
            Image {
              visible: parent.modelData.id === "settings" || parent.modelData.id === "explorer"
              anchors.centerIn: parent
              width: Style.space(20)
              height: width
              sourceSize.width: width * 2
              sourceSize.height: height * 2
              source: visible ? root.folderAppIcon(parent.modelData.id) : ""
            }
            LineIcon {
              visible: !!parent.modelData.path
              anchors.centerIn: parent
              size: Style.space(19)
              color: Commons.Color.accent
              path: parent.modelData.path || ""
            }
            PowerGlyph {
              visible: parent.modelData.id === "power"
              anchors.centerIn: parent
              width: Style.space(19)
              height: width
            }
            // The folder's name over it, as Windows' tooltip says it.
            Rectangle {
              visible: footMouse.containsMouse && !root.powerOpen
              anchors.bottom: parent.top
              anchors.bottomMargin: Style.space(6)
              anchors.horizontalCenter: parent.horizontalCenter
              width: tipLabel.implicitWidth + Style.space(14)
              height: Style.space(26)
              radius: Math.max(Style.cornerRadius, 4)
              color: Commons.Color.popups.background
              border.color: Commons.Color.popups.border
              Label {
                id: tipLabel
                anchors.centerIn: parent
                text: parent.parent.modelData.tip
                font.pixelSize: Style.font.caption
              }
            }
            MouseArea {
              id: footMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                if (parent.modelData.id === "power") {
                  root.accountOpen = false
                  root.powerOpen = !root.powerOpen
                } else {
                  root.openFolder(parent.modelData.id)
                }
              }
            }
          }
        }
      }
    }

    // A click anywhere else in the menu closes an open menu (right-click,
    // power, your account, the view of All, a category), as menus do on
    // Windows; it does nothing else.
    MouseArea {
      anchors.fill: parent
      visible: root.powerOpen || root.accountOpen || root.viewMenuOpen
      z: 9
      acceptedButtons: Qt.AllButtons
      onPressed: function(mouse) {
        root.closeMenus()
        mouse.accepted = true
      }
      onWheel: function(wheel) {
        root.closeMenus()
      }
    }

    // Power choices, over the bottom right of the menu (classic: beside
    // its power button, with Lock and Sign out, which Windows 11 keeps
    // under your name).
    PopupList {
      visible: root.powerOpen
      anchors.bottom: parent.bottom
      anchors.bottomMargin: root.classic ? 0 : footer.height
      x: root.classic ? Style.space(52) : parent.width - width
      rows: (root.classic ? [{ id: "lock", text: "Lock" }, { id: "logout", text: "Sign out" }, { separator: true }] : [])
        .concat([{ id: "suspend", text: "Sleep" }, { id: "shutdown", text: "Shut down" }, { id: "reboot", text: "Restart" }])
      onChosen: function(row) { root.power(row.id) }
    }

    // Your account: its settings, Lock and Sign out.
    PopupList {
      visible: root.accountOpen
      anchors.bottom: parent.bottom
      anchors.bottomMargin: footer.height
      x: 0
      rows: [{ id: "account", text: "Change account settings" }, { separator: true },
             { id: "lock", text: "Lock" }, { id: "logout", text: "Sign out" }]
      onChosen: function(row) {
        if (row.id === "account") {
          root.close()
          Quickshell.execDetached(["sh", "-c", "command -v windows-like-settings >/dev/null && exec uwsm-app -- windows-like-settings --page accounts"])
        } else {
          root.power(row.id)
        }
      }
    }

    // How All shows the apps.
    PopupList {
      visible: root.viewMenuOpen
      x: parent.width - width
      y: Math.max(0, Math.min(newHome.y + allHeading.y - newHome.contentY + allHeading.height, card.height - height))
      rows: [{ id: "category", text: "Category" }, { id: "grid", text: "Grid" }, { id: "list", text: "List" }]
      checked: root.allView
      onChosen: function(row) {
        root.viewMenuOpen = false
        if (root.settings)
          root.settings.set("start.allView", row.id)
      }
    }

    // A category's apps, over a dimmed Start, as Windows opens a group: its
    // name and every app in it, four across, scrolling when there are many.
    // A click outside closes it, as does Esc.
    Rectangle {
      z: 10
      visible: root.openGroup !== null
      anchors.fill: parent
      radius: Math.max(Style.cornerRadius, 8)
      color: Qt.rgba(0, 0, 0, 0.35)
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: root.openGroup = null
        onWheel: function(wheel) { wheel.accepted = true }
      }
      Rectangle {
        id: groupPanel
        anchors.centerIn: parent
        width: Math.min(parent.width - Style.space(40), Style.space(520))
        readonly property int columns: 4
        readonly property real cell: Style.space(88)
        readonly property int count: root.openGroup ? root.openGroup.apps.length : 0
        readonly property real gridHeight: Math.ceil(count / columns) * cell
        height: Math.min(parent.height - Style.space(40), Style.space(60) + gridHeight + Style.space(14))
        radius: Math.max(Style.cornerRadius, 8)
        color: Commons.Color.popups.background
        border.color: Commons.Color.popups.border
        border.width: 1
        // Clicks on the panel stay in it.
        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.AllButtons
        }
        Label {
          id: groupTitle
          x: Style.space(18)
          y: Style.space(16)
          width: parent.width - Style.space(36)
          text: root.openGroup ? root.openGroup.title : ""
          font.bold: true
          font.pixelSize: Style.font.body + 2
        }
        Flickable {
          x: Style.space(10)
          y: groupTitle.y + groupTitle.height + Style.space(12)
          width: parent.width - Style.space(20)
          height: parent.height - y - Style.space(10)
          contentHeight: groupGrid.height
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          Grid {
            id: groupGrid
            columns: groupPanel.columns
            width: parent.width
            Repeater {
              model: root.openGroup ? root.openGroup.apps : []
              AppTile {
                required property var modelData
                width: groupGrid.width / groupGrid.columns
                height: groupPanel.cell
                entry: modelData
                onActivated: root.launch(modelData)
              }
            }
          }
        }
      }
    }

    // Right-click on an app, or a recommended file.
    ShellMenu {
      id: appMenu
      panelOpen: root.open
      onChosen: row => root.menuChosen(row)
    }
  }
}
