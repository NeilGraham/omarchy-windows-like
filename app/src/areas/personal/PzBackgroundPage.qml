import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import "Icons.js" as Icons
import "PersonalIcons.js" as PIcons

// Personalization > Background: the desktop as it is now, the current
// theme's backgrounds (and the user's own for it, from
// ~/.config/omarchy/backgrounds/<theme>) to pick, a picture of their own,
// the next one, and the intros some backgrounds play. Each goes through
// `omarchy theme bg …`, which the shell turns into its transition.
SettingsPage {
    id: page
    pageId: "personalization/background"
    parentId: "personalization"
    title: qsTr("Background")
    description: qsTr("Desktop background picture, theme backgrounds, intros")
    keywords: "wallpaper desktop picture image photo background"

    property var items: []
    property string current: ""
    property string themeName: ""
    property bool hasIntros: false
    property bool introsOn: true
    property string busyPath: ""
    property bool introsBusy: false
    property string error: ""

    function refresh() {
        page.themeName = personal.nameOf(personal.currentTheme())
        page.items = personal.backgrounds()
        page.current = personal.currentBackground()
        page.hasIntros = personal.hasIntros()
        desktop.reload()
        sys.run(["omarchy", "theme", "bg", "intro", "status"], code => page.introsOn = code === 0)
    }
    onShownChanged: if (shown) refresh()

    // The shell swaps the link once its transition no longer shows, so look
    // again a moment after a change too.
    Timer {
        id: settle
        interval: 1500
        onTriggered: page.refresh()
    }

    function run(command, path) {
        page.busyPath = path
        page.error = ""
        sys.run(command, (code, out, err) => {
            page.busyPath = ""
            if (code !== 0)
                page.error = (err || out).trim() || qsTr("The background couldn't be changed.")
            page.refresh()
            settle.restart()
        }, 30000)
    }
    function setBackground(path) {
        if (page.busyPath === "")
            run(["omarchy", "theme", "bg", "set", path], path)
    }
    function setIntros(on) {
        page.introsBusy = true
        sys.run(["omarchy", "theme", "bg", "intro", on ? "enable" : "disable"], () => {
            page.introsBusy = false
            page.refresh()
        })
    }

    // A picture from anywhere, in File Explorer's Open dialog (sys.chooseFile).
    function browse() {
        sys.chooseFile({ title: qsTr("Choose a picture"), folder: sys.home + "/Pictures",
                         filters: [{ name: qsTr("Pictures and videos"),
                                     patterns: ["*.jpg", "*.jpeg", "*.png", "*.gif", "*.bmp", "*.webp", "*.mp4", "*.m4v", "*.mov", "*.webm", "*.mkv", "*.avi"] },
                                   { name: qsTr("All files"), patterns: ["*"] }] },
                       paths => { if (paths && paths.length > 0) page.setBackground(paths[0]) })
    }

    // The theme's folder of your own backgrounds, where omarchy theme bg
    // install would open it (in Files): made when it isn't there, opened in
    // File Explorer while that opens folders.
    function openBackgroundsFolder() {
        const theme = sys.readFile("~/.local/state/omarchy/current/theme.name").trim()
        sys.openFolder(sys.home + "/.config/omarchy/backgrounds" + (theme !== "" ? "/" + theme : ""), true)
    }

    DesktopPicture {
        id: desktop
        Layout.preferredWidth: 320
        Layout.preferredHeight: 218
        Layout.bottomMargin: 16
    }

    InfoBar {
        visible: page.error !== ""
        severity: "error"
        text: page.error
        closable: true
        onClosed: page.error = ""
    }

    PzExpanderCard {
        id: expander
        expanded: true
        iconPath: PIcons.background
        iconDuo: PIcons.backgroundDuo
        title: qsTr("Personalize your background")
        description: qsTr("Each theme comes with its own pictures. A picture you choose yourself stays until you change the theme.")
        keywords: "wallpaper picture theme backgrounds"

        Label {
            Layout.fillWidth: true
            text: page.themeName !== "" ? qsTr("Backgrounds for %1").arg(page.themeName) : qsTr("Theme backgrounds")
            opacity: 0.8
        }
        Flow {
            id: flow
            Layout.fillWidth: true
            spacing: 10
            readonly property int columns: Math.max(2, Math.floor((width + spacing) / (150 + spacing)))
            readonly property real tileWidth: (width - (columns - 1) * spacing) / columns
            Repeater {
                model: page.items
                PzPictureTile {
                    required property var modelData
                    width: flow.tileWidth
                    source: modelData.path
                    video: modelData.video
                    title: modelData.name
                    showTitle: false
                    selected: modelData.canonical === page.current
                    busy: page.busyPath === modelData.path
                    enabled: page.busyPath === ""
                    onClicked: page.setBackground(modelData.path)
                }
            }
        }
        Label {
            visible: page.items.length === 0
            text: qsTr("This theme has no backgrounds.")
            opacity: 0.6
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 8
            Label {
                Layout.fillWidth: true
                text: qsTr("Choose a photo")
            }
            Button {
                text: qsTr("Browse photos")
                enabled: page.busyPath === ""
                onClicked: page.browse()
            }
        }
        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Label {
                    Layout.fillWidth: true
                    text: qsTr("Add your own pictures to this theme")
                }
                Label {
                    Layout.fillWidth: true
                    text: qsTr("Pictures in its folder join the theme's own, and stay with the theme.")
                    opacity: 0.65
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }
            }
            Button {
                text: qsTr("Open folder")
                // The page looks again when it's back in front.
                onClicked: page.openBackgroundsFolder()
            }
        }
    }

    SettingsCard {
        iconPath: PIcons.next
        title: qsTr("Next background")
        description: qsTr("Go on to the theme's next picture")
        keywords: "wallpaper cycle change rotate"
        Button {
            text: qsTr("Next")
            enabled: page.busyPath === "" && page.items.length > 1
            onClicked: page.run(["omarchy", "theme", "bg", "next"], "next")
        }
    }
    SwitchCard {
        iconPath: PIcons.intro
        iconDuo: PIcons.introDuo
        title: qsTr("Background intros")
        description: page.hasIntros ? qsTr("Some of this theme's backgrounds start with a short clip. Play it when one of them is chosen.")
                                    : qsTr("When a background comes with a short clip, play it as the background changes. This theme has none.")
        searchDescription: qsTr("Play a background's short clip when it is chosen")
        keywords: "intro video animation clip"
        isOn: page.introsOn
        busy: page.introsBusy
        onSwitched: value => page.setIntros(value)
    }

    SectionHeader { text: qsTr("Related settings") }
    LinkCard {
        searchable: false
        iconPath: PIcons.colors
        iconDuo: PIcons.colorsDuo
        title: qsTr("Colors")
        description: qsTr("Light or dark, accent color, transparency effects")
        onClicked: page.navigate("personalization/colors")
    }
    LinkCard {
        searchable: false
        iconPath: PIcons.lockscreen
        iconDuo: PIcons.lockscreenDuo
        title: qsTr("Lock screen")
        description: qsTr("Screensaver and when the screen locks")
        onClicked: page.navigate("personalization/lockscreen")
    }
}
