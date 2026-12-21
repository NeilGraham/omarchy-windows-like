import QtQuick

// The desktop (windows-like-settings --desktop): a window on each screen's
// bottom layer, under every window; the desktop folder's icons on one of
// them, the right-click menu on every one (DesktopWindow). The icons' screen
// is the one named in [desktop] screen, else the first (Qt's primary).
Instantiator {
    id: screens
    readonly property string chosen: String(explorer.setting("desktop/screen", ""))
    readonly property string iconScreen: desktop.screens.indexOf(chosen) >= 0 ? chosen : desktop.primaryScreen
    model: desktop.screens
    delegate: DesktopWindow {
        required property string modelData
        screenName: modelData
        primary: modelData === screens.iconScreen
    }
}
