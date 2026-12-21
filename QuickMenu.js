.pragma library

// What Windows' Win + X menu lists here (QuickMenu.qml), and what each line
// starts. Free of QML, so tests can load it.

// key: the letter underlined, which picks the line. Only what has something
// behind it: with no Settings app, neither its pages nor the Run box.
function rows(settingsApp) {
  var all = [
    { id: "installed", text: "Installed apps", key: "p", app: true },
    { id: "power", text: "Power options", key: "o", app: true },
    { id: "system", text: "System", key: "y", app: true },
    { id: "about", text: "About this PC", key: "b", app: true },
    { id: "network", text: "Network connections", key: "w", app: true },
    { id: "storage", text: "Disk management", key: "k", app: true },
    { id: "terminal", text: "Terminal", key: "i" },
    { separator: true },
    { id: "taskmanager", text: "Task Manager", key: "t" },
    { id: "settings", text: "Settings", key: "n" },
    { id: "explorer", text: "File Explorer", key: "e" },
    { id: "search", text: "Search", key: "s" },
    { id: "run", text: "Run", key: "r", app: true },
    { separator: true },
    { id: "shutdown", text: "Shut down or sign out", key: "u", rows: [
      { id: "logout", text: "Sign out", key: "i" },
      { id: "suspend", text: "Sleep", key: "s" },
      { id: "poweroff", text: "Shut down", key: "u" },
      { id: "reboot", text: "Restart", key: "r" }
    ] },
    { id: "desktop", text: "Desktop", key: "d" },
    { separator: true },
    { id: "taskbar", text: "Taskbar options", key: "a" }
  ]
  return all.filter(function(r) { return settingsApp || !r.app })
}

function settingsPage(page) {
  return ["uwsm-app", "--", "windows-like-settings", "--page", page]
}

// The command for a line; null for those the taskbar does itself (Search,
// Desktop, Taskbar options).
function command(id, settingsApp) {
  var commands = {
    installed: settingsPage("apps/installed"),
    power: settingsPage("system/power"),
    system: settingsPage("system"),
    about: settingsPage("system/about"),
    network: settingsPage("network"),
    storage: settingsPage("system/storage"),
    terminal: ["omarchy-launch-terminal"],
    taskmanager: settingsApp ? ["uwsm-app", "--", "windows-like-settings", "--task-manager"] : ["omarchy-launch-tui", "btop"],
    settings: settingsApp ? ["uwsm-app", "--", "windows-like-settings"] : ["omarchy-menu", "toggle", "setup"],
    explorer: settingsApp ? ["uwsm-app", "--", "windows-like-settings", "--file-explorer"] : ["omarchy-launch-files"],
    run: ["uwsm-app", "--", "windows-like-settings", "--run"],
    logout: ["omarchy-system", "logout"],
    suspend: ["systemctl", "suspend"],
    poweroff: ["omarchy-system", "shutdown"],
    reboot: ["omarchy-system", "reboot"]
  }
  return commands[id] || null
}

// The line after (or before) one, past separators, round to the other end.
function step(rows, from, by) {
  for (var i = 1; i <= rows.length; i++) {
    var at = ((from < 0 && by < 0 ? 0 : from) + by * i + rows.length * 2) % rows.length
    if (!rows[at].separator)
      return at
  }
  return -1
}

function withKey(rows, key) {
  for (var i = 0; i < rows.length; i++)
    if (rows[i].key === String(key).toLowerCase())
      return i
  return -1
}

// "Shut down or sign out" with its letter underlined, for a Text's styled text.
function underlined(row) {
  var text = row.text || ""
  var at = text.toLowerCase().indexOf(row.key)
  return at < 0 ? text : text.slice(0, at) + "<u>" + text.charAt(at) + "</u>" + text.slice(at + 1)
}
