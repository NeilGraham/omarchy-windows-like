import QtQuick
import "Icons.js" as Icons
import "FeIcons.js" as FeIcons

// A file, a folder or a drive as File Explorer draws it: a folder filled in
// the theme's accent (with what kind of folder it is on it: Documents,
// Pictures…), a file as a page with its kind drawn on it in that kind's
// color, a picture as its thumbnail when there's room, and a link with an
// arrow in its corner.
Item {
    id: root
    property string kind: "other"
    property bool isDir: kind === "folder"
    property bool isLink: false
    property bool isImage: false
    // A shortcut to a program or a web address: its own icon (FolderModel).
    property string appIcon: ""
    readonly property bool shortcut: isLink || appIcon !== ""
    property string path: ""
    // desktop, documents, downloads, music, pictures, videos, programs, home
    property string special: isDir && path !== "" ? specialOf(path) : ""
    // A drive's item from Drives, drawn as its kind.
    property var drive: null
    property real size: 24
    property bool thumbnail: size >= 40
    readonly property color accent: theme.accent

    implicitWidth: size

    // Desktop, Documents, … and home, which have pictures of their own.
    function specialOf(p) {
        if (typeof explorer !== "undefined" && p === explorer.home)
            return "home"
        const folders = typeof drives !== "undefined" ? drives.folders : []
        for (const f of folders)
            if (f.path === p)
                return f.folder
        return ""
    }
    implicitHeight: size

    readonly property bool showThumb: thumbnail && isImage && path !== "" && thumb.status === Image.Ready
    // A page (a PDF that Qt can draw) is drawn on white paper, as it prints
    // and as its viewer shows it: its own background is often see-through.
    readonly property bool paper: kind !== "image"

    Rectangle {
        visible: root.showThumb && root.paper
        anchors.centerIn: parent
        width: thumb.paintedWidth
        height: thumb.paintedHeight
        color: "white"
        border.width: 1
        border.color: Qt.rgba(0, 0, 0, 0.15)
    }

    Image {
        id: thumb
        anchors.fill: parent
        visible: root.showThumb
        source: root.thumbnail && root.isImage && root.path !== "" ? FeIcons.url(root.path) : ""
        sourceSize.width: Math.ceil(root.size * 2)
        sourceSize.height: Math.ceil(root.size * 2)
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        cache: true
        smooth: true
    }

    Icon {
        anchors.centerIn: parent
        visible: !root.showThumb && !own.visible && (root.drive !== null || !root.isDir)
        size: root.size
        path: root.drive ? Icons.forItem(root.drive) : FeIcons.forKind(root.kind)
        color: root.drive ? theme.accent : FeIcons.tone(theme, root.kind)
    }
    // Folders: filled, and the kind of folder drawn over them.
    Icon {
        anchors.centerIn: parent
        visible: root.isDir && root.drive === null
        size: root.size
        path: FeIcons.folderShape
        color: theme.accent
        fill: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.28)
    }
    Icon {
        visible: root.isDir && root.drive === null && root.special !== "" && root.special !== "folder"
        // Centered on the folder's body (x 2.5 to 21.5, y 7.7 to 20 of 24).
        x: root.size * 0.26
        y: root.size * 0.34
        size: root.size * 0.48
        path: root.special === "home" ? FeIcons.home : Icons.forItem({ kind: "folder", folder: root.special })
        color: theme.accent
    }
    Image {
        id: own
        anchors.fill: parent
        visible: root.appIcon !== "" && status === Image.Ready
        source: root.appIcon !== "" ? "image://icon/" + root.appIcon : ""
        sourceSize: Qt.size(Math.ceil(root.size * 2), Math.ceil(root.size * 2))
        fillMode: Image.PreserveAspectFit
    }
    // A shortcut's arrow, on a corner of its own as Windows', so it is seen
    // over any icon and any wallpaper.
    Rectangle {
        visible: root.shortcut
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        width: Math.max(10, Math.min(22, Math.round(root.size * 0.36)))
        height: width
        radius: Math.min(3, theme.radius)
        color: theme.card
        border.width: root.size >= 32 ? 1 : 0
        border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.3)
        Icon {
            anchors.centerIn: parent
            size: parent.width - 1
            path: "M6 18L17 7 M8.5 6.5h9v9"
            color: theme.accent
        }
    }
}
