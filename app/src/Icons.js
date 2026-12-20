.pragma library

// Line icons as SVG path data on a 24 × 24 grid, drawn by Icon.qml.
var display = "M5 4h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z M9 21h6 M12 17v4"
var package_ = "M12 2.8l8 4.4v9.6l-8 4.4-8-4.4V7.2z M4 7.2l8 4.4 8-4.4 M12 11.6v9.6 M8 5l8 4.4"
var taskbar = "M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z M3 16h18 M8 18h2 M11 18h2 M14 18h2"
var snapping = "M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z M12 4v16 M12 12h9"
var tabs = "M3 10h18v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z M3 10V6a1 1 0 0 1 1-1h6v5 M10 5h5a1 1 0 0 1 1 1v4"
var search = "M10.5 4a6.5 6.5 0 1 1 0 13a6.5 6.5 0 1 1 0-13z M15.5 15.5l5 5"
var chevron = "M9 5l7 7-7 7"
var back = "M20 12H4 M10 6l-6 6 6 6"
var external = "M14 4h6v6 M20 4l-9 9 M19 14v4a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2h4"
var compatibility = "M4 5.2l7-1v7.3H4z M13 3.9l7-1v8.6h-7z M4 13.5h7v7.3l-7-1z M13 13.5h7v8.6l-7-1z"
var info = "M12 3a9 9 0 1 1 0 18a9 9 0 1 1 0-18z M12 11v6 M12 7.5v.5"

// The categories, two-tone: each a line drawing and, under it, the part
// filled in a lighter shade (`<name>Duo`), as Windows 11 colors its own.
var home = "M4 10.5L12 4l8 6.5V19a1 1 0 0 1-1 1h-4.5v-5.5h-5V20H5a1 1 0 0 1-1-1z"
var homeDuo = "M4 10.5L12 4l8 6.5V19a1 1 0 0 1-1 1h-4.5v-5.5h-5V20H5a1 1 0 0 1-1-1z"
var system = "M4.5 4h15A1.5 1.5 0 0 1 21 5.5v9a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 14.5v-9A1.5 1.5 0 0 1 4.5 4z M8.5 20h7 M12 16v4"
var systemDuo = "M5 6h14v8H5z"
var devices = "M7.5 7.5l9 8.5-4.5 4V4l4.5 4-9 8.5"
var devicesDuo = "M12 2.5a9.5 9.5 0 1 1 0 19a9.5 9.5 0 1 1 0-19z"
var network = "M2.5 9.5a14 14 0 0 1 19 0 M5.5 13a9.5 9.5 0 0 1 13 0 M8.5 16.5a5 5 0 0 1 7 0 M12 20h.01"
var networkDuo = "M12 20.5L2.8 9.6a14 14 0 0 1 18.4 0z"
var personalization = "M19.5 3.5c-3.5 1.5-7.5 5.5-9.5 9l2 2c3.5-2 7.5-6 9-9.5z M10 12.5c-2.5 0-4 1.5-4 4 0 1.5-1 2.5-2.5 3 3 1.5 8 1 8.5-5z"
var personalizationDuo = "M10 12.5c-2.5 0-4 1.5-4 4 0 1.5-1 2.5-2.5 3 3 1.5 8 1 8.5-5z"
var apps = "M4 4h6v6H4z M4 14h6v6H4z M14 14h6v6h-6z M17 2.6l4.4 4.4-4.4 4.4-4.4-4.4z"
var appsDuo = "M4 4h6v6H4z M4 14h6v6H4z M14 14h6v6h-6z"
var accounts = "M12 3.5a4 4 0 1 1 0 8a4 4 0 1 1 0-8z M4.5 20.5a7.5 7.5 0 0 1 15 0z"
var accountsDuo = "M4.5 20.5a7.5 7.5 0 0 1 15 0z M12 3.5a4 4 0 1 1 0 8a4 4 0 1 1 0-8z"
var time = "M12 3a9 9 0 1 1 0 18a9 9 0 1 1 0-18z M12 7v5l3.5 2.2"
var timeDuo = "M12 3a9 9 0 1 1 0 18a9 9 0 1 1 0-18z"
var gaming = "M7.5 7h9a4.5 4.5 0 0 1 4.4 5.4l-.9 4.4a2.4 2.4 0 0 1-4.2 1.1L14.2 16H9.8l-1.6 1.9A2.4 2.4 0 0 1 4 16.8l-.9-4.4A4.5 4.5 0 0 1 7.5 7z M7.5 10.2v3.6 M5.7 12h3.6 M15.5 10.8h.01 M17.5 13h.01"
var gamingDuo = "M7.5 7h9a4.5 4.5 0 0 1 4.4 5.4l-.9 4.4a2.4 2.4 0 0 1-4.2 1.1L14.2 16H9.8l-1.6 1.9A2.4 2.4 0 0 1 4 16.8l-.9-4.4A4.5 4.5 0 0 1 7.5 7z"
var accessibility = "M12 3a1.9 1.9 0 1 1 0 3.8a1.9 1.9 0 1 1 0-3.8z M4.5 8.8l7.5 1.6 7.5-1.6 M12 10.4v4.4 M12 14.8l-3.2 6.2 M12 14.8l3.2 6.2"
var accessibilityDuo = "M12 3a1.9 1.9 0 1 1 0 3.8a1.9 1.9 0 1 1 0-3.8z"
var privacy = "M12 2.8l7.5 3v5.7c0 4.5-3.2 8.4-7.5 9.7-4.3-1.3-7.5-5.2-7.5-9.7V5.8z"
var privacyDuo = "M12 2.8v18.4c-4.3-1.3-7.5-5.2-7.5-9.7V5.8z"
var updates = "M19.5 12a7.5 7.5 0 0 1-13 5.1 M4.5 12a7.5 7.5 0 0 1 13-5.1 M17.8 3.4v3.8H14 M6.2 20.6v-3.8H10"
var updatesDuo = "M12 4.5a7.5 7.5 0 1 1 0 15a7.5 7.5 0 1 1 0-15z"
var plugin = "M5 7.5h3.3a2.2 2.2 0 1 1 4.4 0H16v3.3a2.2 2.2 0 1 1 0 4.4V19.5H5v-3.8a2.2 2.2 0 1 0 0-4.4z"
var pluginDuo = "M5 7.5h3.3a2.2 2.2 0 1 1 4.4 0H16v3.3a2.2 2.2 0 1 1 0 4.4V19.5H5v-3.8a2.2 2.2 0 1 0 0-4.4z"
var edit = "M4 20h4l10.5-10.5a2.8 2.8 0 0 0-4-4L4 16z M13.5 6.5l4 4"
var check = "M5 12.5l4.5 4.5L19 7.5"
var warning = "M12 3.5l9.5 16.5h-19z M12 10v4.5 M12 17.3v.2"
var plus = "M12 5v14 M5 12h14"
var more = "M5.5 12h.01 M12 12h.01 M18.5 12h.01"
var menu = "M4 7h16 M4 12h16 M4 17h16"
var expand = "M6 9.5l6 6 6-6"

