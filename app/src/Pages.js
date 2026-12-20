.pragma library

// Settings' own pages (the areas' are in areas/<name>/Pages.js): each page's
// id, which --page, search and navigate() open, and its file. A page says its
// own title and parent (SettingsPage.parentId).
var sources = {
    "home": "HomePage.qml",
    "display": "DisplayPage.qml",
    "plugin": "PluginPage.qml",
    "package": "PackagePage.qml",
    "package/taskbar": "TaskbarPage.qml",
    "package/snapping": "SnappingPage.qml",
    "package/windows": "WindowsPage.qml",
    "compatibility": "CompatibilityPage.qml",
    "compatibility/versions": "CompatVersionsPage.qml",
    "compatibility/programs": "CompatProgramsPage.qml",
    "compatibility/files": "CompatFilesPage.qml",
    "compatibility/program": "CompatProgramPage.qml",
    "compatibility/environments": "CompatEnvironmentsPage.qml"
}
