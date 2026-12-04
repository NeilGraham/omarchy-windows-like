.pragma library

// Task Manager's line icons, as SVG path data on a 24 × 24 grid (Icon.qml).
var menu = "M4 7h16 M4 12h16 M4 17h16"
var processes = "M4 4h7v7H4z M13 4h7v7h-7z M4 13h7v7H4z M13 13h7v7h-7z"
var performance = "M3 12h4l2.5-7 4 14 2.5-7h5"
var details = "M4 6h.01 M8 6h12 M4 12h.01 M8 12h12 M4 18h.01 M8 18h12"
var services = "M12 8.5a3.5 3.5 0 1 1 0 7a3.5 3.5 0 1 1 0-7z M12 2.5v3 M12 18.5v3 M2.5 12h3 M18.5 12h3 M5.3 5.3l2.1 2.1 M16.6 16.6l2.1 2.1 M5.3 18.7l2.1-2.1 M16.6 7.4l2.1-2.1"
var run = "M4 5h16a1 1 0 0 1 1 1v6 M3 6v12a1 1 0 0 0 1 1h8 M3 9h18 M18 15v6 M15 18h6"
var end = "M12 3a9 9 0 1 1 0 18a9 9 0 1 1 0-18z M5.7 5.7l12.6 12.6"
var chevronRight = "M9 5l7 7-7 7"
var chevronDown = "M5 9l7 7 7-7"
var up = "M6 14l6-6 6 6"
var down = "M6 10l6 6 6-6"
var app = "M4 5h16a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z M3 9h18"
var background = "M12 3a9 9 0 1 1 0 18a9 9 0 1 1 0-18z M12 9a3 3 0 1 1 0 6a3 3 0 1 1 0-6z"
var system = "M7 7h10v10H7z M10 3v4 M14 3v4 M10 17v4 M14 17v4 M3 10h4 M3 14h4 M17 10h4 M17 14h4"
var search = "M10.5 4a6.5 6.5 0 1 1 0 13a6.5 6.5 0 1 1 0-13z M15.5 15.5l5 5"
var close = "M6 6l12 12 M18 6L6 18"
var info = "M12 3a9 9 0 1 1 0 18a9 9 0 1 1 0-18z M12 11v6 M12 7.5v.5"
var start = "M8 5l11 7-11 7z"
var stop = "M6 6h12v12H6z"
var restart = "M20 12a8 8 0 1 1-2.3-5.7 M20 4v4.5h-4.5"

function forSection(section) {
    return { apps: app, background: background, system: system }[section] || background
}