// This PC
var drive = "M3 14h18v5a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z M3 14l2.5-9h13L21 14 M17 17h.01"
var systemDrive = drive + " M10 7.5h1.6v1.6H10z M12.4 7.5H14v1.6h-1.6z M10 9.9h1.6v1.6H10z M12.4 9.9H14v1.6h-1.6z"
var usb = "M8 9h8v11a1 1 0 0 1-1 1H9a1 1 0 0 1-1-1z M9.5 9V3h5v6 M11 5.5h.01 M13 5.5h.01"
var sdcard = "M7 3h7l4 4v13a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z M9 3v4 M11.5 3v4 M14 3.5V7"
var optical = "M12 3a9 9 0 1 1 0 18a9 9 0 1 1 0-18z M12 9.5a2.5 2.5 0 1 1 0 5a2.5 2.5 0 1 1 0-5z"
var phone = "M8 2.5h8a1.5 1.5 0 0 1 1.5 1.5v16a1.5 1.5 0 0 1-1.5 1.5H8A1.5 1.5 0 0 1 6.5 20V4A1.5 1.5 0 0 1 8 2.5z M11 18.5h2"
var network = "M4 3h16a1 1 0 0 1 1 1v7a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z M17 7.5h.01 M12 12v5 M4 20h16 M12 17v3"
var folder = "M3 6a1 1 0 0 1 1-1h5l2 2h9a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z"
var documents = "M6 3h8l4 4v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z M14 3v4h4 M8.5 12h7 M8.5 15h7 M8.5 18h4"
var downloads = "M12 3v12 M7 10l5 5 5-5 M4 17v3h16v-3"
var music = "M9 18V5l11-2v13 M9 18a3 3 0 1 1-6 0a3 3 0 1 1 6 0z M20 16a3 3 0 1 1-6 0a3 3 0 1 1 6 0z"
var pictures = "M4 4h16a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z M3 16l5-5 5 5 3-3 5 5 M15.5 8.5h.01"
var videos = "M4 5h16a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z M10 9v6l5-3z"
var programs = "M4 4h7v7H4z M13 4h7v7h-7z M4 13h7v7H4z M13 13h7v7h-7z"
var refresh = "M20 12a8 8 0 1 1-2.3-5.7 M20 4v4.5h-4.5"
var close = "M6 6l12 12 M18 6L6 18"

// The icon for a This PC item (Drives' kind, or a folder's).
function forItem(item) {
    if (item.kind === "folder")
        return { desktop: display, documents: documents, downloads: downloads, music: music,
                 pictures: pictures, videos: videos, programs: programs }[item.folder] || folder
    return { system: systemDrive, windows: systemDrive, usb: usb, sdcard: sdcard, optical: optical, phone: phone,
             network: network }[item.kind] || drive
}
