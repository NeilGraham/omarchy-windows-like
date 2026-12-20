import QtQuick
import "AppsIcons.js" as AppIcons

// An app's own icon, by the name (or file) its desktop entry gives, or a
// drawing of its kind when the icon theme has none.
Item {
    id: picture
    property string icon: ""
    property string kind: "app"
    property real size: 32

    implicitWidth: size
    implicitHeight: size

    Image {
        id: image
        anchors.fill: parent
        source: appsData.iconExists(picture.icon) ? "image://appicon/" + picture.icon : ""
        sourceSize: Qt.size(picture.size * 2, picture.size * 2)
        fillMode: Image.PreserveAspectFit
        // Read on this thread: the icon theme isn't safe to use from another.
        asynchronous: false
        smooth: true
    }
    Icon {
        anchors.centerIn: parent
        visible: image.status !== Image.Ready
        path: picture.kind === "webapp" ? AppIcons.webapp : picture.kind === "tui" ? AppIcons.tui
            : picture.kind === "windows" ? AppIcons.windowsApp : AppIcons.app
        duo: picture.kind === "webapp" ? AppIcons.webappDuo : picture.kind === "tui" ? AppIcons.tuiDuo : ""
        color: theme.accent
        size: picture.size * 0.8
    }
}
